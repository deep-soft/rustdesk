#!/usr/bin/env bash
# pch_groups_add.sh - version 2027-01-01 22:14 (Romania time)
# Adds a "Groups" tab to RustDesk, with custom groups of clients. The group
# "Ungrouped" is automatic: the clients from "Recent sessions" that are in no
# group. The groups "Windows", "Linux", "Android" and "Mac" are automatic too.
# The groups can be reordered, exported and imported as text, and the button
# "Online" hides the clients that are switched off.
# It also keeps the field "Search" on the screen in the mode "Select" and after
# it, while it is in use.
# Written and tested for RustDesk 1.5.5.
#
# Usage:   bash pch_groups_add.sh [rustdesk-source-folder]
# (without a folder, the current folder is used)
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

set -eu
export LC_ALL=C

ROOT="${1:-.}"
W="$ROOT/flutter/lib/common/widgets"
M="$ROOT/flutter/lib/models"
NEW="$W/custom_groups.dart"

stop() { echo "ERROR: $*" >&2; echo "Nothing was changed." >&2; exit 1; }

for f in "$W/peer_card.dart" "$W/peers_view.dart" "$W/peer_tab_page.dart" "$M/peer_tab_model.dart"; do
  [ -f "$f" ] || stop "$f not found. Pass the main RustDesk folder as parameter."
done
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Working copies with Unix line endings (on Windows, git may use CRLF).
for f in "$W/peer_card.dart" "$W/peers_view.dart" "$W/peer_tab_page.dart" "$M/peer_tab_model.dart"; do
  tr -d '\r' < "$f" > "$TMP/$(basename "$f")"
  if grep -q $'\r' "$f"; then touch "$TMP/$(basename "$f").crlf"; fi
done

# edit FILE before|after|replace 'line to find' 'new text'
# The whole line must match (ignoring leading and trailing spaces) and it must
# appear exactly once.
edit() {
  local n
  n=$(LINE="$3" awk '{ s=$0; gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == ENVIRON["LINE"]) n++ } END { print n+0 }' "$TMP/$1")
  [ "$n" = 1 ] || stop "in $1 the following line appears $n times instead of once:
    $3
The RustDesk code has probably changed in this version."
  MODE="$2" LINE="$3" TEXT="$4" awk '
    { s=$0; gsub(/^[ \t]+|[ \t]+$/, "", s) }
    s == ENVIRON["LINE"] {
      if (ENVIRON["MODE"] == "before") { print ENVIRON["TEXT"]; print; next }
      if (ENVIRON["MODE"] == "after")  { print; print ENVIRON["TEXT"]; next }
      print ENVIRON["TEXT"]; next
    }
    { print }' "$TMP/$1" > "$TMP/x"
  mv "$TMP/x" "$TMP/$1"
}

# --- list of tabs ---
edit peer_tab_model.dart after "import 'package:flutter_hbb/consts.dart';" \
  "import 'package:flutter_hbb/common/widgets/custom_groups.dart';"
edit peer_tab_model.dart after "group," "  custom,"
edit peer_tab_model.dart replace "static const int maxTabCount = 5;" \
  "  static const int maxTabCount = 6;"
edit peer_tab_model.dart after "'Accessible devices'," "    'Custom groups',"
edit peer_tab_model.dart after "IconFont.deviceGroupFill," "    Icons.folder_special,"
edit peer_tab_model.dart after "!(bind.isDisableGroupPanel() || bind.isDisableAccount())," "    true,"
# "Select All" adds the clients on the screen to the ones already selected, and
# its button follows the changes made in "Search".
edit peer_tab_model.dart after "import 'package:flutter/material.dart';" \
  "import 'package:flutter/foundation.dart';"
edit peer_tab_model.dart after "final isPreEmpty = _currentTabCachedPeers.isEmpty;" \
"      final listChanged = _multiSelectionMode &&
          !listEquals(_currentTabCachedPeers.map((p) => p.id).toList(),
              peers.map((p) => p.id).toList());"
edit peer_tab_model.dart replace "if (isPreEmpty != isNowEmpty) {" \
  "      if (isPreEmpty != isNowEmpty || listChanged) {"
edit peer_tab_model.dart replace "_selectedPeers = _currentTabCachedPeers.toList();" \
"    final selectedIds = _selectedPeers.map((p) => p.id).toSet();
    _selectedPeers.addAll(
        _currentTabCachedPeers.where((p) => !selectedIds.contains(p.id)));"
