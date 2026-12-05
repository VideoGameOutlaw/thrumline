#!/bin/sh
# Records the JSON the browser page replays, using the Swift CLI on web/samples.
# usage: scripts/record-web.sh [path-to-thrumline]
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
bin=${1:-$here/.build/release/thrumline}
s=$here/web/samples
out=$here/web/data.js
{
  printf 'window.THRUMLINE = {\n'
  printf '"trace": {\n'
  printf '"paper": %s,\n' "$("$bin" record trace "$s/paper-a.txt" "$s/paper-b.txt")"
  printf '"code": %s\n' "$("$bin" record trace "$s/code-a.txt" "$s/code-b.txt")"
  printf '},\n"compare": {\n'
  printf '"functions": %s,\n' "$("$bin" record compare "$s/functions-a.txt" "$s/functions-b.txt")"
  printf '"moved": %s,\n' "$("$bin" record compare "$s/moved-a.txt" "$s/moved-b.txt")"
  printf '"code": %s\n' "$("$bin" record compare "$s/code-a.txt" "$s/code-b.txt")"
  printf '},\n"merge": {\n'
  set +e
  m=$("$bin" record merge "$s/merge-mine.txt" "$s/merge-base.txt" "$s/merge-theirs.txt")
  set -e
  printf '"config": %s\n' "$m"
  printf '}\n};\n'
} > "$out"
echo "wrote $out"
