# AGENTS.md

Canonical references:
- Contributor guide, setup, architecture, security, observability: [docs/README.md](docs/README.md)
- Domain glossary and seam ownership: [CONTEXT.md](CONTEXT.md)
- Layering rule (html2rss gem owns every capability; this app sits on top): [workspace AGENTS.md#layering](https://github.com/html2rss/workspace/blob/main/AGENTS.md#layering)
- Visual, CSS primitive, and journey grammar contracts: [docs/design-system.md](docs/design-system.md)

## Execution & Coding Contracts

- **Posture:** Time matters. Reduce LOC when possible. No legacy code, no backward compatibility, no shims.
- **Docker-only:** `make <target>` from the host re-runs the target in the `dev` compose service (the `dev` stage of the root `Dockerfile`); inside the container it runs directly. One-off commands: `docker compose -f docker-compose.dev.yml run --rm dev <cmd>`. Never run bare `bundle`/`pnpm`/`rspec` on the host.
- **Quality gate:** Never push or open a PR without a green `dev`-image gate (`make ready` minimum, which includes `pnpm run format:check` via `lint-js` and OpenAPI spec/client verification; `make ci-ready` before push/PR for frontend or API/OpenAPI contract changes). Never mark validation done or open a PR with "gate skipped / unavailable" — start the `dev` service and run the gate, or stop and report the blocker plus next command.
- **Frontend verification:** With `make dev` running, verify touched paths in `chrome-devtools` MCP at `http://127.0.0.1:4001/`. Confirm affected states (guest/member/result) share the same frame, keep one primary task and one canonical control per outcome, and preserve autofocus/return-focus on load and transitions ([docs/design-system.md](docs/design-system.md)).
- **Mutation testing (not a `make ready` gate: wall time is too long):** after adding or substantially changing `app/` code, run `make mutant SUBJECT='Html2rss::Web::X#method'` (per class or method, never the whole tree) and kill or justify survivors before the PR. Add examples inside the existing `describe` for that method; a new per-method `describe` can shadow stronger specs under expression selection, so compare alive counts before and after. Prefer deleting dead defensive code over testing it. Pipe output through `tail -n 40` or write it to scratch.
- **Reek:** `make lint-ruby` runs `bundle exec reek .` (config in `.reek.yml`). Fix smells instead of suppressing; bare `reek` reads stdin outside a tty and silently passes, so always give the path.
- Docs: a change to a user-facing surface (config keys or defaults, env vars or flags, CLI/MCP verbs, feed output, user-visible error kinds, operator signals such as logs, health, metrics) updates its page on https://html2rss.github.io in a linked docs PR. The README is an entry point: keep only what a reader needs before a first run or first PR; depth lives on the docs site. Rule owner: html2rss/workspace AGENTS.md.
- **Security & YARD:** No leaking secrets or insecure patterns ([docs/README.md#security--safety-rules](docs/README.md#security--safety-rules)). Every public Ruby method in `app/` requires a YARD docstring with typed `@param` and `@return` ([docs/README.md#architectural-constraints](docs/README.md#architectural-constraints)).

## Ship follow-through

When a task that should ship merges to `main`, ask whether to bump the app version before any further release step. Do not dispatch [`.github/workflows/bump-version.yml`](.github/workflows/bump-version.yml) until the user names an explicit semver (`X.Y.Z`).

### html2rss gem pickup

1. Wait until `html2rss/html2rss`'s `release gem` workflow for the tag is `success` (a merged version PR is not on RubyGems yet; `bundle update html2rss` keeps the old pin).
2. `git fetch origin main` and branch from `origin/main`. Never continue a feature branch or commit the lockfile onto `main`.
3. In the `dev` image, run `bundle update html2rss`, then `make ready`. Do not run a full `bundle update` unless asked. Keep the Gemfile constraint `~> 0.40` (raise it when web needs a newer core API); never leave html2rss pinned to a git branch in a release.
4. Open a lockfile PR and watch required checks (`frontend`, `ruby`, `docker-test (false)`, `docker-test (true)`) with `gh pr checks <n> --watch`.
5. Mergify queues only Dependabot. When asked to merge and checks are green, run `gh pr merge <n> --squash --delete-branch` (merge commits disabled).
6. Stop and ask whether to bump the app version. Dispatch the version workflow only after the gem PR is on `main`.

### App version bump

Dispatch only after the user names the version (`--ref main` is required). The workflow accepts only that explicit semver:

```sh
gh workflow run bump-version.yml --ref main -f version=X.Y.Z
```

Watch the run to `success` (`bump-version/v<version>`), wait for the same required checks, and squash-merge when asked. Do not publish the draft GitHub release unless asked.

## Config catalog API

- **Endpoint & flag:** `GET /api/v1/configs` (`CONFIG_CATALOG_ENABLED`, default `true`; `false` returns `404` with `{ "error": "catalog_disabled" }`). Route-scoped CORS on `/api/v1/configs` only (`GET`, `OPTIONS`). Root metadata `GET /api/v1/` exposes `instance.catalog: { enabled, url }`.
- **Sources & merge:** Embedded entries come from `Html2rss::Configs::Catalog.entries` (never re-walk YAML in the handler). `Catalog::Merge` includes local `feeds.yml` feeds only when `directory.title` is set.
- **Envelope & health:** `catalog_version` is `2` (clients fail closed on other versions). Every entry requires `last_result` (`ok`/`empty`/`error`/`unknown`) from process-local `Feeds::LastResults`.
- **UI wiring:** Starters use server `meta.starters` (`Catalog::Starters.pick`) and frontend `selectStarterFeeds(entries, starters)`. `findCatalogEntries` renders a multi-hit list under the create URL, demotes `empty`/`error`, and links via `catalogFeedHref`.
- **Contract SSOT:** `spec/html2rss/web/api/v1_spec.rb` and generated `public/openapi.yaml`. After handler or envelope changes, run `make openapi` and `make ci-ready`.
