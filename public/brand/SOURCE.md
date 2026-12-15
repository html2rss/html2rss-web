# Brand assets

Owner: `html2rss.github.io/public/brand` (served at https://html2rss.github.io/brand/). The SVG files and `BRAND.md` here are byte-identical copies; change them there first, then re-copy and regenerate `SHA256SUMS`.

Derived in this repo (rasterized, never redrawn): `/favicon.ico` (16 and 32 px), `/apple-touch-icon.png` (180 px). `/feed.svg` is a verbatim copy of `mark.svg`, guarded by the spec.

`spec/public/brand_assets_spec.rb` fails when a file here differs from `SHA256SUMS`.
