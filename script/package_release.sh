#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "release packaging failed: $*" >&2
  exit 1
}

USAGE="usage: $0 --local | --sign IDENTITY PROVISIONING_PROFILE | --notarize IDENTITY PROVISIONING_PROFILE NOTARY_PROFILE"
[[ $# -ge 1 ]] || fail "$USAGE"
MODE="$1"
SIGNING_IDENTITY="-"
PROVISIONING_PROFILE=""
NOTARY_PROFILE=""
case "$MODE" in
  --local)
    [[ $# -eq 1 ]] || fail "--local accepts no additional arguments"
    ;;
  --sign)
    [[ $# -eq 3 ]] || fail "--sign requires a Developer ID Application identity and provisioning profile"
    SIGNING_IDENTITY="$2"
    PROVISIONING_PROFILE="$3"
    ;;
  --notarize)
    [[ $# -eq 4 ]] || fail "--notarize requires an identity, provisioning profile, and Keychain profile"
    SIGNING_IDENTITY="$2"
    PROVISIONING_PROFILE="$3"
    NOTARY_PROFILE="$4"
    [[ -n "$NOTARY_PROFILE" ]] || fail "Keychain profile must not be empty"
    ;;
  *)
    fail "$USAGE"
    ;;
esac

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFO_PLIST="$ROOT_DIR/Distribution/Info.plist"
ENTITLEMENTS="$ROOT_DIR/Distribution/Prism.entitlements"
ICON="$ROOT_DIR/Distribution/Prism.icns"
VERIFY_SCRIPT="$ROOT_DIR/script/verify_release_bundle.sh"
RELEASE_DIR="$ROOT_DIR/dist/release"
BUILD_SCRATCH="$ROOT_DIR/.build-distribution"
APP_BUNDLE="$RELEASE_DIR/Prism.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"

for command_name in swift codesign ditto security; do
  command -v "$command_name" >/dev/null || fail "$command_name is required"
done
for required_file in "$INFO_PLIST" "$ENTITLEMENTS" "$ICON" "$VERIFY_SCRIPT"; do
  [[ -f "$required_file" ]] || fail "missing required input: $required_file"
done
SHORT_VERSION="$(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleShortVersionString' "$INFO_PLIST" 2>/dev/null)" \
  || fail "Info.plist is missing CFBundleShortVersionString"
BUILD_VERSION="$(/usr/libexec/PlistBuddy \
  -c 'Print :CFBundleVersion' "$INFO_PLIST" 2>/dev/null)" \
  || fail "Info.plist is missing CFBundleVersion"
[[ "$SHORT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] \
  || fail "CFBundleShortVersionString is malformed: $SHORT_VERSION"
[[ "$BUILD_VERSION" =~ ^[1-9][0-9]*$ ]] \
  || fail "CFBundleVersion must be a positive integer: $BUILD_VERSION"
ARCHIVE="$RELEASE_DIR/Prism-$SHORT_VERSION-$BUILD_VERSION.zip"

validate_distribution_identity() {
  [[ "$SIGNING_IDENTITY" == "Developer ID Application:"* ]] \
    || fail "identity must begin with 'Developer ID Application:'"
  /usr/bin/security find-identity -p codesigning -v 2>/dev/null \
    | grep -Fq "\"$SIGNING_IDENTITY\"" \
    || fail "Developer ID identity is not available in the current Keychain"
}

prepare_provisioning_profile() {
  [[ -f "$PROVISIONING_PROFILE" ]] \
    || fail "Developer ID provisioning profile is missing: $PROVISIONING_PROFILE"
  PROFILE_WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/prism-profile.XXXXXX")"
  PROFILE_PLIST="$PROFILE_WORK_DIR/profile.plist"
  SIGNING_ENTITLEMENTS="$PROFILE_WORK_DIR/Prism.entitlements"
  /usr/bin/security cms -D -i "$PROVISIONING_PROFILE" -o "$PROFILE_PLIST" \
    || fail "unable to decode Developer ID provisioning profile"

  local profile_app_id profile_team_id provisions_all_devices expiration_date now_utc platform_xml
  profile_app_id="$(/usr/libexec/PlistBuddy \
    -c 'Print :Entitlements:com.apple.application-identifier' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "profile does not authorize com.apple.application-identifier"
  profile_team_id="$(/usr/libexec/PlistBuddy \
    -c 'Print :Entitlements:com.apple.developer.team-identifier' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "profile does not authorize com.apple.developer.team-identifier"
  provisions_all_devices="$(/usr/libexec/PlistBuddy \
    -c 'Print :ProvisionsAllDevices' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "profile is not a Developer ID distribution profile"
  expiration_date="$(/usr/bin/plutil -extract ExpirationDate raw -o - \
    "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "profile is missing ExpirationDate"
  now_utc="$(LC_ALL=C /bin/date -u '+%Y-%m-%dT%H:%M:%SZ')"
  platform_xml="$(/usr/bin/plutil -extract Platform xml1 -o - \
    "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "profile is missing Platform"
  [[ "$profile_app_id" == *.com.wadesheng.Prism ]] \
    || fail "profile application identifier must target com.wadesheng.Prism"
  [[ -n "$profile_team_id" ]] || fail "profile team identifier is empty"
  [[ "$provisions_all_devices" == "true" ]] \
    || fail "profile must provision all devices for Developer ID distribution"
  [[ "$expiration_date" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
    || fail "profile ExpirationDate is malformed"
  [[ "$expiration_date" > "$now_utc" ]] || fail "Developer ID provisioning profile is expired"
  grep -Eq '<string>(OSX|macOS)</string>' <<<"$platform_xml" \
    || fail "profile Platform must include macOS"

  /usr/bin/plutil -create xml1 "$SIGNING_ENTITLEMENTS"
  /usr/libexec/PlistBuddy -c \
    "Add :com.apple.application-identifier string $profile_app_id" "$SIGNING_ENTITLEMENTS"
  /usr/libexec/PlistBuddy -c \
    "Add :com.apple.developer.team-identifier string $profile_team_id" "$SIGNING_ENTITLEMENTS"
}

verify_distribution_signature() {
  local details
  details="$(/usr/bin/codesign -dvvv "$APP_BUNDLE" 2>&1)"
  grep -Fq "Authority=$SIGNING_IDENTITY" <<<"$details" \
    || fail "signed app authority does not match the requested identity"
  grep -Eq '^Timestamp=.+' <<<"$details" \
    || fail "signed app is missing a secure timestamp"
}

archive_app() {
  rm -f "$ARCHIVE"
  /usr/bin/ditto -c -k --norsrc --noextattr --noqtn --noacl --keepParent "$APP_BUNDLE" "$ARCHIVE"
  [[ -s "$ARCHIVE" ]] || fail "release archive was not created"
}

PROFILE_WORK_DIR=""
trap '[[ -z "$PROFILE_WORK_DIR" ]] || rm -rf "$PROFILE_WORK_DIR"' EXIT
if [[ "$MODE" != "--local" ]]; then
  validate_distribution_identity
  prepare_provisioning_profile
fi

cd "$ROOT_DIR"
SWIFT_BUILD_ARGUMENTS=(-c release --arch arm64)
if [[ "$MODE" == "--local" ]]; then
  BUILD_SCRATCH="$ROOT_DIR/.build-distribution-local"
  SWIFT_BUILD_ARGUMENTS+=(-Xswiftc -DPRISM_LOCAL_PERSONAL_RELEASE)
else
  SWIFT_BUILD_ARGUMENTS+=(-Xswiftc -DPRISM_DISTRIBUTION_RELEASE)
fi
swift build "${SWIFT_BUILD_ARGUMENTS[@]}" --scratch-path "$BUILD_SCRATCH"
BUILD_BINARY="$(swift build "${SWIFT_BUILD_ARGUMENTS[@]}" \
  --scratch-path "$BUILD_SCRATCH" --show-bin-path)/Prism"
[[ -f "$BUILD_BINARY" && -x "$BUILD_BINARY" ]] || fail "missing Release executable"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
install -m 0755 "$BUILD_BINARY" "$APP_MACOS/Prism"
install -m 0644 "$INFO_PLIST" "$APP_CONTENTS/Info.plist"
install -m 0644 "$ICON" "$APP_RESOURCES/Prism.icns"

if [[ "$MODE" == "--local" ]]; then
  /usr/bin/codesign --force --sign - --options runtime \
    --entitlements "$ENTITLEMENTS" "$APP_BUNDLE"
  "$VERIFY_SCRIPT" --local "$APP_BUNDLE"
else
  install -m 0644 "$PROVISIONING_PROFILE" "$APP_CONTENTS/embedded.provisionprofile"
  /usr/bin/codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp \
    --entitlements "$SIGNING_ENTITLEMENTS" "$APP_BUNDLE"
  "$VERIFY_SCRIPT" --signed "$APP_BUNDLE"
  verify_distribution_signature
fi
archive_app

if [[ "$MODE" == "--notarize" ]]; then
  /usr/bin/xcrun notarytool submit "$ARCHIVE" \
    --keychain-profile "$NOTARY_PROFILE" --wait
  /usr/bin/xcrun stapler staple "$APP_BUNDLE"
  /usr/bin/xcrun stapler validate "$APP_BUNDLE"
  "$VERIFY_SCRIPT" --distribution "$APP_BUNDLE"
  archive_app
fi

echo "Release app ($MODE): $APP_BUNDLE"
echo "Release archive: $ARCHIVE"
