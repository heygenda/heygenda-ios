#!/bin/sh
# Update over an existing install on the iPhone (AL1-SPEC-0028 Tests): data written by an older build must still be
# there after the current build was installed over it and opened it. Same check as todelora/macos
# scripts/upgrade-check.sh, on the iOS Simulator, through the app's real data container.
#
#  1. Builds the Simulator app at an older commit (default 4fc2837, the last build named "Hey Genda Dev", exported with
#     `git archive`) and at the current tree, and a small macOS probe against each tree's HeyGendaKit.
#  2. Installs the old app on an erased simulator and starts it once (the container and an empty database appear).
#  3. With the simulator shut down, writes local data and settings into that container with the old code: the probe
#     opens the container's data folder with the same AppModel the app uses (Fixtures.seed and changed settings), and
#     the app's preferences plist is round-tripped through a host defaults domain. The old app is started on it.
#  4. Installs the current app over it (`simctl install` keeps the data container of the same bundle id), starts it,
#     and reads the container back with the current code.
# It passes only if every list, group, task, note, tag, tag link and event (full stored JSON), the device settings,
# the partition registry and the database row counts are unchanged, `PRAGMA integrity_check` is `ok`, the current app
# itself opened the database (its schema migrations are recorded) and the release identity (bundle id, data folder,
# Keychain service, entitlements) did not change. The Keychain is not exercised (the probe uses in-memory secrets).
#
# Usage: scripts/upgrade-check-ios.sh [old-commit]      Needs Xcode with an iOS Simulator runtime and XcodeGen (CI).
# Evidence (dumps, screenshots, logs, report.md) goes to $UPGRADE_WORK (default: a new folder under $TMPDIR).
set -eu
cd "$(dirname "$0")/.."
REPO="$PWD"
OLD="${1:-4fc2837}"
OLD_SHA="$(git rev-parse --verify "$OLD^{commit}")"
NEW_SHA="$(git rev-parse HEAD)"
DIRTY=""; git diff --quiet HEAD -- || DIRTY=" (+ uncommitted changes)"
TMP="${TMPDIR:-/tmp}"; TMP="${TMP%/}"
WORK="${UPGRADE_WORK:-$(mktemp -d "$TMP/todelora-upgrade-ios.XXXXXX")}"
mkdir -p "$WORK"
WORK="$(cd "$WORK" && pwd)"
SUITE="todelora.upgrade-check.ios.$$"   # host defaults domain that stands in for the app's preferences
REPORT="$WORK/report.md"
SIM=""
echo "old: $OLD_SHA"; echo "new: $NEW_SHA$DIRTY"; echo "work: $WORK"

