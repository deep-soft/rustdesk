#!/usr/bin/env bash
# pch_copy_table.sh - version 2027-01-01 22:14 (Romania time)
# Adds the button "Copy to Clipboard" to the bar shown after "Select": it copies
# the selected clients as a Markdown table.
# Only the computer you copy from needs this change.
# Written and tested for RustDesk 1.5.5. Run it after pch_groups_add.sh, if you
# use it: the button is then next to "Add to group".
#
# Usage:   bash pch_copy_table.sh [rustdesk-source-folder]
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

# The columns of the table, in this order, separated by spaces. Available:
#   ID        the RustDesk ID, without spaces
#   Name      the name of the computer
#   User      the user of the computer
#   Alias     the name given with "Rename"
#   Platform  Windows, Linux, Mac OS, Android
#   Online    Yes or No, as shown by the green dot in the list
#   IP, MAC   the addresses from the last time the client answered in the tab
#             "Discovered". They are shown in all tabs, but stay empty for a
#             client that was never discovered. If only the MAC is missing, it
#             is taken from "WOL via another client", when it was saved there.
#   Seen      the last successful connection from this computer. Connections are
#             saved from this version on; for the older ones "~" and the date of
#             the file with the settings of the client are shown.
#   pw        Yes if the password of the client is saved on this computer
#   2FA       Yes if the client asked for a 2FA code (saved from this version on)
#             or trusts this computer. Empty means unknown, not "no 2FA".
#   Tags, Note                  only for clients in the address book
#   Login, DeviceGroup          only with an account on an API server
TABLE_COLUMNS="ID Name User IP MAC Seen pw 2FA"

set -eu
export LC_ALL=C

ROOT="${1:-.}"
W="$ROOT/flutter/lib/common/widgets"
PAGE="$W/peer_tab_page.dart"
NEW="$W/copy_table.dart"
RUST="$ROOT/src/ui_interface.rs"
CLIENT="$ROOT/src/client.rs"

stop() { echo "::error::$*"; echo "Nothing was changed."; exit 1; }

for f in "$PAGE" "$RUST" "$CLIENT"; do [ -f "$f" ] || stop "$f not found"; done
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)"

LIST=""
for c in $TABLE_COLUMNS; do
  case "$c" in
    ID|Name|User|Alias|Platform|Online|IP|MAC|Seen|pw|2FA|Tags|Note|Login|DeviceGroup) LIST="$LIST'$c', " ;;
    *) stop "unknown column in TABLE_COLUMNS: $c" ;;
  esac
done
[ -n "$LIST" ] || stop "TABLE_COLUMNS is empty"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp "$PAGE" "$RUST" "$CLIENT" "$TMP/"

# edit FILE after|before 'line to find' 'new text'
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

edit peer_tab_page.dart after "import 'package:flutter_hbb/common/widgets/address_book.dart';" \
  "import 'package:flutter_hbb/common/widgets/copy_table.dart';"
edit peer_tab_page.dart before "addSelectionToAb()," \
"              _hoverAction(
                context: context,
                toolTip: 'Copy to Clipboard',
                onTap: () => CopyTable.copySelected(model),
                child: const Icon(Icons.copy),
              ).marginOnly(left: 6),"

# RustDesk saves IP and MAC with the discovered clients, but does not give them
# to the main window. This adds them to the data it gives.
edit ui_interface.rs after '("platform", peer.platform.clone()),' \
'                (
                    "ip_mac",
                    serde_json::to_string(&peer.ip_mac).unwrap_or_default(),
                ),'

# Seen, pw and 2FA: the table asks for the "option" with the name "table-info".
edit ui_interface.rs after "pub fn get_peer_option(id: String, name: String) -> String {" \
'    if name == "table-info" {
        return get_table_info(&id);
    }'
edit ui_interface.rs before "pub fn set_peer_option(id: String, name: String, value: String) {" \
'fn get_table_info(id: &str) -> String {
    let filter = Some(vec![id.to_owned()]);
    let Some((_, modified, _)) = PeerConfig::get_vec_id_modified_time_path(&filter).pop() else {
        return "{}".to_owned(); // never connected
    };
    let c = PeerConfig::load(id);
    let file_time = modified
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis() as i64)
        .unwrap_or(0);
    let saved = |name: &str| c.ui_flutter.get(name).cloned().unwrap_or_default();
    let trusted = !PeerConfig::get_trusted_device_v2(id).unwrap_or_default().is_empty()
        || c.options.get("trust-this-device").map(|v| v == "Y") == Some(true);
    serde_json::json!({
        "seen": saved("last-seen").parse::<i64>().unwrap_or(0),
        "file": file_time,
        "pw": !c.password.is_empty(),
        "2fa": trusted || saved("asked-2fa") == "Y",
    })
    .to_string()
}

#[inline]'

# Every successful connection saves its time, for Seen.
edit client.rs after "config.info = serde;" \
'        config
            .ui_flutter
            .insert("last-seen".to_owned(), hbb_common::get_time().to_string());
        // Needed at the first connection, when the file did not exist yet.
        if let Some(v) = self.config.ui_flutter.get("asked-2fa") {
            config.ui_flutter.insert("asked-2fa".to_owned(), v.clone());
        }'
# The client asks for a 2FA code.
edit client.rs after "} else if err == LOGIN_MSG_2FA_WRONG || err == REQUIRE_2FA {" \
'        {
            let mut lc = lc.write().unwrap();
            let mut config = lc.load_config();
            config
                .ui_flutter
                .insert("asked-2fa".to_owned(), "Y".to_owned());
            lc.save_config(config);
        }'