edit peer_tab_model.dart before "return translate(tabNames[index]);" \
  "      if (index == PeerTabIndex.custom.index) return CustomGroups.tabTitle;"

# --- list of clients in a tab ---
edit peers_view.dart after "import 'peer_card.dart';" "import 'custom_groups.dart';"
edit peers_view.dart before "case PeerTabIndex.group:" \
"      case PeerTabIndex.custom:
        peers = CustomGroups.peersModel;
        break;"

# --- page with the tabs ---
edit peer_tab_page.dart after "import 'package:flutter_hbb/common/widgets/address_book.dart';" \
  "import 'package:flutter_hbb/common/widgets/custom_groups.dart';"
edit peer_tab_page.dart before "RelativeRect? mobileTabContextMenuPos;" "@@TABS@@"
edit peer_tab_page.dart after "addSelectionToFav()," "              CustomGroups.selectionButton(model),"
edit peer_tab_page.dart before "switch (model.currentTab) {" \
"            if (model.currentTab == PeerTabIndex.custom.index) {
              await CustomGroups.removeFromCurrent(
                  peers.map((p) => p.id).toList());
              model.setMultiSelectionMode(false);
              return;
            }"
# Nothing can be removed from the automatic groups.
edit peer_tab_page.dart before "if (model.currentTab == PeerTabIndex.group.index) {" \
"    if (model.currentTab == PeerTabIndex.custom.index &&
        CustomGroups.isAutomatic) {
      return Offstage();
    }"
# "Search" in the mode "Select". RustDesk builds the field again when this mode
# starts and ends, so "static" makes it remember that it was open.
edit peer_tab_page.dart replace "var drawer = false;" "  static var drawer = false;"
edit peer_tab_page.dart replace "autofocus: true," \
  "                        autofocus: peerSearchTextController.text.isEmpty,"
edit peer_tab_page.dart before "selectionCount(model.selectedPeers.length)," "@@SEARCH@@"
# It goes before the "Row(" found two lines above this mark.
awk '
  { line[NR]=$0 }
  $0 == "@@SEARCH@@" { mark=NR }
  END {
    if (!mark || line[mark-2] != "        Row(") exit 3
    for (i=1; i<=NR; i++) {
      if (i == mark-2) {
        print "        if (peerSearchText.value.isNotEmpty || _PeerSearchBarState.drawer)"
        print "          Expanded("
        print "            child: Align("
        print "              alignment: Alignment.centerRight,"
        print "              child: const PeerSearchBar().marginOnly(left: 6, right: 8),"
        print "            ),"
        print "          ),"
      }
      if (i != mark) print line[i]
    }
  }' "$TMP/peer_tab_page.dart" > "$TMP/x" || stop "in peer_tab_page.dart the bar shown after Select looks different."
mv "$TMP/x" "$TMP/peer_tab_page.dart"
edit peer_tab_page.dart replace "model.selectedPeers.length >= model.currentTabCachedPeers.length," \
"          model.currentTabCachedPeers.every((p) => model.isPeerSelected(p.id)),"
# The new tab goes before the "];" that closes the list of tabs.
awk '
  { line[NR]=$0 }
  $0 == "@@TABS@@" { mark=NR }
  END {
    if (!mark || line[mark-1] != "  ];") exit 3
    for (i=1; i<=NR; i++) {
      if (i == mark-1) {
        print "    _TabEntry(CustomGroupsView("
        print "      menuPadding: _menuPadding(),"
        print "    )),"
      }
      if (i != mark) print line[i]
    }
  }' "$TMP/peer_tab_page.dart" > "$TMP/x" || stop "in peer_tab_page.dart the list of tabs (entries) looks different."
mv "$TMP/x" "$TMP/peer_tab_page.dart"

# --- card and menu of a client ---
edit peer_card.dart after "import '../../desktop/widgets/popup_menu.dart';" "import 'custom_groups.dart';"
edit peer_card.dart replace "(await _buildMenuItems(context))" \
"      CustomGroups.withMenu(
              await _buildMenuItems(context), peer, menuPadding)"
edit peer_card.dart before "case PeerTabIndex.group:" \
"            case PeerTabIndex.custom:
              await CustomGroups.removeFromCurrent([id]);
              break;"
cat >> "$TMP/peer_card.dart" <<'END_OF_CARD'