report() { echo "$*" >> "$REPORT"; }
fail() {
  echo "FAIL: $*" >&2
  report ""; report "**FAIL**: $*"
  [ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$REPORT" >> "$GITHUB_STEP_SUMMARY"
  exit 1
}
cleanup() {
  defaults delete "$SUITE" >/dev/null 2>&1 || true
  [ -n "$SIM" ] && xcrun simctl shutdown "$SIM" >/dev/null 2>&1 || true
}
trap cleanup EXIT
# Runs a command with a time limit (macOS has no timeout(1)).
limit() { perl -e 'alarm shift; exec @ARGV or die "exec: $!"' "$@"; }

{ echo "# iPhone update over an existing install"; echo
  echo "- old: \`$OLD_SHA\`"; echo "- new: \`$NEW_SHA\`$DIRTY"; echo "- $(xcodebuild -version | tr '\n' ' ')"; } > "$REPORT"

# 1. The old tree, exported (not a worktree: nothing else in the repository changes).
rm -rf "$WORK/old"; mkdir -p "$WORK/old"
git archive "$OLD_SHA" | tar -x -C "$WORK/old"

build_app() { # tree name -> path of the Simulator .app
  ( cd "$1" && xcodegen generate >/dev/null ) || fail "xcodegen ($2)"
  limit 2400 xcodebuild build -project "$1/HeyGenda.xcodeproj" -scheme HeyGenda -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$WORK/dd-$2" CODE_SIGNING_ALLOWED=NO \
      >"$WORK/build-app-$2.log" 2>&1 || { tail -40 "$WORK/build-app-$2.log" >&2; fail "$2 app does not build (build-app-$2.log)"; }
  APP_PATH="$(find "$WORK/dd-$2/Build/Products" -maxdepth 2 -name 'HeyGenda.app' -path '*iphonesimulator*' | head -1)"
  [ -n "$APP_PATH" ] || fail "no $2 Simulator app"
}

# 2. The probe: one source, built once per tree against that tree's HeyGendaKit (same GRDB pin). It opens the folder
#    $UPGRADE_DATA with the AppModel the app uses and the preferences in the defaults domain $UPGRADE_SUITE.
probe_package() { # dir kit
  mkdir -p "$1/Sources/UpgradeProbe"
  cat > "$1/Package.swift" <<EOF
// swift-tools-version:6.0
import PackageDescription
let package = Package(
    name: "UpgradeProbe", platforms: [.macOS(.v14)],
    dependencies: [.package(path: "$2")],
    targets: [.executableTarget(name: "UpgradeProbe",
        dependencies: [.product(name: "HeyGendaKit", package: "HeyGendaKit"), .product(name: "HeyGendaUI", package: "HeyGendaKit")],
        swiftSettings: [.swiftLanguageMode(.v5)])])
EOF
  cat > "$1/Sources/UpgradeProbe/main.swift" <<'EOF'
import Foundation
import HeyGendaKit
import HeyGendaUI

// The app's data folder inside its Simulator container, and its preferences copied into a host defaults domain.
let env = ProcessInfo.processInfo.environment
let root = URL(fileURLWithPath: env["UPGRADE_DATA"]!)
let prefs = UserDefaults(suiteName: env["UPGRADE_SUITE"]!)!
MainActor.assumeIsolated {
    // platform "ios" as in the app (Todo only); demo: no telemetry or network from the probe.
    let environment = BuildEnvironment(name: "dev", fixedAPI: nil, feedbackURL: nil, platform: "ios", demo: true)
    let model = AppModel(root: root, environment: environment, secrets: MemorySecrets(), prefs: prefs)
    if CommandLine.arguments.dropFirst().first == "seed" {
        guard model.tasks.isEmpty else { fatalError("seed: the container already has tasks") }
        Fixtures.seed(model.workspace)
        model.theme = .light; model.firstWeekday = 2; model.use24h = true; model.showBackground = false; model.onboarded = true
        model.reload()
        prefs.synchronize()
        print("seeded \(model.tasks.count) tasks")
        return
    }
    func dump<T: ContractObject>(_ name: String, _ items: [T]) {
        print("\(name) \(items.count)")
        for o in items.sorted(by: { $0.id < $1.id }) { print("  \(JSONValue.object(o.json).text)") }
    }
    print("settings theme=\(model.theme.rawValue) firstWeekday=\(model.firstWeekday) use24h=\(model.use24h) showBackground=\(model.showBackground) onboarded=\(model.onboarded)")
    dump("groups", model.groups); dump("lists", model.lists); dump("tasks", model.tasks); dump("notes", model.notes)
    dump("tags", model.tags); dump("tagLinks", model.tagLinks); dump("events", model.events)
}
EOF
}
build_probe() { # name kit -> $PROBE_PATH
  probe_package "$WORK/probe-$1" "$2"
  cp "$2/Package.resolved" "$WORK/probe-$1/" 2>/dev/null || true
  swift build -c debug --package-path "$WORK/probe-$1" --product UpgradeProbe >"$WORK/build-probe-$1.log" 2>&1 \
    || { tail -30 "$WORK/build-probe-$1.log" >&2; fail "probe ($1) does not build"; }
  PROBE_PATH="$(swift build -c debug --package-path "$WORK/probe-$1" --show-bin-path)/UpgradeProbe"
}

echo "building old app and probe ($OLD)..."
build_app "$WORK/old" old; OLD_APP="$APP_PATH"
build_probe old "$WORK/old/HeyGendaKit"; OLD_PROBE="$PROBE_PATH"
echo "building current app and probe..."
build_app "$REPO" new; NEW_APP="$APP_PATH"
build_probe new "$REPO/HeyGendaKit"; NEW_PROBE="$PROBE_PATH"

# Display names from the built apps (project.yml may set it through a build setting, e.g. $(TODELORA_DISPLAY_NAME)).
display_name() { /usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$1/Info.plist"; }
OLD_NAME="$(display_name "$OLD_APP")"; NEW_NAME="$(display_name "$NEW_APP")"
echo "old app: $OLD_NAME / new app: $NEW_NAME"
[ "$OLD_NAME" = "Hey Genda Dev" ] || echo "note: $OLD is not a pre-rename commit (display name '$OLD_NAME')"
report "- old app \"$OLD_NAME\", new app \"$NEW_NAME\""

# 3. Release identity: where an installed app finds its data (bundle id = data container, data folder, Keychain
#    service, entitlements), from the built apps and the sources of both trees.
bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Info.plist"; }
identity() { # tree app
  echo "bundle-id $(bundle_id "$2")"
  sed -n 's/.*applicationSupportDirectory.*appendingPathComponent("\([^"]*\)").*/data-folder \1/p' "$1/App/HeyGendaApp.swift"
  # The DEV Keychain service: a literal argument (older trees) or the DEV branch of `let service = … : "…"` (D-041).
  kc="$(sed -n 's/.*KeychainSecrets(service: "\([^"]*\)").*/\1/p' "$1/App/HeyGendaApp.swift" | head -1)"
  [ -n "$kc" ] || kc="$(sed -n 's/.*let service = .*: "\([^"]*\)" *$/\1/p' "$1/App/HeyGendaApp.swift" | head -1)"
  [ -n "$kc" ] && echo "keychain-service $kc"
  echo "entitlements $(sed -n 's/^ *CODE_SIGN_ENTITLEMENTS: *//p' "$1/project.yml" | head -1)"
}
identity "$WORK/old" "$OLD_APP" > "$WORK/identity-old.txt"; identity "$REPO" "$NEW_APP" > "$WORK/identity-new.txt"
[ "$(grep -c '^bundle-id \|^data-folder \|^keychain-service ' "$WORK/identity-new.txt")" -eq 3 ] || fail "release identity not found in the current tree"
diff -u "$WORK/identity-old.txt" "$WORK/identity-new.txt" >"$WORK/identity.diff" || { cat "$WORK/identity.diff" >&2; fail "release identity changed: an installed app would not find its data"; }
BID="$(bundle_id "$NEW_APP")"
FOLDER="$(sed -n 's/^data-folder //p' "$WORK/identity-new.txt")"
echo "bundle id $BID, data folder Application Support/$FOLDER"

# 4. A clean simulator.
SIM="$(scripts/ci-simulator.sh)"; [ -n "$SIM" ] || fail "no iPhone simulator"
xcrun simctl shutdown "$SIM" >/dev/null 2>&1 || true
xcrun simctl erase "$SIM" || fail "cannot erase simulator $SIM"
report "- simulator: $(xcrun simctl list devices -j | python3 -c 'import json,sys; u=sys.argv[1]; print(next(d["name"] + " (" + rt.split(".")[-1] + ")" for rt,ds in json.load(sys.stdin)["devices"].items() for d in ds if d["udid"]==u))' "$SIM")"
boot() { limit 600 xcrun simctl bootstatus "$SIM" -b >/dev/null || fail "simulator does not boot"; }
# Shut down, so that the simulator's preferences daemon writes its cache and re-reads the plist on the next boot.
sim_down() { xcrun simctl shutdown "$SIM" || fail "simulator does not shut down"; }
# Starts the app, gives it time to open its data and show My Day, captures the screen and stops the app.
run_app() { # png
  xcrun simctl launch "$SIM" "$BID" >"$1.log" 2>&1 || { cat "$1.log" >&2; fail "app does not start ($1.log)"; }
  pid="$(sed -n "s/^$BID: *//p" "$1.log" | head -1)"   # Simulator apps are host processes
  sleep 15
  [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || fail "app is not running 15 s after start (crash? see $1.log)"
  xcrun simctl io "$SIM" screenshot "$1" >/dev/null 2>&1 || echo "note: no screenshot $1"
  xcrun simctl terminate "$SIM" "$BID" >/dev/null 2>&1 || true
  sleep 2
}
container() { xcrun simctl get_app_container "$SIM" "$BID" data; }

# 5. An existing install: the old app, started once, then data and settings written by the old code into its container.
boot
xcrun simctl install "$SIM" "$OLD_APP" || fail "old app does not install"
run_app "$WORK/0-old-first-start.png"
C="$(container)"; DATA="$C/Library/Application Support/$FOLDER"; PLIST="$C/Library/Preferences/$BID.plist"
echo "container: $C"
[ -f "$DATA/partitions.json" ] || [ -d "$DATA/accounts" ] || ls -R "$C/Library" | head -40
[ -d "$DATA" ] || fail "the old app did not create its data folder"
sim_down

prefs_in() { defaults delete "$SUITE" >/dev/null 2>&1 || true; [ -f "$PLIST" ] && defaults import "$SUITE" "$PLIST" || true; }
prefs_out() { defaults export "$SUITE" "$PLIST" || fail "cannot write the app's preferences"; }
probe() { limit 120 env UPGRADE_DATA="$DATA" UPGRADE_SUITE="$SUITE" "$@"; }
db_counts() { # what is in the databases, independent of the app code
  find "$DATA" -name "*.sqlite" | sort | while IFS= read -r db; do
    echo "db ${db#"$DATA/"}"
    sqlite3 "$db" "PRAGMA integrity_check; SELECT 'records', count(*) FROM records; SELECT 'completions', count(*) FROM completions; SELECT 'blobs', count(*) FROM blobs;" | tr '|' ' '
  done
}
migrations() { find "$DATA" -name "*.sqlite" | sort | while IFS= read -r db; do sqlite3 "$db" "SELECT identifier FROM grdb_migrations" | sort; done; }
files() { ( cd "$DATA" && find . -type f ! -name '*-wal' ! -name '*-shm' ! -name '*-journal' ! -name 'discovery-cache.json' | sort ); }
# Every database's integrity_check line is "ok", and there is at least one database.
all_ok() { awk '/^db /{ getline; n++; if ($0 != "ok") bad = 1 } END { exit (bad || n == 0) }' "$1"; }
same_json() { python3 -I -c 'import json,sys; a,b=(json.load(open(p)) if open(p).read().strip()!="(none)" else None for p in sys.argv[1:]); sys.exit(a!=b)' "$1" "$2"; }

prefs_in
probe "$OLD_PROBE" seed
probe "$OLD_PROBE" > "$WORK/1-old-written.txt"
prefs_out
cp "$PLIST" "$WORK/1-old-written.plist"
db_counts > "$WORK/1-old-written.db.txt"
cp "$DATA/partitions.json" "$WORK/1-old-partitions.json" 2>/dev/null || echo "(none)" > "$WORK/1-old-partitions.json"
grep -q '^tasks [1-9]' "$WORK/1-old-written.txt" || fail "no tasks were written"

boot; run_app "$WORK/2-old-app.png"; sim_down
prefs_in
probe "$OLD_PROBE" > "$WORK/2-old-app.txt"
cmp -s "$WORK/1-old-written.txt" "$WORK/2-old-app.txt" || { diff -u "$WORK/1-old-written.txt" "$WORK/2-old-app.txt" >&2 || true; fail "the old app itself changed the data"; }
db_counts > "$WORK/2-old-app.db.txt"
migrations > "$WORK/2-old-migrations.txt"
files > "$WORK/2-old-files.txt"

# 6. The update: the current app installed over the old one, started, then the current code reads the container.
boot
xcrun simctl install "$SIM" "$NEW_APP" || fail "current app does not install over the old one"
[ "$(container)" = "$C" ] || echo "note: container path changed to $(container) (same bundle id)"
C2="$(container)"; [ -d "$C2/Library/Application Support/$FOLDER" ] || fail "the data folder is gone after installing the current app"
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$(xcrun simctl get_app_container "$SIM" "$BID" app)/Info.plist")" = "$NEW_NAME" ] \
  || fail "the installed app is not the current build"
run_app "$WORK/3-new-app.png"; sim_down
C="$C2"; DATA="$C/Library/Application Support/$FOLDER"; PLIST="$C/Library/Preferences/$BID.plist"
db_counts > "$WORK/3-new-app.db.txt"         # before the current probe touches anything: what the app left
migrations > "$WORK/3-new-migrations.txt"
files > "$WORK/3-new-files.txt"
cp "$PLIST" "$WORK/3-new-app.plist" 2>/dev/null || true
cp "$DATA/partitions.json" "$WORK/3-new-partitions.json" 2>/dev/null || echo "(none)" > "$WORK/3-new-partitions.json"
prefs_in
probe "$NEW_PROBE" > "$WORK/3-new-read.txt"

DIFFS=""
diff -u "$WORK/2-old-app.txt" "$WORK/3-new-read.txt" >"$WORK/diff-data.txt" || DIFFS="$DIFFS data/settings"
diff -u "$WORK/1-old-written.db.txt" "$WORK/3-new-app.db.txt" >"$WORK/diff-db.txt" || DIFFS="$DIFFS database-rows"
same_json "$WORK/1-old-partitions.json" "$WORK/3-new-partitions.json" \
  || { diff -u "$WORK/1-old-partitions.json" "$WORK/3-new-partitions.json" >"$WORK/diff-partitions.txt"; DIFFS="$DIFFS partitions"; }
# Files the old install had must all still be there; files the current build adds are listed only.
comm -23 "$WORK/2-old-files.txt" "$WORK/3-new-files.txt" >"$WORK/diff-files.txt"; [ -s "$WORK/diff-files.txt" ] && DIFFS="$DIFFS files"
comm -13 "$WORK/2-old-files.txt" "$WORK/3-new-files.txt" >"$WORK/new-files.txt"
all_ok "$WORK/3-new-app.db.txt" || DIFFS="$DIFFS integrity"
# The current app opened the database itself: every old migration is still recorded (plus any new one).
comm -23 "$WORK/2-old-migrations.txt" "$WORK/3-new-migrations.txt" | grep -q . && DIFFS="$DIFFS migrations"
[ -s "$WORK/3-new-migrations.txt" ] || DIFFS="$DIFFS migrations"

summary="$(head -1 "$WORK/3-new-read.txt"); $(grep -E '^(groups|lists|tasks|notes|tags|tagLinks|events) ' "$WORK/3-new-read.txt" | tr '\n' ' ')"
{ echo; echo "| check | result |"; echo "| --- | --- |"
  echo "| release identity (bundle id, data folder, Keychain service, entitlements) | unchanged: $(tr '\n' ' ' < "$WORK/identity-new.txt") |"
  echo "| data and settings read by the current code | $summary |"
  echo "| database rows after the current app ran | $(grep -v '^db ' "$WORK/3-new-app.db.txt" | tr '\n' ' ') |"
  echo "| schema migrations, old -> new | $(tr '\n' ' ' < "$WORK/2-old-migrations.txt")-> $(tr '\n' ' ' < "$WORK/3-new-migrations.txt") |"
  echo "| files added by the current build | $(tr '\n' ' ' < "$WORK/new-files.txt") |"
  echo "| differences | ${DIFFS:-none} |"
  echo; echo "Not covered: Keychain items of a signed-in account (the probe uses in-memory secrets), a device install"
  echo "through TestFlight or the App Store, sync state against a server."; } >> "$REPORT"

if [ -n "$DIFFS" ]; then
  for f in diff-data diff-db diff-partitions diff-files; do [ -s "$WORK/$f.txt" ] && { echo "--- $f"; head -60 "$WORK/$f.txt"; } >&2; done
  cat "$WORK/3-new-app.db.txt" "$WORK/3-new-migrations.txt" >&2
  fail "differs after the update:$DIFFS"
fi
[ -n "${GITHUB_STEP_SUMMARY:-}" ] && cat "$REPORT" >> "$GITHUB_STEP_SUMMARY"
echo "PASS: $summary"
echo "      db: $(grep -v '^db ' "$WORK/3-new-app.db.txt" | tr '\n' ' ')"
echo "      release identity unchanged: $(tr '\n' ' ' < "$WORK/identity-new.txt")"
echo "evidence: $WORK (report.md, 1-old-written.txt, 2-old-app.png, 3-new-app.png, 3-new-read.txt)"
