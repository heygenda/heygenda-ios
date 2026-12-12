<p align="center"><img src="docs/images/heygenda-logo-512.png" alt="Hey Genda logo" width="128"></p>

# Hey Genda for iPhone (DEV)

[![ci](https://github.com/heygenda/heygenda-ios/actions/workflows/ci.yml/badge.svg)](https://github.com/heygenda/heygenda-ios/actions/workflows/ci.yml)

Native iPhone client of Hey Genda, a personal to-do app, with the layout of the Android app: My Day, Planned (list and
calendar) and Lists tabs, a module switcher for Calendar and Contacts, Search, Tags, Settings and Plan for me; local first
with optional Cloud Sync. Standalone Notes and Mail are optional modules of the desktop apps only and are not shown here
(notes from other devices are kept and synced, not shown). **Development and test version only**: no production deployment, no App Store or TestFlight.

Screenshots: [docs/screenshots/iphone/INDEX.md](docs/screenshots/iphone/INDEX.md) (generated from the running app by
the UI tests in CI).

## Status

See [docs/FEATURE-MAP.md](docs/FEATURE-MAP.md) (parity with Android and Windows) and
[docs/DELIVERY-NOTES.md](docs/DELIVERY-NOTES.md) (evidence, gaps and blockers). Mail and provider accounts are not
available on Apple yet (owner decision required).

## Quick start

Requirements: Xcode 16 or later with an iOS 17+ simulator, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate                      # creates HeyGenda.xcodeproj (not committed)
open HeyGenda.xcodeproj                # run the Hey Genda scheme on a simulator
xcodebuild test -project HeyGenda.xcodeproj -scheme HeyGenda -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
cd HeyGendaKit && swift test           # core unit tests (also runs on a Mac without Xcode)
```

Details: [docs/DEV-SETUP.md](docs/DEV-SETUP.md).

## Documentation

[Architecture](docs/ARCHITECTURE.md) · [Feature map](docs/FEATURE-MAP.md) · [UI design](docs/UI-DESIGN.md) ·
[Development setup](docs/DEV-SETUP.md) · [Testing](docs/TESTING.md) · [Delivery notes](docs/DELIVERY-NOTES.md) ·
[Screenshots](docs/SCREENSHOTS.md) · [Client requirements](docs/CLIENT-REQUIREMENTS.md)

## Shared code

`HeyGendaKit/` is a mirror of [heygenda-macos](https://github.com/heygenda/heygenda-macos)'s canonical copy; CI fails
when they differ. Change it there and run `scripts/sync-kit.sh`.

## Related repositories

[heygenda-macos](https://github.com/heygenda/heygenda-macos) · [heygenda-android](https://github.com/heygenda/heygenda-android) (reference client) ·
[heygenda-windows](https://github.com/heygenda/heygenda-windows) · [heygenda-backend](https://github.com/heygenda/heygenda-backend) (API and contract) ·
[heygenda-www](https://github.com/heygenda/heygenda-www)

## License

[MIT](LICENSE)