// Card of a client in the "Groups" tab (local change, see custom_groups.dart).
class CustomGroupPeerCard extends BasePeerCard {
  CustomGroupPeerCard({required Peer peer, EdgeInsets? menuPadding, Key? key})
      : super(
            peer: peer,
            tab: PeerTabIndex.custom,
            menuPadding: menuPadding,
            key: key);

  @override
  Future<List<MenuEntryBase<String>>> _buildMenuItems(
      BuildContext context) async {
    final menuItems = await _buildConnectionMenuItems(context);
    menuItems.add(MenuEntryDivider());
    menuItems.add(_wolAction(peer.id));
    if (isWindows) {
      menuItems.add(_createShortCutAction(peer.id));
    }
    menuItems.add(_renameAction(peer.id));
    if (await bind.mainPeerHasPassword(id: peer.id)) {
      menuItems.add(_unrememberPasswordAction(peer.id));
    }
    menuItems.add(MenuEntryDivider());
    if (CustomGroups.isAutomatic) return menuItems;
    menuItems.add(MenuEntryButton<String>(
      childBuilder: (TextStyle? style) => Text(
        'Remove from group',
        style: style?.copyWith(color: Colors.red),
      ),
      proc: () => CustomGroups.removeFromCurrent([peer.id]),
      padding: menuPadding,
      dismissOnClicked: true,
    ));
    return menuItems;
  }

  @protected
  @override
  void _update() => CustomGroups.load();
}
END_OF_CARD

cat > "$TMP/custom_groups.dart" <<'END_OF_GROUPS'
// Custom groups of clients (local change, not part of official RustDesk).
//
// Groups are created, renamed and deleted from within the program. They are saved
// only on this computer, in the local RustDesk options (RustDesk_local.toml).
// Nothing is sent to any server.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../common.dart';
import '../../desktop/widgets/popup_menu.dart';
import '../../models/peer_model.dart';
import '../../models/peer_tab_model.dart';
import '../../models/platform_model.dart';
import '../../models/state_model.dart';
import 'dialog.dart';
import 'peer_card.dart';
import 'peers_view.dart';

/// A group: a name and the list of RustDesk IDs in it.
class CustomGroup {
  String name;
  final List<String> ids;

  CustomGroup(this.name, this.ids);

  Map<String, dynamic> toJson() => {'name': name, 'ids': ids};
}

/// A group filled by the program with clients from "Recent sessions".
class AutoGroup {
  final String name;

  /// The platform, as named by RustDesk, or null for the clients in no group.
  final String? platform;

  /// Number of clients in it, or -1 until they are counted.
  final RxInt count = (-1).obs;

  AutoGroup(this.name, this.platform);
}

class CustomGroups {
  static const _optionGroups = 'custom-groups';
  static const _optionCurrent = 'custom-groups-current';
  static const _loadEvent = 'load_custom_group_peers';

  static final RxList<CustomGroup> groups = _read().obs;
  static final RxInt _current =
      (int.tryParse(bind.getLocalFlutterOption(k: _optionCurrent)) ?? 0).obs;
  static int _loadSeq = 0;

  static final Peers peersModel = Peers(
      name: 'custom group peer', loadEvent: _loadEvent, getInitPeers: null);

  static String get tabTitle => 'Groups';

  /// Saved and selected as -1, -2 and so on, so do not change the order.
  static final autoGroups = [
    AutoGroup('Ungrouped', null),
    AutoGroup('Windows', 'Windows'),
    AutoGroup('Linux', 'Linux'),
    AutoGroup('Android', 'Android'),
    AutoGroup('Mac', 'Mac OS'),
  ];

  // ---------- load and save ----------

  static List<CustomGroup> _read() {
    final result = <CustomGroup>[];
    try {
      final option = bind.getLocalFlutterOption(k: _optionGroups);
      if (option.isEmpty) return result;
      for (final g in jsonDecode(option) as List) {
        result.add(CustomGroup(g['name'] as String,
            (g['ids'] as List).map((e) => e.toString()).toSet().toList()));
      }
    } catch (e) {
      debugPrint('custom groups: $e');
    }
    return result;
  }

  static Future<void> _save() async {
    groups.refresh();
    await bind.setLocalFlutterOption(k: _optionGroups, v: jsonEncode(groups));
  }

  // ---------- selected group ----------

  static int get currentIndex {
    final index = _current.value;
    if (index < 0) return index.clamp(-autoGroups.length, -1).toInt();
    return groups.isEmpty ? -1 : index.clamp(0, groups.length - 1).toInt();
  }

