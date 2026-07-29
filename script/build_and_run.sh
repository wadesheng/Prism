#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
SCENARIO=""
APP_NAME="Prism"
BUNDLE_ID="com.wadesheng.Prism"
MIN_SYSTEM_VERSION="26.0"

if [[ "$MODE" == "--scenario" || "$MODE" == "scenario" ]]; then
  SCENARIO="${2:-}"
  case "$SCENARIO" in
    empty|partial|complete|stale|cloud-unavailable|monthly-review)
      ;;
    *)
      echo "usage: $0 --scenario empty|partial|complete|stale|cloud-unavailable|monthly-review" >&2
      exit 2
      ;;
  esac
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
RELEASE_APP_BUNDLE="$DIST_DIR/release/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
ICON="$ROOT_DIR/Distribution/Prism.icns"

stop_existing_app() {
  pkill -x "$APP_NAME" >/dev/null 2>&1 || true
  for _ in {1..50}; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  echo "unable to stop the existing $APP_NAME process" >&2
  exit 1
}

stop_existing_app

if [[ "$MODE" == "--release" || "$MODE" == "release" ]]; then
  rm -rf "$APP_BUNDLE"
  "$ROOT_DIR/script/package_release.sh" --local
  /usr/bin/open -n "$RELEASE_APP_BUNDLE"
  exit 0
fi

rm -rf "$RELEASE_APP_BUNDLE"

swift build
BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
install -m 0755 "$BUILD_BINARY" "$APP_BINARY"
install -m 0644 "$ICON" "$APP_RESOURCES/Prism.icns"

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>Prism.icns</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoads</key>
    <true/>
  </dict>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeConformsTo</key>
      <array><string>public.data</string></array>
      <key>UTTypeDescription</key>
      <string>Prism Encrypted Ledger Backup</string>
      <key>UTTypeIdentifier</key>
      <string>com.wadesheng.prism.backup</string>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array><string>prismbackup</string></array>
        <key>public.mime-type</key>
        <string>application/vnd.wadesheng.prism.backup</string>
      </dict>
    </dict>
  </array>
</dict>
</plist>
PLIST

open_app() {
  if [[ "$MODE" == "--seed-analysis" || "$MODE" == "seed-analysis" ]]; then
    /usr/bin/open -n \
      --env "PRISM_LOAD_COMPLETE_ANALYSIS_FIXTURE=1" \
      "$APP_BUNDLE"
  elif [[ -n "$SCENARIO" ]]; then
    if [[ "$SCENARIO" == "empty" ]]; then
      /usr/bin/open -n \
        --env "PRISM_RELEASE_SCENARIO=$SCENARIO" \
        "$APP_BUNDLE" \
        --args -onboardingCompleted NO
    else
      /usr/bin/open -n \
        --env "PRISM_RELEASE_SCENARIO=$SCENARIO" \
        "$APP_BUNDLE"
    fi
  else
    /usr/bin/open -n "$APP_BUNDLE"
  fi
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    [[ "$(pgrep -x "$APP_NAME" | wc -l | tr -d ' ')" == "1" ]]
    [[ ! -d "$RELEASE_APP_BUNDLE" ]]
    [[ -f "$APP_RESOURCES/Prism.icns" ]]
    ;;
  --seed-analysis|seed-analysis)
    open_app
    sleep 1
    [[ "$(pgrep -x "$APP_NAME" | wc -l | tr -d ' ')" == "1" ]]
    ;;
  --scenario|scenario)
    open_app
    sleep 1
    [[ "$(pgrep -x "$APP_NAME" | wc -l | tr -d ' ')" == "1" ]]
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--seed-analysis|--scenario empty|partial|complete|stale|cloud-unavailable|monthly-review|--release]" >&2
    exit 2
    ;;
esac
