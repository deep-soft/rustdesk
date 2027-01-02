#!/usr/bin/env bash
# pch_check_mods.sh - version 2027-01-01 22:48 (Romania time)
# Checks that the custom changes were really applied to the RustDesk code.
# Written for RustDesk 1.5.5. Run it after all the other scripts.
#
# Usage:   bash pch_check_mods.sh [rustdesk-source-folder]
#
# It repairs only one thing by itself: the function is_public in src/common.rs.
# It does not print the server address or the key.

set -eu
export LC_ALL=C
cd "${1:-.}"

COMMON=src/common.rs
CONFIG=libs/hbb_common/src/config.rs
errors=0
ok()   { echo "OK: $*"; }
warn() { echo "::warning::$*"; }
err()  { echo "::error::$*"; errors=$((errors + 1)); }

for f in "$COMMON" "$CONFIG"; do
  [ -f "$f" ] || { err "$f not found"; exit 1; }
done

# 1. is_public must compare with rustdesk.com. If a global replacement put
#    another address there, the custom server is treated as a public server.
GOOD='host == "rustdesk.com" || host.ends_with(".rustdesk.com")'
body() { awk '/^pub fn is_public\(/ { p=1 } p { print } p && /^}/ { exit }' "$COMMON"; }
if body | grep -qF "$GOOD"; then
  ok "is_public is the original one"
elif [ "$(body | grep -cE '^[[:space:]]*host == ".*host\.ends_with\(".*"\)[[:space:]]*$')" = 1 ]; then
  GOOD="$GOOD" awk '
    /^pub fn is_public\(/ { p=1 }
    p && /^[ \t]*host == "/ { cr = /\r$/ ? "\r" : ""; print "    " ENVIRON["GOOD"] cr; next }
    p && /^}/ { p=0 }
    { print }' "$COMMON" > "$COMMON.tmp"
  mv "$COMMON.tmp" "$COMMON"
  body | grep -qF "$GOOD" || err "could not repair is_public"
  warn "a script changed is_public in $COMMON. The comparison with rustdesk.com was restored."
else
  err "the function is_public in $COMMON looks different than in 1.5.5. Check it manually."
fi

# 2. Custom server and key.
line=$(grep -E '^pub const RENDEZVOUS_SERVERS' "$CONFIG" || true)
case "$line" in
  "")               err "RENDEZVOUS_SERVERS not found in $CONFIG" ;;
  *rustdesk.com*)   err "RENDEZVOUS_SERVERS is still the public server" ;;
  *)                ok "RENDEZVOUS_SERVERS is changed" ;;
esac
line=$(grep -E '^pub const RS_PUB_KEY' "$CONFIG" || true)
case "$line" in
  "")               err "RS_PUB_KEY not found in $CONFIG" ;;
  *OeVuKk5nlHiXp+APNn0Y3pC1Iwpwn44JGqrQCsWqmBw=*) err "RS_PUB_KEY is still the public RustDesk key" ;;
  *)                ok "RS_PUB_KEY is changed" ;;
esac

# 3. Groups of clients.
if [ -f flutter/lib/common/widgets/custom_groups.dart ] &&
   grep -q 'CustomGroupsView(' flutter/lib/common/widgets/peer_tab_page.dart; then
  ok "the Groups tab is in the code"
else
  err "the Groups tab is missing"
fi

# 4. External STUN servers.
if [ "$(grep -cE '^    if true \{ return None; \} // STUN_OFF' "$COMMON")" = 1 ] &&
   [ "$(grep -cE '^        if false && !has_stun \{ // STUN_OFF' libs/hbb_common/src/webrtc.rs)" = 1 ]; then
  ok "the external STUN servers are switched off"
else
  err "the external STUN servers are not switched off"
fi

# 5. WOL via another client.
if [ -f flutter/lib/common/widgets/wol_relay.dart ] &&
   grep -q 'WolRelay.withMenu(' flutter/lib/common/widgets/peer_card.dart &&
   grep -q 'WolRelay.onTerminalOpened(' flutter/lib/models/terminal_model.dart; then
  ok "WOL via another client is in the code"
else
  err "WOL via another client is missing"
fi

# 6. Scripts that are optional: checked only if they are in bins.
W=flutter/lib/common/widgets
optional() { # script, new file, changed file, text to find, description
  [ -f "bins/$1" ] || return 0
  if [ -f "$W/$2" ] && grep -qF "$4" "$3"; then
    ok "$5 is in the code"
  else
    err "$5 is missing (bins/$1)"
  fi
}
optional pch_view_only.sh view_only.dart "$W/peer_card.dart" 'ViewOnly.withMenu(' "View Only"
optional pch_copy_table.sh copy_table.dart "$W/peer_tab_page.dart" 'CopyTable.copySelected(' "Copy to Clipboard"
optional pch_select_options.sh select_options.dart "$W/peer_tab_page.dart" 'SelectOptions.button(' "Options for the selected clients"
optional pch_file_favorites.sh file_favorites.dart flutter/lib/desktop/pages/file_manager_page.dart 'FileFavorites.button(' "Favorites in File Transfer"

# 7. External addresses left in the code (warnings only).
if grep -q 'const URL: &str = "https://api.rustdesk.com' libs/hbb_common/src/lib.rs; then
  warn "api.rustdesk.com (check for a new version) is still in libs/hbb_common/src/lib.rs"
fi
if grep -qE '^[[:space:]]*"https://admin\.rustdesk\.com"\.to_owned\(\)' "$COMMON"; then
  warn "admin.rustdesk.com (account login) is still in $COMMON"
fi

if [ "$errors" -gt 0 ]; then
  echo "The check found $errors error(s). The build stops here."
  exit 1
fi
echo "The check passed."
