# Design System Manifest

This document is the visual source of truth for `html2rss-web`.

If you change the UI, read this first. If a design decision is not reflected here, update this file in the same change. The goal is to prevent slow visual drift between the app shell, result flow, and RSS/XSL presentation.

## Core Rule

There is one shared design language and one shared primitive layer.

- Shared primitives live in [public/shared-ui.css](../public/shared-ui.css).
- App-specific composition lives in [frontend/src/styles/main.css](../frontend/src/styles/main.css).
- Feed-specific composition lives in [public/feed.css](../public/feed.css) (loaded by [public/rss.xsl](../public/rss.xsl)).
- Journey **chrome** copy lives in [frontend/src/journey/copy.ts](../frontend/src/journey/copy.ts): titles, buttons, local validation, loading labels, and aria (one string per chrome job).
- Classified API/feed **outcomes** show `Decision#message` from the wire (`error.message` / `warning.message`). Do not remap those codes through COPY.

Do not duplicate tokens, element resets, base canvas rules, card shells, inputs, item list grammar, rails, stack primitives, or brand-lockup styling in `main.css` or `feed.css`. If app and feed both need it, it belongs in `shared-ui.css`.

## Visual Thesis

The UI is not a generic SaaS dashboard. It should read as:

- stark
- editorial
- quiet but deliberate
- dark, with one restrained orange accent
- compact, not crowded
- gap-only vertical rhythm (no dual gaps, negative margins, or empty reserved error rows)

The experience should feel like one product across:

- `/` create
- the token gate
- the result page
- `/example.rss` and all XSL-rendered feeds

If a page looks like it came from a different product, the change is wrong even if the CSS is technically valid.

## Journey Grammar (enforced)

- **Create:** URL field is the task. Visiting `#/create` or `#!/create` remounts create; hashbang aliases canonicalize to `#/create`. Bare create does not auto-submit. When the typed query finds catalog entries (URL equivalence or text substring), show matching feeds as a subordinate list under the field — never a second primary task or in-app catalog browser. On an empty Create URL, up to three Feed Directory starters may appear as subordinate chrome (lean: `.ui-eyebrow` + list + demoted `utility-link` escape under the list when creation is enabled; Notice when creation is disabled). Escape and the top-bar task links share **Browse Feed Directory (N)** (`catalogEntries.length`); hide starters and the under-list escape while typing, when find has hits, or while creating.
- **Token gate:** a native `<dialog>` over the still-mounted, inert URL task (one interactive task). Auth copy is in-field (`tokenError`); ActionFeedback stays on create. Access Token persists until Logout with no storage UI.
- **Result (feed workspace):** Create lands on one two-pane workspace at `#/result/:token`; there is no separate Customize screen. Primary CTA is **Copy feed URL**. Open feed / JSON / feed-reader are compact secondary actions; URL, Copy and Open are never gated on the preview. With Customize on, the side pane carries the controls and the preview comes from `feeds/preview` (no JSON fetch when it succeeds; on failure or 429 an inline error with retry and the feed's JSON items as fallback). The controls sit in three groups: **Filter** (always open), then the folded **Choose items** and **Reading the page**, whose summaries state the current choice in one line ("Automatic" / "Custom · <selector>"; "Default fetch · Auto language · Auto time zone"). Folding a group is UI state only and never changes the draft; own selectors switch on only through the **Use my own item selectors** checkbox inside Choose items. Suggest runs only when Choose items first opens (or the switch turns on). Quality checks sit in one diagnostics strip atop the preview (see Density Rules). Editing a control dims the feed URL and shows **Unsaved changes** beside **Update feed URL** (**Update anyway** when the preview is severe); Update signs a new URL in place, returns focus to Copy, and says the old link still works. Without Customize the workspace shows the feed's JSON items, uncapped, and no controls. Customizing a page whose automatic feed came out empty uses the same workspace without a feed (Create / Back).
- **Workspace layout:** at ≥1024px two columns (side 23.75rem, preview fluid) fill the viewport under the top bar; the page does not scroll (the footer sits below the fold) and each pane scrolls itself, with the action area pinned under the side pane. The workspace widens `--layout-page-max-width` on `.page-shell`, so the top bar and the panes share content edges. Below 1024px one column scrolls with the page and the action area is a sticky in-flow bar.
- **Unmatched result:** `#/result/:token` is valid only with a matching in-memory result. Missing or mismatched tokens recover onto remounted `#/create` (no API rehydrate, no failure chrome, no durable shareable result page).
- **Status eyebrow:** one vocabulary (`Feed ready`) on the result header; preview progress lives in the preview section.
- **Frame:** every state (create, token prompt, result, Customize) renders in one shared frame — an in-flow 48px top bar (brand lockup left; task links right: Browse Feed Directory, Bookmarklet, iOS Shortcut, Logout), top-aligned content, and an in-flow footer with project links (Docker Hub, OpenAPI spec, Source code). Each state's first block starts at the same top edge directly under the bar and on the same left content edge (the frame is 76rem in every state, so the create field, notices and featured feeds start where the feed workspace's side column starts); the token dialog is pinned to that edge, not viewport-centered. Below 1024px the task links fold into a ☰ disclosure (`aria-expanded` toggle; Escape closes and returns focus to the toggle). The ☰ menu closes on item activation, route change, outside click, and focus leaving it; help-dismiss focus returns to the invoking link, or to the toggle when that link is hidden. Nothing is `position: fixed` over content. `e2e/layout.spec.ts` enforces the shared top edge, no fixed overlap, and no horizontal overflow for create, token prompt, and the feed workspace, plus the workspace's viewport fit and pane edges.
- **Focus:** create autofocuses the URL field; token autofocuses the token field; result focuses the Copy control.
- **Utility-help Notice:** Bookmarklet and iOS Shortcut share one Notice skeleton — title plus top-right Close (×), not a footer Dismiss text button. iOS Shortcut help uses a compact `.notice__prefix-field` DominantField Copy for the create-prefill prefix (supporting chrome, not a second primary task), ordered setup steps with emphasized Shortcuts action names (not per-step deep links), and one demoted Open Shortcuts link.

