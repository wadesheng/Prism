#!/usr/bin/env bash
set -euo pipefail

fail() {
  echo "release bundle verification failed: $*" >&2
  exit 1
}

[[ $# -eq 2 ]] || fail "usage: $0 [--local|--signed|--distribution] APP_PATH"
MODE="$1"
APP_PATH="$2"
case "$MODE" in
  --local|--signed|--distribution) ;;
  *) fail "usage: $0 [--local|--signed|--distribution] APP_PATH" ;;
esac

[[ "$APP_PATH" == *.app ]] || fail "artifact must be an app bundle"
[[ -d "$APP_PATH/Contents" ]] || fail "missing Contents directory"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INFO_PLIST="$APP_PATH/Contents/Info.plist"
CANONICAL_INFO_PLIST="$ROOT_DIR/Distribution/Info.plist"
[[ -f "$INFO_PLIST" ]] || fail "missing Info.plist"
[[ -f "$CANONICAL_INFO_PLIST" ]] || fail "missing canonical Info.plist"
cmp -s "$INFO_PLIST" "$CANONICAL_INFO_PLIST" \
  || fail "Info.plist must match the reviewed canonical metadata"

canonical_plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$CANONICAL_INFO_PLIST" 2>/dev/null \
    || fail "canonical Info.plist is missing $1"
}

plist_value() {
  /usr/libexec/PlistBuddy -c "Print :$1" "$INFO_PLIST" 2>/dev/null \
    || fail "missing Info.plist key $1"
}

assert_plist() {
  local key="$1"
  local expected="$2"
  local actual
  actual="$(plist_value "$key")"
  [[ "$actual" == "$expected" ]] \
    || fail "$key must be '$expected', found '$actual'"
}

EXPECTED_SHORT_VERSION="$(canonical_plist_value CFBundleShortVersionString)"
EXPECTED_BUILD_VERSION="$(canonical_plist_value CFBundleVersion)"
[[ "$EXPECTED_SHORT_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z]+([.-][0-9A-Za-z]+)*)?$ ]] \
  || fail "canonical CFBundleShortVersionString is malformed: $EXPECTED_SHORT_VERSION"
[[ "$EXPECTED_BUILD_VERSION" =~ ^[1-9][0-9]*$ ]] \
  || fail "canonical CFBundleVersion must be a positive integer: $EXPECTED_BUILD_VERSION"

assert_plist CFBundleIdentifier com.wadesheng.Prism
assert_plist CFBundleShortVersionString "$EXPECTED_SHORT_VERSION"
assert_plist CFBundleVersion "$EXPECTED_BUILD_VERSION"
assert_plist LSMinimumSystemVersion 26.0
assert_plist LSApplicationCategoryType public.app-category.finance
assert_plist CFBundlePackageType APPL
assert_plist CFBundleIconFile Prism.icns

EXECUTABLE_NAME="$(plist_value CFBundleExecutable)"
[[ "$EXECUTABLE_NAME" == "Prism" ]] || fail "unexpected executable name"
EXECUTABLE="$APP_PATH/Contents/MacOS/$EXECUTABLE_NAME"
ICON="$APP_PATH/Contents/Resources/Prism.icns"
CANONICAL_ICON="$ROOT_DIR/Distribution/Prism.icns"
[[ -f "$EXECUTABLE" && -x "$EXECUTABLE" ]] || fail "missing executable"
[[ -f "$ICON" ]] || fail "missing Prism.icns"
cmp -s "$ICON" "$CANONICAL_ICON" || fail "icon must match the reviewed canonical artwork"

if /usr/bin/nm -u "$EXECUTABLE" 2>/dev/null \
  | grep -Eq '(_SecItem(Add|CopyMatching|Delete|Update)|_kSecUseDataProtectionKeychain)'; then
  fail "runtime executable must not contain Keychain item access"
fi

ARCHITECTURES="$(/usr/bin/lipo -archs "$EXECUTABLE" 2>/dev/null)" \
  || fail "unable to inspect executable architectures"
[[ "$ARCHITECTURES" == "arm64" ]] \
  || fail "executable must contain only arm64, found: $ARCHITECTURES"

ICON_WIDTH="$(sips -g pixelWidth "$ICON" 2>/dev/null | awk '/pixelWidth:/ {print $2}')"
ICON_HEIGHT="$(sips -g pixelHeight "$ICON" 2>/dev/null | awk '/pixelHeight:/ {print $2}')"
[[ "$ICON_WIDTH" == "1024" && "$ICON_HEIGHT" == "1024" ]] \
  || fail "icon must expose a 1024x1024 representation"

if find "$APP_PATH" -type l -print -quit | grep -q .; then
  fail "symbolic links are not permitted in the release bundle"
fi
if find "$APP_PATH" ! -type f ! -type d ! -type l -print -quit | grep -q .; then
  fail "only regular files and directories are permitted in the release bundle"
fi

case "$MODE" in
  --local)
    EXPECTED_FILES=$'Contents/Info.plist\nContents/MacOS/Prism\nContents/Resources/Prism.icns\nContents/_CodeSignature/CodeResources'
    ;;
  --signed)
    EXPECTED_FILES=$'Contents/Info.plist\nContents/MacOS/Prism\nContents/Resources/Prism.icns\nContents/_CodeSignature/CodeResources\nContents/embedded.provisionprofile'
    ;;
  --distribution)
    EXPECTED_FILES=$'Contents/CodeResources\nContents/Info.plist\nContents/MacOS/Prism\nContents/Resources/Prism.icns\nContents/_CodeSignature/CodeResources\nContents/embedded.provisionprofile'
    ;;
