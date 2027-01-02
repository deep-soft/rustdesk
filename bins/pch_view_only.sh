#!/usr/bin/env bash
# pch_view_only.sh - version 2026-12-30 23:50 (Romania time)
# Adds the button "View Only" next to "Connect" in the main window: it opens
# the same remote desktop window, but with "View mode" already switched on.
# It also adds "View Only" and "Get ID" (copies the ID) to the menu of every
# client, below "Rename". Lists without "Rename" have them in the same place,
# below "Create desktop shortcut".
# Only the computer you control from needs this change.
# Written and tested for RustDesk 1.5.5. Run it after pch_groups_add.sh and
# pch_wol_relay.sh, if you use them.
#
# Usage:   bash pch_view_only.sh [rustdesk-source-folder]
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

set -eu
export LC_ALL=C

ROOT="${1:-.}"
LIB="$ROOT/flutter/lib"
PAGE="$LIB/desktop/pages/connection_page.dart"
COMMON="$LIB/common.dart"
MODEL="$LIB/models/model.dart"
CARD="$LIB/common/widgets/peer_card.dart"
NEW="$LIB/common/widgets/view_only.dart"

stop() { echo "::error::$*"; echo "Nothing was changed."; exit 1; }

for f in "$PAGE" "$COMMON" "$MODEL" "$CARD"; do
  [ -f "$f" ] || stop "$f not found"
done
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for f in "$PAGE" "$COMMON" "$MODEL" "$CARD"; do cp "$f" "$TMP/$(basename "$f")"; done

# edit FILE after|before|replace 'line to find' 'new text'
# The whole line must match (ignoring leading and trailing spaces) and it must
# appear exactly once. Windows line endings are kept.
edit() {
  MODE="$2" LINE="$3" TEXT="$4" awk '
    { s = $0; cr = sub(/\r$/, "", s) ? "\r" : ""; gsub(/^[ \t]+|[ \t]+$/, "", s) }
    s == ENVIRON["LINE"] {
      n++
      text = ENVIRON["TEXT"]
      if (cr) gsub(/\n/, "\r\n", text)
      if (ENVIRON["MODE"] == "after") print
      print text cr
      if (ENVIRON["MODE"] == "before") print
      next
    }
    { print }
    END { exit n != 1 }' "$TMP/$1" > "$TMP/x" ||
    stop "in $1 this line was not found exactly once: $3"
  mv "$TMP/x" "$TMP/$1"
}

# --- 1. the button, between "Connect" and the menu with three dots ---
edit connection_page.dart after "import 'package:flutter_hbb/models/state_model.dart';" \
  "import 'package:flutter_hbb/common/widgets/view_only.dart';"
edit connection_page.dart after "const SizedBox(width: 8)," \
"                SizedBox(
                  height: 28.0,
                  child: ElevatedButton(
                    onPressed: () =>
                        ViewOnly.open(context, _idController.id),
                    child: const Text('View Only'),
                  ),
                ),
                const SizedBox(width: 8),"

# --- 2. every connection: tell the new window if it is "View Only" ---
edit common.dart after "import 'common/widgets/overlay.dart';" \
  "import 'common/widgets/view_only.dart';"
edit common.dart after "id = await bind.mainHandleRelayId(id: id);" \
  "  ViewOnly.handOver(id);"

# --- 3. the window with the remote screen ---
edit model.dart after "import 'package:flutter_hbb/consts.dart';" \
  "import 'package:flutter_hbb/common/widgets/view_only.dart';"
edit model.dart before "if (isDesktop && connType == ConnType.defaultConn) {" \
"    if (isNewPeer && connType == ConnType.defaultConn) {
      ViewOnly.onStart(id, sessionId);
    }"
edit model.dart after "sessionId: sessionId, arg: kOptionToggleViewOnly));" \
  "      ViewOnly.onConnected(this, peerId, sessionId);"