### Vocabulary

| Job     | Words                                  |
| ------- | -------------------------------------- |
| Input   | **URL**                                |
| Output  | **Feed URL**                           |
| Create  | **Create feed** / **Creating feed**    |
| Result  | **Feed ready** / **Copy feed URL**     |
| Retry   | **Try again** (button only)            |
| Preview | **Checking preview** / **Check again** |
| Catalog | **Feed Directory**                     |
| Token   | **Access token**                       |

## Non-Negotiable Surface Rules

- Background must use the same dark canvas and top-light treatment defined in `shared-ui.css`.
- Shared cards must use the same border, radius, and surface treatment via `.ui-card` (plus modifiers). No page-local framed-surface forks.
- Shared feed/preview items must use `.ui-item-list` / `.ui-item` / `.ui-item__*` grammar.
- Manrope is the one typeface for all text, including display titles (`.ui-display-title`) and the wordmark; hierarchy comes from size and weight, not a second family.
- IBM Plex Mono is reserved for URLs, tokens, source domains, and machine-like values.
- Eyebrow text uses `.ui-eyebrow` (including `.ui-eyebrow--ghost` for visually hidden labels). Do not invent a parallel `.field-label` system.
- Spacing must come from the token scale only. Letter-spacing uses `--eyebrow-letter-spacing`, `--letter-spacing-meta`, `--letter-spacing-display`, and `--letter-spacing-title`.

Do not introduce:

- ad hoc colors or off-scale spacing
- page-local shadows that fight the shared card elevation
- one-off radii
- extra spacing scales
- component-specific typography systems
- dual-name shims or husk classes after a cutover

## Architecture

The CSS is intentionally split by responsibility, not by page count.

### 1. Shared Primitive Layer

Owned by [public/shared-ui.css](../public/shared-ui.css).

This file owns:

- tokens
- element reset (`h1`–`h6`, `p`, lists, `figure`, etc.)
- global box sizing and canvas behavior
- global typography baseline
- link behavior
- rails and stack primitives
- card primitives (`.ui-card*`)
- item list primitives (`.ui-item*`)
- eyebrow primitive (`.ui-eyebrow*`)
- input primitives (`.input*`)
- button primitives (`.btn*`)
- brand lockup (the `wordmark-on-dark.svg` logo from `/brand/`)

This file should stay small, boring, and reusable.

### 2. App Composition Layer

Owned by [frontend/src/styles/main.css](../frontend/src/styles/main.css).

This file owns:

- page-shell / workspace composition
- form and dominant-field composition
- notice state composition
- token dialog host (transparent) plus inner `.token-gate` with an opaque canvas fill; `::backdrop` uses `--overlay-scrim`
- result-page composition
- shared frame: top bar (brand + task links, ☰ disclosure below 1024px) and in-flow project-links footer

This file must not redefine shared primitives (`.btn`, `.input`, `.ui-card`, `.ui-eyebrow`, `.ui-item*`, `.layout-stack`, `.brand-lockup`).

### 3. Feed Composition Layer

