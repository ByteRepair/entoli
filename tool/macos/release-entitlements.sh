#!/usr/bin/env bash
# The entitlements a release is signed with, written to <output.plist>:
# Release.entitlements, the iCloud ones, and the ids of the provisioning
# profile that permits them. macOS kills an app at launch for an entitlement
# its profile does not permit, so one that lacks any is refused here.
#   tool/macos/release-entitlements.sh <profile> <output.plist>
set -euo pipefail

usage="usage: release-entitlements.sh <profile> <output.plist>"
profile="${1:?"$usage"}"
output="${2:?"$usage"}"
runner="$(cd "$(dirname "$0")" && pwd)/../../macos/Runner"

fail() { echo "[entitlements] $*" >&2; exit 1; }
plist() { /usr/libexec/PlistBuddy -c "$2" "$1" 2>/dev/null; }

decoded="$(mktemp)"
trap 'rm -f "$decoded"' EXIT
security cms -D -i "$profile" -o "$decoded" || fail "$profile is not a provisioning profile"

# Whether the profile holds <key> as a line matching <pattern>, whole.
permits() {
  local value
  value="$(plist "$decoded" "Print :Entitlements:$1")" || true
  grep -qE "^ *$2\$" <<<"$value" || fail "the profile does not permit $1 $2"
}
permits com.apple.application-identifier '[A-Z0-9]+\.io\.byterepair\.entoli'
permits com.apple.developer.aps-environment production
permits com.apple.developer.icloud-container-identifiers 'iCloud\.io\.byterepair\.entoli'

cp "$runner/Release.entitlements" "$output"
plist "$output" "Merge $runner/iCloud.entitlements" >/dev/null
for id in com.apple.application-identifier com.apple.developer.team-identifier; do
  value="$(plist "$decoded" "Print :Entitlements:$id")" || fail "the profile has no $id"
  plist "$output" "Add :$id string $value"
done
plutil -lint -s "$output"
