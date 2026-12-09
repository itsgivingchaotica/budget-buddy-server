# Budget Buddy — Infrastructure study notes

**Status:** Living document (D-049: each DK/INF/DEP/BK PR adds a section) · **Last updated:** 2026-12-05 (DK1)

These notes are for the owner, who runs every Docker and AWS step and needs to explain them in interviews. Each section covers the concept in plain words, how Budget Buddy uses it, the trade-off chosen and its alternative, the commands the owner ran, and 5 interview questions with short model answers.

Concepts to cover by the end of M3 (`product/M3_SCOPE.md`, D-049): images vs containers ✅, layers and caching ✅, multi-stage builds, Compose services/volumes/health checks ✅, arm64 vs amd64; IAM users vs roles vs policies, least privilege, OIDC federation and trust policies, instance roles; ECR; SSM Run Command and Session Manager vs SSH; Parameter Store vs Secrets Manager; KMS envelope encryption and key policies; S3 versioning, lifecycle and Block Public Access; CloudFront origins, behaviours and OAC; EBS encryption; RPO/RTO and restore drills; CloudFormation stacks, change sets and drift; cost controls.

---

## DK1 — Docker Compose for local dev and CI parity (#79)

### The concept in plain words

- **Image:** a read-only package holding everything a program needs to run: an operating system's files, Ruby, our gems and our code. It's built from a recipe called a **Dockerfile**. Think of it as a class.
- **Container:** a running copy of an image, with its own processes, files and network address, isolated from the Mac and from other containers. Think of it as an instance of that class. Stop it and start another from the same image, and you're back to the image's clean state, unless you kept data in a volume.
- **Layers and caching:** each Dockerfile instruction (`RUN`, `COPY`) makes a layer on top of the one before. Docker reuses a layer from its cache if that instruction and everything before it are unchanged. So the order matters: put what changes rarely (system packages, gems) before what changes often (our code).
- **Docker Compose:** one YAML file (`compose.yaml`) that describes several containers that work together, called **services**, plus their networks and volumes. `docker compose up` starts them all in the right order.
- **Volume:** storage that Docker manages outside any container, so data survives when the container is removed. A **bind mount** is different: it shows a folder from the Mac inside the container, both ways.
- **Health check:** a command Docker runs inside a container on a schedule to ask "are you ready?". Other services can wait for "healthy" instead of guessing with a sleep.

### How Budget Buddy uses it

`compose.yaml` has three services, all built or pulled for the Mac's arm64 chip:

| Service | What it is | Key settings |
|---|---|---|
| `db` | Postgres 17, the same major version as CI | Named volume `pgdata` (the dev database survives restarts); health check `pg_isready`; no published port, so only other services on the Compose network can reach it; no password, like CI's throwaway database |
| `web` | The Rails development server | Built from `Dockerfile.dev`; the working copy is bind-mounted, so code edits reload; `.env` supplies the Kinde and Anthropic values; port 3000 on all interfaces, so the phone can reach it; waits for `db` to be healthy; runs `db:prepare` (creates, loads and seeds the database the first time) |
| `test` | The full test suite, run as CI runs it | Only started by `docker compose run test`; uses the code copied into the image, so no `.env` (excluded by `.dockerignore`); same variables as CI (`RAILS_ENV=test`, `CI=true`, `DATABASE_URL` to its own `bb_server_test` database); same two steps (`db:test:prepare`, `bin/rails test`) |

**CI parity** means a test passes or fails in `test` for the same reasons it would on GitHub Actions: same Postgres version, same variables, no `.env`, the local test signing key for Kinde tokens, and the fake Claude client (`AnthropicClient` refuses real calls in test). One thing I found while building it: GitHub Actions sets `CI=true`, and `config/environments/test.rb` turns on eager loading (load every file at boot) when `CI` is set. Without copying that, a file that fails to load could pass locally and break CI.