Owned by [public/feed.css](../public/feed.css).

This file owns only feed-page specifics:

- bare feed hero icon (no container chrome) and primary reader action emphasis
- empty/error presentation

Item title / meta / excerpt must reuse the shared `.ui-item__*` classes in **meta → linked title → optional excerpt** order. The app preview list (feed workspace) uses the compact row instead (see Density Rules); the feed page keeps the full reading row. Section rhythm uses shared `layout-section-divided` on the item list and bottom metadata utility — do not add feed-only section separators.

### Feed item legal-minimal surface

The feed item list is index-only — not a republication surface:

- linked title (`ui-item__title > a`) is the primary outbound affordance; no separate action row
- excerpt only when the item has a real title and a non-duplicative description
- title-less items use a short description label (72 chars max) with no excerpt
- excerpt cap: 96 chars when shown
- no images, bylines, tags, or inline HTML reproduction in the XSL view

### Brand and accent tokens

The UI is dark only, so one accent set applies. Originals live in `public/brand/` (copies from `html2rss.github.io/public/brand`, see `public/brand/SOURCE.md`; `spec/public/brand_assets_spec.rb` guards their checksums). Derived text tokens follow `html2rss.github.io/public/brand/TOKENS.md`: `#FF8800` text on dark (`#B84C00` on light backgrounds, unused here until a light theme exists).

`public/manifest.webmanifest` makes the app installable as a display-only web app (no service worker, no offline mode). `background_color` and `theme_color` are both `#080808`, matching the `theme-color` meta in `frontend/index.html`. Icon URLs, `start_url` and `scope` are root-absolute, so serving under a sub-path is unsupported. Installed on Android, html2rss appears in the share sheet (`share_target`, GET to `/`); the SPA prefills from `url`, else the first http(s) URL in `text` or `title`.

| Token                | Value                               | Role                                                 | Contrast                                                                                |
| -------------------- | ----------------------------------- | ---------------------------------------------------- | --------------------------------------------------------------------------------------- |
| `--accent`           | `#ff8800`                           | links, primary button fill, spinner, checkbox accent | 8.37:1 on `--canvas` `#080808`, 7.41:1 on `#17181c`                                     |
| `--accent-strong`    | `#ffa640`                           | primary button hover                                 | 10.46:1 with `--text-inverse`                                                           |
| `--text-inverse`     | `#050505`                           | label on the primary button                          | 8.52:1 on `--accent`                                                                    |
| `--focus-ring`       | 2px `--canvas` gap + 2px `--accent` | every focus indicator                                | 8.37:1 against the canvas (3:1 required); the gap keeps it visible on the orange button |
| `--color-rgb-reader` | `255 136 0`                         | reader/highlight tints (12% and 24% alpha)           | decorative                                                                              |

### Self-hosted feed surface (XSL)

The XSL feed view is a human-browser presentation layer only:

- local assets only (`/shared-ui.css`, `/feed.css`, `/feed-page.js`, `/feed.svg`, `/brand/wordmark-on-dark.svg`) — zero third-party network requests
- CSP-safe XSL output: no inline `<style>` blocks or `style=` attributes (`style-src` / `script-src` are `'self'`)
- format and copy actions are demoted secondary controls; primary reader action keeps the orange treatment
- no analytics hooks, cookie banners, consent UI, or privacy-policy copy
- item lists use the same uncarded `.ui-item-list` / `.ui-item` grammar as the app result preview
- hero IA: `ui-eyebrow` context → `ui-headline-row` (title left, bare RSS badge right) → description → stamp (`ui-eyebrow` + `time`) → `ui-actions layout-rail-reading` (buttons only)
- feed metadata (`Source`, `Generated by`) is a bottom utility block after the item list; item count lives in the section eyebrow; omit the block when both are absent
- brand lockup links to `/` as the instance discovery on-ramp

## Approved Primitive API

Prefer composing these primitives before inventing new classes:

- `layout-shell`
- `layout-rail-reading`
- `layout-rail-copy`
- `layout-stack`
- `layout-stack--tight`
- `layout-section-divided`
- `ui-headline-row`
- `ui-meta-row`
- `ui-lede`
- `ui-card`
- `ui-card--padded`
- `ui-card--roomy`
- `ui-card--notice`
- `ui-card--framed`
- `ui-eyebrow`
- `ui-eyebrow--ghost`
- `ui-item-list`
- `ui-item`
- `ui-item__meta`
- `ui-item__title` (link child when URL present)
- `ui-item__excerpt`
- `ui-item-list--compact`, `ui-item__clamp`, `ui-item__source`, `ui-item__source-url` (app preview rows)
- `ui-actions`
- `ui-display-title`
- `layout-shell-padding`
- `brand-lockup`
- `input`
- `input--lg`
- `input--mono`
- `btn`
- `btn--primary`
- `btn--ghost`
- `btn--quiet`
- `btn--linkish`

