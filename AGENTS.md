# AGENTS.md

Canonical references:
- Contributor guide, setup, architecture, security, observability: [docs/README.md](docs/README.md)
- Domain glossary and seam ownership: [CONTEXT.md](CONTEXT.md)
- Visual, CSS primitive, and journey grammar contracts: [docs/design-system.md](docs/design-system.md)

## Execution & Coding Contracts

- **Posture:** Time matters. Reduce LOC when possible. No legacy code, no backward compatibility, no shims.
- **Docker-only:** `make <target>` from the host re-runs the target in the `dev` compose service (the `dev` stage of the root `Dockerfile`); inside the container it runs directly. One-off commands: `docker compose -f docker-compose.dev.yml run --rm dev <cmd>`. Never run bare `bundle`/`pnpm`/`rspec` on the host.
- **Quality gate:** Never push or open a PR without a green `dev`-image gate (`make ready` minimum, which includes `pnpm run format:check` via `lint-js` and OpenAPI spec/client verification; `make ci-ready` before push/PR for frontend or API/OpenAPI contract changes). Never mark validation done or open a PR with "gate skipped / unavailable" — start the `dev` service and run the gate, or stop and report the blocker plus next command.
- **Frontend verification:** With `make dev` running, verify touched paths in `chrome-devtools` MCP at `http://127.0.0.1:4001/`. Confirm affected states (guest/member/result) share the same frame, keep one primary task and one canonical control per outcome, and preserve autofocus/return-focus on load and transitions ([docs/design-system.md](docs/design-system.md)).
- **Security & YARD:** No leaking secrets or insecure patterns ([docs/README.md#security--safety-rules](docs/README.md#security--safety-rules)). Every public Ruby method in `app/` requires a YARD docstring with typed `@param` and `@return` ([docs/README.md#architectural-constraints](docs/README.md#architectural-constraints)).

## Ship follow-through

When a task that should ship merges to `main`, ask whether to bump the app version before any further release step. Do not dispatch [`.github/workflows/bump-version.yml`](.github/workflows/bump-version.yml) until the user names an explicit semver (`X.Y.Z`).

### html2rss gem pickup

1. Wait until `html2rss/html2rss`'s `release gem` workflow for the tag is `success` (a merged version PR is not on RubyGems yet; `bundle update html2rss` keeps the old pin).
2. `git fetch origin main` and branch from `origin/main`. Never continue a feature branch or commit the lockfile onto `main`.
3. In the `dev` image, run `bundle update html2rss`, then `make ready`. Do not run a full `bundle update` unless asked. Keep the Gemfile constraint `~> 0.34` unless resolution fails.
4. Open a lockfile PR and watch required checks (`frontend`, `ruby`, `docker-test (false)`, `docker-test (true)`) with `gh pr checks <n> --watch`.
5. Mergify queues only Dependabot. When asked to merge and checks are green, run `gh pr merge <n> --squash --delete-branch` (merge commits disabled).
6. Stop and ask whether to bump the app version. Dispatch the version workflow only after the gem PR is on `main`.

### App version bump

Dispatch only after the user names the version (`--ref main` is required). The workflow accepts only that explicit semver:

```sh
gh workflow run bump-version.yml --ref main -f version=X.Y.Z
```

Watch the run to `success` (`bump-version/v<version>`), wait for the same required checks, and squash-merge when asked. Do not publish the draft GitHub release unless asked.

## Ruby 4 Style

**Ruby 4.0+ only** (see `.tool-versions`). No Ruby 3.x backward-compat shims, guards, or dual-path APIs.

### Baseline

- `# frozen_string_literal: true` on every `.rb` file
- Plain Ruby — no ActiveSupport
- Keyword arguments for public multi-arg APIs
- Typed YARD on public methods in `app/` (`@param`, `@return`) — enforced by `make yard-verify-public-docs`

### Modern syntax (prefer consistently)

| Idiom | Use instead of |
| --- | --- |
| Leading `&&` / `\|\|` at line start (Ruby 4) | Trailing operators on long wrapped conditions |
| `it` in single-parameter blocks | `{ \|x\| x.foo }` when block has one arg only |
| Pattern matching (`in`, `case … in`) | Deep `if/elsif` chains on shape |
| `Data.define` | OpenStruct / hand-rolled structs |
| `filter_map`, `index_by`, `then`, `match?` | Verbose `map`/`compact`, nested `if`, `=~` |
| Endless `def` | One-line pure helpers when RuboCop allows |
| Core `Set` (no `require 'set'`) | Array membership/diff on growing collections |

### Performance (agent defaults)

- **Set** for catalog/diff/membership when sizes can grow
- **Memoize** repeated `ENV.fetch` / pure computations on hot paths
- **One owner** for duplicated helpers — dedupe before splitting into new files
- **Functional iterators** over imperative loops
- **No metric-driven micro-methods** whose only purpose is satisfying RuboCop metrics
- Do **not** document ZJIT/Ruby Box/Ractor as defaults

### Web-specific deltas

- Prefer `class << self` + `private` over `module_function` (see docs/README Architectural Constraints)
- Do not use `send(...)` to reach private APIs in app code or specs
- Specs: table-drive matrices; `:aggregate_failures` for discriminating multi-assert examples
- LOC: dedupe/unify before extracting — new files only when they buy a real seam or test surface

## Config catalog API

- **Endpoint & flag:** `GET /api/v1/configs` (`CONFIG_CATALOG_ENABLED`, default `true`; `false` returns `404` with `{ "error": "catalog_disabled" }`). Route-scoped CORS on `/api/v1/configs` only (`GET`, `OPTIONS`). Root metadata `GET /api/v1/` exposes `instance.catalog: { enabled, url }` and `instance.registries` sync status.
- **Sources:** `Registry::Index.current.catalog_rows` loads signed/path bundles from `config/registries.yml` and stamps `source: registry`, `registry: <id>`; `Catalog::Entry` joins `last_result`. The built-in `local` registry (`data/registries/local`, `catalog: false` by default) is populated with `html2rss-web registry add FILE_OR_DIR`. `catalog: false` on a registry omits it from the API (feeds still served). Sync: `bin/html2rss-web registry status`, `Registry::Sync.boot!`; see [docs/README.md](docs/README.md#registry-sync-runbook).
- **Envelope & health:** `catalog_version` is `2` (clients fail closed on other versions). Every entry requires `last_result` (`ok`/`empty`/`error`/`unknown`) from process-local `Feeds::LastResults`.
- **UI wiring:** Starters use server `meta.starters` (`Catalog::Starters.pick`) and frontend `selectStarterFeeds(entries, starters)`. `findCatalogEntries` renders a multi-hit list under the create URL, demotes `empty`/`error`, and links via `catalogFeedHref`.
- **Contract SSOT:** `spec/html2rss/web/api/v1_spec.rb` and generated `public/openapi.yaml`. After handler or envelope changes, run `make openapi` and `make ci-ready`.
