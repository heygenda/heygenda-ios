# Testing

| Suite | Command | Where it runs |
| --- | --- | --- |
| HeyGendaKit unit tests (Swift Testing): contract fixtures, 32 discovery cases, rules, sync client rules, isolation, API client | `cd HeyGendaKit && swift test` | any Mac; CI `kit-tests` (macOS host) |
| HeyGendaKit on the iOS Simulator | `xcodebuild test -scheme HeyGendaKit-Package -destination 'platform=iOS Simulator,name=iPhone 16 Pro'` (in `HeyGendaKit`) | CI `kit-tests` |
| XCUITest, functional: four tabs and module switcher, quick add + complete + Undo, task detail (steps, file, tag), rich note in the shared editor, search, sign-in screen, Dynamic Type at Accessibility XL with Apple's accessibility audit | `xcodebuild test -project HeyGenda.xcodeproj -scheme HeyGenda -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -skip-testing:HeyGendaUITests/HeyGendaUITests/testScreenshots` | CI `build-and-test` |
| StoreKit lifecycle (AL1-SPEC-0002, D-036): the real `AppStoreBilling` against the local configuration `StoreKitTests/Todelora.storekit` (four D-026 subscriptions in EUR, one group per plan, no trials) and a fake server verifier: purchase with the account's `appAccountToken`, finished only after the server's final answer; not ready → left unfinished and delivered again at the next launch; pending, rejected; renewal, expiry, refund (sent as revoked), Ask to Buy, restore, another account's transaction never submitted, duplicates ignored | `xcodebuild test -project HeyGenda.xcodeproj -scheme HeyGenda -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -only-testing:HeyGendaStoreKitTests` | CI `build-and-test` (StoreKitTest needs Xcode); nothing reaches App Store Connect |
| XCUITest, screenshots (small and large iPhone, light and dark), compared with the reviewed baselines | `scripts/screenshots.sh`, `tools/visual_compare.py` | CI `screenshots` (every push and pull request) |
| UI quality gate: design lint of HeyGendaKit (tokens, tags, contrast, no literals) and its negative fixtures | `python3 -I tools/design_lint.py`; `python3 -m unittest discover -s tools -p "test_*.py"` | CI `ui-gate` |
| Update over an existing install: the pre-rename Simulator app's data and settings, then the current app installed over it ([below](#update-over-an-existing-install-al1-spec-0028-tests)) | `scripts/upgrade-check-ios.sh` | CI `upgrade-check` (workflow of its own) |
| Two devices against the real backend devserver | see todelora/macos [TESTING.md](https://github.com/todelora/macos/blob/main/docs/TESTING.md#end-to-end-against-the-real-backend) | local; passed 2026-12-10 (two devices, shared lists between two accounts, guest-to-account migration) |

The development Mac has no Xcode, so the iOS build, the simulator tests and the iPhone screenshots were run only in CI;
their results are in the Actions run of each commit (artifact `ios-dev-build` holds the simulator app and the
`.xcresult`). Unit test results: 133 passed, 0 failed (local run 2026-12-10, macOS host).

Not covered yet: cross-client sync with Android/Windows and with the DEV deployment (see DELIVERY-NOTES), device
builds (no provisioning), mail (not available on Apple).

## Visual baselines (AL1-SPEC-0014)

`docs/screenshots/iphone` holds the reviewed baselines. CI regenerates the set on every push and pull request and fails
when an image is missing, changes size or has more than 0.002 % changed pixels; the new set (`iphone-screenshots`) and
the diffs (`iphone-visual-diff`) are uploaded. To change the baselines, push the change to a `candidates/<name>` branch: there CI
does not compare but commits the generated set back to the branch (`Visual candidates from CI run …`, and the App Store
set from `store-screenshots`). Look at every changed image at real size in both themes, then bring the change and the
reviewed set to `main` together, naming the changed images and the reason. CI never commits to `main`. Local gate:
`git config core.hooksPath .githooks`, stage, `python3 -I tools/quality_gate.py` (the hooks refuse a UI-affecting
commit or push without a passing report for that tree). `design/`, `tools/` and the gate are the same as in
todelora/macos ([TESTING.md](https://github.com/todelora/macos/blob/main/docs/TESTING.md#ui-quality-gate-al1-spec-0014)).

## Update over an existing install (AL1-SPEC-0028 Tests)

```sh
scripts/upgrade-check-ios.sh [old-commit]   # default 4fc2837, the last build named "Hey Genda Dev"; Xcode + XcodeGen
```

CI runs it in the workflow `upgrade-check` (`.github/workflows/upgrade-check.yml`, macos-15, every push to `main` and
`candidates/**`, and by hand with another old commit). The evidence (report, dumps, screenshots, preferences, logs) is
the artifact `iphone-upgrade-check`, and the report is also the run's summary. Same check as todelora/macos
`scripts/upgrade-check.sh`, through the app's real Simulator data container:

1. It exports the old commit with `git archive` and builds the Simulator app of that commit and of the current tree
   (Debug, unsigned). It also builds a small macOS probe against each tree's HeyGendaKit; the probe opens a data folder
   with the same `AppModel` the app uses.
2. It erases a simulator, installs the old app and starts it once, so the data container and an empty database exist.
3. With the simulator shut down, it writes data and settings into that container with the old code: `Fixtures.seed`
   and changed settings (Light, Monday, 24-hour clock, no background, onboarded) go into the container's Application
   Support data folder. The preferences go into `Library/Preferences/<bundle id>.plist`, through a host defaults domain.
   The old app is started on it.
4. It installs the current app over the old one (`simctl install` keeps the data container of the same bundle id),
   checks that the installed app is the current build, starts it, and reads the container back with the current code.

It passes only if the following hold. Every group, list, task, note, tag, tag link and event (the full stored JSON)
and the settings are unchanged. The database row counts (records, completions, blobs) and the partition registry are
unchanged. `PRAGMA integrity_check` is `ok`. Every file of the old install is still there. Every old schema migration
is still recorded. The release identity did not change: the bundle id (the data container), the data folder, the
Keychain service and the entitlements, compared between the two built apps and the two trees.

What it proves: the current build, installed over the pre-rename build on the same simulator, finds and keeps that
build's local database, its files and its settings, and its schema migrations run on them. What it does not prove:
Keychain items of a signed-in account (the unsigned Simulator apps have no Keychain entitlement and the probe uses
in-memory secrets; the Keychain service is only compared as text), an update on a device through TestFlight or the App
Store (no provisioning), and sync state against a server.
