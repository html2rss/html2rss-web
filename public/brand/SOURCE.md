# Brand assets

Owner: `html2rss.github.io/public/brand` (served at https://html2rss.github.io/brand/). The SVG files and `BRAND.md` here are byte-identical copies; change them there first, then re-copy and regenerate `SHA256SUMS`.

Derived in this repo (rasterized, never redrawn): `/favicon.ico` (16 and 32 px), `/apple-touch-icon.png` (180 px), and the install icons `/icon-192.png`, `/icon-512.png` and `/icon-maskable-512.png` referenced by `/manifest.webmanifest`. `/feed.svg` is a verbatim copy of `mark.svg`, guarded by the spec.

`spec/public/brand_assets_spec.rb` fails when a file here differs from `SHA256SUMS`.

Install icons are not in `SHA256SUMS`. Regenerate them from `mark.svg` with headless Chromium (Playwright, `omitBackground` screenshots of the SVG in an `<img>`): `icon-192` and `icon-512` fill the canvas with transparent corners; `icon-maskable-512` is an opaque `#080808` 512 px canvas with the mark at 288 px centred (about 56%), so the tile corners stay inside the 80% maskable safe circle.
