# Contributing to Todelora for iPhone

Thank you for your interest. This repository is public so that you can read, build and test the iPhone client.
**Pull requests from outside the team are not accepted at the moment.** Bug reports and feature suggestions are
welcome as issues (use the forms under *New issue*); please discuss a proposal in an issue before investing time in a
patch. Security problems go through [SECURITY.md](SECURITY.md), never a public issue.

## Scope

- **To-do is the product.** My Day, Planned, lists, tasks, reminders, tags, Cloud Sync and shared lists. The iPhone
  app shows no standalone Notes or Mail; those are optional desktop modules of the Mac app
  ([todelora/macos](https://github.com/todelora/macos)). Do not add or promote them here.
- **Development and test version only.** Builds use the DEV services (signed discovery on `todelora.dev`) or a
  loopback backend, never production. Nothing here is submitted to the App Store or TestFlight.

## Build and test

Details: [docs/DEV-SETUP.md](docs/DEV-SETUP.md) and [docs/TESTING.md](docs/TESTING.md).

- **With Xcode 16+ and XcodeGen:** `xcodegen generate`, open `HeyGenda.xcodeproj` and run the Todelora scheme on an
  iOS 17+ simulator; `xcodebuild test -project HeyGenda.xcodeproj -scheme HeyGenda -destination 'platform=iOS
  Simulator,name=iPhone 16 Pro'` runs the XCUITests.
- **With the Command Line Tools only:** `cd HeyGendaKit && swift test` runs the core unit tests. The iOS build, the
  simulator tests, the XCUITests and the screenshots then run in CI only (GitHub-hosted macOS runners), so check the
  Actions run of your commit.

## UI quality gate

Install the hooks once with `git config core.hooksPath .githooks`. Stage your change and run
`python3 -I tools/quality_gate.py`: it runs the gate's self-tests, the design lint, the brand asset pins and the
HeyGendaKit tests on exactly the staged tree. The pre-commit and pre-push hooks refuse a UI-affecting commit without a
passing report for that tree. Never bypass them with `--no-verify`.

Also keep these clean before pushing: `python3 -I scripts/legacy_brand_scan.py` (the product name is Todelora) and
the relative links in Markdown (checked by the `docs-links` CI job).

## Screenshots

The committed screenshots in `docs/screenshots/iphone` are the reviewed visual baselines. To change them, push to a
`candidates/<name>` branch: CI generates the set (and the App Store set) on its runner and commits it back to that
branch. Look at every changed image at real size in both themes, then bring the change and the reviewed images to
`main` together, naming in the commit message which images changed and why. See
[docs/TESTING.md](docs/TESTING.md#visual-baselines-al1-spec-0014).

## Shared code (HeyGendaKit)

`HeyGendaKit/` here is a byte-for-byte mirror of the canonical copy in todelora/macos. **Do not edit it in this
repository.** Change it in todelora/macos, then mirror it from there and commit the mirror here:

```sh
# in a todelora/macos clone next to this one
scripts/sync-kit.sh ../ios && scripts/kit-hash.sh
```

The `kit-mirror` CI job fails when the two copies differ.

## Commits

- One logical change per commit; an imperative subject line (for example "Show the open count on shared lists"),
  a blank line, and a body that says what changed and why, with the tests you ran.
- No credentials, tokens, signing material, real personal data or task content in code, fixtures, screenshots or
  logs; use the synthetic fixtures. `gitleaks` runs on every push.
- Update [docs/FEATURE-MAP.md](docs/FEATURE-MAP.md) and [docs/DELIVERY-NOTES.md](docs/DELIVERY-NOTES.md) when a
  feature's status or evidence changes.
