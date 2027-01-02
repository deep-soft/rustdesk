#!/usr/bin/env bash
# pch_wol_relay.sh - version 2026-12-30 17:00 (Romania time)
# Adds "WOL via another client" to the menu of a client: opens the RustDesk
# terminal on a running computer from the same network and sends the WOL packet
# from there. Only the computer you control from needs this change.
# It also shows the normal WOL entry only once, even if it was added twice.
# Written and tested for RustDesk 1.5.5. Run it after pch_groups_add.sh.
#
# Usage:   bash pch_wol_relay.sh [rustdesk-source-folder]
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

set -eu
export LC_ALL=C

ROOT="${1:-.}"
W="$ROOT/flutter/lib/common/widgets"
CARD="$W/peer_card.dart"
MODEL="$ROOT/flutter/lib/models/terminal_model.dart"
TABS="$ROOT/flutter/lib/desktop/pages/terminal_tab_page.dart"
NEW="$W/wol_relay.dart"

stop() { echo "::error::$*"; echo "Nothing was changed."; exit 1; }

for f in "$CARD" "$MODEL" "$TABS"; do
  [ -f "$f" ] || stop "$f not found"
done
[ -f "$W/custom_groups.dart" ] || stop "run pch_groups_add.sh first"
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for f in "$CARD" "$MODEL" "$TABS"; do cp "$f" "$TMP/$(basename "$f")"; done

# edit FILE after|replace 'line to find' 'new text'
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
      next
    }
    { print }
    END { exit n != 1 }' "$TMP/$1" > "$TMP/x" ||
    stop "in $1 this line was not found exactly once: $3"
  mv "$TMP/x" "$TMP/$1"
}

# --- menu of a client ---
edit peer_card.dart after "import 'custom_groups.dart';" "import 'wol_relay.dart';"
edit peer_card.dart replace "await _buildMenuItems(context), peer, menuPadding)" \
"              WolRelay.withMenu(context, await _buildMenuItems(context), peer,
                  menuPadding),
              peer,
              menuPadding)"
edit peer_card.dart replace "MenuEntryBase<String> _wolAction(String id) {" \
"  MenuEntryBase<String> _wolAction(String id) =>
      WolRelay.mark(_wolButton(id));

  MenuEntryBase<String> _wolButton(String id) {"
edit peer_card.dart replace "bind.mainWol(id: id);" "        WolRelay.wol(id);"

# --- terminal: type the command after login ---
edit terminal_model.dart after "import 'package:flutter_hbb/consts.dart';" \
  "import 'package:flutter_hbb/common/widgets/wol_relay.dart';"
edit terminal_model.dart after "_terminalOpened = true;" \
  "      WolRelay.onTerminalOpened(id, message, _sendInputPayload);"

# --- terminal already open: use a new tab ---
edit terminal_tab_page.dart after "import 'package:flutter_hbb/common/widgets/dialog.dart';" \
  "import 'package:flutter_hbb/common/widgets/wol_relay.dart';"
edit terminal_tab_page.dart after "currentTab.key.substring(0, lastUnderscore) == call.arguments) {" \
"          if (WolRelay.needsNewTab(call.arguments)) {
            _addNewTerminal(call.arguments);
          }"

# All places were found: only now are the files written.
cat > "$TMP/new" <<'END_OF_FILE'
// WOL through another client (local change, not part of official RustDesk).
//
// A computer that is switched off can only be woken from its own network. This
// opens the normal RustDesk terminal on another computer from that network (the
// "helper") and types there a PowerShell command that sends the WOL packet.
// The helper needs no changes: its password and 2FA are asked as usual.
//
// The settings (helper and MAC address of each client) are saved only on this
// computer, in the local RustDesk options (RustDesk_local.toml).

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../../common.dart';
import '../../consts.dart';
import '../../desktop/widgets/popup_menu.dart';
import '../../models/peer_model.dart';
import '../../models/platform_model.dart';

/// How to wake one client.
class WolRelayTarget {
  final String helper;
  final String mac;
  final bool admin;

  WolRelayTarget(this.helper, this.mac, this.admin);

