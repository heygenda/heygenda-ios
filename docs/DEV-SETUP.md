# Development setup (iPhone app)

Requirements: macOS with Xcode 16+ (iOS 17+ simulator) and XcodeGen (`brew install xcodegen`). The Xcode project is
generated from `project.yml` and not committed.

```sh
git clone git@github.com:todelora/ios.git && cd ios
xcodegen generate && open HeyGenda.xcodeproj
```

Run the **Todelora** scheme on a simulator. Bundle id `com.alondra1.ios.dev` (DEV). Signing: set your own team in Xcode
for a device build; no team or provisioning profile is committed, and none was available for this delivery.

Launch environment (scheme → Run → Environment, used by the UI tests): `HEYGENDA_FIXTURES=1` (synthetic data, fixed
clock, in-memory secrets), `HEYGENDA_THEME=light|dark`, `HEYGENDA_TAB=myday|planned|lists|notes`,
`HEYGENDA_SELECT=<task or note title>|calendar|mail|contacts|search|settings|plan`, `HEYGENDA_API_BASE_URL=<loopback or
dev API>` (otherwise the signed DEV discovery is used).

Tokens are stored in the Keychain (service `com.alondra1.ios.dev`, this device only); app data is excluded from backup
and protected until first unlock. Never put credentials in `.env` or the repository.

The core package `HeyGendaKit/` mirrors todelora/macos; its unit tests run with `cd HeyGendaKit && swift test` on any Mac
(Command Line Tools are enough). Background sync uses `BGAppRefreshTask` (`com.alondra1.ios.dev.sync`); the system
decides when it runs. To trigger it in the debugger:
`e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.alondra1.ios.dev.sync"]`.

## Production build (D-041)

The `HeyGenda-Prod` scheme builds the production app on `todelora.com` (AL1-SPEC-0022 "Native", D-041) with the
`Release-prod` configuration. The DEV scheme `HeyGenda`, its Debug/Release configurations and bundle id
`com.alondra1.ios.dev` are unchanged. Nothing here signs, uploads or submits: publishing is the owner's alone (D-024).

```sh
PROD_BUNDLE_ID=<owner's bundle identifier> scripts/build-prod.sh   # simulator build, unsigned, then the prod check
```

- `Release-prod`: `HeyGendaEnvironment=prod`, display name "Todelora", `PRODUCT_BUNDLE_IDENTIFIER=$(PROD_BUNDLE_ID)`,
  background task `<bundle id>.sync`, Keychain service = the bundle identifier. Without `PROD_BUNDLE_ID` the build
  stops in the "Require the production bundle identifier" phase; there is no default.
- `TODELORA_PROD` must reach the `HeyGendaKit` package, which a target setting does not do: `scripts/build-prod.sh`
  passes `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) TODELORA_PROD'` on the command line. The prod app refuses
  to start if the kit was built without it. Only then the binary carries the prod signer `prod-2026-1` and
  `config.todelora.com` / `config2.todelora.com`, and no Dev endpoint (`scripts/check-environment.sh <app> prod`).
- Environment rules (shared kit, see todelora/macos `docs/DEV-SETUP.md`): the bundle key decides (anything other than
  `prod` is dev); prod never accepts `HEYGENDA_API_BASE_URL` or a Dev host; the StoreKit sandbox switch is DEV-only;
  legal links go to `https://todelora.com`; Web join links `https://app.todelora.com/shared/join#…`.
- The URL schemes list in `project.yml` is shared by both configurations (it still includes `alondra1-dev`).
- CI job `prod-config` builds this scheme for the simulator with a placeholder identifier, no signing and no
  secrets, and runs the prod check; it never archives or uploads. It also checks that `scripts/build-prod.sh` refuses
  to run without `PROD_BUNDLE_ID`.
- Build production only through `scripts/build-prod.sh` (or the archive command below with `PROD_BUNDLE_ID` set). The
  `Release-prod` pre-build phase that should stop a direct `xcodebuild` without `PROD_BUNDLE_ID` did not stop it in CI
  (run 49516450876); CI records whether it fires (diagnostic step) until the cause is known. A build without a bundle
  identifier cannot be signed for a device or the store.

A device archive is the owner's step, with the owner's team:
`xcodebuild archive -project HeyGenda.xcodeproj -scheme HeyGenda-Prod -configuration Release-prod
-destination 'generic/platform=iOS' PROD_BUNDLE_ID=… DEVELOPMENT_TEAM=… 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TODELORA_PROD'`.

Owner inputs: the production bundle identifier (AL1-SPEC-0028 R06, choose before creating the listing), the signing
team and provisioning, App Store Connect listing and submission (D-024). None is in this repository.