  static bool get isAutomatic => currentIndex < 0;

  /// The selected group, or null for an automatic one.
  static CustomGroup? get current => isAutomatic ? null : groups[currentIndex];

  static Future<void> _setCurrent(int index) async {
    _current.value = index;
    await bind.setLocalFlutterOption(k: _optionCurrent, v: index.toString());
  }

  static Future<void> select(int index) async {
    if (gFFI.peerTabModel.multiSelectionMode) {
      gFFI.peerTabModel.setMultiSelectionMode(false);
    }
    await _setCurrent(index);
    await load();
  }

  /// The clients from "Recent sessions", for each automatic group.
  static Future<List<List>> _automatic() async {
    final result = [for (final _ in autoGroups) []];
    try {
      // With an empty list, this function returns all clients.
      final json = await bind.mainLoadRecentPeersForAb(filter: '[]');
      final grouped = {for (final g in groups) ...g.ids};
      for (final p in json.isEmpty ? [] : jsonDecode(json) as List) {
        for (var i = 0; i < autoGroups.length; i++) {
          final platform = autoGroups[i].platform;
          if (platform == null
              ? !grouped.contains(p['id'])
              : platform == p['platform']) {
            result[i].add(p);
          }
        }
      }
    } catch (e) {
      debugPrint('custom groups: $e');
    }
    return result;
  }

  static Future<void> _show(List peers) => platformFFI
      .tryHandle({'name': _loadEvent, 'peers': jsonEncode(peers)});

  /// Loads and shows the clients of the selected group.
  static Future<void> load() async {
    final seq = ++_loadSeq;
    final index = currentIndex;
    final ids = current?.ids.toList() ?? <String>[];
    // Do not notify the UI while it is being built.
    await Future.delayed(Duration.zero);
    final found = <String, dynamic>{};
    void collect(String json) {
      if (json.isEmpty) return;
      for (final p in jsonDecode(json) as List) {
        final id = p['id'];
        if (ids.contains(id)) found.putIfAbsent(id, () => p);
      }
    }

    // Note: with an empty list, the function below would return all clients.
    if (ids.isNotEmpty) {
      try {
        collect(
            await bind.mainLoadRecentPeersForAb(filter: jsonEncode(ids)));
        collect(await bind.mainGetLanPeers());
      } catch (e) {
        debugPrint('custom groups: $e');
      }
      // Clients deleted from Recent stay in the group, with their ID only.
      for (final id in ids) {
        found.putIfAbsent(id, () => {'id': id});
      }
    }
    if (seq != _loadSeq) return; // another group was selected meanwhile
    // A normal group is shown first, then the others are counted.
    if (index >= 0) await _show(found.values.toList());
    final automatic = await _automatic();
    if (seq != _loadSeq) return;
    for (var i = 0; i < autoGroups.length; i++) {
      autoGroups[i].count.value = automatic[i].length;
    }
    if (index < 0) await _show(automatic[-index - 1]);
    if (onlineOnly.value) _queryOnline();
  }

  // ---------- "Online" ----------

  /// Show only the clients that are online.
  static final RxBool onlineOnly = false.obs;
  static Timer? _onlineTimer;

  static Future<void> setOnlineOnly(bool on) async {
    if (gFFI.peerTabModel.multiSelectionMode) {
      gFFI.peerTabModel.setMultiSelectionMode(false);
    }
    onlineOnly.value = on;
    _onlineTimer?.cancel();
    _onlineTimer = !on
        ? null
        : Timer.periodic(const Duration(seconds: 6), (_) {
            if (gFFI.peerTabModel.currentTab == PeerTabIndex.custom.index &&
                stateGlobal.isFocused.value) {
              _queryOnline();
            }
          });
    await load();
  }

  /// RustDesk asks the server only about the clients on the screen, so a hidden
  /// one would not come back when it is switched on. This asks about all.
  static void _queryOnline() {
    final ids = peersModel.peers.map((p) => p.id).toList();
    if (ids.isNotEmpty) bind.queryOnlines(ids: ids);
  }

  // ---------- changes ----------

  static Future<void> addPeers(CustomGroup group, Iterable<String> ids) async {
    for (final id in ids) {
      if (!group.ids.contains(id)) group.ids.add(id);
    }
    await _save();
    await load();
    showToast(translate('Successful'));
  }