# --- 4. the menu of a client ---
edit peer_card.dart after "import '../../common.dart';" "import 'view_only.dart';"
edit peer_card.dart replace "MenuEntryBase<String> _renameAction(String id) {" \
"  MenuEntryBase<String> _renameAction(String id) =>
      ViewOnly.markRename(_renameButton(id));

  MenuEntryBase<String> _renameButton(String id) {"
edit peer_card.dart replace "MenuEntryBase<String> _createShortCutAction(String id) {" \
"  MenuEntryBase<String> _createShortCutAction(String id) =>
      ViewOnly.markShortcut(_createShortCutButton(id));

  MenuEntryBase<String> _createShortCutButton(String id) {"
# This one is only a part of a line, because the other scripts change that line.
CALL='await _buildMenuItems(context)'
[ "$(grep -oF "$CALL" "$TMP/peer_card.dart" | wc -l)" -eq 1 ] ||
  stop "in peer_card.dart this text was not found exactly once: $CALL"
sed 's/await _buildMenuItems(context)/ViewOnly.withMenu(await _buildMenuItems(context), peer, menuPadding, () => connectInPeerTab(context, peer, tab))/' \
  "$TMP/peer_card.dart" > "$TMP/x"
mv "$TMP/x" "$TMP/peer_card.dart"

# All places were found: only now are the files written.
cat > "$TMP/new" <<'END_OF_FILE'
// "View Only" and "Get ID" (local change, not part of official RustDesk).
//
// Opens the normal remote desktop with the option "View mode" switched on from
// the beginning. RustDesk saves that option for each client, so a mark is saved
// next to it: the next normal "Connect" switches it off again. "View mode"
// switched on by hand, from the toolbar, has no mark and is not touched.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/consts.dart';
import 'package:flutter_hbb/desktop/widgets/popup_menu.dart';
import 'package:flutter_hbb/models/model.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:uuid/uuid.dart';

class ViewOnly {
  /// The mark, saved in the settings of the client.
  static const _mark = 'view-only-button';

  /// A request that no window picked up in this time is ignored.
  static const _valid = Duration(seconds: 60);

  // ---------- main window ----------

  static bool _requested = false;

  static void open(BuildContext context, String id) {
    if (id.isEmpty) return;
    _requested = true;
    connect(context, id);
  }

  // ---------- menu of a client ----------

  static final _rename = Expando<bool>();
  static final _shortcut = Expando<bool>();

  static MenuEntryBase<String> markRename(MenuEntryBase<String> entry) {
    _rename[entry] = true;
    return entry;
  }

  static MenuEntryBase<String> markShortcut(MenuEntryBase<String> entry) {
    _shortcut[entry] = true;
    return entry;
  }

  /// Puts the two entries below "Rename" or, in the lists that do not have it,
  /// below "Create desktop shortcut". [connectNormally] is what the entry
  /// "Connect" does.
  static List<MenuEntryBase<String>> withMenu(List<MenuEntryBase<String>> items,
      Peer peer, EdgeInsets? padding, VoidCallback connectNormally) {
    var above = items.indexWhere((e) => _rename[e] == true);
    if (above < 0) above = items.indexWhere((e) => _shortcut[e] == true);
    if (above < 0) above = items.length - 1;
    return [...items]..insertAll(above + 1, [
        _entry('View Only', padding, () {
          _requested = true;
          connectNormally();
        }),
        _entry('Get ID', padding, () => onCopyId(peer.id)),
      ]);
  }

  static MenuEntryButton<String> _entry(
          String title, EdgeInsets? padding, VoidCallback onClick) =>
      MenuEntryButton<String>(
        childBuilder: (TextStyle? style) => Text(title, style: style),
        proc: onClick,
        padding: padding,
        dismissOnClicked: true,
      );

  // ---------- main window: hand the request over ----------

  // The remote desktop runs in another window. The request is handed over
  // through an environment variable of this process, one for each client, like
  // IS_TERMINAL_ADMIN in RustDesk.
  static String _key(String id) =>
      'RUSTDESK_VIEW_ONLY_${utf8.encode(id).map((b) => b.toRadixString(16)).join('_')}';

  /// Called for every connection, just before its window is opened.
  static void handOver(String id) {
    final now = DateTime.now().millisecondsSinceEpoch;
    bind.mainSetEnv(key: _key(id), value: _requested ? '$now' : null);
    _requested = false;
  }

  // ---------- window with the remote screen ----------

  /// Connections opened with the button that are not logged in yet.
  static final _waiting = <UuidValue>{};

  static bool _isOn(UuidValue sessionId) => bind.sessionGetToggleOptionSync(
      sessionId: sessionId, arg: kOptionToggleViewOnly);

  /// Called before connecting, so the other computer also gets the option with
  /// the login and refuses the keyboard and the mouse from the first moment.
  static Future<void> onStart(String id, UuidValue sessionId) async {
    final time = int.tryParse(bind.mainGetEnv(key: _key(id)));
    bind.mainSetEnv(key: _key(id), value: null); // use it only once
    final age = DateTime.now().millisecondsSinceEpoch - (time ?? 0);
    if (time != null && age >= 0 && age <= _valid.inMilliseconds) {
      _waiting.add(sessionId);
      await _switchOn(sessionId);
      return;
    }
    final marked =
        await bind.sessionGetFlutterOption(sessionId: sessionId, k: _mark);
    if (marked != 'Y') return;
    await bind.sessionSetFlutterOption(sessionId: sessionId, k: _mark, v: '');
    if (_isOn(sessionId)) {
      await bind.sessionToggleOption(
          sessionId: sessionId, value: kOptionToggleViewOnly);
    }
  }

  static Future<void> _switchOn(UuidValue sessionId) async {
    if (_isOn(sessionId)) return;
    await bind.sessionToggleOption(
        sessionId: sessionId, value: kOptionToggleViewOnly);
    await bind.sessionSetFlutterOption(sessionId: sessionId, k: _mark, v: 'Y');
  }

  /// Called after login. RustDesk deletes the settings of a client that was
  /// never connected before when it refreshes the list of clients, for example
  /// while the password is typed. In that case the option is set again here.
  static void onConnected(FfiModel model, String id, UuidValue sessionId) {
    if (!_waiting.remove(sessionId) || _isOn(sessionId)) return;
    model.setViewOnly(id, true);
    _switchOn(sessionId);
  }
}
END_OF_FILE
cat "$TMP/new" > "$NEW"
cat "$TMP/connection_page.dart" > "$PAGE"
cat "$TMP/common.dart" > "$COMMON"
cat "$TMP/model.dart" > "$MODEL"
cat "$TMP/peer_card.dart" > "$CARD"
echo "OK: View Only and Get ID were added."
