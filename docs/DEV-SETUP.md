# Development setup (iPhone app)

Requirements: macOS with Xcode 16+ (iOS 17+ simulator) and XcodeGen (`brew install xcodegen`). The Xcode project is
generated from `project.yml` and not committed.

```sh
git clone git@github.com:heygenda/heygenda-ios.git && cd heygenda-ios
xcodegen generate && open HeyGenda.xcodeproj
```

Run the **Hey Genda** scheme on a simulator. Bundle id `com.alondra1.ios.dev` (DEV). Signing: set your own team in Xcode
for a device build; no team or provisioning profile is committed, and none was available for this delivery.

Launch environment (scheme → Run → Environment, used by the UI tests): `HEYGENDA_FIXTURES=1` (synthetic data, fixed
clock, in-memory secrets), `HEYGENDA_THEME=light|dark`, `HEYGENDA_TAB=myday|planned|lists|notes`,
`HEYGENDA_SELECT=<task or note title>|calendar|mail|contacts|search|settings|plan`, `HEYGENDA_API_BASE_URL=<loopback or
dev API>` (otherwise the signed DEV discovery is used).

Tokens are stored in the Keychain (service `com.alondra1.ios.dev`, this device only); app data is excluded from backup
and protected until first unlock. Never put credentials in `.env` or the repository.

The core package `HeyGendaKit/` mirrors heygenda-macos; its unit tests run with `cd HeyGendaKit && swift test` on any Mac
(Command Line Tools are enough). Background sync uses `BGAppRefreshTask` (`com.alondra1.ios.dev.sync`); the system
decides when it runs. To trigger it in the debugger:
`e -l objc -- (void)[[BGTaskScheduler sharedScheduler] _simulateLaunchForTaskWithIdentifier:@"com.alondra1.ios.dev.sync"]`.
