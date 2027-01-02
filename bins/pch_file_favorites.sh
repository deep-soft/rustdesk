#!/usr/bin/env bash
# pch_file_favorites.sh - version 2027-01-01 22:48 (Romania time)
# Adds a star button next to "Home" in both panels of "File Transfer".
# It opens a list of favorite folders: "Add current folder", then the saved
# folders (click = open, x = remove from the list).
#   Local panel:  one list, the same for all the clients.
#   Remote panel: each client has its own list.
# The lists are saved on this computer, in RustDesk_local.toml. Only the
# computer you control from needs this change.
# Written and tested for RustDesk 1.5.5. It does not depend on other scripts.
#
# Usage:   bash pch_file_favorites.sh [rustdesk-source-folder]
#
# The script first checks ALL the places it has to change. If one is missing or
# appears more than once, it stops with a message and changes no file.

set -eu
export LC_ALL=C

ROOT="${1:-.}"
PAGE="$ROOT/flutter/lib/desktop/pages/file_manager_page.dart"
NEW="$ROOT/flutter/lib/common/widgets/file_favorites.dart"

stop() { echo "::error::$*"; echo "Nothing was changed."; exit 1; }

[ -f "$PAGE" ] || stop "$PAGE not found"
[ ! -e "$NEW" ] || stop "the patch seems to be already applied ($NEW exists)"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Two lines are added:
# 1. the import, after the line IMPORT
# 2. the button, between "Home" and "Create Folder": before the line
#    "MenuButton(" that is followed by the line CREATE
# Each place must appear exactly once. Windows line endings are kept.
IMPORT="import 'package:flutter_hbb/common/widgets/dialog.dart';" \
CREATE="tooltip: translate('Create Folder')," \
awk '
  {
    s = $0
    cr = sub(/\r$/, "", s) ? "\r" : ""
    gsub(/^[ \t]+|[ \t]+$/, "", s)
  }
  s == ENVIRON["CREATE"] && before == "MenuButton(" {
    buttons++
    print "                    FileFavorites.button(controller, _ffi.id)," cr
  }
  NR > 1 { print line }
  { line = $0; before = s }
  s == ENVIRON["IMPORT"] {
    imports++
    line = line "\n" "import \047package:flutter_hbb/common/widgets/file_favorites.dart\047;" cr
  }
  END { print line; exit !(imports == 1 && buttons == 1) }
' "$PAGE" > "$TMP/page" ||
  stop "the import or the button \"Create Folder\" was not found exactly once in $PAGE"

# All places were found: only now are the files written.
cat > "$NEW" <<'END_OF_FILE'
// Favorite folders in "File Transfer" (local change, not part of official
// RustDesk).

import 'dart:async';
import 'dart:convert';

import 'package:extended_text/extended_text.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/desktop/widgets/menu_button.dart';
import 'package:flutter_hbb/models/file_model.dart';
import 'package:flutter_hbb/models/platform_model.dart';

class FileFavorites {
  final FileController controller;

  /// The ID of the client.
  final String id;

  FileFavorites(this.controller, this.id);

  /// The name of the saved list: one for "local", one for each remote client.
  String get _option => controller.isLocal
      ? 'file-favorites-local'
      : 'file-favorites-remote-$id';

  String get currentFolder => controller.directory.value.path;

  /// The list is always read again, because another window may have changed it.
  List<String> load() {
    try {
      final text = bind.getLocalFlutterOption(k: _option);
      return text.isEmpty ? [] : List<String>.from(jsonDecode(text));
    } catch (e) {
      debugPrint('file favorites: $e');
      return [];
    }
  }

  Future<void> _save(List<String> folders) => bind.setLocalFlutterOption(
      k: _option, v: folders.isEmpty ? '' : jsonEncode(folders));

  /// On Windows C:\Temp, c:\temp and C:\Temp\ are the same folder.
  bool same(String a, String b) => _simple(a) == _simple(b);

