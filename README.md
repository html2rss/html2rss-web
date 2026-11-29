# html2rss-web

Paste a page URL into the web UI and get an RSS 2.0 or JSON Feed. Auto-source extracts items without hand-written selectors; the companion `botasaurus-scrape-api` service handles JavaScript-rendered sites. The same instance also serves the Feed Directory catalog.

## 60-second quickstart (demo)

1. Download [`docker-compose.quickstart.yml`](./docker-compose.quickstart.yml):

   ```bash
   curl -O https://raw.githubusercontent.com/html2rss/html2rss-web/main/docker-compose.quickstart.yml
   ```

2. Start the stack:

   ```bash
   docker compose -f docker-compose.quickstart.yml up -d
   ```

3. Open [`http://localhost:4000/`](http://localhost:4000/) (or `http://<LAN_IP>:4000/` on your network).
4. When prompted for an access token, use `CHANGE_ME_ADMIN_TOKEN`.
5. Paste a listing, newsroom, changelog, or releases URL and create a feed.

The quickstart runs in development mode for evaluation. For permanent or public hosting, use the production compose below.

## Production deployment

1. Download compose and env template:

   ```bash
   curl -O https://raw.githubusercontent.com/html2rss/html2rss-web/main/docker-compose.yml
   curl -O https://raw.githubusercontent.com/html2rss/html2rss-web/main/.env.example
   cp .env.example .env
   ```

2. Generate secrets and edit `.env`:

   ```bash
   openssl rand -hex 32  # HTML2RSS_SECRET_KEY (>= 32 chars)
   openssl rand -hex 32  # HTML2RSS_ACCESS_TOKEN (>= 16 chars)
   ```

   Keep `AUTO_SOURCE_ENABLED=true` for URL-to-RSS. `HEALTH_CHECK_TOKEN`, `SENTRY_DSN`, and `BOTASAURUS_SENTRY_DSN` are optional.

3. Start:

   ```bash
   docker compose up -d
   ```

   Open `http://localhost:4000/` (or your LAN IP). Paste `HTML2RSS_ACCESS_TOKEN` when the UI asks for it.

### Registry environment

| Variable | Default | Purpose |
| --- | --- | --- |
| `REGISTRY_SYNC_INTERVAL_HOURS` | `24` | Background sync interval; `0` disables it (offline). |
| `REGISTRY_SYNC_ON_BOOT` | `false` | `true` syncs official once at boot. |
| `REGISTRY_SYNC_INTERVAL_SECONDS` | `86400` | Loop interval of the compose `registry-sync` service. |
| `REGISTRIES_CONFIG` | `config/registries.yml` | Registry definition file. |
| `REGISTRY_DATA_ROOT` | `tmp/registry-data` (compose sets `/app/data/registries`, the `registry-data` volume) | Where local, staged and active bundles live (the `registry-data` volume). |
| `REGISTRY_EMBEDDED_ROOT` | `/app/registries` | Baked-in official bundle. |
| `REGISTRY_SYNC_ALLOWED_HOSTS` | none | Extra comma-separated hosts allowed for sync downloads. |

### Registry key rotation

Official bundles are verified against the `public_key` pinned in `config/registries.yml`. When `registry sync` reports a signature failure, confirm the new publisher key with the html2rss-configs release notes, replace `public_key` and `public_key_id` in your `registries.yml`, then run `html2rss-web registry sync`. Do not disable verification.

## Network and reverse proxy

**Compose exposure:** `html2rss-web` publishes `4000:4000` on all interfaces so LAN devices can reach the UI; protect the instance with `HTML2RSS_ACCESS_TOKEN` (demo token only for quickstart). `botasaurus` stays on the Compose network in quickstart, or `127.0.0.1:4010` in production — never all-interfaces. CI enforces this via `bin/compose-contract-verify`.

Plain HTTP works on localhost and LAN IPs. HSTS and CSP `upgrade-insecure-requests` are set only when the request is HTTPS (including behind a reverse proxy that sends `X-Forwarded-Proto: https`).

For public internet exposure, terminate TLS with Caddy, Nginx, or Traefik and forward to port 4000:

```caddy
feed.example.com {
    reverse_proxy 127.0.0.1:4000
}
```

Alternatively, Falcon supports direct in-process TLS termination and HTTP/2 negotiation by providing certificate and private key paths:

```bash
TLS_CERTIFICATE_PATH=/path/to/fullchain.pem
TLS_KEY_PATH=/path/to/privkey.pem
```

## Custom feeds (escape hatch)

When auto-source is not enough, add a single-feed YAML to the built-in `local` registry (stored under `data/registries/local`, kept on the `registry-data` volume):

```bash
html2rss-web registry add path/to/feed.yml
```

Registry feeds with `catalog: false` (the `local` default) are only hidden from `GET /api/v1/configs`; they stay reachable at `/<id>.rss`.

### Agent bridge (MCP / CLI)

The html2rss MCP server and CLI `apply save:true` write the validated feed into `HTML2RSS_REGISTRY_DIR`. Point that at the instance's local registry (default `data/registries/local`, inside the `registry-data` volume, `/app/data/registries/local` in compose) and the instance serves the feed at `/<id>.rss` without a restart: the registry index reloads when the bundle manifest mtime changes. The image runs as the `html2rss` user, uid/gid `991`; a host-side writer must create files readable by uid 991 and, to write into the volume, run as or chown to that uid. `POST /api/v1/feeds` is auto-source only and ignores curated selectors, so use this path (or `registry add`) for hand-tuned feeds.

**Run one writer per instance.** `html2rss-web registry add` installs by swapping in a staged directory, while the agent writer locks `<dir>/.lock` inside the bundle directory. After a swap the two lock different files, so a concurrent save and `registry add` can silently lose one. Until html2rss-web uses the core writer, do not run `registry add` (or `import-feeds-yml`) on an instance whose directory agents save to; use one or the other.

See [Creating Custom Feeds](https://html2rss.github.io/creating-custom-feeds/).

## Migrating from feeds.yml

Feeds now live in registries (`config/registries.yml`): the `local` registry (yours, wins on conflicts) before `official` (baked into the image, synced in the background). `config/feeds.yml` is no longer read, and the app refuses to boot while that file exists.

1. With the old `feeds.yml` still mounted, import your feeds into the local registry as a one-off (the new image refuses to boot while the file exists):

   ```bash
   docker compose run --rm html2rss-web html2rss-web registry import-feeds-yml /app/config/feeds.yml
   ```

   Each feed becomes one YAML with a `registry.id` (kept if set, else the channel URL's host and path, e.g. `example.com/news`) and a `directory.title` (the channel title, else the id). The old feed key is added as `registry.aliases`, so existing `/<key>` feed URLs keep resolving.
2. Remove the `feeds.yml` bind mount and the file. The local registry lives on the `registry-data` volume (`/app/data/registries`); keep that volume across upgrades.
3. Read the import warnings:
   - **Accounts:** only `admin` (`HTML2RSS_ACCESS_TOKEN`) and `health-check` (`HEALTH_CHECK_TOKEN`) exist. Extra accounts and their `allowed_urls` are gone; clients that used them must switch to the admin token or stop.
   - **Stylesheets and headers:** the instance-wide values are the built-in defaults (`Feeds::FeedChrome`). Custom values do not carry over; add `stylesheets:` or `headers:` to the feed YAMLs that need them.
4. Offline or air-gapped: set `REGISTRY_SYNC_INTERVAL_HOURS=0` to disable background sync. The image's baked official bundle stays active.

Official feed ids can change between releases; check `html2rss-web registry status` after the upgrade.

## Development (Docker)

Needs any Docker-compatible engine (Docker Desktop, OrbStack, Colima, Podman); the first `make` builds the image. Run setup, lint, and tests inside the `dev` compose service built from the `dev` stage of the root `Dockerfile`:

```bash
make setup
make dev
make ready
make reset   # drop dev volumes after Gemfile.lock changes misbehave
```

Feature branches that depend on an unreleased `html2rss` API may pin the gem from GitHub in `Gemfile`. Revert to the released RubyGems version before merging to `main`.

## Resources

- Documentation: https://html2rss.github.io
- Contributing: https://html2rss.github.io/get-involved/contributing
- Docker Hub: https://hub.docker.com/r/html2rss/web
- Discussions: https://github.com/orgs/html2rss/discussions
- Sponsor: https://github.com/sponsors/gildesmarais
