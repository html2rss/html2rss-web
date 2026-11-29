# Single source of truth for toolchain versions: Dependabot bumps these two digest-pinned bases.
FROM node:26-alpine@sha256:6bd9ab43c0ec0190ca7b2d193906cb8b7edf6e7f4afa43ddeccd6452710bffb5 AS node

FROM ruby:4.0.10-alpine3.24@sha256:9d3416708d4f434a62bf265a865deab75d376cc1d260c71651c9fb8708dbb2e7 AS ruby

LABEL maintainer="Gil Desmarais <html2rss-web-docker@desmarais.de>"

# Frontend Build (arch-independent assets; native builder, not QEMU)
FROM --platform=$BUILDPLATFORM node AS frontend-builder

ENV COREPACK_ENABLE_DOWNLOAD_PROMPT=0 \
  NPM_CONFIG_UPDATE_NOTIFIER=false \
  PNPM_CONFIG_UPDATE_NOTIFIER=false

WORKDIR /app/frontend
COPY frontend/package.json frontend/pnpm-lock.yaml frontend/pnpm-workspace.yaml ./
RUN npm install -g corepack@0.36.0 && corepack enable && pnpm install --frozen-lockfile
COPY frontend/ ./
RUN pnpm run build

# Local + CI toolchain (docker-compose.dev.yml)
FROM ruby AS dev

SHELL ["/bin/ash", "-o", "pipefail", "-c"]

# hadolint ignore=DL3018
RUN apk add --no-cache \
  bash \
  build-base \
  chromium \
  curl \
  git \
  harfbuzz \
  libxml2-dev \
  libxslt-dev \
  nss \
  openssl-dev \
  python3 \
  ttf-freefont \
  yaml-dev \
  tzdata

COPY --from=node /usr/local/bin/node /usr/local/bin/node
COPY --from=node /usr/local/lib/node_modules /usr/local/lib/node_modules
# COPY materializes binaries as files; restore upstream symlinks so dist/lib resolves.
RUN ln -sf ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
  && ln -sf ../lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
  && npm install -g corepack@0.36.0

ENV BUNDLE_PATH=/usr/local/bundle \
  COREPACK_HOME=/usr/local/share/corepack

COPY frontend/package.json /tmp/package.json
RUN corepack enable \
  && corepack prepare "$(node -p "require('/tmp/package.json').packageManager")" --activate \
  && rm /tmp/package.json

ARG USER=dev
ARG UID=1000
ARG GID=1000

RUN addgroup -g "$GID" "$USER" \
  && adduser -D -G "$USER" -u "$UID" "$USER" \
  && mkdir -p /workspace /usr/local/bundle /usr/local/share/corepack

WORKDIR /workspace

COPY Gemfile Gemfile.lock ./

# hadolint ignore=SC2046
RUN gem install bundler:$(tail -1 Gemfile.lock | tr -d ' ') \
  && bundle install --retry=5 --jobs=$(nproc) \
  && rm -rf /usr/local/bundle/cache \
  && chown -R "$USER":"$USER" /workspace /usr/local/bundle /usr/local/share/corepack

USER $UID

EXPOSE 4000 4001

CMD ["sleep", "infinity"]

# Ruby Build
FROM ruby AS builder

SHELL ["/bin/ash", "-o", "pipefail", "-c"]

WORKDIR /app
COPY Gemfile Gemfile.lock ./

# hadolint ignore=SC2046
RUN apk add --no-cache \
  'gcc>=12' \
  'git>=2' \
  'libc-dev>=0.7' \
  'make>=4' \
  'openssl=~3' \
  'openssl-dev=~3' \
  'libxml2-dev>=2' \
  'libxslt-dev>=1' \
  && gem install bundler:$(tail -1 Gemfile.lock | tr -d ' ') \
  && bundle config set --local without 'development test' \
  && bundle install --retry=5 --jobs=$(nproc) \
  && bundle binstubs bundler html2rss falcon \
  && bundle clean --force \
  && rm -rf /usr/local/bundle/cache \
    /usr/local/bundle/bundler/gems/*/.git \
    /usr/local/bundle/cache/bundler/git

# Official Registry Artifact Builder & Verifier
FROM ruby AS registry-builder

ARG REGISTRY_BUNDLE_URL="https://github.com/html2rss/html2rss-configs/releases/latest/download/registry-bundle.tar.gz"

WORKDIR /app

COPY --from=builder /usr/local/bundle /usr/local/bundle
COPY bin ./bin
COPY app ./app
COPY config ./config

# hadolint ignore=DL3018
RUN apk add --no-cache curl tar ca-certificates \
  && curl -fsSL -o registry-bundle.tar.gz "${REGISTRY_BUNDLE_URL}" \
  && mkdir -p /build/official \
  && tar -xzf registry-bundle.tar.gz -C /build/official \
  && bin/html2rss-web registry verify --registry official --dir /build/official

# Runtime
FROM ruby AS runtime

SHELL ["/bin/ash", "-o", "pipefail", "-c"]

ARG BUILD_TAG
ARG GIT_SHA

ENV PORT=4000 \
  RACK_ENV=production \
  RUBY_YJIT_ENABLE=1 \
  PATH="/app/bin:$PATH" \
  BUILD_TAG=${BUILD_TAG} \
  GIT_SHA=${GIT_SHA}

EXPOSE $PORT

HEALTHCHECK --interval=30m --timeout=60s --start-period=5s \
  CMD ["/app/bin/docker-healthcheck"]

ARG USER=html2rss
ARG UID=991
ARG GID=991

RUN apk add --no-cache \
  'ca-certificates>=2024' \
  'tzdata>=2024' \
  'zlib>=1.3.2-r0' \
  && addgroup --gid "$GID" "$USER" \
  && adduser \
  --disabled-password \
  --gecos "" \
  --home "/app" \
  --ingroup "$USER" \
  --no-create-home \
  --uid "$UID" "$USER" \
  && mkdir -p /app \
  && mkdir -p /app/data/registries \
  && chown "$USER":"$USER" -R /app

WORKDIR /app

USER 991

COPY --from=builder /usr/local/bundle /usr/local/bundle
COPY --chown=$USER:$USER bin ./bin
COPY --chown=$USER:$USER Gemfile Gemfile.lock app.rb config.ru ./
COPY --chown=$USER:$USER app ./app
COPY --chown=$USER:$USER config ./config
COPY --from=registry-builder --chown=$USER:$USER /build/official ./registries/official
COPY --chown=$USER:$USER public ./public
COPY --from=frontend-builder --chown=$USER:$USER /app/frontend/dist ./frontend/dist

CMD ["bundle", "exec", "falcon", "host", "./config/falcon.rb"]