Semantic state should prefer attributes over extra visual variants:

- `data-tone="error"`
- `data-tone="success"`
- `data-state="loading"`

This is deliberate. We want a small CSS API with composable primitives, not endless component-local variants.

## Variant Discipline

Before adding a new class or modifier, ask:

1. Can this be expressed by composing existing primitives?
2. Is this a reusable primitive or only page-local composition?
3. Is this visual difference actually perceptible and meaningful?
4. Does this belong to structure, modifier, or semantic state?

Default answers:

- New primitive: rare
- New modifier: suspicious
- New component-specific variant: usually wrong
- New semantic attribute: acceptable when behavior or tone truly changes

Avoid returning to patterns like:

- `input--hero`
- `input--select`
- `status-card`
- `--state-frame-*` surface forks
- `field-label` parallel to `ui-eyebrow`
- featured-feed tile systems that re-own card chrome

Those create variant creep.

## Color And Surface Rules

Use only the shared tokens unless there is a strong system-level reason to extend them.

Key expectations:

- `--surface-base` is the default card plane.
- `--surface-elevated` is for stronger inputs and interactive surfaces.
- success and error backgrounds are semantic overlays, not new card systems.
- border strength should increase only for focus or meaningful emphasis.

If you think you need another surface token, the burden of proof is high.

## Typography Rules

- Manrope (variable) for all text; IBM Plex Mono (weights 400 and 500 only) for mechanical strings. Both are self-hosted through `@fontsource-variable/manrope` and `@fontsource/ibm-plex-mono`, imported in `frontend/src/main.tsx`. No CDN.
- `--font-family-ui` and `--font-family-display` both resolve to Manrope; `--font-family-mono` is IBM Plex Mono. Each keeps system fallbacks.
- The server-rendered feed page (`public/rss.xsl`) loads only `shared-ui.css`, so it renders the system fallbacks until it can serve the bundled font files.
- `--font-family-mono` is for feed URLs, tokens, source domains, and similarly mechanical strings.
- `ui-eyebrow` is the only pattern for small uppercase metadata labels.

- `.ui-display-title` sizes from `--font-size-display` (≈1.5–1.9rem); `.ui-eyebrow` stays on `--font-size-00`.

Do not create alternate display systems per page.

## Density Rules

The app is a working tool, not a landing page: controls, titles, and gaps stay compact so the feed workspace fits one 1440×900 screen.

- Control heights come from `--control-height` (2.5rem, every standard input and `.btn`) and `--control-height-lg` (3rem, reserved for the one prominent control: the create URL field). `.input` padding uses `--control-padding-block` / `--control-padding-inline`; `.btn` uses `--btn-padding-inline`. Hosts shrink a `.input--lg` through `--control-input-lg-*` (the result feed URL uses `--control-height`); the dominant-field icon action derives its size from that height. A text action (Copy / Copied!) has one fixed width, `--dominant-field-action-text-width`, and the input reserves that width at its end so the label never covers the URL. The feed page raises `--control-height` to 2.75rem in its hero so reader actions keep a 44px touch target.
- Section rhythm uses `--section-gap` (`--space-4`) and `--section-gap-tight` (`--space-3`); the frame gap under the top bar is `--space-4`. Retune these semantic tokens, not the raw `--space-N` scale, which also drives radii and the feed page.
- The create URL field shares `--layout-rail-reading` with the result content, so both start on one left edge at every width; neither shell adds inline padding of its own.
- Customize column (`.customize-fields`): every control is an inline **field row** (`.field-row`, label ~110px left in sentence case, control right). The column scopes `--control-height: 2rem` and a 6px `--radius-pill` onto the shared `.input`, never redefining it. The hint shows only on focus-within or with an error; a container query stacks the label above the control when the column is under ~360px. The `<label for>` association always stays.
- **Chip input** (`ChipField`): hide-title / hide-link words render as removable chips (× named "Remove <word>"). Enter or comma adds the typed word, Backspace on an empty input removes the last chip, and a pasted comma list adds each word. Chips are a view over the draft's comma string, so the signed `filters.exclude` shape is unchanged.
- **Combobox** (`ComboField`): language and time zone are WAI-ARIA editable comboboxes with a filtered listbox (type to filter by label or value, ArrowUp/Down, Enter picks, Escape closes then reverts, `aria-activedescendant`). "Auto" (empty) comes first; the reader's own zone is pinned second. Lists offer only values core accepts. Typed text reaches the draft on a pick or Enter (casing canonicalized through `Intl`, nothing more), or on blur only when it exactly matches an option; other blurred text stays with a "not applied" note. Core owns validation: the preview API reports a rejected channel value as a request error without a field path, so it stays the preview's error. "No matches" is polite live text outside the listbox.
- **Diagnostics strip** (`.customize-diagnostics`): one line atop the preview, e.g. "⚠ 3 issues · 3 hidden by filters". Two or more rows fold behind that line as an `aria-expanded` disclosure; a single row renders inline. Each problem row offers **Fix** only when one change clears it (enhance warnings → enhance off), and only while own selectors are on; otherwise **Show**, which unfolds the owning group, focuses the control and pulses it (static outline under `prefers-reduced-motion`). On the automatic feed a selector warning's Show lands on the Use my own item selectors switch and never changes the draft. Hidden items stay a count.
- Compact preview rows are opt-in: `.ui-item-list--compact` on the list, `PreviewItem` puts `.ui-item__clamp` on the title link (or on the heading when there is no link): one line, ellipsis, full text in that element's `title` attribute and as the accessible name; the heading itself never clips, so the link's focus ring stays visible and a muted `.ui-item__source` line (host + path, then the date). Target ≤ 60px per row. The feed page (`rss.xsl`) keeps the unclamped `.ui-item` row.