  String _simple(String path) {
    if (controller.options.value.isWindows) {
      path = path.replaceAll('/', r'\').toLowerCase();
    }
    final last = path.isEmpty ? '' : path[path.length - 1];
    return path.length > 1 && (last == '/' || last == r'\')
        ? path.substring(0, path.length - 1)
        : path;
  }

  Future<void> add(String folder) async {
    final folders = load();
    if (folder.isEmpty || folders.any((f) => same(f, folder))) return;
    await _save(folders..add(folder));
  }

  Future<void> remove(String folder) =>
      _save(load()..removeWhere((f) => same(f, folder)));

  /// Opens a folder. If that is not possible, the panel stays where it is.
  Future<void> open(String folder) async {
    final start = currentFolder;
    var told = false;
    // Clients older than 1.5 do not answer at all when the folder is missing,
    // and RustDesk waits 30 seconds.
    final timer = Timer(const Duration(seconds: 5), () {
      if (currentFolder != start) return;
      told = true;
      showToast('No answer, the folder may not exist:\n$folder',
          timeout: const Duration(seconds: 5));
    });
    final opened = await controller.openDirectory(folder);
    timer.cancel();
    if (!opened && !told) {
      showToast('Cannot open the folder:\n$folder',
          timeout: const Duration(seconds: 5));
    }
  }

  /// The star button.
  static Widget button(FileController controller, String id) =>
      Builder(builder: (context) {
        return MenuButton(
          tooltip: 'Favorites',
          padding: const EdgeInsets.only(right: 3),
          onPressed: () => FileFavorites(controller, id)._showList(context),
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(Icons.star_rounded,
                size: 24, color: Theme.of(context).tabBarTheme.labelColor),
          ),
          color: Theme.of(context).cardColor,
          hoverColor: Theme.of(context).hoverColor,
        );
      });

  Future<void> _showList(BuildContext context) async {
    // The list opens under the button.
    final button = context.findRenderObject() as RenderBox;
    final screen =
        Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
    final corner = button.localToGlobal(Offset(0, button.size.height),
        ancestor: screen);
    final folder = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
          corner.dx,
          corner.dy,
          screen.size.width - corner.dx - button.size.width,
          screen.size.height - corner.dy),
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 420),
      items: [_FavoritesList(this)],
    );
    if (folder != null) await open(folder);
  }
}

/// The content of the popup. It stays open after add and remove.
class _FavoritesList extends PopupMenuEntry<String> {
  final FileFavorites favorites;
  const _FavoritesList(this.favorites);

  @override
  double get height => 36;

  @override
  bool represents(String? value) => false;

  @override
  State<_FavoritesList> createState() => _FavoritesListState();
}

class _FavoritesListState extends State<_FavoritesList> {
  FileFavorites get favorites => widget.favorites;

  Future<void> _change(Future<void> change) async {
    await change;
    if (mounted) setState(() {});
  }

  Widget _addRow(List<String> folders) {
    final current = favorites.currentFolder;
    final saved = folders.any((f) => favorites.same(f, current));
    final enabled = current.isNotEmpty && !saved;
    final grey = Theme.of(context).hintColor;
    return InkWell(
      onTap: enabled ? () => _change(favorites.add(current)) : null,
      child: SizedBox(
        height: 36,
        child: Row(children: [
          const SizedBox(width: 12),
          Icon(saved ? Icons.check : Icons.add,
              size: 18, color: enabled ? MyTheme.accent : grey),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              saved ? 'Current folder is in the list' : 'Add current folder',
              overflow: TextOverflow.ellipsis,
              style: enabled ? null : TextStyle(color: grey),
            ),
          ),
          const SizedBox(width: 12),
        ]),
      ),
    );
  }

  Widget _folderRow(String folder) {
    return InkWell(
      onTap: () => Navigator.pop(context, folder),
      child: SizedBox(
        height: 36,
        child: Row(children: [
          const SizedBox(width: 12),
          Expanded(
            child: Tooltip(
              message: folder,
              waitDuration: const Duration(milliseconds: 500),
              // A long path is shortened in the middle.
              child: ExtendedText(
                folder,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                overflowWidget: const TextOverflowWidget(
                  position: TextOverflowPosition.middle,
                  child: Text('...'),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Remove from the list',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 32, height: 32),
            iconSize: 16,
            splashRadius: 16,
            icon: const Icon(Icons.close),
            onPressed: () => _change(favorites.remove(folder)),
          ),
          const SizedBox(width: 4),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final folders = favorites.load();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _addRow(folders),
        if (folders.isNotEmpty) const Divider(height: 9),
        for (final folder in folders) _folderRow(folder),
      ],
    );
  }
}
END_OF_FILE
cat "$TMP/page" > "$PAGE"
echo "OK: favorite folders in File Transfer were added."