  static Future<void> removePeers(
      CustomGroup group, Iterable<String> ids) async {
    final toRemove = ids.toSet();
    group.ids.removeWhere(toRemove.contains);
    await _save();
    await load();
    showToast(translate('Successful'));
  }

  static Future<void> removeFromCurrent(Iterable<String> ids) async {
    final group = current;
    if (group != null) await removePeers(group, ids);
  }

  static Future<void> _delete(CustomGroup group) async {
    final index = groups.indexOf(group);
    if (index < 0) return;
    final selected = currentIndex;
    groups.removeAt(index);
    await _save();
    await select(
        index < selected ? selected - 1 : selected.clamp(0, groups.length));
  }

  /// Moves the selected group to the left (-1) or to the right (1).
  static Future<void> moveCurrent(int step) async {
    final from = currentIndex;
    final to = from + step;
    if (from < 0 || to < 0 || to >= groups.length) return;
    groups.insert(to, groups.removeAt(from));
    await _setCurrent(to);
    await _save();
  }

  static void confirmDelete(CustomGroup group) {
    deleteConfirmDialog(
        () => _delete(group), '${translate('Delete')} "${group.name}"?');
  }

  /// Dialog for a new group ([group] is missing) or for renaming one.
  /// [ids] are the clients added to the new group right away.
  static void editDialog({CustomGroup? group, List<String> ids = const []}) {
    final controller = TextEditingController(text: group?.name ?? '');
    String? error;
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        final name = controller.text.trim();
        if (name.isEmpty) {
          setState(() => error = 'Enter a name');
          return;
        }
        bool same(String other) => other.toLowerCase() == name.toLowerCase();
        if (groups.any((g) => g != group && same(g.name)) ||
            (group?.name != name && autoGroups.any((g) => same(g.name)))) {
          setState(() => error =
              'Name already exists');
          return;
        }
        close();
        if (group != null) {
          group.name = name;
          await _save();
        } else {
          if (ids.isNotEmpty && isAutomatic) {
            await _setCurrent(currentIndex);
          }
          groups.add(CustomGroup(name, ids.toSet().toList()));
          await _save();
          // From another tab (e.g. Recent), keep the selected group.
          if (ids.isEmpty) {
            await select(groups.length - 1);
          } else {
            await load();
            showToast(translate('Successful'));
          }
        }
      }

