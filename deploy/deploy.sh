#!/bin/bash
# DEP1 (server deploy pipeline): deploy one commit on the production server.
#
#   deploy.sh <40-character commit SHA>
#
# Run as root by the bb-deploy SSM document (D-054), which first copies this
# file, the Compose file and bin/backup out of bb-app:<sha> into
# $BB_HOME/releases/<sha>/ and writes $BB_HOME/infra.env (image repositories,
# backup bucket and key, from CloudFormation). Steps (D-044, D-046):
#
#   1. Parameter Store /bb/prod/* -> root-only env file (mode 600)
#   2. pull both images for this SHA
#   3. pre-deploy backup (skipped only when no database exists yet)
#   4. migrations, once, in a one-off container (MIGRATE_ON_BOOT stays off)
#   5. docker compose up -d
#   6. /up check, inside the app and through Caddy's HTTPS
#   7. failed check -> roll back to the previous SHA, and fail
#   8. healthy -> $BB_HOME/live points at this release; the nightly backup
#      timer (BK1) is installed from it
#
# Holds $BB_HOME/.lock throughout; the nightly backup waits for the same lock,
# so the two never overlap.
#
# Prints step names and outcomes only: no parameter values, ever (the output
# reaches the public Actions log). Never add `set -x`.
set -euo pipefail

