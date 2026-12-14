#!/bin/bash
#
# Unit tests for dolerite-iso-release: the name it gives the ISO, the checksum
# sidecar it writes, and the publish commands it prints instead of signing or
# uploading anything itself. The script derives everything from its own
# location and its arguments, so each case runs against a throwaway sandbox
# with the real script copied in, and every tool that could sign, upload or
# reach another machine stubbed out to record that it was called.

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)

pass() {
  printf 'ok - %s\n' "$1"
}

fail() {
  local description="$1"
  local detail="${2:-}"

  [[ -n $detail ]] && printf '%s\n' "$detail" >&2
  printf 'not ok - %s\n' "$description" >&2
  exit 1
}

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# dolerite-iso-release resolves its release directory from the script's own
# path, so relocating the script is what points it at the sandbox.
sandbox="$work/repo"
mkdir -p "$sandbox/bin" "$sandbox/release" "$work/stubs"
cp "$ROOT/bin/dolerite-iso-release" "$sandbox/bin/"
printf 'not really an iso\n' >"$sandbox/release/dolerite-2099.01.01-x86_64-quattro.iso"

# Signing happens on nomarchs1 and the upload is the maintainer's to run, so
# none of these may be called by the release itself.
for tool in dolerite-iso-sign dolerite-iso-upload rclone gpg op ssh scp rsync curl; do
  cat >"$work/stubs/$tool" <<STUB
