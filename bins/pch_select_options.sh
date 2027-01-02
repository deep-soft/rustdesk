#!/usr/bin/env bash
# pch_select_options.sh - version 2027-01-01 19:56 (Romania time)
# Adds the button "Options" to the bar shown after "Select": it switches some
# options on or off for all the selected clients at once.
# The options are saved on this computer, for each client, and are used from the
# next connection. Only the computer you control from needs this change.
# Written and tested for RustDesk 1.5.5. Run it after pch_groups_add.sh and
# pch_copy_table.sh, if you use them: the button is then the last one.
#
# Usage:   bash pch_select_options.sh [rustdesk-source-folder]
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

set -eu
export LC_ALL=C

ROOT="${1:-.}"
W="$ROOT/flutter/lib/common/widgets"
PAGE="$W/peer_tab_page.dart"
NEW="$W/select_options.dart"
RUST="$ROOT/src/ui_interface.rs"

stop() { echo "::error::$*"; echo "Nothing was changed."; exit 1; }

for f in "$PAGE" "$RUST"; do [ -f "$f" ] || stop "$f not found"; done
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
cp "$PAGE" "$RUST" "$TMP/"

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

# --- 1. the button ---
edit peer_tab_page.dart after "import 'package:flutter_hbb/common/widgets/address_book.dart';" \
  "import 'package:flutter_hbb/common/widgets/select_options.dart';"
edit peer_tab_page.dart before "addSelectionToAb()," \
  "              SelectOptions.button(model),"

# --- 2. saving the options (Rust) ---
# These options are not in the list that set_peer_option can change, so it gets
# a special name, "select-options", with a value like "disable-audio=Y".
edit ui_interface.rs after "pub fn set_peer_option(id: String, name: String, value: String) {" \
'    if name == "select-options" {
        set_select_options(&id, &value);
        return;
    }'
edit ui_interface.rs before "pub fn get_options() -> String {" \
'fn set_select_options(id: &str, value: &str) {
    // Clients that were never connected have no saved settings.
    let filter = Some(vec![id.to_owned()]);
    let Some((_, modified, path)) = PeerConfig::get_vec_id_modified_time_path(&filter).pop()
    else {
        return;
    };
    let mut c = PeerConfig::load(id);
    for item in value.split(",") {
        let Some((name, v)) = item.split_once("=") else {
            continue;
        };
        let on = v == "Y";
        match name {
            "disable-audio" => c.disable_audio.v = on,
            "disable-clipboard" => c.disable_clipboard.v = on,
            "show-quality-monitor" => c.show_quality_monitor.v = on,
            "lock-after-session-end" => c.lock_after_session_end.v = on,
            "view-only" => {
                c.view_only.v = on;
                if !on {
                    c.show_my_cursor.v = false; // as in the toolbar
                }
                // The mark of pch_view_only.sh would switch it off again.
                c.ui_flutter.remove("view-only-button");
            }
            _ => {}
        }
    }
    c.store(id);
    // "Recent sessions" is sorted by the time of this file: keep the old one.
    if let Ok(file) = std::fs::OpenOptions::new().write(true).open(path) {
        file.set_modified(modified).ok();
    }
}

#[inline]'

# All places were found: only now are the files written.
cat > "$NEW" <<'END_OF_FILE'
// "Options" for the selected clients (local change, not part of official
// RustDesk). The Rust part is set_select_options in src/ui_interface.rs.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/models/peer_tab_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class SelectOptions {
  /// The name used by RustDesk and the text on the screen.
  static const options = <String, String>{
    'disable-audio': 'Mute',
    'disable-clipboard': 'Disable clipboard',
    'show-quality-monitor': 'Show quality monitor',
    'lock-after-session-end': 'Lock after session end',
    'view-only': 'View mode',
  };

  static Widget button(PeerTabModel model) => Padding(
        padding: const EdgeInsets.only(left: 6),
        child: PopupMenuButton<Map<String, bool>>(
          tooltip: 'Options',
          padding: EdgeInsets.zero,
          itemBuilder: (_) => [const _OptionsPanel()],
          onSelected: (changes) => _apply(model, changes),
          child: const Icon(Icons.tune),
        ),
      );

  static Future<void> _apply(
      PeerTabModel model, Map<String, bool> changes) async {
    final ids = model.selectedPeers.map((p) => p.id).toList();
    if (ids.isEmpty || changes.isEmpty) return;
    model.setMultiSelectionMode(false);
    try {
      // RustDesk keeps settings only for clients that were connected before.
      final json =
          await bind.mainLoadRecentPeersForAb(filter: jsonEncode(ids));
      final saved = {
        for (final p in json.isEmpty ? [] : jsonDecode(json) as List) p['id']
      };
      final value = changes.entries
          .map((e) => '${e.key}=${e.value ? 'Y' : 'N'}')
          .join(',');
      for (final id in ids.where(saved.contains)) {
        await bind.mainSetPeerOption(
            id: id, key: 'select-options', value: value);
      }
      final done = ids.where(saved.contains).length;
      final skipped = ids.length - done;
      showToast(
          'Options changed: $done'
          '${skipped > 0 ? '\nSkipped, never connected: $skipped' : ''}',
          timeout: Duration(seconds: skipped > 0 ? 6 : 3));
    } catch (e) {
      debugPrint('select options: $e');
      showToast('Error: $e', timeout: const Duration(seconds: 6));
    }
  }
}

/// The content of the popup. Every option has three states: null (do not
/// change), true (on) and false (off). The current states are not shown.
class _OptionsPanel extends PopupMenuEntry<Map<String, bool>> {
  const _OptionsPanel();

  @override
  double get height => 36.0 * (SelectOptions.options.length + 1);

  @override
  bool represents(Map<String, bool>? value) => false;

  @override
  State<_OptionsPanel> createState() => _OptionsPanelState();
}

class _OptionsPanelState extends State<_OptionsPanel> {
  final _changes = <String, bool>{};

  /// don't change -> on -> off -> don't change
  void _next(String name) => setState(() {
        switch (_changes[name]) {
          case null:
            _changes[name] = true;
            break;
          case true:
            _changes[name] = false;
            break;
          case false:
            _changes.remove(name);
            break;
        }
      });

  Widget _row(String name, String title) {
    final state = _changes[name];
    final grey = Theme.of(context).hintColor;
    return InkWell(
      onTap: () => _next(name),
      child: SizedBox(
        height: 36,
        child: Row(children: [
          const SizedBox(width: 12),
          Icon(
            state == null
                ? Icons.indeterminate_check_box_outlined
                : state
                    ? Icons.check_box
                    : Icons.check_box_outline_blank,
            size: 20,
            color: state == null ? grey : MyTheme.accent,
          ),
          const SizedBox(width: 8),
          Expanded(child: Text(title, overflow: TextOverflow.ellipsis)),
          Text(
            state == null
                ? "don't change"
                : state
                    ? 'on'
                    : 'off',
            style: TextStyle(
              fontSize: 12,
              color: state == null ? grey : MyTheme.accent,
            ),
          ),
          const SizedBox(width: 12),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 270,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final o in SelectOptions.options.entries) _row(o.key, o.value),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: ElevatedButton(
                onPressed: _changes.isEmpty
                    ? null
                    : () => Navigator.pop(context, _changes),
                child: const Text('Apply'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
END_OF_FILE
cat "$TMP/peer_tab_page.dart" > "$PAGE"
cat "$TMP/ui_interface.rs" > "$RUST"
echo "OK: Options for the selected clients were added."
