#!/usr/bin/env bash
#
# Live ISO entry point on tty1: set up the live VT, run the configurator
# wizard, then hand off to the Python install orchestrator. Mirrors the
# stream/env contract from the previously-working installer:
#   - stdout teed to /var/log/dolerite-install.log (CSI-stripped) AND to tty
#   - stderr direct to /dev/tty so gum (which draws its TUI on stderr)
#     renders correctly
#   - CLICOLOR_FORCE/FORCE_COLOR so gum emits ANSI even with stdout piped
#   - COLUMNS/LINES so gum picks up real terminal size
set -euo pipefail

[[ $(tty) == /dev/tty1 ]] || exit 0

if [[ -f /root/dolerite_iso_ref ]]; then
  export DOLERITE_ISO_REF="$(cat /root/dolerite_iso_ref)"
fi
if [[ -f /usr/share/dolerite-iso/package-targets ]]; then
  # shellcheck disable=SC1091
  source /usr/share/dolerite-iso/package-targets
  export DOLERITE_RUNTIME_PACKAGE DOLERITE_SETTINGS_PACKAGE DOLERITE_NVIM_PACKAGE
fi
export DOLERITE_PATH=/usr/share/dolerite
export DOLERITE_INSTALL=$DOLERITE_PATH/install
export DOLERITE_INSTALL_LOG_FILE=/var/log/dolerite-install.log
if [[ -f /usr/share/dolerite-iso/install-debug ]]; then
  export DOLERITE_INSTALL_DEBUG=1
fi

# gum's key hints ("enter submit") are hardcoded English and add nothing to
# prompts that already say what to do, so every widget leaves them off.
export GUM_CHOOSE_SHOW_HELP=false GUM_CONFIRM_SHOW_HELP=false GUM_FILTER_SHOW_HELP=false GUM_INPUT_SHOW_HELP=false

# Indexed colors for the installer VT: 0 Bedrock, 2 Olivine, 4 unfilled vein,
# 7 Feldspar. Keep red for errors and bright black for secondary text.
set_dolerite_colors() {
  echo -en "\e]P0242628"; echo -en "\e]P1f7768e"; echo -en "\e]P2b3c68b"
  echo -en "\e]P3e0af68"; echo -en "\e]P4414648"; echo -en "\e]P5bb9af7"
  echo -en "\e]P67dcfff"; echo -en "\e]P7e5e5dc"; echo -en "\e]P89b9e97"
  echo -en "\e]P9f7768e"; echo -en "\e]PAb3c68b"; echo -en "\e]PBe0af68"
  echo -en "\e]PC7aa2f7"; echo -en "\e]PDbb9af7"; echo -en "\e]PE7dcfff"
  echo -en "\e]PFe5e5dc"
  echo -en "\033[0m"
  clear
}
set_dolerite_colors

mkdir -p /var/log
touch "$DOLERITE_INSTALL_LOG_FILE"

export COLUMNS=$(tput cols)
export LINES=$(tput lines)
exec > >(tee >(sed -u 's/\x1b\[[0-9;?]*[A-Za-z]//g' >>"$DOLERITE_INSTALL_LOG_FILE") 2>/dev/null) 2>/dev/tty
export CLICOLOR_FORCE=1
export FORCE_COLOR=1

if [[ ${DOLERITE_INSTALL_DEBUG:-} == "1" ]]; then
  echo "=== Dolerite ISO debug build ==="
  [[ -f /usr/share/dolerite-iso/build-info ]] && cat /usr/share/dolerite-iso/build-info
  pacman -Q dolerite-settings dolerite-keyring 2>/dev/null || true
  echo "================================"
fi

