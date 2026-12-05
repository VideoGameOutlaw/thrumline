#!/bin/sh
# Differential test against git: diff (four algorithms, three whitespace modes) and
# merge-file (three styles) on generated inputs, then a fixed set of edge cases (empty files,
# CR LF, invalid UTF-8, binary, very long lines). Runs four shards in parallel and sums them.
# usage: scripts/differential.sh [total-cases] [first-seed] [path-to-thrumline-check]
set -eu
total=${1:-2000}
seed=${2:-1}
here=$(cd "$(dirname "$0")/.." && pwd)
bin=${3:-$here/.build/release/thrumline-check}
shards=4
per=$(( (total + shards - 1) / shards ))
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
i=0
pids=""
while [ $i -lt $shards ]; do
  "$bin" differential "$per" $(( seed + i * per )) > "$tmp/shard$i" 2>&1 &
  pids="$pids $!"
  i=$(( i + 1 ))
done
status=0
for p in $pids; do wait "$p" || status=1; done
grep -h '^oracle' "$tmp/shard0"
grep -h '^note:' "$tmp/shard0" || true
# each mismatch: a header with the rerun command, the input sizes and git-vs-thrumline diff lines
grep -hv -e 'identical$' -e '^oracle' -e '^note:' "$tmp"/shard* || true
cat "$tmp"/shard* | grep 'identical$' | awk -F': ' '
  { split($2, n, "[/ ]"); key[$1] += n[1]; tot[$1] += n[2]; if (!($1 in seen)) { order[++k] = $1; seen[$1] = 1 } }
  END { for (i = 1; i <= k; i++) printf "%s: %d/%d identical\n", order[i], key[order[i]], tot[order[i]] }'
"$bin" edge > "$tmp/edge" 2>&1 || status=1
grep -hv -e 'identical$' -e '^note:' "$tmp/edge" | head -400 || true
grep -h -e 'identical$' -e '^note:' "$tmp/edge"
exit $status
