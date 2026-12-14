# Manrope: provenance

The approved Todelora typeface (D-046; heygenda-strategy `design-system/TODELORA-BRAND-PROPOSAL.md` §3 and
`design-system/tokens/typography.json` 2.0.0). Bundled unchanged; registered at launch with Core Text in process scope
(`AppTypeface.register()` in `Theme.swift`); never downloaded at run time.

| File here | Upstream file | SHA-256 | Git blob |
| --- | --- | --- | --- |
| `Manrope-VariableFont_wght.ttf` | `ofl/manrope/Manrope[wght].ttf` (renamed only: square brackets are awkward in shell globs and resource paths) | `3ae11c49db0455a3cc33e37d380f20fdb8c7f8b41dc07625c177e3d87a9d6ae6` | `75274da58537d6123b14f2cd0c355ad4681fc2b3` |
| `OFL.txt` | `ofl/manrope/OFL.txt` | `58172e0c0fac2cda8a37b348164bb55e44b0e69051e557e92b1d3f6910141f7b` | `e271172a9ed0cddc895aabb6509f1c7d880b492d` |

- **Source:** <https://github.com/google/fonts/tree/b31870aff700ab7a1d74fa0c6887d95beb9e0037/ofl/manrope>, commit
  `b31870aff700ab7a1d74fa0c6887d95beb9e0037` (2026-09-14, "Update Manrope[wght].ttf"), the latest commit touching
  `ofl/manrope` when fetched on 2026-12-14. Raw files from `raw.githubusercontent.com/google/fonts/<commit>/ofl/manrope/`;
  the git blob ids above match the GitHub contents listing of that directory.
- **Upstream build:** `METADATA.pb` names <https://github.com/googlefonts/manrope> commit
  `6f81ebecdf65e4463b798cc07b16a4f8d5216917`. Designer Mikhail Sharanda; Copyright 2018–2019 The Manrope Project Authors.
- **Font:** variable, `wght` axis 200–800; named instances Manrope-ExtraLight … Manrope-ExtraBold. The apps use
  Regular 400 (body), Medium 500 (navigation), SemiBold 600 (wordmark, headings, buttons and labels) and Bold 700
  (existing bold emphasis). No italic is bundled or synthesized.
- **License:** SIL Open Font License 1.1 (`OFL.txt`, shipped next to the font in the resource bundle). No Reserved Font
  Name is declared; the font is not modified.
- **Fallback:** Core Text uses system fonts for glyphs Manrope lacks; native controls that draw their own text
  (menus, pickers, alerts, navigation bar titles), SF Symbols and the notes editor web view (a separate WebKit
  process that cannot see process-registered fonts) keep the system font.

To update: fetch both files from a newer google/fonts commit, replace them byte for byte, and update this table.