## Layout Rules

The layout language is narrow on purpose.

- Use rails to control readable width.
- Use stack primitives for vertical rhythm (`gap` only).
- Keep the frame horizontally centered and calm; content starts on the frame's left content edge and is top-aligned under the top bar, never vertically centered.
- Prefer composition over custom grid declarations.
- Hide empty field errors (`.field-error:empty { display: none }`) instead of reserving min-height.

If you add `display: grid`, be able to explain why an existing stack or rail primitive was insufficient.

## Enforcement

`make lint-css-primitives` (wired into `make lint-js`) fails when:

- `frontend/src/styles/main.css` or `public/feed.css` redefine shared primitive selectors (including indented rules)
- `public/rss.xsl` contains inline `<style>` elements or `style=` attributes
- `--state-frame-*` tokens reappear
- raw off-scale `letter-spacing` or `font-size` literals appear in app/feed composition CSS (use tokens; override shared controls via host CSS vars such as `--control-input-lg-*`)

Stylelint continues to enforce selector naming on CSS files.

## Agent Checklist

When changing UI, an agent must verify:

1. Does the change reuse `shared-ui.css` where appropriate?
2. Did I avoid duplicating a shared primitive in `main.css` or `feed.css`?
3. Does the app still match the RSS/XSL rendering in overall tone and framing?
4. Did I avoid inventing a page-local variant for something that should be a modifier or attribute?
5. If I added a token, modifier, or primitive, did I justify it in this file?
6. Did journey chrome go through `frontend/src/journey/copy.ts`? Classified outcome bodies are wire text (`error.message` / `warning.message`), not a COPY remap.
7. Did create / token / result keep one primary task and matching focus?

## Drift Triggers

These are common signs that the system is drifting:

- app and RSS page use different canvas/background treatment
- same content type gets different card shells or item title styles
- page-local spacing values appear outside the token scale
- headings start mixing unrelated type styles
- new input or card variants appear with overlapping purpose
- semantic states are encoded as a growing list of presentational classes
- result actions gated on preview loading
- ActionFeedback stacked under the token dialog
- token gate replacing the URL composer instead of a dialog over inert create

If you see one of these, consolidate instead of layering more CSS.

## Decided Against

- Auto-submitting sample URL chips: each click mints a real feed on the operator's instance and third-party examples drift; featured feeds are the try-it path.
- An inline Paste button: `navigator.clipboard` is missing on plain-HTTP/LAN installs this doctrine requires, and permission prompts add friction.
- Docking the URL input on result views: it competes with Copy feed URL as the primary action.
- Favicons in directory rows: third-party requests leak a private instance's visits.
- Per-row Copy/Inspect actions: they double the targets in a row that is already a link.
- An Enter-key hint: noise; Enter already works.

## Change Policy

When changing the design system:

- update the shared primitive first if the rule is cross-surface
- update this manifest if the rule changes
- keep the primitive API smaller, not larger, when possible
- validate both app UI and RSS/XSL output

The right direction is brutal clarity:

- fewer primitives
- fewer variants
- stronger shared identity
- less local exception code
