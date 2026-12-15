<p align="center"><img src="docs/images/todelora-symbol-512.png" alt="Todelora logo" width="128"></p>

# Todelora for iPhone (DEV)

[![ci](https://github.com/todelora/ios/actions/workflows/ci.yml/badge.svg)](https://github.com/todelora/ios/actions/workflows/ci.yml)

Native iPhone client of Todelora, a personal to-do app, with the layout of the Android app: My Day, Planned (list and
calendar) and Lists tabs, a module switcher for Calendar and Contacts, Search, Tags, Settings and Plan for me; local first
with optional Cloud Sync. Standalone Notes and Mail are optional modules of the desktop apps only and are not shown here
(notes from other devices are kept and synced, not shown). **Development and test version only**: no production deployment, no App Store or TestFlight.

Screenshots: [docs/screenshots/iphone/INDEX.md](docs/screenshots/iphone/INDEX.md) (generated from the running app by
the UI tests in CI).

## Status

See [docs/FEATURE-MAP.md](docs/FEATURE-MAP.md) (parity with Android and Windows) and
[docs/DELIVERY-NOTES.md](docs/DELIVERY-NOTES.md) (evidence, gaps and blockers). Mail and provider accounts are not
available on Apple yet (owner decision required).

Production build (D-041, `todelora.com`): see [docs/DEV-SETUP.md](docs/DEV-SETUP.md#production-build-d-041); the
bundle identifier, signing and publishing are the owner's.

## Quick start

Requirements: Xcode 16 or later with an iOS 17+ simulator, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
xcodegen generate                      # creates HeyGenda.xcodeproj (not committed)
open HeyGenda.xcodeproj                # run the Todelora scheme on a simulator
xcodebuild test -project HeyGenda.xcodeproj -scheme HeyGenda -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
cd HeyGendaKit && swift test           # core unit tests (also runs on a Mac without Xcode)
```

Details: [docs/DEV-SETUP.md](docs/DEV-SETUP.md).

## Documentation

[Architecture](docs/ARCHITECTURE.md) · [Feature map](docs/FEATURE-MAP.md) · [UI design](docs/UI-DESIGN.md) ·
[Development setup](docs/DEV-SETUP.md) · [Testing](docs/TESTING.md) · [Delivery notes](docs/DELIVERY-NOTES.md) ·
[Screenshots](docs/SCREENSHOTS.md) · [Client requirements](docs/CLIENT-REQUIREMENTS.md)

## Shared code

`HeyGendaKit/` is a mirror of [todelora/macos](https://github.com/todelora/macos)'s canonical copy; CI fails
when they differ. Change it there and run `scripts/sync-kit.sh`.

## Related repositories

[todelora/macos](https://github.com/todelora/macos) · [heygenda-android](https://github.com/todelora/android) (reference client) ·
[heygenda-windows](https://github.com/todelora/windows) · [heygenda-backend](https://github.com/todelora/backend) (API and contract) ·
[heygenda-www](https://github.com/todelora/www)

## Contributing and security

Build, test and commit rules: [CONTRIBUTING.md](CONTRIBUTING.md) (bug reports and suggestions are welcome as issues;
outside pull requests are not accepted at the moment). Report vulnerabilities privately: [SECURITY.md](SECURITY.md).
The App Store listing draft for both Apple apps is kept in todelora/macos
([docs/store/LISTING.md](https://github.com/todelora/macos/blob/main/docs/store/LISTING.md)).

## License

[MIT](LICENSE)
