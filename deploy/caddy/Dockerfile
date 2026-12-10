# syntax=docker/dockerfile:1
#
# DEP1 (server deploy pipeline): Caddy with the Cloudflare DNS module, so it
# can get the origin's certificate through DNS while the firewall admits only
# CloudFront (D-052). Built for linux/arm64 and pushed to ECR `bb-caddy` with
# the same commit SHA as the app. Versions pinned; bump them together.
ARG CADDY_VERSION=2.11.9
FROM caddy:${CADDY_VERSION}-builder AS build
RUN xcaddy build --with github.com/caddy-dns/cloudflare@v0.2.4

FROM caddy:${CADDY_VERSION}
COPY --from=build /usr/bin/caddy /usr/bin/caddy
# The config is part of the image, so each SHA runs the Caddyfile reviewed
# with it (no file on the server to drift).
COPY Caddyfile /etc/caddy/Caddyfile
