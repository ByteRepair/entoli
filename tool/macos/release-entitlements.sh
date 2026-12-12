#!/usr/bin/env bash
# The entitlements a release is signed with, written to <output.plist>:
# Release.entitlements, the iCloud ones, and the ids of the provisioning
# profile that permits them. macOS kills an app at launch whose profile does
# not permit its entitlements or name the certificate that signed it, and
# nothing before that says so: such a profile is refused here.
#   tool/macos/release-entitlements.sh <profile> <identity> <output.plist>
set -euo pipefail

usage="usage: release-entitlements.sh <profile> <identity> <output.plist>"
profile="${1:?"$usage"}"
identity="${2:?"$usage"}"
output="${3:?"$usage"}"
runner="$(cd "$(dirname "$0")" && pwd)/../../macos/Runner"
app_id="$(sed -n 's/^APP_ID = //p' "$runner/Configs/AppInfo.xcconfig")"

fail() { echo "[entitlements] $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "$2" "$1"; }

# iCloud.entitlements with $(APP_ID) filled in, which Xcode would do but this
# signing, outside it, does not.
icloud="$(mktemp)"
decoded="$(mktemp)"
trap 'rm -f "$decoded" "$icloud"' EXIT
sed "s/\$(APP_ID)/$app_id/g" "$runner/iCloud.entitlements" >"$icloud"
security cms -D -i "$profile" -o "$decoded" || fail "$profile is not a provisioning profile"

granted() { plist "$decoded" "Print :Entitlements:$1" || fail "the profile has no $1"; }

# Whether the profile grants <key> the value iCloud.entitlements asks for.
permits() {
  local asked
  asked="$(plist "$icloud" "Print :$1${2:-}")"
  grep -qE "^ *$asked\$" <<<"$(granted "$1")" || fail "the profile does not permit $1 $asked"
}

# The SHA-1 of each certificate the profile names.
certificates() {
  local i=0 der
  while der="$(plutil -extract "DeveloperCertificates.$i" raw -o - "$decoded" 2>/dev/null)"; do
    base64 -D <<<"$der" | shasum | awk '{print toupper($1)}'
    i=$((i + 1))
  done
}

permits com.apple.developer.aps-environment
permits com.apple.developer.icloud-container-identifiers :0
[[ "$(granted com.apple.application-identifier)" == *."$app_id" ]] \
  || fail "the profile is not for $app_id"

# By its hash, which an identity given by name is looked up for.
signer="$(security find-identity -v -p codesigning | grep -F "$identity" | awk '{print $2; exit}')" \
  || fail "no signing identity $identity"
grep -qF "$signer" <<<"$(certificates)" || fail "the profile is not for the certificate of $identity"

cp "$runner/Release.entitlements" "$output"
plist "$output" "Merge $icloud" >/dev/null
for id in com.apple.application-identifier com.apple.developer.team-identifier; do
  plist "$output" "Add :$id string $(granted "$id")"
done
plutil -lint -s "$output"
