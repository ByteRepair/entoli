#!/usr/bin/env bash
# Compiles every AppleScript embedded in the integrations' Swift, e.g.
#   tool/macos/check-applescripts.sh
#
# A script compiles as one unit at runtime, so one bad identifier fails every
# handler of that integration with nothing to say so before a user calls it.
# Compiling resolves each `tell` target's dictionary, so the apps it names
# (Mail, Music, Messages) must be installed, as they are on any Mac.
set -euo pipefail

root=$(cd "$(dirname "$0")/../.." && pwd)
sources=$root/packages/entoli_integrations/darwin/entoli_integrations/Sources
work=$(mktemp -d)
trap '/bin/rm -rf "$work"' EXIT

failed=0
count=0
while IFS= read -r file; do
  # A script is the raw string between a line ending `#"""` and one opening `"""#`.
  awk -v out="$work/s" '
    /#"""$/ { n++; inside = 1; next }
    /^[[:space:]]*"""#/ { inside = 0 }
    inside { print > (out n ".applescript") }
  ' "$file"
  for script in "$work"/s*.applescript; do
    [ -e "$script" ] || continue
    count=$((count + 1))
    if ! osacompile -o "$work/out.scpt" "$script" 2>"$work/err"; then
      echo "${file#"$root"/}: $(sed "s|^$script:||" "$work/err")" >&2
      failed=1
    fi
    /bin/rm -f "$script"
  done
done < <(grep -rl 'Script(' "$sources" --include='*.swift')

[ "$count" -gt 0 ] || { echo "no embedded AppleScript found under $sources" >&2; exit 1; }
[ "$failed" -eq 0 ] && echo "$count scripts compile"
exit "$failed"