  Map<String, dynamic> toJson() =>
      {'helper': helper, 'mac': mac, 'admin': admin};
}

class WolRelay {
  static const _option = 'wol-relay';

  // The terminal runs in another window. The request is handed over through an
  // environment variable of this process, like IS_TERMINAL_ADMIN in RustDesk.
  static const _pendingKey = 'RUSTDESK_WOL_RELAY';
  static const _pendingValid = Duration(minutes: 3);

  /// Time for the remote PowerShell to start before the command is typed.
  static const _shellStart = Duration(seconds: 3);

  static final _wolEntries = Expando<bool>();

  // ---------- MAC address and command ----------

  /// Returns AA-BB-CC-DD-EE-FF, or null if [input] is not the MAC address of a
  /// network card. Nothing else can get into the command.
  static String? normalizeMac(String input) {
    final hex = input.trim().replaceAll(RegExp(r'[-:. ]'), '').toUpperCase();
    if (!RegExp(r'^[0-9A-F]{12}$').hasMatch(hex)) return null;
    if (hex == '000000000000') return null;
    // Broadcast and multicast addresses do not belong to a computer.
    if (int.parse(hex.substring(0, 2), radix: 16).isOdd) return null;
    return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join('-');
  }

  /// One line of PowerShell. The packet is sent from every IPv4 address of the
  /// helper, like the WOL function of RustDesk does.
  static String command(String mac) =>
      "\$m='$mac'; "
      r"$b=[byte[]]($m -split '-' | % {[Convert]::ToByte($_,16)}); "
      r"$p=[byte[]](,0xFF*6 + $b*16); "
      r"[Net.Dns]::GetHostAddresses([Net.Dns]::GetHostName()) | "
      r"? {$_.AddressFamily -eq 'InterNetwork'} | % { $a=$_; try { "
      r"$u=New-Object Net.Sockets.UdpClient (New-Object Net.IPEndPoint $a,0); "
      r"$u.EnableBroadcast=$true; "
      r"[void]$u.Send($p,$p.Length,'255.255.255.255',9); $u.Close(); "
      r'"WOL packet for $m sent from $a" } catch { "WOL error on ${a}: $_" } }';

  // ---------- settings ----------

  static Map<String, dynamic> _readAll() {
    try {
      final option = bind.getLocalFlutterOption(k: _option);
      if (option.isNotEmpty) return jsonDecode(option) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('wol relay: $e');
    }
    return {};
  }

  static WolRelayTarget? target(String id) {
    final t = _readAll()[id];
    if (t is! Map) return null;
    final helper = t['helper'], mac = normalizeMac('${t['mac']}');
    if (helper is! String || helper.isEmpty || mac == null) return null;
    return WolRelayTarget(helper, mac, t['admin'] == true);
  }

  static Future<void> _save(String id, WolRelayTarget? target) async {
    final all = _readAll();
    if (target == null) {
      all.remove(id);
    } else {
      all[id] = target.toJson();
    }
    await bind.setLocalFlutterOption(k: _option, v: jsonEncode(all));
  }

  // ---------- main window ----------

  /// The normal WOL, with a message instead of silently doing nothing.
  static Future<void> wol(String id) async {
    var known = false;
    try {
      final json = await bind.mainGetLanPeers();
      known = json.isNotEmpty &&
          (jsonDecode(json) as List).any((p) => p['id'] == id);
    } catch (e) {
      debugPrint('wol relay: $e');
      known = true;
    }
    if (!known) {
      showToast(
          'WOL not sent: this client was never seen in Discovered, so its MAC address is unknown.',
          timeout: const Duration(seconds: 6));
      return;
    }
    await bind.mainWol(id: id);
    showToast('WOL sent');
  }

  static void _send(BuildContext context, WolRelayTarget target) {
    bind.mainSetEnv(
        key: _pendingKey,
        value: jsonEncode({
          'helper': target.helper,
          'mac': target.mac,
          'time': DateTime.now().millisecondsSinceEpoch,
        }));
    if (target.admin) setEnvTerminalAdmin();
    connect(context, target.helper, isTerminal: true);
  }