      return CustomAlertDialog(
        title: Text(
            group == null ? 'New group' : translate('Rename')),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration:
              InputDecoration(labelText: translate('Name'), errorText: error),
        ).workaroundFreezeLinuxMint(),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('OK', onPressed: submit),
        ],
        onSubmit: submit,
        onCancel: close,
      );
    });
  }

  // ---------- export and import ----------

  // The text looks like this; what follows after "#" is only a comment:
  //   [Office]
  //   123456789  # OFFICE-PC

  static Future<String> exportText() async {
    final names = <String, String>{};
    try {
      final json = await bind.mainLoadRecentPeersForAb(filter: '[]');
      for (final p in json.isEmpty ? [] : jsonDecode(json) as List) {
        final alias = '${p['alias'] ?? ''}';
        names[p['id']] = (alias.isEmpty ? '${p['hostname'] ?? ''}' : alias)
            .replaceAll(RegExp(r'\s+'), ' ');
      }
    } catch (e) {
      debugPrint('custom groups: $e');
    }
    final text = StringBuffer('# RustDesk groups\n');
    for (final g in groups) {
      text.write('\n[${g.name}]\n');
      for (final id in g.ids) {
        final name = names[id] ?? '';
        text.write(name.isEmpty ? '$id\n' : '$id  # $name\n');
      }
    }
    return text.toString();
  }

  static Future<void> exportToClipboard() async {
    final text = await exportText();
    // Some Windows programs show everything on one line without "\r\n".
    await Clipboard.setData(ClipboardData(
        text: isWindows ? text.replaceAll('\n', '\r\n') : text));
    showToast('${translate('Copied')}: ${groups.length}');
  }

  static List<CustomGroup> parseText(String text) {
    final result = <CustomGroup>[];
    for (var line in const LineSplitter().convert(text)) {
      line = line.trim();
      if (line.startsWith('[') && line.endsWith(']')) {
        final name = line.substring(1, line.length - 1).trim();
        if (name.isNotEmpty) result.add(CustomGroup(name, []));
        continue;
      }
      final id = line.split('#').first.replaceAll(RegExp(r'\s'), '');
      if (id.isNotEmpty && result.isNotEmpty) result.last.ids.add(id);
    }
    return result;
  }

  /// Adds the groups and the clients that are missing. Nothing is deleted.
  static Future<void> importGroups(List<CustomGroup> imported) async {
    final selected = currentIndex;
    var newGroups = 0, newClients = 0;
    for (final from in imported) {
      var to = groups.firstWhereOrNull(
          (g) => g.name.toLowerCase() == from.name.toLowerCase());
      if (to == null) {
        to = CustomGroup(from.name, []);
        groups.add(to);
        newGroups++;
      }
      for (final id in from.ids) {
        if (to.ids.contains(id)) continue;
        to.ids.add(id);
        newClients++;
      }
    }
    await _setCurrent(selected);
    await _save();
    await load();
    showToast('New groups: $newGroups, added clients: $newClients');
  }

  static Future<void> importDialog() async {
    // Start with the text from the clipboard, if it contains groups.
    var text = '';
    try {
      text = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    } catch (e) {
      debugPrint('custom groups: $e');
    }
    if (parseText(text).isEmpty) text = '';
    final controller =
        TextEditingController(text: text.replaceAll('\r\n', '\n'));
    String? error;
    gFFI.dialogManager.show((setState, close, context) {
      submit() async {
        final imported = parseText(controller.text);
        if (imported.isEmpty) {
          setState(() => error = 'No group found. Example: [Office]');
          return;
        }
        close();
        await importGroups(imported);
      }

      return CustomAlertDialog(
        title: const Text('Import groups'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 10,
          maxLines: 10,
          decoration: InputDecoration(
              hintText: '[Office]\n123456789', errorText: error),
        ).workaroundFreezeLinuxMint(),
        actions: [
          dialogButton('Cancel', onPressed: close, isOutline: true),
          dialogButton('Import', onPressed: submit),
        ],
        onCancel: close,
      );
    });
  }

  // ---------- menu of a client ----------

  /// Adds the "Groups" submenu to the menu of a client, before the last divider.
  static List<MenuEntryBase<String>> withMenu(
      List<MenuEntryBase<String>> items, Peer peer, EdgeInsets? padding) {
    final submenu = MenuEntrySubMenu<String>(
      text: tabTitle,
      dismissParentOnCanceled: true,
      arrowScale: 1.0,
      padding: padding,
      entries: [
        for (final group in groups)
          _menuButton(
              group.name,
              group.ids.contains(peer.id)
                  ? Icons.check_box
                  : Icons.check_box_outline_blank,
              padding,
              () => group.ids.contains(peer.id)
                  ? removePeers(group, [peer.id])
                  : addPeers(group, [peer.id])),
        _menuButton('New group...', Icons.add, padding,
            () => editDialog(ids: [peer.id])),
      ],
    );
    final result = items.toList();
    final last = result.lastIndexWhere((e) => e is MenuEntryDivider<String>);
    result.insert(last < 0 ? result.length : last, submenu);
    if (result.last is MenuEntryDivider<String>) result.removeLast();
    return result;
  }

  static MenuEntryButton<String> _menuButton(String title, IconData icon,
          EdgeInsets? padding, VoidCallback onClick) =>
      MenuEntryButton<String>(
        childBuilder: (TextStyle? style) => Row(children: [
          Icon(icon, size: 16, color: style?.color),
          const SizedBox(width: 8),
          Flexible(
              child:
                  Text(title, style: style, overflow: TextOverflow.ellipsis)),
        ]),
        proc: onClick,
        padding: padding,
        dismissOnClicked: true,
      );

  // ---------- multiple selection ----------

  /// Button that adds all selected clients to a group.
  static Widget selectionButton(PeerTabModel model) {
    return PopupMenuButton<int>(
      tooltip: 'Add to group',
      padding: EdgeInsets.zero,
      onSelected: (index) {
        final ids = model.selectedPeers.map((p) => p.id).toList();
        model.setMultiSelectionMode(false);
        if (index < 0) {
          editDialog(ids: ids);
        } else if (index < groups.length) {
          addPeers(groups[index], ids);
        }
      },
      itemBuilder: (context) => [
        for (var i = 0; i < groups.length; i++)
          PopupMenuItem(value: i, height: 36, child: Text(groups[i].name)),
        PopupMenuItem(
            value: -1,
            height: 36,
            child: Text('New group...')),
      ],
      child: const Icon(Icons.create_new_folder).marginOnly(left: 6),
    );
  }
}

