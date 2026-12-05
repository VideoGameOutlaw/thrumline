#!/bin/sh
# Plants seven realistic bugs, one at a time, in a scratch copy of the package and checks that
# the named tests fail for each. Exits non-zero if any bug goes unnoticed.
# usage: scripts/planted-bugs.sh [scratch-dir]
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
work=${1:-${TMPDIR:-/tmp}/thrumline-planted}
mkdir -p "$work"
rm -rf "$work/Sources" "$work/Tests"
cp -R "$here/Package.swift" "$here/Sources" "$here/Tests" "$work/"
cd "$work"
# With only the Command Line Tools on macOS, swift-testing lives in a framework folder.
flags=""
if [ "$(uname)" = Darwin ] && xcode-select -p | grep -q CommandLineTools; then
  F=$(xcode-select -p)/Library/Developer/Frameworks
  L=$(xcode-select -p)/Library/Developer/usr/lib
  flags="-Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L"
fi

# name | file | exact original text | replacement | test filter
bugs='middle-snake-off-by-one|Sources/Thrumline/Myers.swift|kv[bb + bmid] = lim1|kv[bb + bmid] = lim1 - 1|DiffTests/testMyersIsMinimalAgainstDynamicProgramming
patience-unique-one-side|Sources/Thrumline/Patience.swift|entries[s].line2 = entries[s].line2 != 0 ? -1 : l|entries[s].line2 = entries[s].line2 == -1 ? -1 : l|GoldenTests
histogram-wrong-fallback|Sources/Thrumline/Histogram.swift|if hasCommon && HistogramDiff.maxChainLength < indexCnt { return nil }|if hasCommon \&\& indexCnt > 2 { return nil }|GoldenTests
empty-side-hunk-header|Sources/Thrumline/Unified.swift|let s = count == 0 ? start : start + 1|let s = start + 1|DiffTests/testUnifiedFormatMatchesGit
diff3-absorbs-common-line|Sources/Thrumline/Merge.swift|i1 <= last.i1 + last.chg1 \|\| i2 <= last.i2 + last.chg2|i1 <= last.i1 + last.chg1 + 1 \|\| i2 <= last.i2 + last.chg2 + 1|MergeTests/testChangesOneCommonLineApartMergeCleanly
crlf-markers-ignored|Sources/Thrumline/Merge.swift|return v == 1|return false|EdgeTests/testCRLFConflictMarkersFollowTheFile
dev-null-as-target|Sources/Thrumline/Patch.swift|return first == "/dev/null" ? second : first|return first|EdgeTests/testPatchesThatCreateOrDeleteTargetTheRealFile'

missed=0
OLDIFS=$IFS
IFS='
'
for line in $bugs; do
  IFS=$OLDIFS
  name=$(echo "$line" | awk -F'|' '{print $1}')
  # split on unescaped pipes: fields are separated by "|" not preceded by a backslash
  rest=$(echo "$line" | perl -ne 'my @f = split /(?<!\\)\|/; s/\\\|/|/g for @f; s/\\&/&/g for @f; print join("\x1f", @f)')
  file=$(printf '%s' "$rest" | awk -F'\037' '{print $2}')
  orig=$(printf '%s' "$rest" | awk -F'\037' '{print $3}')
  repl=$(printf '%s' "$rest" | awk -F'\037' '{print $4}')
  filter=$(printf '%s' "$rest" | awk -F'\037' '{print $5}' | tr -d '\n')
  cp "$here/$file" "$file"
  count=$(ORIG="$orig" perl -ne '$c += () = /\Q$ENV{ORIG}\E/g; END { print $c + 0 }' "$file")
  if [ "$count" != 1 ]; then echo "$name: original text found $count times in $file"; exit 2; fi
  ORIG="$orig" REPL="$repl" perl -pi -e 's/\Q$ENV{ORIG}\E/$ENV{REPL}/' "$file"
  if swift build --build-tests -j 4 $flags >build.log 2>&1 && swift test --skip-build $flags --filter "$filter" >test.log 2>&1; then
    echo "MISSED  $name (tests in $filter still pass)"
    missed=$((missed + 1))
  else
    if grep -q "error:" build.log; then echo "BROKEN  $name does not compile"; cat build.log; missed=$((missed + 1));
    else echo "caught  $name by $filter"; fi
  fi
  cp "$here/$file" "$file"
  IFS='
'
done
IFS=$OLDIFS
[ "$missed" = 0 ]