esac
ACTUAL_FILES="$(find "$APP_PATH" -type f -print \
  | sed "s#^$APP_PATH/##" | LC_ALL=C sort)"
[[ "$ACTUAL_FILES" == "$EXPECTED_FILES" ]] \
  || fail "bundle contains missing or unexpected files"

EXPECTED_DIRECTORIES=$'Contents\nContents/MacOS\nContents/Resources\nContents/_CodeSignature'
ACTUAL_DIRECTORIES="$(find "$APP_PATH" -mindepth 1 -type d -print \
  | sed "s#^$APP_PATH/##" | LC_ALL=C sort)"
[[ "$ACTUAL_DIRECTORIES" == "$EXPECTED_DIRECTORIES" ]] \
  || fail "bundle contains missing or unexpected directories"

while IFS= read -r -d '' node; do
  MODE_BITS="$(stat -f '%Lp' "$node")"
  (( (8#$MODE_BITS & 8#022) == 0 )) \
    || fail "bundle item must not be group/world writable: ${node#"$APP_PATH"/}"
done < <(find "$APP_PATH" -print0)

/usr/bin/codesign --verify --strict --deep --verbose=2 "$APP_PATH" >/dev/null 2>&1 \
  || fail "strict code signature verification failed"

SIGNING_DETAILS="$(/usr/bin/codesign -dvvv "$APP_PATH" 2>&1)"
grep -Eq 'flags=0x[0-9a-f]+\([^)]*runtime[^)]*\)' <<<"$SIGNING_DETAILS" \
  || fail "Hardened Runtime is not enabled"

VERIFY_WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/prism-verify.XXXXXX")"
trap 'rm -rf "$VERIFY_WORK_DIR"' EXIT
SIGNED_ENTITLEMENTS="$VERIFY_WORK_DIR/signed-entitlements.plist"
/usr/bin/codesign -d --entitlements "$SIGNED_ENTITLEMENTS" --xml "$APP_PATH" \
  >/dev/null 2>&1 \
  || fail "unable to inspect signed entitlements"
/usr/bin/plutil -lint "$SIGNED_ENTITLEMENTS" >/dev/null \
  || fail "signed entitlements are not a valid plist"
ENTITLEMENT_KEY_COUNT="$(awk '{count += gsub(/<key>/, "")} END {print count + 0}' \
  "$SIGNED_ENTITLEMENTS")"

if [[ "$MODE" == "--local" ]]; then
  [[ "$ENTITLEMENT_KEY_COUNT" == "0" ]] \
    || fail "local app must have an empty entitlement dictionary"
else
  [[ "$ENTITLEMENT_KEY_COUNT" == "2" ]] \
    || fail "signed app must have exactly the application and team identifiers"
  APPLICATION_IDENTIFIER="$(/usr/libexec/PlistBuddy \
    -c 'Print :com.apple.application-identifier' "$SIGNED_ENTITLEMENTS" 2>/dev/null)" \
    || fail "signed app is missing com.apple.application-identifier"
  TEAM_IDENTIFIER="$(/usr/libexec/PlistBuddy \
    -c 'Print :com.apple.developer.team-identifier' "$SIGNED_ENTITLEMENTS" 2>/dev/null)" \
    || fail "signed app is missing com.apple.developer.team-identifier"
  [[ "$APPLICATION_IDENTIFIER" == *.com.wadesheng.Prism ]] \
    || fail "signed application identifier does not target com.wadesheng.Prism"
  [[ -n "$TEAM_IDENTIFIER" ]] || fail "signed team identifier is empty"
  grep -Fq "TeamIdentifier=$TEAM_IDENTIFIER" <<<"$SIGNING_DETAILS" \
    || fail "code signature team identifier does not match entitlements"

  EMBEDDED_PROFILE="$APP_PATH/Contents/embedded.provisionprofile"
  PROFILE_PLIST="$VERIFY_WORK_DIR/profile.plist"
  /usr/bin/security cms -D -i "$EMBEDDED_PROFILE" -o "$PROFILE_PLIST" \
    || fail "unable to decode embedded Developer ID provisioning profile"
  PROFILE_APPLICATION_IDENTIFIER="$(/usr/libexec/PlistBuddy \
    -c 'Print :Entitlements:com.apple.application-identifier' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "embedded profile does not authorize application identifier"
  PROFILE_TEAM_IDENTIFIER="$(/usr/libexec/PlistBuddy \
    -c 'Print :Entitlements:com.apple.developer.team-identifier' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "embedded profile does not authorize team identifier"
  PROFILE_ALL_DEVICES="$(/usr/libexec/PlistBuddy \
    -c 'Print :ProvisionsAllDevices' "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "embedded profile is not a Developer ID profile"
  PROFILE_EXPIRATION="$(/usr/bin/plutil -extract ExpirationDate raw -o - \
    "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "embedded profile is missing ExpirationDate"
  NOW_UTC="$(LC_ALL=C /bin/date -u '+%Y-%m-%dT%H:%M:%SZ')"
  PROFILE_PLATFORM_XML="$(/usr/bin/plutil -extract Platform xml1 -o - \
    "$PROFILE_PLIST" 2>/dev/null)" \
    || fail "embedded profile is missing Platform"
  [[ "$PROFILE_APPLICATION_IDENTIFIER" == "$APPLICATION_IDENTIFIER" ]] \
    || fail "embedded profile application identifier does not match signature"
  [[ "$PROFILE_TEAM_IDENTIFIER" == "$TEAM_IDENTIFIER" ]] \
    || fail "embedded profile team identifier does not match signature"
  [[ "$PROFILE_ALL_DEVICES" == "true" ]] \
    || fail "embedded profile must provision all devices"
  [[ "$PROFILE_EXPIRATION" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
    || fail "embedded profile ExpirationDate is malformed"
  [[ "$PROFILE_EXPIRATION" > "$NOW_UTC" ]] \
    || fail "embedded Developer ID provisioning profile is expired"
  grep -Eq '<string>(OSX|macOS)</string>' <<<"$PROFILE_PLATFORM_XML" \
    || fail "embedded profile Platform must include macOS"

  SIGNING_CERTIFICATE_PREFIX="$VERIFY_WORK_DIR/signing-certificate-"
  /usr/bin/codesign -d --extract-certificates="$SIGNING_CERTIFICATE_PREFIX" \
    "$APP_PATH" >/dev/null 2>&1 \
    || fail "unable to extract signing certificate chain"
  SIGNING_LEAF_CERTIFICATE="${SIGNING_CERTIFICATE_PREFIX}0"
  [[ -s "$SIGNING_LEAF_CERTIFICATE" ]] || fail "signing leaf certificate is missing"
  PROFILE_CERTIFICATES_XML="$VERIFY_WORK_DIR/profile-certificates.plist"
  /usr/bin/plutil -extract DeveloperCertificates xml1 \
    -o "$PROFILE_CERTIFICATES_XML" "$PROFILE_PLIST" \
    || fail "embedded profile has no DeveloperCertificates"
  PROFILE_CERTIFICATE_COUNT="$(grep -c '<data>' "$PROFILE_CERTIFICATES_XML" || true)"
  [[ "$PROFILE_CERTIFICATE_COUNT" -gt 0 ]] \
    || fail "embedded profile has an empty DeveloperCertificates list"
  SIGNING_CERTIFICATE_AUTHORIZED=false
  for ((certificate_index = 0; certificate_index < PROFILE_CERTIFICATE_COUNT; certificate_index++)); do
    PROFILE_CERTIFICATE="$VERIFY_WORK_DIR/profile-certificate-$certificate_index.der"
    /usr/bin/plutil -extract "DeveloperCertificates.$certificate_index" raw -o - \
      "$PROFILE_PLIST" | /usr/bin/base64 -D >"$PROFILE_CERTIFICATE" \
      || fail "unable to decode a profile DeveloperCertificate"
    if cmp -s "$SIGNING_LEAF_CERTIFICATE" "$PROFILE_CERTIFICATE"; then
      SIGNING_CERTIFICATE_AUTHORIZED=true
      break
    fi
  done
  [[ "$SIGNING_CERTIFICATE_AUTHORIZED" == "true" ]] \
    || fail "signing leaf certificate is not authorized by the embedded profile"
fi

if [[ "$MODE" != "--local" ]]; then
  grep -q '^Authority=Developer ID Application:' <<<"$SIGNING_DETAILS" \
    || fail "Developer ID Application authority is required"
  grep -Eq '^Timestamp=.+' <<<"$SIGNING_DETAILS" \
    || fail "secure signing timestamp is required"
fi

if [[ "$MODE" == "--distribution" ]]; then
  /usr/bin/xcrun stapler validate "$APP_PATH" >/dev/null \
    || fail "stapled notarization ticket is required"
  /usr/sbin/spctl -a -vv --type execute "$APP_PATH" >/dev/null 2>&1 \
    || fail "Gatekeeper rejected the app"
fi

echo "release bundle verification passed ($MODE): $APP_PATH"