#!/bin/bash
printf '%s %s\\n' "$tool" "\$*" >>"\$TEST_LOG"
STUB
done
chmod +x "$work/stubs"/*

export TEST_LOG="$work/log"
: >"$TEST_LOG"

run_release() {
  PATH="$work/stubs:$PATH" "$sandbox/bin/dolerite-iso-release" "$@"
}

run_release --no-make 9.9.9 >"$work/out"

release_iso="$sandbox/release/dolerite-9.9.9.iso"
checksum_file="$release_iso.sha256"

[[ -f $checksum_file ]] ||
  fail "release writes a checksum beside the ISO" "missing: $checksum_file"
pass "release writes a checksum beside the ISO"

# The name in the file has to be the ISO alone. A build path in there verifies
# only on the release machine, which is the one machine that never needs it.
expected="$(sha256sum "$release_iso" | cut -d " " -f 1)  dolerite-9.9.9.iso"
actual="$(cat "$checksum_file")"
[[ $actual == "$expected" ]] ||
  fail "the checksum names the ISO alone" "expected: $expected"$'\n'"actual:   $actual"
pass "the checksum names the ISO alone"

[[ ! -s $TEST_LOG ]] ||
  fail "release neither signs, uploads nor connects anywhere" "$(cat "$TEST_LOG")"
[[ ! -e $release_iso.sig ]] ||
  fail "release leaves no signature behind" "found: $release_iso.sig"
pass "release neither signs, uploads nor connects anywhere"

# The printed commands are the publish step, so they have to be exactly the
# ones dolerite-publish-iso on nomarchs1 expects, with a placeholder login.
host="<user>@server1.dolerite.dev"
for line in \
  "  ssh -p 2022 $host mkdir -p /tmp/dolerite-iso-inbox" \
  "  scp -P 2022 $release_iso $release_iso.sha256 $host:/tmp/dolerite-iso-inbox/" \
  "  sudo dolerite-publish-iso /tmp/dolerite-iso-inbox/dolerite-9.9.9.iso" \
  "  rm -rf /tmp/dolerite-iso-inbox" \
  "  https://iso1.dolerite.dev/dolerite-9.9.9.iso" \
  "  https://iso2.dolerite.dev/dolerite-9.9.9.iso"; do
  grep -qxF -- "$line" "$work/out" ||
    fail "release prints the publish commands and URLs" "missing: $line"$'\n'"$(cat "$work/out")"
done
pass "release prints the publish commands and URLs"

DOLERITE_ISO_SSH=me@example.test run_release --no-make 9.9.9 >"$work/out"
grep -qxF "  ssh -p 2022 me@example.test mkdir -p /tmp/dolerite-iso-inbox" "$work/out" ||
  fail "DOLERITE_ISO_SSH sets the login in the printed commands" "$(cat "$work/out")"
pass "DOLERITE_ISO_SSH sets the login in the printed commands"

# An unnumbered candidate gets -rc; a numbered one is already its own name.
printf 'not really an iso\n' >"$sandbox/release/dolerite-2099.01.01-x86_64-rc.iso"
run_release --no-make --rc 9.9.9 >/dev/null
[[ -f $sandbox/release/dolerite-9.9.9-rc.iso && -f $sandbox/release/dolerite-9.9.9-rc.iso.sha256 ]] ||
  fail "an unnumbered candidate is named -rc" "$(ls "$sandbox/release")"
run_release --no-make --rc 9.9.9rc2 >/dev/null
[[ -f $sandbox/release/dolerite-9.9.9rc2.iso && ! -e $sandbox/release/dolerite-9.9.9rc2-rc.iso ]] ||
  fail "a numbered candidate keeps its own name" "$(ls "$sandbox/release")"
pass "release candidates keep their naming"

# A release ISO carries the Dolerite name, in the file, its checksum and every
# command and URL printed for publishing it.
run_release --no-make 0.1.0rc2 >"$work/out"
for line in \
  "  Local:  $sandbox/release/dolerite-0.1.0rc2.iso" \
  "  sudo dolerite-publish-iso /tmp/dolerite-iso-inbox/dolerite-0.1.0rc2.iso" \
  "  https://iso1.dolerite.dev/dolerite-0.1.0rc2.iso" \
  "  https://iso2.dolerite.dev/dolerite-0.1.0rc2.iso"; do
  grep -qxF -- "$line" "$work/out" ||
    fail "release ISOs are named dolerite-<version>.iso" "missing: $line"$'\n'"$(cat "$work/out")"
done
[[ "$(cut -d " " -f 3 "$sandbox/release/dolerite-0.1.0rc2.iso.sha256" 2>/dev/null)" == dolerite-0.1.0rc2.iso ]] ||
  fail "release ISOs are named dolerite-<version>.iso" "$(ls "$sandbox/release")"
pass "release ISOs are named dolerite-<version>.iso"

# A build left in release/ from before the rename is not a Dolerite build, even
# when it is the newest file there.
printf 'old omarchy build\n' >"$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
touch -d '+1 hour' "$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
run_release --no-make 0.1.0rc3 >/dev/null
cmp -s "$sandbox/release/dolerite-0.1.0rc3.iso" "$sandbox/release/dolerite-2099.01.01-x86_64-quattro.iso" ||
  fail "release takes only dolerite-* builds" "$(ls -l "$sandbox/release")"
rm "$sandbox/release/omarchy-2099.12.31-x86_64-quattro.iso"
pass "release takes only dolerite-* builds"

(cd "$sandbox/release" && sha256sum -c --status dolerite-9.9.9.iso.sha256) ||
  fail "sha256sum -c verifies the ISO from its own directory"
pass "sha256sum -c verifies the ISO from its own directory"

# The whole point of the sidecar is catching bytes that changed after release,
# so prove it fails on bytes that changed after release.
printf 'corrupted\n' >>"$release_iso"
if (cd "$sandbox/release" && sha256sum -c --status dolerite-9.9.9.iso.sha256 2>/dev/null); then
  fail "sha256sum -c rejects a corrupted ISO"
fi
pass "sha256sum -c rejects a corrupted ISO"

# An unreadable ISO must stop the release rather than publish an empty digest
# beside a stale sidecar from the previous one.
stale="$sandbox/release/dolerite-8.8.8.iso.sha256"
printf 'deadbeef  dolerite-8.8.8.iso\n' >"$stale"
rm "$sandbox/release/dolerite-2099.01.01-x86_64-quattro.iso"
printf 'not really an iso\n' >"$sandbox/release/dolerite-2099.01.02-x86_64-quattro.iso"
cp "$sandbox/release/dolerite-2099.01.02-x86_64-quattro.iso" "$sandbox/release/dolerite-8.8.8.iso"
chmod 000 "$sandbox/release/dolerite-8.8.8.iso"

set +e
run_release --no-make 8.8.8 >/dev/null 2>&1
release_status=$?
set -e
chmod 644 "$sandbox/release/dolerite-8.8.8.iso"

(( release_status != 0 )) ||
  fail "release stops when the ISO cannot be checksummed" "exit status was 0"
[[ "$(cat "$stale")" == "deadbeef  dolerite-8.8.8.iso" ]] ||
  fail "a failed checksum leaves no half-written sidecar" "$(cat "$stale")"
pass "release stops when the ISO cannot be checksummed"