# All places were found: only now are the files written.
cat > "$NEW" <<END_OF_COLUMNS
// "Copy to Clipboard" (local change, not part of official RustDesk).
//
// Copies the selected clients as a Markdown table.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/peer_model.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class CopyTable {
  /// Set by TABLE_COLUMNS in pch_copy_table.sh.
  static const columns = <String>[${LIST%, }];
END_OF_COLUMNS
cat >> "$NEW" <<'END_OF_FILE'

  /// IP and MAC of the clients, by ID.
  static final _ip = <String, String>{};
  static final _mac = <String, String>{};

  /// Seen, pw and 2FA of the clients, by ID.
  static final _info = <String, Map>{};

  static Future<void> loadInfo(List<Peer> peers) async {
    _info.clear();
    for (final p in peers) {
      try {
        _info[p.id] = jsonDecode(
            await bind.mainGetPeerOption(id: p.id, key: 'table-info'));
      } catch (e) {
        debugPrint('copy table: $e');
      }
    }
  }

  static String _seen(Map? info) {
    final seen = info?['seen'] ?? 0;
    final time = seen > 0 ? seen : info?['file'] ?? 0;
    if (time <= 0) return '';
    final text = DateTime.fromMillisecondsSinceEpoch(time).toString();
    return seen > 0 ? text.substring(0, 16) : '~${text.substring(0, 10)}';
  }

  static Future<void> loadAddresses() async {
    _ip.clear();
    _mac.clear();
    try {
      // Saved by pch_wol_relay.sh, if used.
      final wol = bind.getLocalFlutterOption(k: 'wol-relay');
      if (wol.isNotEmpty) {
        (jsonDecode(wol) as Map).forEach((id, t) => _mac[id] = t['mac'] ?? '');
      }
    } catch (e) {
      debugPrint('copy table: $e');
    }
    try {
      final json = await bind.mainGetLanPeers();
      for (final p in json.isEmpty ? [] : jsonDecode(json) as List) {
        // For example {"192.168.1.20": "aa:bb:cc:dd:ee:ff"}
        final ipMac = jsonDecode(p['ip_mac']) as Map;
        final ips = ipMac.keys.cast<String>().toList()..sort();
        final macs = {for (final ip in ips) ipMac[ip] as String}..remove('');
        _ip[p['id']] = ips.join(', ');
        if (macs.isNotEmpty) _mac[p['id']] = macs.join(', ');
      }
    } catch (e) {
      debugPrint('copy table: $e');
    }
  }

  static String _value(Peer peer, String column) {
    switch (column) {
      case 'ID':
        return peer.id;
      case 'Name':
        return peer.hostname;
      case 'User':
        return peer.username;
      case 'Alias':
        return peer.alias;
      case 'Platform':
        return peer.platform;
      case 'Online':
        return peer.online ? 'Yes' : 'No';
      case 'IP':
        return _ip[peer.id] ?? '';
      case 'MAC':
        return (_mac[peer.id] ?? '').toUpperCase().replaceAll('-', ':');
      case 'Seen':
        return _seen(_info[peer.id]);
      case 'pw':
        return _info[peer.id]?['pw'] == true ? 'Yes' : '';
      case '2FA':
        return _info[peer.id]?['2fa'] == true ? 'Yes' : '';
      case 'Tags':
        return peer.tags.join(', ');
      case 'Note':
        return peer.note;
      case 'Login':
        return peer.loginName;
      case 'DeviceGroup':
        return peer.device_group_name;
    }
    return '';
  }

  /// A cell must stay on one line, and "|" would start a new cell.
  static String _cell(String text) => text
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(r'\', r'\\')
      .replaceAll('|', r'\|');

  static String _row(Iterable<String> cells) => '| ${cells.join(' | ')} |';

  static String markdown(List<Peer> peers,
          {List<String> columns = columns, String newLine = '\n'}) =>
      [
        _row(columns),
        _row(columns.map((_) => '---')),
        for (final peer in peers)
          _row(columns.map((c) => _cell(_value(peer, c)))),
      ].map((line) => '$line$newLine').join();

  /// The selected clients, in the order of the list on the screen. The list is
  /// also newer than the selection, for example for "Online".
  static List<Peer> selected(PeerTabModel model) {
    final rest = {for (final p in model.selectedPeers) p.id: p};
    return [
      for (final p in model.currentTabCachedPeers)
        if (rest.remove(p.id) != null) p,
      ...rest.values,
    ];
  }

  static Future<void> copySelected(PeerTabModel model) async {
    final peers = selected(model);
    if (peers.isEmpty) return;
    await loadAddresses();
    if (columns.any(['Seen', 'pw', '2FA'].contains)) await loadInfo(peers);
    // Some Windows programs show everything on one line without "\r\n".
    await Clipboard.setData(ClipboardData(
        text: markdown(peers, newLine: isWindows ? '\r\n' : '\n')));
    model.setMultiSelectionMode(false);
    showToast('${translate('Copied')}: ${peers.length}');
  }
}
END_OF_FILE
cat "$TMP/peer_tab_page.dart" > "$PAGE"
cat "$TMP/ui_interface.rs" > "$RUST"
cat "$TMP/client.rs" > "$CLIENT"
echo "OK: Copy to Clipboard was added (columns: $TABLE_COLUMNS)."
