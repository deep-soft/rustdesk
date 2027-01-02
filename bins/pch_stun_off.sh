#!/usr/bin/env bash
# pch_stun_off.sh - version 2026-12-30 02:54 (Romania time)
# Stops RustDesk from contacting the built-in external STUN servers
# (Cloudflare, Google, Antisip, Nextcloud).
# Written for RustDesk 1.5.5.
#
# Usage:   bash pch_stun_off.sh [rustdesk-source-folder]
#
# The list DEFAULT_ICE_SERVERS is left as it is on purpose: with an empty list
# RustDesk would crash. Instead, the two places that use the list are switched off:
#   1. src/common.rs, test_ipv6: public IPv6 address lookup.
#      The address found locally, without STUN, is still used.
#   2. libs/hbb_common/src/webrtc.rs, parse_ice_servers: WebRTC connections.
#      Servers set by hand in the option "ice-servers" are still used.
# If one of them is missing or appears more than once, no file is changed.

set -eu
export LC_ALL=C
cd "${1:-.}"

COMMON=src/common.rs
WEBRTC=libs/hbb_common/src/webrtc.rs
stop() { echo "::error::$*. Nothing was changed."; exit 1; }
for f in "$COMMON" "$WEBRTC"; do
  [ -f "$f" ] || stop "$f not found"
done
if grep -q 'STUN_OFF' "$COMMON" "$WEBRTC"; then
  stop "the patch seems to be already applied"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# edit FILE FUNCTION 'line to find' insert|replace 'new line' OUTPUT
# The line must appear exactly once in the file, inside the given function.
edit() {
  FUNC="$2" LINE="$3" MODE="$4" TEXT="$5" awk '
    { s = $0; cr = sub(/\r$/, "", s) ? "\r" : "" }
    s ~ /^ *(pub )?(async )?fn / { inside = index(s, "fn " ENVIRON["FUNC"] "(") > 0 }
    s == ENVIRON["LINE"] {
      n++
      if (inside) ok++
      print ENVIRON["TEXT"] cr
      if (ENVIRON["MODE"] == "replace") next
    }
    { print }
    END { exit !(n == 1 && ok == 1) }' "$1" > "$6" ||
    stop "in $1 the expected line of $2 was not found exactly once"
}

edit "$COMMON" test_ipv6 '    Some(tokio::spawn(async {' insert \
  '    if true { return None; } // STUN_OFF' "$TMP/common.rs"
edit "$WEBRTC" parse_ice_servers '        if !has_stun {' replace \
  '        if false && !has_stun { // STUN_OFF' "$TMP/webrtc.rs"

# Both places were found: only now are the files written.
cat "$TMP/common.rs" > "$COMMON"
cat "$TMP/webrtc.rs" > "$WEBRTC"
echo "OK: the built-in external STUN servers are switched off."