/// The "Groups" tab: a row with the group names and the clients below it.
class CustomGroupsView extends StatelessWidget {
  final EdgeInsets? menuPadding;

  const CustomGroupsView({Key? key, this.menuPadding}) : super(key: key);

  Widget _button(IconData icon, String tooltip, VoidCallback? onPressed) =>
      IconButton(
        icon: Icon(icon, size: 18),
        tooltip: tooltip,
        onPressed: onPressed,
        visualDensity: VisualDensity.compact,
        splashRadius: 16,
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Obx(() {
          final group = CustomGroups.current;
          final index = CustomGroups.currentIndex;
          return Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < CustomGroups.groups.length; i++)
                ChoiceChip(
                  label: Text(
                      '${CustomGroups.groups[i].name} (${CustomGroups.groups[i].ids.length})'),
                  selected: i == index,
                  onSelected: (_) => CustomGroups.select(i),
                ),
              // A platform without clients is not shown.
              for (var i = 0; i < CustomGroups.autoGroups.length; i++)
                if (i == 0 ||
                    CustomGroups.autoGroups[i].count.value > 0 ||
                    index == -i - 1)
                  ChoiceChip(
                    label: Text(CustomGroups.autoGroups[i].count.value < 0
                        ? CustomGroups.autoGroups[i].name
                        : '${CustomGroups.autoGroups[i].name} (${CustomGroups.autoGroups[i].count.value})'),
                    selected: index == -i - 1,
                    onSelected: (_) => CustomGroups.select(-i - 1),
                  ),
              FilterChip(
                label: const Text('Online'),
                tooltip: 'Show only the clients that are online',
                selected: CustomGroups.onlineOnly.value,
                onSelected: CustomGroups.setOnlineOnly,
              ),
              _button(Icons.add, 'New group',
                  () => CustomGroups.editDialog()),
              if (group != null) ...[
                _button(Icons.arrow_back, 'Move left',
                    index > 0 ? () => CustomGroups.moveCurrent(-1) : null),
                _button(
                    Icons.arrow_forward,
                    'Move right',
                    index < CustomGroups.groups.length - 1
                        ? () => CustomGroups.moveCurrent(1)
                        : null),
                _button(Icons.edit, translate('Rename'),
                    () => CustomGroups.editDialog(group: group)),
                _button(Icons.delete_outline, translate('Delete'),
                    () => CustomGroups.confirmDelete(group)),
              ],
              PopupMenuButton<VoidCallback>(
                tooltip: 'Export / Import',
                padding: EdgeInsets.zero,
                onSelected: (action) => action(),
                itemBuilder: (_) => const [
                  PopupMenuItem(
                      value: CustomGroups.exportToClipboard,
                      height: 36,
                      child: Text('Export to clipboard')),
                  PopupMenuItem(
                      value: CustomGroups.importDialog,
                      height: 36,
                      child: Text('Import...')),
                ],
                child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.import_export, size: 18)),
              ),
            ],
          );
        }).marginOnly(bottom: 8),
        Expanded(child: _CustomGroupPeersView(menuPadding: menuPadding)),
      ],
    );
  }
}

class _CustomGroupPeersView extends BasePeersView {
  _CustomGroupPeersView({EdgeInsets? menuPadding})
      : super(
          peerTabIndex: PeerTabIndex.custom,
          peerFilter: (Peer peer) =>
              !CustomGroups.onlineOnly.value || peer.online,
          peerCardBuilder: (Peer peer) =>
              CustomGroupPeerCard(peer: peer, menuPadding: menuPadding),
        );

  @override
  Widget build(BuildContext context) {
    final widget = super.build(context);
    CustomGroups.load();
    return widget;
  }
}
END_OF_GROUPS

# All checks passed: only now are the files written.
# Files that had Windows line endings get them back.
put() {
  if [ -e "$TMP/$1.crlf" ]; then
    awk '{ printf "%s\r\n", $0 }' "$TMP/$1" > "$2/$1"
  else
    cp "$TMP/$1" "$2/$1"
  fi
}
put peer_tab_model.dart "$M"
for f in peers_view.dart peer_tab_page.dart peer_card.dart custom_groups.dart; do
  put "$f" "$W"
done

echo "Done: changed 4 files and added custom_groups.dart."
echo "Now build RustDesk as usual."
