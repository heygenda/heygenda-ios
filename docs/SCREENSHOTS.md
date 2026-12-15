# Screenshots (iPhone)

Real captures of the running app on the iOS Simulator, taken by the XCUITest `testScreenshots`
(`XCUIScreen.main.screenshot()`, lossless PNG), not mockups.

- **Devices:** iPhone SE (3rd generation) (`small-…`, 750 × 1334 px) and iPhone 16 Pro Max (`large-…`,
  1320 × 2868 px). Status bar fixed to 09:41 with full battery and signal (`simctl status_bar`).
- **Data:** synthetic fixtures only (`HeyGendaKit/Sources/HeyGendaUI/Fixtures.swift`), fixed clock Monday 2026-11-23
  10:00 Europe/Berlin, Monday-first weeks, 24-hour time, English locale. No real data, credentials, debug overlays or
  error banners.
- **Files:** `docs/screenshots/iphone/{light,dark}/<device>-<screen>.png`; index with screen, theme, resolution,
  device, build commit and intended use: `docs/screenshots/iphone/INDEX.md`.
- **Screens:** My Day, Planned, Calendar, Lists, task detail with attachment and tags, contacts, search, Settings,
  Plan for me and the first-run welcome (`HEYGENDA_ONBOARDING=1`). The toolbar shows the lowercase two-tone wordmark; the welcome
  shows the leaves symbol (D-046, AL1-SPEC-0026). Not applicable on iPhone: Notes and Mail (desktop modules), Magic Lists (not
  implemented on Apple); shared lists need a signed-in account.

Regenerate with `scripts/screenshots.sh` (Xcode and XcodeGen needed). CI runs it on every push; on `candidates/**` branches it commits
the new set back to the branch for review (see [TESTING.md](TESTING.md#visual-baselines-al1-spec-0014)), never to `main`. The landing repository (heygenda-www) is not modified.

## App Store screenshots (prepared, not submitted)

No App Store or TestFlight release (D-024); nothing is uploaded. The App Store set is captured from the **Release**
build on iPhone 16 Pro Max without the DEV badge (`scripts/store-screenshots.sh`, CI job `store-screenshots`):
1320 × 2868 px, the iPhone 6.9" size App Store Connect accepts, in `docs/store/iphone/{light,dark}/`
(`store-my-day`, `store-planned`, `store-calendar`, `store-lists`, `store-task-detail-attachment-tags`,
`store-welcome`, `store-settings`; list in [INDEX.md](store/iphone/INDEX.md)). Sample data only. The owner
reviews them against spec §7.2 and submits; nothing is uploaded from here.
