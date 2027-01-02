#!/usr/bin/env bash
# pch_english_only.sh - version 2026-12-30 02:45 (Romania time)
# Keeps only the English language in RustDesk. It edits the official src/lang.rs
# instead of replacing it with a copy that becomes outdated.
# Written for RustDesk 1.5.5.
#
# Usage:   bash pch_english_only.sh [rustdesk-source-folder]

set -eu
export LC_ALL=C
F="${1:-.}/src/lang.rs"
stop() { echo "::error::$*. $F was not changed."; exit 1; }
[ -f "$F" ] || stop "$F not found"

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT

# Removes three kinds of lines, for every language except "en":
#   mod xx;     ("xx", "Name"),     "xx" => xx::T.deref(),
awk '
  { s = $0; gsub(/^[ \t]+|[ \t\r]+$/, "", s) }
  s ~ /^mod [A-Za-z_]+;$/ && s != "mod en;"          { next }
  /^pub const LANGS/                                  { langs = 1 }
  langs && s ~ /^\("[a-z-]+", ".*"\),$/ && s !~ /^\("en",/ { next }
  langs && s == "];"                                  { langs = 0 }
  s ~ /^"[a-z-]+" => [A-Za-z_]+::T\.deref\(\),$/      { next }
  { print }' "$F" > "$TMP"

count() { tr -d '\r' < "$TMP" | grep -cE "$1" || true; }
[ "$(count '^mod [A-Za-z_]+;$')" = 1 ] && [ "$(count '^mod en;$')" = 1 ] ||
  stop "the list of modules in lang.rs looks different"
[ "$(count '^    \("[a-z-]+", ".*"\),$')" = 1 ] && [ "$(count '^    \("en", "English"\),$')" = 1 ] ||
  stop "the LANGS list in lang.rs looks different"
[ "$(count '^ +_ => en::T\.deref\(\),$')" = 1 ] ||
  stop "the language selection in lang.rs looks different"
# The tests at the end of the file are not compiled into the program.
code() { tr -d '\r' < "$TMP" | awk '/^mod test / { exit } { print }'; }
if code | grep -E '[A-Za-z_]+::T([^A-Za-z_]|$)' | grep -qvE '(^|[^A-Za-z_])en::T'; then
  false
fi ||
  stop "references to the removed languages are left in lang.rs"

cat "$TMP" > "$F"
echo "OK: only English is left."
