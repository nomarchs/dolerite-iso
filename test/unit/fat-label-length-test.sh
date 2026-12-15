#!/bin/bash
#
# A FAT volume label holds at most 11 characters, and mkfs.fat refuses a
# longer one outright ("Label can be no longer than 11 characters"). In the
# configurator that aborts the free-space install at the ESP step and rolls
# the new partitions back. GPT partition names are a separate field (up to 36
# characters) and are not checked here.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)
fail() { echo "FAIL: $*" >&2; exit 1; }

cd "$ROOT"
found=0
while IFS= read -r hit; do
  file=${hit%%:*}
  rest=${hit#*:}
  line=${rest%%:*}
  label=$(sed -E 's/.*mkfs\.fat .*-n +("([^"]*)"|'\''([^'\'']*)'\''|([^ ]+)).*/\2\3\4/' <<<"${rest#*:}")
  found=$((found + 1))
  [[ $label != *'$'* ]] || fail "$file:$line: label comes from a variable ($label), check it by hand"
  (( ${#label} <= 11 )) || fail "$file:$line: FAT label $label has ${#label} characters, at most 11 are allowed"
done < <(git ls-files configs bin builder | xargs grep -snE 'mkfs\.fat .*-n ' || true)

(( found > 0 )) || fail "no mkfs.fat -n call found; the configurator's ESP step moved?"
grep -q 'mkfs.fat -F32 -n [A-Z_]* "\$efi_dev"' configs/airootfs/root/configurator ||
  fail "the configurator's ESP mkfs.fat call is not where this test expects it"
echo "ok - every mkfs.fat label ($found calls) fits FAT's 11 characters"