SHA="${1:-}"
[[ "$SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "usage: deploy.sh <40-character commit SHA>" >&2; exit 2; }

BB_HOME="${BB_HOME:-/opt/bb}"
ENV_FILE="$BB_HOME/prod.env"
CURRENT_FILE="$BB_HOME/current"
PROJECT="${BB_PROJECT:-bb}"
REQUIRED=(BB_SERVER_DATABASE_PASSWORD SECRET_KEY_BASE ORIGIN_VERIFY_SECRET APP_HOSTS ORIGIN_SITE
          CLOUDFLARE_DNS_API_TOKEN KINDE_ISSUER_URL KINDE_AUDIENCE ANTHROPIC_API_KEY)
HEALTH_TRIES="${HEALTH_TRIES:-36}" # x 5 s = 3 minutes (a first certificate can take a while)
LOCK_WAIT="${BB_LOCK_WAIT:-600}"   # seconds to wait for a running backup
SYSTEMD_DIR="${BB_SYSTEMD_DIR:-/etc/systemd/system}"

log() { echo "[deploy $(date -u +%H:%M:%S)] $*"; }
fail() { log "FAILED: $*"; exit 1; }

# Temporary files that may hold secrets are removed however the script ends.
TEMP_FILES=()
cleanup() { if ((${#TEMP_FILES[@]})); then rm -f "${TEMP_FILES[@]}"; fi; }
trap cleanup EXIT

# shellcheck source=/dev/null
source "$BB_HOME/infra.env" # BB_APP_REPO, BB_CADDY_REPO, BB_BACKUP_BUCKET, BB_BACKUP_KEY_ARN
: "${BB_APP_REPO:?}" "${BB_CADDY_REPO:?}"

# Compose for one release: its own Compose file, its own two images.
compose_for() { # compose_for SHA ARGS...
  local sha="$1"; shift
  BB_IMAGE="$BB_APP_REPO:$sha" BB_CADDY_IMAGE="$BB_CADDY_REPO:$sha" \
    docker compose -p "$PROJECT" --env-file "$ENV_FILE" -f "$BB_HOME/releases/$sha/compose.production.yaml" "$@"
}

# One value from the env file, for this script's own checks. Never printed.
env_value() { sed -n "s/^$1='\(.*\)'\$/\1/p" "$ENV_FILE"; }

# ---------------------------------------------------------------- 1. env file
write_env_file() {
  umask 077
  local raw tmp names
  raw="$(mktemp "$BB_HOME/.params.XXXXXX")"
  tmp="$(mktemp "$BB_HOME/.env.XXXXXX")"
  TEMP_FILES+=("$raw" "$tmp")
  aws ssm get-parameters-by-path --path /bb/prod --with-decryption \
    --query 'Parameters[].[Name,Value]' --output text >"$raw"
  # One NAME='value' line each. Single quotes: Compose doesn't expand $ inside.
  while IFS=$'\t' read -r name value; do
    name="${name#/bb/prod/}"
    [[ "$name" =~ ^[A-Z][A-Z0-9_]*$ ]] || fail "unexpected parameter name under /bb/prod"
    [[ "$value" != *"'"* ]] || fail "/bb/prod/$name contains a single quote"
    printf "%s='%s'\n" "$name" "$value"
  done <"$raw" >"$tmp"
  names="$(cut -d= -f1 "$tmp")"
  for name in "${REQUIRED[@]}"; do
    grep -qx "$name" <<<"$names" || fail "/bb/prod/$name is missing (infra/PARAMETERS.md)"
  done
  chmod 600 "$tmp"
  mv "$tmp" "$ENV_FILE"
  rm -f "$raw"
  log "env file written ($(wc -l <"$ENV_FILE" | tr -d ' ') values, mode 600)"
}

# Caddy's Cloudflare module prints a malformed token in its error message, so
# a bad value must never reach Caddy. Formats from caddy-dns/cloudflare v0.2.4.
check_token_format() {
  local token
  token="$(env_value CLOUDFLARE_DNS_API_TOKEN)"
  [[ "$token" =~ ^[A-Za-z0-9_-]{35,50}$ || "$token" =~ ^cf(ut|at)_[A-Za-z0-9_-]{32,256}$ ]] ||
    fail "/bb/prod/CLOUDFLARE_DNS_API_TOKEN doesn't look like a Cloudflare token (value not shown)"
}

# ---------------------------------------------------------------- 6. health
# Healthy = /up answers 200 inside the app container AND through Caddy on the
# origin's own name (HTTPS with a real certificate in production).
healthy() { # healthy SHA
  local sha="$1" site url resolve header
  compose_for "$sha" exec -T web curl -fsS -o /dev/null --max-time 5 http://127.0.0.1:3000/up >/dev/null 2>&1 || return 1
  site="$(env_value ORIGIN_SITE)"
  if [[ "$site" == http://* ]]; then # smoke and deploy tests only: no certificate
    url="http://127.0.0.1:${HTTP_PORT:-80}/up"; resolve=(-H "Host: ${site#http://}")
  else
    url="https://$site:${HTTPS_PORT:-443}/up"; resolve=(--resolve "$site:${HTTPS_PORT:-443}:127.0.0.1")
  fi
  # The secret goes in a root-only header file, not on curl's command line.
  header="$(mktemp "$BB_HOME/.header.XXXXXX")"
  TEMP_FILES+=("$header")
  printf 'X-Origin-Verify: %s\n' "$(env_value ORIGIN_VERIFY_SECRET)" >"$header"
  local code
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "${resolve[@]}" -H "@$header" "$url" || true)"
  rm -f "$header"
  [[ "$code" == 200 ]]
}

wait_healthy() { # wait_healthy SHA
  local i
  for ((i = 1; i <= HEALTH_TRIES; i++)); do
    if healthy "$1"; then return 0; fi
    sleep 5
  done
  return 1
}

# ---------------------------------------------------------------- 7. roll back
roll_back() { # roll_back REASON
  local reason="$1" previous
  previous="$(cat "$CURRENT_FILE" 2>/dev/null || true)"
  if [[ ! "$previous" =~ ^[0-9a-f]{40}$ || ! -f "$BB_HOME/releases/$previous/compose.production.yaml" || "$previous" == "$SHA" ]]; then
    fail "$reason; no previous release to roll back to"
  fi
  log "$reason: rolling back to ${previous:0:12}"
  compose_for "$previous" pull --quiet
  compose_for "$previous" up -d --remove-orphans
  if wait_healthy "$previous"; then
    fail "$reason; rolled back to ${previous:0:12}, which is healthy"
  fi
  fail "$reason; rolled back to ${previous:0:12}, which is NOT healthy either: check with Session Manager"
}

# ---------------------------------------------------------------- extras
# Files this release needs besides the three the document copies: the restore
# drill and the backup timer's units (BK1), the demo reset and its timer's
# units (DS1), the real restore (OPS1). Copied from the same image.
copy_release_extras() {
  local rel="$BB_HOME/releases/$SHA" cid status=0
  cid="$(docker create "$BB_APP_REPO:$SHA")"
  docker cp "$cid:/rails/bin/restore-drill" "$rel/" >/dev/null &&
    docker cp "$cid:/rails/bin/demo-reset" "$rel/" >/dev/null &&
    docker cp "$cid:/rails/bin/user-export" "$rel/" >/dev/null &&
    docker cp "$cid:/rails/bin/log-check" "$rel/" >/dev/null &&
    docker cp "$cid:/rails/bin/restore" "$rel/" >/dev/null &&
    docker cp "$cid:/rails/deploy/systemd" "$rel/systemd" >/dev/null || status=$?
  docker rm "$cid" >/dev/null
  return "$status"
}

# ---------------------------------------------------------------- 8. timers
# The nightly backup (BK1) and the nightly demo reset (DS1).
install_timers() {
  local unit changed=""
  for unit in bb-backup.service bb-backup.timer bb-demo-reset.service bb-demo-reset.timer; do
    if ! cmp -s "$BB_HOME/live/systemd/$unit" "$SYSTEMD_DIR/$unit"; then
      install -m 644 "$BB_HOME/live/systemd/$unit" "$SYSTEMD_DIR/$unit" || return 1
      changed=1
    fi
  done
  if [[ -n "$changed" ]]; then systemctl daemon-reload || return 1; fi
  systemctl enable --now bb-backup.timer >/dev/null 2>&1 &&
    systemctl enable --now bb-demo-reset.timer >/dev/null 2>&1
}

# ---------------------------------------------------------------- main
# First, before the lock: the deploy document has just emptied this release's
# folder. When it's the live release (a re-run of the same commit), a deploy
# that stops early (lock held, a parameter missing) must not leave the live
# folder without the drill, demo reset, user export, log check and timers.
copy_release_extras || fail "couldn't copy the restore drill, restore, demo reset, user export, log check and timers out of bb-app:${SHA:0:12}"

exec 9>"$BB_HOME/.lock"
flock --wait "$LOCK_WAIT" 9 || fail "a backup or another deploy is still running; try again later"

log "deploying ${SHA:0:12}"
[[ -f "$BB_HOME/releases/$SHA/compose.production.yaml" ]] || fail "release files for ${SHA:0:12} are missing"

write_env_file
check_token_format

log "pulling images"
compose_for "$SHA" pull --quiet

if docker volume inspect "${PROJECT}_pgdata" >/dev/null 2>&1; then
  log "pre-deploy backup"
  compose_for "$SHA" up -d --wait db
  "$BB_HOME/releases/$SHA/backup" predeploy "${SHA:0:12}" || fail "pre-deploy backup failed; nothing changed"
else
  log "no database yet (first deploy): no pre-deploy backup"
fi

log "migrations (one-off container)"
compose_for "$SHA" up -d --wait db
compose_for "$SHA" run --rm -T web ./bin/rails db:prepare || fail "migrations failed; the running app is unchanged"

log "starting ${SHA:0:12}"
compose_for "$SHA" up -d --remove-orphans

log "health check"
if ! wait_healthy "$SHA"; then
  roll_back "/up check failed for ${SHA:0:12}"
fi

echo "$SHA" >"$CURRENT_FILE"
ln -sfn "releases/$SHA" "$BB_HOME/live"
log "live: ${SHA:0:12}"
install_timers || fail "${SHA:0:12} is live, but the nightly timers couldn't be installed"
log "nightly timers installed (backup 3:00 AM, demo reset 4:00 AM, New York time)"

# Keep the last 5 releases' files (ECR keeps the last 5 images); remove older
# releases' images. A rollback pulls its images again.
# shellcheck disable=SC2012 # release folders are always 40-character SHAs
ls -1t "$BB_HOME/releases" | tail -n +6 | while read -r old; do
  if [[ "$old" =~ ^[0-9a-f]{40}$ ]]; then rm -rf "${BB_HOME:?}/releases/$old"; fi
done
# Only our two repositories, never other images on the machine (bin/test-deploy
# runs this on a developer's own Docker). `rm` without -f refuses images in use.
docker images --format '{{.Repository}}:{{.Tag}}' | while read -r ref; do
  case "$ref" in
    "$BB_APP_REPO:$SHA" | "$BB_CADDY_REPO:$SHA") ;;
    "$BB_APP_REPO:"* | "$BB_CADDY_REPO:"*) docker image rm "$ref" >/dev/null 2>&1 || true ;;
  esac
done
log "done"