# Warm the page cache for the root image and bundled packages while the user
# works through the wizard. The install writes a multi-GB root image to the
# target and then pacstraps a few packages out of the offline mirror; on media
# slower than the target the install is read-bound and every byte cached here
# is a byte it never waits for. On faster media this costs nothing but
# otherwise-idle bandwidth: the medium is untouched while the user types, and
# the target disk it writes to later is a different device.
#
# Clean page cache only, so the kernel reclaims it under pressure instead of
# OOMing, and a budget so small machines never evict what was just warmed.
# Set DOLERITE_NO_PREFETCH=1 to A/B the same ISO with this disabled.
warm_offline_mirror() {
  local mirror=/var/cache/dolerite/mirror/offline
  local budget_kb spent_kb=0 size_kb path
  # The orchestrator's ROOT_IMAGE.
  local image=/run/archiso/bootmnt/arch/$(uname -m)/dolerite-root.img.zst

  [[ ${DOLERITE_NO_PREFETCH:-} == 1 ]] && return 0

  budget_kb=$(($(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo) / 2))
  ((budget_kb > 262144)) || return 0

  # dolerite-mirror-verify.service and then dolerite-root-image-verify.service
  # (started at boot) read the shipped mirror and the whole image as they hash
  # them, and two readers on one USB stick seek against each other: let both
  # finish first, whatever their verdict. Wait on their start jobs, not on
  # is-active: while the mirror is hashed the image's job is queued behind it
  # (Before=) and that unit still reads inactive. The image's pass is the
  # warm-up for the image too; the read below then keeps it cached.
  while [[ -n $(systemctl list-jobs --no-legend dolerite-mirror-verify.service \
    dolerite-root-image-verify.service 2>/dev/null) ]]; do
    sleep 1
  done

  # The image first, and only when all of it fits: a second read of pages
  # the verify just cached keeps them cached through the install. When it does
  # not fit, leave the cache alone. dolerite-image-write writes whatever part
  # of the image is still cached first and reads the rest once; re-reading
  # the head here, or the mirror after it, would only evict the part the
  # verify left behind (on a 4 GB machine, most of what was cached).
  if [[ -f $image ]]; then
    size_kb=$(du -k -- "$image" | cut -f1)
    ((size_kb > budget_kb)) && return 0
    cat -- "$image" >/dev/null 2>&1 || true
    spent_kb=$size_kb
  fi

  [[ -d $mirror ]] || return 0

  # Then the mirror, largest first: when the budget cannot cover all of it
  # this still front-loads the bytes that dominate.
  while read -r size_kb path; do
    ((spent_kb + size_kb > budget_kb)) && continue
    cat -- "$path" >/dev/null 2>&1 || true
    spent_kb=$((spent_kb + size_kb))
  done < <(du -k "$mirror"/*.pkg.tar.zst 2>/dev/null | sort -rn)
}

warm_offline_mirror &
warm_pid=$!
trap 'kill "$warm_pid" 2>/dev/null' EXIT

cd /root
# Autoinstall: a cidata drive carrying the configurator's own output files
# stands in for the wizard. dolerite-cidata-load copies them into /root and
# everything downstream runs the ordinary path against ordinary inputs.
if /usr/local/bin/dolerite-cidata-load; then
  echo "Autoinstall configuration found on cidata drive; skipping the configurator."
  export DOLERITE_UI_INTERACTIVE=no
else
  ./configurator
fi

# Deferred-provisioning installs skip the celebration/reboot prompt and reboot on
# their own — the owner completes setup at first boot. Signalled by the config's
# defer_provisioning flag (interactive) or the defer-provisioning marker (cidata).
# Parse the flag with jq (the same JSON semantics the orchestrator uses) rather
# than a line regex, so a reformatted config can't read as a direct install.
if [[ -f /root/defer-provisioning ]] ||
  [[ "$(jq -r '.dolerite_install.defer_provisioning // false' /root/user_configuration.json 2>/dev/null)" == "true" ]]; then
  export DOLERITE_UI_DEFER_PROVISIONING=yes
fi

# The dashboard speaks the language picked in the configurator, or named by an
# autoinstall configuration.
DOLERITE_ISO_LANGUAGE="$(jq -r '.dolerite_install.language // "en"' /root/user_configuration.json 2>/dev/null || echo en)"
export DOLERITE_ISO_LANGUAGE

# The foreground dashboard is now the sole visible install UI owner. It starts
# the actual installer as a non-interactive child, logs child output, waits for
# completion, then renders the final installed-time/reboot prompt itself.
export DOLERITE_DASHBOARD_TTY="$(tty)"
rm -f /run/dolerite-install/state.json
/usr/local/bin/dolerite-install-dashboard \
  "$DOLERITE_INSTALL_LOG_FILE" \
  /run/dolerite-install/state.json \
  -- \
  /usr/local/bin/dolerite-iso-install \
    --config /root/user_configuration.json \
    --creds /root/user_credentials.json \
    --encrypt-file /root/user_encrypt_installation.txt \
    --authorized-keys-file /root/authorized_keys \
    --tailscale-authkey-file /root/tailscale_authkey \
    --defer-provisioning-file /root/defer-provisioning
