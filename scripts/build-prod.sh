#!/bin/sh
# Production iPhone app (D-041, AL1-SPEC-0022 "Native"): scheme HeyGenda-Prod, configuration Release-prod.
#   PROD_BUNDLE_ID=<the owner's bundle identifier> scripts/build-prod.sh
# Builds for the iOS Simulator without signing (verification only) and runs scripts/check-environment.sh prod on the
# app: only the prod discovery signer prod-2026-1 and config/config2.todelora.com, no Dev endpoint. The production
# bundle identifier is the owner's decision (AL1-SPEC-0028 R06): no default; the build refuses to run without it.
# A device archive needs the owner's signing team and is the owner's step, like publishing (D-024); see
# docs/DEV-SETUP.md "Production build (D-041)". Nothing is signed, uploaded or submitted here.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${PROD_BUNDLE_ID:-}" ]; then
  echo "PROD_BUNDLE_ID is required: the owner chooses the production bundle identifier (AL1-SPEC-0028 R06). There is no default." >&2
  exit 2
fi
if ! printf '%s' "$PROD_BUNDLE_ID" | grep -Eq '^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$' || [ "$PROD_BUNDLE_ID" = com.alondra1.ios.dev ]; then
  echo "PROD_BUNDLE_ID '$PROD_BUNDLE_ID' is not a reverse-DNS identifier distinct from the DEV app's" >&2; exit 2
fi
command -v xcodegen >/dev/null && xcodegen generate >/dev/null
DD="${DERIVED_DATA:-build/prod-dd}"
# TODELORA_PROD on the command line reaches every target, the HeyGendaKit package included (a target-level setting
# does not reach Swift packages): only then does the kit carry the prod signer and sources.
xcodebuild build -project HeyGenda.xcodeproj -scheme HeyGenda-Prod -configuration Release-prod \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath "$DD" CODE_SIGNING_ALLOWED=NO \
  PROD_BUNDLE_ID="$PROD_BUNDLE_ID" 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) TODELORA_PROD'
APP="$DD/Build/Products/Release-prod-iphonesimulator/HeyGenda.app"
[ -d "$APP" ] || { echo "No app at $APP" >&2; exit 1; }
scripts/check-environment.sh "$APP" prod