  /// Windows clients known on this computer, id -> name, without [except].
  static Future<Map<String, String>> _helpers(String except) async {
    final result = <String, String>{};
    void collect(String json) {
      if (json.isEmpty) return;
      for (final p in jsonDecode(json) as List) {
        final id = '${p['id'] ?? ''}';
        if (id.isEmpty || id == except || p['platform'] != kPeerPlatformWindows) {
          continue;
        }
        final alias = '${p['alias'] ?? ''}', host = '${p['hostname'] ?? ''}';
        final name = alias.isNotEmpty ? alias : host;
        result.putIfAbsent(id, () => name.isEmpty ? id : '$name ($id)');
      }
    }

    try {
      collect(await bind.mainLoadRecentPeersForAb(filter: '[]'));
      collect(await bind.mainGetLanPeers());
    } catch (e) {
      debugPrint('wol relay: $e');
    }
    return result;
  }

  static Future<void> settingsDialog(BuildContext context, Peer peer) async {
    final old = target(peer.id);
    final helpers = await _helpers(peer.id);
    if (old != null) helpers.putIfAbsent(old.helper, () => old.helper);
    final ids = helpers.keys.toList()
      ..sort((a, b) =>
          helpers[a]!.toLowerCase().compareTo(helpers[b]!.toLowerCase()));
    final controller = TextEditingController(text: old?.mac ?? '');
    final filter = TextEditingController();
    final scroll = ScrollController();
    String? helper = old?.helper;
    var admin = old?.admin ?? false;
    String? macError, helperError;
    final name = peer.alias.isNotEmpty ? peer.alias : peer.id;

    gFFI.dialogManager.show((setState, close, _) {
      submit() async {
        final mac = normalizeMac(controller.text);
        setState(() {
          macError = mac == null
              ? 'Invalid MAC address'
              : null;
          helperError = helper == null
              ? 'Choose a client'
              : null;
        });
        if (mac == null || helper == null) return;
        await _save(peer.id, WolRelayTarget(helper!, mac, admin));
        close();
        showToast(translate('Successful'));
      }

      remove() async {
        await _save(peer.id, null);
        close();
        showToast(translate('Successful'));
      }

      final words = filter.text.trim().toLowerCase();
      final shown = [
        for (final id in ids)
          if (helpers[id]!.toLowerCase().contains(words)) id
      ];
      return CustomAlertDialog(
        title: Text('WOL via another client: $name'),
        contentBoxConstraints: const BoxConstraints(minWidth: 460, maxWidth: 460),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // No drop-down list here: it would open behind this dialog.
            Text(
                'Running client in the same network: '
                '${helper == null ? '-' : helpers[helper]}',
                style: const TextStyle(fontSize: 13)),
            const SizedBox(height: 6),
            TextField(
              controller: filter,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: const Icon(Icons.search, size: 18),
                hintText: 'Search by name or ID',
              ),
              onChanged: (_) => setState(() {}),
            ).workaroundFreezeLinuxMint(),
            Container(
              height: 150,
              width: double.infinity,
              decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor)),
              child: Scrollbar(
                controller: scroll,
                thumbVisibility: true,
                child: SingleChildScrollView(
                  controller: scroll,
                  child: Column(children: [
                    for (final id in shown)
                      InkWell(
                        onTap: () => setState(() {
                          helper = id;
                          helperError = null;
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 5),
                          child: Row(children: [
                            Icon(
                                id == helper
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 16),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(helpers[id]!,
                                    overflow: TextOverflow.ellipsis)),
                          ]),
                        ),
                      ),
                    if (shown.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text('No Windows client found'),
                      ),
                  ]),
                ),
              ),
            ),
            if (helperError != null)
              Text(helperError!,
                  style: TextStyle(
                      fontSize: 12, color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              decoration: InputDecoration(
                labelText: 'MAC address of the computer to wake',
                hintText: 'AA-BB-CC-DD-EE-FF',
                helperText: 'Shown on that computer by: getmac /v',
                errorText: macError,
              ),
            ).workaroundFreezeLinuxMint(),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: admin,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(
                  'Terminal as administrator (when nobody is logged in to Windows on the running client)',
                  style: const TextStyle(fontSize: 13)),
              onChanged: (v) => setState(() => admin = v == true),
            ),
          ],
        ),
        actions: [
          if (old != null)
            dialogButton('Delete', onPressed: remove, isOutline: true),
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  // ---------- menu of a client ----------

  /// Remembers which menu entry is the normal WOL.
  static MenuEntryBase<String> mark(MenuEntryBase<String> entry) {
    _wolEntries[entry] = true;
    return entry;
  }

  /// Keeps one normal WOL entry, however many times it was added, and puts the
  /// entries for WOL through another client below it.
  static List<MenuEntryBase<String>> withMenu(BuildContext context,
      List<MenuEntryBase<String>> items, Peer peer, EdgeInsets? padding) {
    final result = <MenuEntryBase<String>>[];
    var position = -1;
    for (final item in items) {
      if (_wolEntries[item] == true) {
        if (position >= 0) continue;
        position = result.length + 1;
      }
      result.add(item);
    }
    if (!isDesktop || isTerminalMenuHidden()) return result;
    if (position < 0) {
      final last = result.lastIndexWhere((e) => e is MenuEntryDivider<String>);
      position = last < 0 ? result.length : last;
    }
    final saved = target(peer.id);
    result.insertAll(position, [
      if (saved != null)
        _button('WOL via ${_name(saved.helper)}',
            padding, () => _send(context, saved)),
      _button(
          saved == null
              ? 'WOL via another client...'
              : 'WOL via another client: settings...',
          padding,
          () => settingsDialog(context, peer)),
    ]);
    return result;
  }

  static String _name(String id) {
    final alias = bind.mainGetPeerOptionSync(id: id, key: 'alias');
    return alias.isEmpty ? id : alias;
  }

  static MenuEntryButton<String> _button(
          String title, EdgeInsets? padding, VoidCallback onClick) =>
      MenuEntryButton<String>(
        childBuilder: (TextStyle? style) =>
            Text(title, style: style, overflow: TextOverflow.ellipsis),
        proc: onClick,
        padding: padding,
        dismissOnClicked: true,
      );

  // ---------- terminal window ----------

  /// MAC address waiting to be sent through [helper], or null.
  static String? _pendingMac(String helper) {
    final value = bind.mainGetEnv(key: _pendingKey);
    if (value.isEmpty) return null;
    try {
      final p = jsonDecode(value) as Map<String, dynamic>;
      final age = DateTime.now().millisecondsSinceEpoch - (p['time'] as int);
      if (age < 0 || age > _pendingValid.inMilliseconds) {
        _clearPending();
        return null;
      }
      return p['helper'] == helper ? normalizeMac('${p['mac']}') : null;
    } catch (e) {
      debugPrint('wol relay: $e');
      _clearPending();
      return null;
    }
  }

  static void _clearPending() => bind.mainSetEnv(key: _pendingKey, value: null);

  /// True if a terminal of [helper] is already open and needs a new tab for the
  /// command, so that nothing is typed into a terminal that is in use.
  static bool needsNewTab(String helper) {
    if (_pendingMac(helper) == null) return false;
    // The open connection is used, so a new administrator login is not needed.
    bind.mainSetEnv(key: 'IS_TERMINAL_ADMIN', value: null);
    return true;
  }

  /// Called when a remote terminal was opened, after login. [message] tells
  /// whether an older terminal session was resumed.
  static void onTerminalOpened(
      String peerId, String message, Future<void> Function(String) type) {
    final mac = _pendingMac(peerId);
    if (mac == null) return;
    _clearPending(); // send only once
    if (message.startsWith('Reconnected')) {
      // Something may be running there: let the user decide.
      showToast(
          'WOL not sent: an older terminal was resumed. Close it with "exit" and try again.',
          timeout: const Duration(seconds: 8));
      return;
    }
    Timer(_shellStart, () => type('${command(mac)}\r'));
  }
}
END_OF_FILE
cat "$TMP/new" > "$NEW"
cat "$TMP/peer_card.dart" > "$CARD"
cat "$TMP/terminal_model.dart" > "$MODEL"
cat "$TMP/terminal_tab_page.dart" > "$TABS"
echo "OK: WOL via another client was added."
