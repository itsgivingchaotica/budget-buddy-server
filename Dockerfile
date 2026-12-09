# syntax=docker/dockerfile:1
#
# DK2 (production image). Built for linux/arm64, the server's Graviton chip
# (D-042). Development and tests use Dockerfile.dev. What's left out of this
# image is listed in Dockerfile.dockerignore.

# Keep in step with .ruby-version and the Gemfile.
ARG RUBY_VERSION=3.3.14
FROM ruby:$RUBY_VERSION-slim AS base

WORKDIR /rails

# MALLOC_ARENA_MAX limits how many memory pools the C library keeps, which
# keeps a threaded Ruby process smaller.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    MALLOC_ARENA_MAX="2"


# Build stage: has the compilers; thrown away afterwards.
FROM base AS build

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libpq-dev libyaml-dev pkg-config

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

COPY . .

# The app's user (1000, created below) owns only the folders it writes to. Set
# here because changing the owner in the final stage would store a second copy.
RUN bundle exec bootsnap precompile app/ lib/ && \
    mkdir -p log storage tmp/pids && \
    chown -R 1000:1000 log storage tmp


# Final stage: only what's needed to run. libpq5 is the Postgres client
# library; curl is for the health check.
FROM base

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libpq5 && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Run as a non-root user.
RUN useradd rails --uid 1000 --create-home --shell /bin/bash

COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /rails /rails

USER rails:rails

ENTRYPOINT ["/rails/bin/docker-entrypoint"]

EXPOSE 3000
CMD ["./bin/rails", "server"]
