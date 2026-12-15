#!/bin/sh
# Build validation (like Android OPS-ENV-01 / scripts/check-environment.sh): an app bundle of one environment must not
# contain the other environment's discovery or API endpoints.
#   dev  (default): no production endpoint; the Dev discovery source is present.
#   prod (D-041):   no Dev endpoint or Dev signer key; config/config2.todelora.com and the prod-2026-1 public key present;
#                   Info.plist says HeyGendaEnvironment=prod and the bundle identifier is not the DEV app's.
# Usage: scripts/check-environment.sh "build/Todelora Dev.app" [dev]
#        scripts/check-environment.sh build/Todelora.app prod
# The binary is found from CFBundleExecutable: the same script (copied from todelora/macos) reads Mac and iOS bundles.
set -eu
APP="$1"; ENV="${2:-dev}"
PLIST="$APP/Info.plist"; [ -f "$APP/Contents/Info.plist" ] && PLIST="$APP/Contents/Info.plist"
EXE="$(/usr/libexec/PlistBuddy -c "Print :CFBundleExecutable" "$PLIST")"
BIN="$APP/Contents/MacOS/$EXE"; [ -f "$BIN" ] || BIN="$APP/$EXE"
[ -f "$BIN" ] || { echo "No executable in $APP" >&2; exit 1; }
STRINGS="$(mktemp)"; trap 'rm -f "$STRINGS"' EXIT
strings -a "$BIN" > "$STRINGS"
case "$ENV" in
  dev)
    if grep -rIl -E 'config2?\.(heygenda|todelora)\.com|(^|[^.a-z0-9-])api\.(heygenda|todelora)\.com|-api\.(heygenda|todelora)\.com' "$APP" >/dev/null 2>&1 || \
       grep -E 'config2?\.(heygenda|todelora)\.com|https://([a-z0-9-]+-)?api\.(heygenda|todelora)\.com|qkswcVQ7qIKddpFhr/IMJ4kDwev5ZxByITr0Gh7UbSE=' "$STRINGS" >/dev/null; then
      echo "Production endpoint found in a DEV build" >&2; exit 1
    fi
    grep -q 'config.todelora.dev' "$STRINGS" || { echo "Dev discovery source missing" >&2; exit 1; }
    echo "Environment check passed: dev only" ;;
  prod)
    DEV_HOSTS='config2?\.todelora\.dev|config2?\.heygenda\.dev|config2?\.alondra1\.dev'
    DEV_HOSTS="$DEV_HOSTS"'|https://([a-z0-9-]+-)?api\.todelora\.dev|https://([a-z0-9-]+-)?api\.heygenda\.dev|https://([a-z0-9-]+-)?api\.alondra1\.dev'
    DEV_HOSTS="$DEV_HOSTS"'|9866fABqc4F5q2wLZ2WgMZ0KF5AUZwXepQo5KYqGCSw='
    if grep -rIl -E "$DEV_HOSTS" "$APP" >/dev/null 2>&1 || grep -E "$DEV_HOSTS" "$STRINGS" >/dev/null; then
      echo "Dev endpoint or Dev signer found in a PROD build:" >&2
      { grep -rIhoE "$DEV_HOSTS" "$APP" 2>/dev/null || true; grep -oE "$DEV_HOSTS" "$STRINGS" || true; } | sort -u >&2; exit 1
    fi
    for need in 'https://config.todelora.com/manifest.json' 'https://config2.todelora.com/manifest.json' 'qkswcVQ7qIKddpFhr/IMJ4kDwev5ZxByITr0Gh7UbSE='; do
      # (Key ids such as prod-2026-1 are short Swift strings stored inline, so the check matches the public key.)
      grep -qF "$need" "$STRINGS" || { echo "PROD build lacks $need (built without TODELORA_PROD?)" >&2; exit 1; }
    done
    [ "$(/usr/libexec/PlistBuddy -c "Print :HeyGendaEnvironment" "$PLIST")" = prod ] || { echo "Info.plist HeyGendaEnvironment is not prod" >&2; exit 1; }
    ID="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$PLIST")"
    case "$ID" in ''|*.dev|com.alondra1.mac.dev|com.alondra1.ios.dev) echo "PROD build has the bundle identifier '$ID'" >&2; exit 1 ;; esac
    echo "Environment check passed: prod only ($ID)" ;;
  *) echo "environment must be dev or prod" >&2; exit 2 ;;
esac
