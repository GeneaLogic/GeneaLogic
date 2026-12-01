# 88 — The document icon

Specced 2026-11-30 from the [second UI audit](workstream-5-ui-audit.md) (G14):
[#44](https://github.com/GeneaLogic/GeneaLogic/issues/44).

**Problem.** Finder draws a `.genea` archive as the system's default document: a blank
page with the app icon on it and `GENEA` under it. Nothing about it says *archive*: a
collection of records, clippings and photographs, not a single document.

**Layer.** App only: `Info.plist`, one icon resource, and a script that renders it. No
format change, and the engine and CLI are untouched. An archive the CLI creates gets the
icon too, because the icon belongs to the type and not to the app that made the archive.

## What the system allows (measured on macOS 27.2)

G14 planned to try the type's `UTTypeIcons` entry first, then a custom icon. A probe
declared throwaway types on the real app, built to `-DD`, and drew each one through
`NSWorkspace.icon(forFile:)`:

| Key | Effect |
| --- | --- |
| `UTTypeIcons` ▸ `UTTypeIconText` | Works: replaces `GENEA` on the page (set in capitals) |
| `UTTypeIcons` ▸ `UTTypeIconBadgeName`, `…BackgroundName` | **Ignored**, whether the image is an imageset or an `.icns`. Setting either also drops the text |
| `UTTypeIcons` ▸ `UTTypeIconName` | Draws the **app** icon whatever it names (a second `.icon` included). Draws nothing when it names an `.icns` |
| `UTTypeIconFile` (on the type) or `CFBundleTypeIconFile` (on the document type) | **Works**: the `.icns` is the whole icon, with no page drawn around it |
| `CFBundleTypeIconSystemGenerated` = 1 | Forces the system page back over an icon file |

So the page can't be restyled. The real choice is the system page with a different
word, or a whole icon we draw ourselves. That icon is a flat `.icns`: Icon Composer's
glass and light, dark and tinted variants don't reach document icons. *Agreed
2026-11-30:* a custom icon, with the tree mark on a page in front of a stack of
record types.

**Gotcha:** an archive under `/private/tmp` draws as a blank page whatever is declared.
Hand-test with an archive under home.

## Design forks

1. **Declare the icon in both places** *(agreed)*. `UTTypeIconFile` on the exported type and
   `CFBundleTypeIconFile` on the document type both name `DocumentIcon`. Each one
   worked alone on 27. Both keys are long-standing, but this machine can't test 26 (the
   floor), and declaring both costs one line. *The alternative:* `UTTypeIconFile` only,
   since we export the type. **Agreed: both.**
2. **The art is SVG source plus a render script, and the `.icns` is committed** *(agreed)*.
   `GeneaLogicApp/DocumentIcon/` holds the source SVGs. `scripts/render-document-icon.swift`
   rasterises each size and runs `iconutil`, the same pattern as
   `render-sample-pages.swift`: macOS only, output committed, run only when the art
   changes, so a stranger's build needs no extra step. The tree mark is copied into the
   SVG from `AppIcon.icon`'s `genealogic-logo.svg`, so it can drift from the app icon
   if the mark changes; the script's header and the SVGs say so.
3. **The composition** *(agreed 2026-11-30, after one round of notes)*. In front is a
   dark-green page with a folded corner, the app icon's gradient, carrying the mark in
   its own mint and copper. Behind it, fanned: a vital-record certificate (cream, a
   double red rule, a signature line, a gold seal with ribbons at its foot), a narrow
   newspaper clipping (headline, a halftone photo box, columns), and an old photograph
   (white border, sepia portrait). The stack sits in a portrait footprint, about
   0.67 × 0.92 of the canvas, like the system page, not square like an app icon.
   *The alternative:* a white page with the mark recoloured dark, which sits closer to
   the system page but loses the app icon's colours. **Agreed: the green page.**
4. **The small sizes get their own drawing** *(agreed)*. Below 64 px the stack is mush.
   The small drawing is the green page and mark with one certificate edge behind it,
   so it still reads as more than one page. The switch is by pixels, not points: 32 pt
   at 2x is 64 px, where the full stack already reads. *The alternative:* one drawing,
   scaled down. **Agreed: the small drawing**, as the HIG asks of small icons.

Light and dark need no variants: Finder's own document pages stay light in dark mode,
and the icon reads on both backgrounds.

## Out of scope

- A Quick Look thumbnail extension that draws an archive's contents in Finder. That's a
  feature, not an icon, and it would be filed if wanted.
- The app icon itself, which is unchanged.
- [#94](https://github.com/GeneaLogic/GeneaLogic/issues/94): Quick Look in the preview
  pane (`0.2`).

## Verification

- **App test** (`ArchiveTypeTests`): the exported type's `UTTypeIconFile` and the
  document type's `CFBundleTypeIconFile` both name the same resource, the bundle
  contains that `.icns`, and `CFBundleTypeIconSystemGenerated` is absent. Like the
  existing tests, it reads the app's own `Info.plist`, never Launch Services.
- **No engine change**, so `swift test` and Linux run only as the usual guard.
- **Hand-test** (after a `-DD` build). Icon services kept `.genea`'s old icon across
  rebuilds, re-registration and `killall iconservicesagent`, while a fresh probe type
  with the same two keys drew the new one. `killall Dock Finder` cleared it, with no
  need to delete the root-owned icon store. Then:
  - in Finder, an archive under home shows the icon in icon view at several sizes, in
    list and column view (the small drawing), and in Get Info;
  - the same in dark mode;
  - the Open panel, Apple ▸ Recent Items and the Dock icon's recent list, which take the
    icon from the system. The welcome window and File ▸ Open Recent draw their own rows
    (an `archivebox` symbol, or no icon), so they don't change;
  - an archive the CLI creates (`genea init`) gets the icon too.
