# html2rss brand

## Concept

Lines of page content come in flat from the left, bend into feed waves, and run out the bottom. A solid block in the corner is the page itself. The tile reads as an RSS icon, while saying "any HTML page in, feed out". There is one mark at every size from 32px up.

## Files

| File | Use | Size |
| --- | --- | --- |
| `mark.svg` | The icon everywhere: header, favicons from 32px, touch/app icons, social cards | 24px and up |
| `favicon-16.svg` | Grid-fitted 16px favicon (whole-pixel strokes) | 16px only |
| `wordmark-on-light.svg` | Mark + `html2rss`, light theme | header height ~32px |
| `wordmark-on-dark.svg` | Mark + `html2rss`, dark theme | header height ~32px |

The files are named by the **background** they sit on. For Starlight, use `logo.light = wordmark-on-light.svg` and `logo.dark = wordmark-on-dark.svg`.

## Colour

| Token | Value | Where |
| --- | --- | --- |
| Tile orange | `#FF8800` | Tile background; the `2` on dark |
| Deep orange | `#E67700` | The `2` on light (3.0:1 on white) |
| Ink | `#111111` | Mark strokes; wordmark text on light |
| Paper | `#F4F4F5` | Wordmark text on dark |

Neither orange passes 4.5:1 on white, so neither is a body-text or link colour. A text accent on light backgrounds needs a darker orange that reaches 4.5:1.

## Type

The wordmark is Manrope ExtraBold (800), lowercase, converted to outlines, so no font loading is needed. Manrope is SIL OFL 1.1. If a page uses Manrope for headings, load it from a package (for example `@fontsource-variable/manrope`), not from these SVGs.

## Rules

- The 1.5-unit orange rim around the artwork is part of the mark. It keeps the tile's outline intact on dark backgrounds, so don't crop it.
- Don't recolour the mark, and don't place the tile on orange backgrounds.
- Below 32px use `favicon-16.svg`; otherwise always `mark.svg`.
