# Design System Manifest

This document is the visual source of truth for `html2rss-web`.

If you change the UI, read this first. If a design decision is not reflected here, update this file in the same change. The goal is to prevent slow visual drift between the app shell and result flow.

## Core Rule

There is one shared design language and one shared primitive layer.

- Shared primitives live in [public/shared-ui.css](../public/shared-ui.css).
- App-specific composition lives in [frontend/src/styles/main.css](../frontend/src/styles/main.css).
- Journey **chrome** copy lives in [frontend/src/journey/copy.ts](../frontend/src/journey/copy.ts): titles, buttons, local validation, loading labels, and aria (one string per chrome job).
- Classified API/feed **outcomes** show `Decision#message` from the wire (`error.message` / `warning.message`). Do not remap those codes through COPY.

Do not duplicate tokens, element resets, base canvas rules, card shells, inputs, item list grammar, grid and stack primitives, or brand-lockup styling in `main.css`. If more than one surface needs it, it belongs in `shared-ui.css`.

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
- the public feed page (`#/feed/<feed path>`)

If a page looks like it came from a different product, the change is wrong even if the CSS is technically valid.

## Journey Grammar (enforced)

- **Create:** the h1 "Turn web pages into RSS feeds.", then the URL field, then the Featured feeds card list. The URL field is the task. Visiting `#/create` or `#!/create` remounts create; hashbang aliases canonicalize to `#/create`. Bare create does not auto-submit. When the typed query finds catalog entries (URL equivalence or text substring), the same card list shows them as matches, never a second primary task or an in-app catalog browser. On an empty URL, up to three directory feeds appear as Featured feeds: each row is one link with title, description and the source domain in mono, plus a demoted **Browse Feed Directory (N)** escape under the list. Starters and the escape hide while typing, when find has hits, and while creating.
- **Token gate:** a native `<dialog>` over the still-mounted, inert URL task (one interactive task). Auth copy is in-field (`tokenError`); ActionFeedback stays on create. Access Token persists until Logout with no storage UI.
- **Result (workbench):** Create lands on one two-pane workbench at `#/result/:token`; there is no separate Customize screen. The h1 leaves here: the side pane's h1 is the feed title. Side pane, top to bottom: eyebrow "Feed ready" with a check, title, mono source, **Feed URL** label, readonly field, the full-width primary **Copy feed URL**, one text link (Open in feed reader; no link opens a raw feed URL), a divider, a collapsed **Customize** disclosure row (only when Customize is available; it states the current settings in one line), and **Create another feed** at the bottom. URL, Copy and the feed link are never gated on the preview. The preview lists the feed's items from what creating it extracted (`data.preview`), so the result page sends no request; a feed over 100 items is read from its JSON Feed instead. Without Customize there are no controls.
- **Customize state:** the same workbench with the side pane swapped: eyebrow "Customize", title, source, then **Filter** (always open), the folded **Choose items**, and **Reading the page** (a Default/Browser segmented control when the instance has a browser fetch, plus a language and time-zone summary with a Change button that reveals the two comboboxes). An action bar ends the pane: **Update feed URL** (**Update anyway** when the preview is severe) and **Discard changes**, with **Unsaved changes** beside them. Below 64rem the action bar sticks to the viewport bottom and starts with a one-line mirror of the preview state (count and hidden, checking, failed, or why it waits), so the result of an edit shows beside the control; it is visual only (`aria-hidden`; the preview's live region does the announcing) and hidden beside the preview. The bar's measured height (it grows with a save error, wrapped buttons or text zoom) sets the page's scroll padding, so a focused field stays clear of it. While Customize holds unsaved edits on a created feed, the browser's native leave-page prompt guards refresh and close, and the draft is kept per tab in `sessionStorage` under the feed token (versioned; a draft of another version is ignored). Only known draft keys of the right type are restored. When the workbench remounts for that feed, Customize is open on the draft from the first render (no result state flashes; a draft equal to the saved options is not restored), with focus on the first filter field, as on any open; Update and Discard drop it. Folding a group is UI state only and never changes the draft; own selectors switch on only through **Use my own item selectors** inside Choose items, and Suggest runs only when Choose items first opens. The first preview comes from the create response (`data.preview`), so opening the result or Customize sends no request; the notice about the site's own feed appears after the first live preview. Later previews come from `feeds/preview` (no JSON fetch when it succeeds; on failure or 429 an inline error with retry and the feed's JSON items as fallback). Its head reads "N of M items · K hidden by your filter" and hidden items are removed from the list and only counted in that head. Update signs a new URL in place, closes Customize back to the result, returns focus to Copy, and says the old link still works. Discard closes it and returns focus to the Customize row. Customizing a page whose automatic feed came out empty uses the same pane without a result state (Create / Back).
- **Public feed page:** `#/feed/<feed path>` (the feed's URL path without the leading slash) is the same workbench for any served feed, with no token and no Customize. Eyebrow "Feed", title and source from the `.json` feed's `title` and `home_page_url`, Feed URL field with the primary **Copy feed URL**, **Copy JSON Feed URL** as a ghost secondary, the `feed:` link, and the preview of the JSON items with the usual loading and failed-and-retry state. The footer is the quiet **Create your own feed** link to `#/create` instead of Create another. The **Feed not found** notice shows for 400, 404 and 410, and for 401 and 403 only when the body is this app's own plain-text feed error (`Failed to generate feed: ...`, a token that can never work); any other answer, such as a login gate or proxy page, or a temporary failure, keeps the page, the copy buttons and retry. Copy buttons write to the clipboard and say "Copied!" in the status region; where the clipboard API is missing or refuses, the Feed URL field is selected and the status line says to press Ctrl/Cmd+C, and for the JSON URL, which has no field, the URL stands selected beside the status line (the live region announces only the instruction); a later successful copy clears it. `#/result/:token` is valid only with a matching in-memory result (a fresh create, where Customize lives); a cold load or refresh continues as `#/feed/api/v1/feeds/:token`.
- **Frame:** every state renders in one shared frame: an in-flow top bar (brand lockup left; task links right: Browse Feed Directory, Bookmarklet, iOS Shortcut, Logout), top-aligned content, and an in-flow footer with project links (Docker Hub, OpenAPI spec, Source code) that sits at the bottom edge of short pages. Below 64rem the task links fold into a menu disclosure (`aria-expanded` toggle; Escape closes and returns focus to the toggle); it closes on item activation, route change, outside click, and focus leaving it, and help-dismiss focus returns to the invoking link, or to the toggle when that link is hidden. Nothing is `position: fixed` over content. The token dialog is pinned to the landing top edge, not viewport-centered. `e2e/layout.spec.ts` enforces the shared top edge, no fixed overlap, no horizontal overflow, the landing column and the workbench panes on their grid columns.
- **Focus:** create autofocuses the URL field; token autofocuses the token field; result focuses the Copy control.
- **Utility-help Notice:** Bookmarklet and iOS Shortcut share one Notice skeleton — title plus top-right Close (×), not a footer Dismiss text button. iOS Shortcut help uses a `.notice__prefix-field` (readonly field plus ghost Copy) for the create-prefill prefix (supporting chrome, not a second primary task), ordered setup steps with emphasized Shortcuts action names (not per-step deep links), and one demoted Open Shortcuts link.

### Vocabulary

| Job       | Words                                                     |
| --------- | --------------------------------------------------------- |
| Input     | **URL**                                                   |
| Output    | **Feed URL**                                              |
| Create    | **Create feed** / **Creating feed**                       |
| Customize | **Customize** / **Update feed URL** / **Discard changes** |
| Result    | **Feed ready** / **Copy feed URL**                        |
| Retry     | **Try again** (button only)                               |
| Preview   | **Checking preview** / **Check again**                    |
| Catalog   | **Feed Directory**                                        |
| Token     | **Access token**                                          |

## Non-Negotiable Surface Rules

- Background must use the same dark canvas and top-light treatment defined in `shared-ui.css`.
- Shared cards must use the same border, radius, and surface treatment via `.ui-card` (plus modifiers). No page-local framed-surface forks.
- Shared feed/preview items must use `.ui-item-list` / `.ui-item` / `.ui-item__*` grammar.
- Manrope is the one typeface for all text, including display titles (`.ui-display-title`) and the wordmark; hierarchy comes from size and weight, not a second family.
- IBM Plex Mono is reserved for URLs, tokens, domains and dates. Everything else, buttons included, is Manrope in sentence case.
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
- page grid and stack primitives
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

- page-shell / workbench composition
- create view and dominant-field composition
- notice state composition
- token dialog host (transparent) plus inner `.token-gate` with an opaque canvas fill; `::backdrop` uses `--overlay-scrim`
- result and Customize pane composition
- view-transition names and motion
- shared frame: top bar (brand + task links, menu disclosure below 64rem) and in-flow project-links footer

This file must not redefine shared primitives (`.btn`, `.input`, `.ui-card`, `.ui-eyebrow`, `.ui-item*`, `.layout-stack`, `.brand-lockup`).

### Feed item legal-minimal surface

The feed item list is index-only — not a republication surface:

- linked title (`ui-item__title > a`) is the primary outbound affordance; no separate action row
- excerpt only when the item has a real title and a non-duplicative description
- title-less items use a short description label (72 chars max) with no excerpt
- excerpt cap: 96 chars when shown
- no images, bylines, tags, or inline HTML reproduction in the feed page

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

## Approved Primitive API

Prefer composing these primitives before inventing new classes:

- `layout-page` (1120px content box with the page gutter)
- `layout-grid` (12 columns, 24px gutter)
- `layout-center` (columns 3-10 from 48rem, the full grid below)
- `layout-measure` (copy measure)
- `layout-stack`
- `layout-stack--tight`
- `layout-section-divided`
- `ui-headline-row`
- `ui-meta-row`
- `ui-lede`
- `ui-card`
- `ui-card--padded`
- `ui-card--notice`
- `ui-card--framed`
- `ui-eyebrow`
- `ui-eyebrow--ghost`
- `ui-item-list`
- `ui-item-list--card` (bordered card list, hairline separators)
- `ui-item`
- `ui-item__row` (padded row inside a card list)
- `ui-item__meta`
- `ui-item__title` (link child when URL present)
- `ui-item__excerpt`
- `ui-item__stamp` (mono date or domain)
- `ui-actions`
- `ui-display-title`
- `brand-lockup`
- `input`
- `input--lg`
- `input--mono`
- `btn`
- `btn--block` (full-width)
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
- `ui-eyebrow` is the only pattern for small uppercase metadata labels.

- Type scale: 40 / 28 / 20 / 16 / 14 / 12 px (`--font-size-display`, `-title`, `-2`, `-1`, `-0`, `-00`). On phones display is 28 and the result title 24. The landing h1 is display, pane titles are title, body is 16, metadata 14 or 12. Weight and size carry hierarchy; there are no other sizes.
- `.ui-eyebrow` stays on `--font-size-00`.

Do not create alternate display systems per page.

## Spacing

- Spacing tokens: 8 / 16 / 24 / 40 / 64 px (`--space-2`, `-4`, `-6`, `-8`, `-9`; 96 as `--space-10` for the landing top). Radii, gaps and padding all come from this scale.
- Landing rhythm: 96 above the h1 (40 on phones), 24 from h1 to field, 64 from field to Featured feeds (40 on phones). The workbench starts 40 under the bar (32 on phones).
- Retune the semantic tokens (`--section-gap`, `--workbench-top`), not the raw scale, which also drives radii.
- Control heights: `--control-height` (2.5rem, every standard input and `.btn`) and `--control-height-lg` (3.5rem, the one prominent control: the URL field and its submit circle). The feed page raises `--control-height` to 2.75rem in its hero for a 44px touch target.

## Layout Rules

- One page grid: 1120px content, 12 columns, 24px gutter, fluid below 1120px plus gutter. Every state sits in it; the top bar and footer share its content edges.
- Landing, creating and error span columns 3-10 (`layout-center`; the full grid below 48rem). Result and Customize put the side pane on columns 1-4 and the preview on 5-12 (`.workbench`), stacking side first below 64rem.
- At 64rem and up the workbench fills the viewport under the bar: the page does not scroll and each pane scrolls itself. Below, the page scrolls.
- Content is top-aligned under the bar and never vertically centered. Use stack primitives for vertical rhythm (`gap` only) and hide empty field errors (`.field-error:empty { display: none }`).
- If you add `display: grid`, be able to explain why `layout-grid` and `layout-stack` were insufficient.

## States

- The landing h1 persists through creating and error and leaves only on the result.
- Progress and error are `.notice` cards under the field, start-aligned: icon, title, text.
- One primary per view: the submit accent circle (arrow; a spinner while creating), then **Copy feed URL**, then **Update feed URL**. Everything else is quiet text or a ghost button.
- The clear (×) button sits inside the field only while it has text and nothing is creating; clearing refocuses the field. There is no Paste button and no Enter hint.
- Creating locks the field; the token dialog sits over the inert create view.

## Motion

- Create to result and result to Customize swap through the View Transitions API (`withViewTransition`). The URL field and the result's source line share `view-transition-name: source`, so the URL travels into place; the heading fades and the preview slides in.
- Without the API the swap is instant. With `prefers-reduced-motion` it is a crossfade only. Nothing else animates except the spinner and the focus pulse (static outline under reduced motion).

## Density Rules

- Customize pane (`.customize-fields`): labels sit above controls in the narrow pane; the hint shows only on focus-within or with an error. The `<label for>` association always stays.
- **Chip input** (`ChipField`): hide-title / hide-link words render as removable chips (× named "Remove <word>"). Enter or comma adds the typed word, Backspace on an empty input removes the last chip, and a pasted comma list adds each word. Chips are a view over the draft's comma string, so the signed `filters.exclude` shape is unchanged.
- **Combobox** (`ComboField`): language and time zone are WAI-ARIA editable comboboxes with a filtered listbox (type to filter, ArrowUp/Down, Enter picks, Escape closes then reverts, `aria-activedescendant`). "Auto" (empty) comes first; the reader's own zone is pinned second. Typed text reaches the draft on a pick or Enter, or on blur only when it exactly matches an option; other blurred text stays with a "not applied" note. Core owns validation: a rejected channel value stays the preview's error.
- **Diagnostics strip** (`.customize-diagnostics`): one line atop the preview, e.g. "3 issues · 1 note". Two or more rows fold behind that line as an `aria-expanded` disclosure; a single row renders inline. Each row offers **Fix** only when one change clears it (enhance warnings → enhance off), and only while own selectors are on; otherwise **Show**, which unfolds the owning group, focuses the control and pulses it. Hidden items are counted in the preview head, not here.
- Preview rows are `.ui-item__row` in a `.ui-item-list--card`: wrapped title (a link opening a new tab), an optional two-line excerpt and a mono date. Lists show the day only, on purpose, on every screen (one `formatPublished`): a date without a time (a bare date, or midnight with any offset) keeps its own calendar day, a real timestamp shows its day in the reader's zone, and the exact time stays in the `<time datetime>` attribute.

## Decided against

- Auto-submitting sample URL chips: they mint real feeds on the operator's instance, and third-party examples drift.
- Inline Paste button: the clipboard API is missing on plain-HTTP and LAN installs, and it prompts.
- Docked URL input on result views: it competes with Copy feed URL.
- Favicons in directory rows: they leak a private instance's visits to third parties.
- Per-row Copy/Inspect actions: double targets in a row that is already a link.
- Enter-key hint: Enter already works.

## Enforcement

`make lint-css-primitives` (wired into `make lint-js`) fails when:

- `frontend/src/styles/main.css` redefines shared primitive selectors (including indented rules)
- `--state-frame-*` tokens reappear
- raw off-scale `letter-spacing` or `font-size` literals appear in app composition CSS (use tokens; override shared controls via host CSS vars such as `--control-input-lg-*`)

Stylelint continues to enforce selector naming on CSS files.

## Agent Checklist

When changing UI, an agent must verify:

1. Does the change reuse `shared-ui.css` where appropriate?
2. Did I avoid duplicating a shared primitive in `main.css`?
3. Did I avoid inventing a page-local variant for something that should be a modifier or attribute?
4. If I added a token, modifier, or primitive, did I justify it in this file?
5. Did journey chrome go through `frontend/src/journey/copy.ts`? Classified outcome bodies are wire text (`error.message` / `warning.message`), not a COPY remap.
6. Did create / token / result keep one primary task and matching focus?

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

## Change Policy

When changing the design system:

- update the shared primitive first if the rule is cross-surface
- update this manifest if the rule changes
- keep the primitive API smaller, not larger, when possible
- validate the app UI, including the public feed page

The right direction is brutal clarity:

- fewer primitives
- fewer variants
- stronger shared identity
- less local exception code