`Dockerfile.dev` orders its layers for caching: system packages → `Gemfile` and `Gemfile.lock` → `bundle install` → our code. Editing a controller rebuilds only the last layer, in seconds; changing the Gemfile reinstalls gems.

The production image (`Dockerfile`) stays separate and is DK2's job.

### The trade-off and its alternative

- **Chosen:** containers for Postgres and the test suite, alongside the Mac setup (both still work). New contributors and reviewers need only Docker, not the exact Ruby version and Postgres 17 installed the right way, and "works on my machine" turns into "works in the same container CI uses". **Cost:** about 1 GB of disk for images, a slower first build (about 2 minutes), and file access through a bind mount is a little slower on macOS than native.
- **Alternative 1, native only (what we had):** fastest edit-and-run loop, but setup differs per machine (the README needed a version-pinning note), and CI's environment was never reproduced locally.
- **Alternative 2, a dev container (VS Code Dev Containers / Codespaces):** the editor runs inside the container too. More setup and tied to an editor; Compose is enough for one server and one database.
- **Separate `Dockerfile.dev` vs one Dockerfile with a dev stage:** a separate file keeps DK1 from touching the production image; DK2 can revisit it once the production image exists.
- **Test code baked in vs bind-mounted:** baked in is exact CI parity (no `.env` can leak in, the same files git would check out), at the price of `--build` after each change, which caching makes quick.

### Commands the owner ran

Owner's run (reported 2026-12-08, working copy): `docker compose run --rm test` passed all 716 tests; `docker compose up -d` started 2/2 containers; `docker compose ps` showed `db` healthy and `web` up on port 3000. `curl` to `/up` returned 200. In a clean clone of `main` from GitHub (`~/bb-dk1-check`, no `.env`), `docker compose run --rm test` also passed all 716 tests; the gem layer said CACHED, because Docker's build cache is shared by every folder on the Mac. The block below is the full list, including optional extras.

```bash
docker compose build                       # builds the image; note each step, then run it again: every step says CACHED
docker compose run --rm test               # 716 runs, 0 failures; a fresh db container starts first and turns healthy
docker compose up -d                       # starts db and web in the background
docker compose ps                          # db "healthy", web "running", 0.0.0.0:3000->3000
curl -i http://localhost:3000/up           # HTTP/1.1 200
docker compose exec web bin/rails runner 'puts Category.count'   # 24 (seeded on the first run)
docker compose down && docker compose up -d && docker compose exec web bin/rails runner 'puts Category.count'   # still 24: the volume kept the data
docker volume ls                           # bb-server_pgdata
docker compose down -v                     # stops everything and deletes the dev database volume
```

### Interview questions (with short model answers)

1. **What's the difference between an image and a container?**
   An image is a read-only template built from a Dockerfile; a container is a running instance of it with its own writable layer. You can run many containers from one image, and removing a container doesn't change the image.

2. **Why does the order of instructions in a Dockerfile matter?**
   Each instruction makes a cached layer, and a change invalidates that layer and every layer after it. We copy `Gemfile` and `Gemfile.lock` and run `bundle install` before copying the code, so a code change reuses the gem layer and rebuilds in seconds instead of minutes.

3. **How do you keep data when a container is removed?**
   Put it in a volume. Our Postgres data lives in the named volume `pgdata`, so `docker compose down` and `up` keep the database; `down -v` deletes it. Data written only inside a container's own filesystem disappears with the container.

4. **What does `depends_on` with `condition: service_healthy` do, and why not just `depends_on`?**
   Plain `depends_on` only waits for the database container to start, not for Postgres to accept connections, so Rails could fail on its first query. With a health check (`pg_isready`) and `service_healthy`, Compose starts `web` and `test` only once Postgres answers.

5. **How did you make local tests match CI?**
   The `test` service uses the same Postgres major version and the same environment variables as the GitHub Actions job (including `CI=true`, which enables eager loading), runs the same two commands, and uses code copied into the image without `.env`, just like CI's clean checkout. Tests sign Kinde tokens with a local key and use a fake Claude client, so no secrets or network are needed.
