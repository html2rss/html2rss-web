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

## Custom feeds

A custom feed is one YAML file in the local feeds directory (`HTML2RSS_FEEDS_DIR`, default `/app/data/feeds` in the image, a named volume in `docker-compose.yml`). It is served at `/<registry.id>.rss` without a restart. Feeds under the `feeds:` key of the config file keep working.

```bash
# Add an MCP `capture` result (or any feed YAML) from the host, then check:
docker compose exec -T html2rss-web bin/html2rss-web registry add - < feed.yml
docker compose exec html2rss-web bin/html2rss-web registry status
```

- `registry add` validates the feed first. An invalid feed is rejected with a message and nothing is written. Without `registry.id`, the id is derived from the channel URL (or the file name) and printed. An id that already exists is refused; pass `--force` to replace it.
- Files you place in `<dir>/configs/*.yml` yourself are served too and need `registry.id`. One invalid file is logged and listed by `registry status`; every other feed keeps serving.
- A feed with `directory.title` is listed in the public catalog (`GET /api/v1/configs`, off with `CONFIG_CATALOG_ENABLED=false`). A feed without it is still served at `/<id>.rss`, only unlisted.
- On a name clash, the `feeds:` entry wins over the directory feed. `registry status` lists shadowed names.

If you run your own Compose file, add the feeds volume to the service before `registry add`, or the feeds vanish with the container: `feeds:/app/data/feeds` (declare `feeds:` under top-level `volumes:`), or a bind mount of a host directory at `/app/data/feeds`.

See [Creating Custom Feeds](https://html2rss.github.io/creating-custom-feeds/) for the YAML format.

### Migrating `feeds:` and `feeds.yml`

The app settings file is now `config/config.yml`. `config/feeds.yml` is still read when `config.yml` is absent, and boot logs a warning for it and for a non-empty `feeds:` key. Nothing breaks if you do nothing. To move over and keep every feed URL, in this order:

```bash
# 1. Preview, then move the feeds: entries into the feeds directory; old URLs keep working as aliases.
docker compose exec html2rss-web bin/html2rss-web registry import-feeds-yml
docker compose exec html2rss-web bin/html2rss-web registry import-feeds-yml --apply
```

2. Rename the host file to `config.yml` (accounts, headers and stylesheets stay in it) and, if you bind-mount it, change the mount's source and target to `config/config.yml` / `/app/config/config.yml`.
3. Recreate the container: `docker compose up -d --force-recreate html2rss-web`.
4. Remove the imported entries from `feeds:`; keep the skipped ones.

The import reads the file as plain text and never evaluates ERB. A feed is skipped, and stays in `feeds:` where it keeps working, when it contains ERB tags (`<%`) or when its key cannot be kept as a `registry.aliases` entry (it would stop resolving at its old URL). The preview and `--apply` name every skipped feed. `--apply` writes all other feeds or none: an invalid feed, or an id that already exists without `--force`, aborts the import. `--apply` also refuses unless the feeds directory is a volume or bind mount (feeds would vanish when the container is recreated); `--ephemeral` overrides that for tests and development. A later 1.x release imports remaining `feeds:` entries on boot and ignores the key.

Upgrade note: the bundled `example` feed was removed, so `/example.rss` now returns 404.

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
