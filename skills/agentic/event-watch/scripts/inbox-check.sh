#!/usr/bin/env bash
# inbox-check.sh — zero-token change detector for an append-only event inbox.
#
# Usage: inbox-check.sh <inbox.jsonl> <cursor-file>
#   No new lines : prints nothing, exits 0.
#   New lines    : prints only the new lines, advances the cursor, exits 0.
#   Inbox shrank : prints a warning to stderr, resets the cursor, exits 1.
#
# The cursor stores how many lines have already been handed off, so
# re-running never replays old events.
set -euo pipefail

inbox="${1:?usage: inbox-check.sh <inbox.jsonl> <cursor-file>}"
cursor_file="${2:?usage: inbox-check.sh <inbox.jsonl> <cursor-file>}"

[ -f "$inbox" ] || exit 0

total=$(wc -l < "$inbox" | tr -d ' ')
seen=0
[ -f "$cursor_file" ] && seen=$(tr -d ' \n' < "$cursor_file")
case "$seen" in ''|*[!0-9]*) seen=0 ;; esac

if [ "$total" -lt "$seen" ]; then
  echo "warning: inbox shrank ($seen -> $total lines), cursor reset" >&2
  printf '0\n' > "$cursor_file"
  exit 1
fi

if [ "$total" -eq "$seen" ]; then
  exit 0
fi

# Print lines (seen, total] and advance the cursor only after printing.
sed -n "$((seen + 1)),${total}p" "$inbox"
printf '%s\n' "$total" > "$cursor_file"
