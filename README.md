# Thrumline

Thrumline is a diff and merge library and command-line tool in Swift 6 whose unified diffs and
three-way merges are byte-identical to `git diff --no-index` and `git merge-file` on the inputs
it has been tested with.

**[Open the live demo](https://videogameoutlaw.github.io/thrumline/)**: the Myers edit graph step by
step, three algorithms on the same files, and a three-way merge in each conflict style, replayed from
JSON that the Swift CLI recorded.

![The demo page: the Myers edit graph for ABCABBA against CBABAC](docs/web.png)

> Built by Claude Opus 5.5, published as an experiment.

## Features

- **Four line-diff algorithms**: Myers in linear space (middle snake, divide and conquer), with
  git's cost limits (`myers`) or without them (`minimal`); patience diff; histogram diff.
- **git's slider post-processing**: changed groups are slid and merged, aligned with changes on the
  other side, and placed by git's indent heuristic so hunks start and end on blank lines and block
  boundaries.
- **git-compatible unified output**: `diff --git`, `index` lines with real SHA-1 blob ids, hunk
  headers with git's function-line rule, context merging, `\ No newline at end of file`, and
  git's `Binary files ... differ` line for files with a NUL byte in their first 8,000 bytes.
- **Bytes, not text**: lines are compared and written as raw bytes, so CR LF line ends and bytes
  that are not valid UTF-8 pass through the diff, merge and patch paths unchanged.
- **Whitespace options**: `-w`, `-b`, `--ignore-space-at-eol`, with git's comparison rules.
- **Word and character granularity**: word-level inline highlight (`--word-diff`, git's
  `[-old-]{+new+}` notation), character diffs, and a side-by-side view.
- **Patch application**: parses multi-file unified diffs and applies them like GNU patch, with
  offset search, fuzz (dropping up to N context lines at each end) and reverse patches. Patches
  that create or delete a file (`/dev/null` on one side) create or remove it.
- **Three-way merge**: git's `xdl_merge` algorithm with `merge`, `diff3` and `zdiff3` conflict
  styles, conflict refinement and the merging of nearby conflicts; `--marker-size`, labels, and
  CR LF conflict markers when the surrounding lines use CR LF (git's `is_cr_needed` rule).
- No dependencies; builds on macOS and Linux with Swift 6 strict concurrency.

## Usage

```sh
swift build -c release
.build/release/thrumline diff --algorithm histogram old.txt new.txt
.build/release/thrumline diff --word-diff old.txt new.txt
.build/release/thrumline diff --side-by-side --width 100 old.txt new.txt
.build/release/thrumline merge --style zdiff3 mine.txt base.txt theirs.txt > merged.txt
.build/release/thrumline merge --marker-size 10 -L "my side" -L base -L "their side" m b t
.build/release/thrumline apply --fuzz 2 changes.patch          # files named in the patch, -p1
.build/release/thrumline apply -R --stdout file.txt changes.patch
.build/release/thrumline record trace a.txt b.txt              # JSON for the demo page
```

`diff` exits 1 when the files differ, like git. `merge` prints the result (or writes `-o file`) and
exits with the number of conflicts.

As a library:

```swift
import Thrumline
let d = diffLines(TextLines(old), TextLines(new), options: DiffOptions(algorithm: .patience))
let patch = gitPatch(d, oldPath: "a.txt", newPath: "b.txt")
let merged = merge3(base: base, mine: mine, theirs: theirs, style: .diff3)
```

## How it works

**Lines and classes.** Each line keeps its newline, so a last line without one differs from the
same text with one, as in git. Lines are mapped to integer class ids (after whitespace
normalisation when an ignore option is on); every algorithm compares ids only.

**Myers.** An edit script is a path through the grid of old lines (x) and new lines (y) where
diagonal moves are free (equal lines) and horizontal or vertical moves cost one edit. The furthest
point reachable with d edits on each diagonal k = x - y depends only on step d - 1, which gives
the O(ND) greedy search. To stay in linear memory the search runs forward from the top-left and
backward from the bottom-right at once; where the two frontiers meet is the middle snake of an
optimal path, the problem splits there and both halves recurse. As in git, the input is first
trimmed of its common head and tail, lines with no match on the other side are set aside (and runs
of over-frequent lines inside them), and without `minimal` the search accepts a good-enough split
once the cost passes 256 or the square root of the input size.

**Patience.** Lines that occur exactly once on each side are anchors. The longest chain of anchors
that is increasing on both sides (patience sorting with binary search) splits the range; matching
runs are grown around each anchor and the gaps recurse. A range with matches but no unique lines
falls back to Myers.

**Histogram.** The old range is indexed with occurrence counts. Every match in the new range is
grown into its longest common run, and the run whose rarest line is least frequent wins (longer
runs break ties). The range splits around it and both sides recurse; lines that occur more than
64 times are never used, and a range with only such matches falls back to Myers.

**Sliders.** After any algorithm, each group of added or removed lines is slid as far up and then
down as equal lines allow, merging with groups it touches. It is then aligned with a change on the
other side if possible; otherwise git's indent heuristic scores every position by blank lines and
indentation around both ends and picks the best.

**Merge.** Base is diffed against each side. Walking both scripts in base order, a change touching
only one side is taken; overlapping changes become a conflict unless both made the same change. In
`merge` style each conflict is re-diffed between the two sides so only differing lines stay inside
the markers, and conflicts separated by at most three lines (or only lines without letters or
digits) are joined. `zdiff3` instead moves lines common to the start and end of both sides out of
the conflict and still shows the base.

## Testing

```sh
swift test                              # unit, property and golden tests (no git needed)
sh scripts/differential.sh 2000 1       # against the installed git: four shards, then the edge set
sh scripts/planted-bugs.sh              # seven planted bugs, each must be caught
.build/release/thrumline-check bench    # timings against git diff
sh scripts/record-web.sh                # re-record web/data.js
```

With only the Command Line Tools on macOS, point `swift test` at the bundled Testing framework:

```sh
F=$(xcode-select -p)/Library/Developer/Frameworks
L=$(xcode-select -p)/Library/Developer/usr/lib
swift test -Xswiftc -F$F -Xlinker -F$F -Xlinker -rpath -Xlinker $F -Xlinker -rpath -Xlinker $L
```

The property tests check, on seeded random inputs: the minimal Myers edit count equals
n + m - 2 * LCS from an O(NM) dynamic program (1,500 small cases); every algorithm's script keeps a
common subsequence; applying each diff reproduces the target and reverse-applying it restores the
source (400 cases x 4 algorithms); identical files give an empty diff; a merge with an unchanged
side yields the other side; swapping the sides of a merge gives the same clean result or the
mirrored conflicts. The golden test checks SHA-1s of git's outputs for 150 generated cases, so it
runs without git.

## Results

Measured on a busy Intel Mac (Swift 6.2.4, git 2.50.1). The differential run used 2,000 generated
cases (seeds 1000-2999; a tenth of them up to 200 lines, the rest up to 40; tiny alphabets,
code-like lines and unique lines; edits include moved and duplicated blocks and missing final
newlines). Output was compared byte for byte, `diff --git` and `index` lines included:

| check | identical to git |
|---|---|
| `git diff --no-index --diff-algorithm=myers` | 2000 / 2000 |
| `--diff-algorithm=minimal` | 2000 / 2000 |
| `--diff-algorithm=patience` | 2000 / 2000 |
| `--diff-algorithm=histogram` | 2000 / 2000 |
| `-w` | 389 / 400 |
| `-b` | 389 / 400 |
| `--ignore-space-at-eol` | 398 / 400 |
| `git merge-file -p` (merge style, output and exit code) | 2000 / 2000 |
| `git merge-file -p --diff3` | 2000 / 2000 |
| `git merge-file -p --zdiff3` | 2000 / 2000 |

All 26 whitespace mismatches in that run were one bug: when every change is whitespace-only git
prints nothing at all, while Thrumline printed the `diff --git` header. That is fixed; the golden
tests cover the corrected behaviour and a 200-case rerun over seeds 1150-1349 (which includes
seven of the failing seeds) agreed on all 40 whitespace cases per mode; the table above is the
first run as it happened.

`scripts/planted-bugs.sh` plants seven bugs (backward search of the middle snake starting one line
short, patience counting uniqueness on one side only, histogram falling back to Myers too eagerly,
the hunk header start for an empty side, diff3 regions absorbing one common line, LF conflict
markers in a CR LF file, a `/dev/null` side used as the patch target) and each is caught by a named
test.

A later review extended the differential run: every seventh case is converted to CR LF (every
thirteenth only on one merge side), every fourth pair is also compared at `-U0` and `-U1`, every
third merge uses another `--marker-size` and labels with spaces, and `thrumline-check edge`
diffs every ordered pair of twelve awkward files (empty, a lone newline, no final newline, CR LF,
invalid UTF-8, NUL bytes, a 100,000-byte line) with each algorithm (Myers also at `-U1` and
`-U0`) and merges every eighth triple of them in each style. That review found and fixed LF-only conflict markers, a missing
`--marker-size`, binary files diffed and merged as text, and `apply` treating `/dev/null` as a file name.
On pathological 100,000- to 200,000-line inputs (heavily repeated lines, a reversed file, random
lines from a 50-line alphabet) all four algorithms gave git's output in times close to git's; the
slowest case is `minimal` on a reversed or random file, which takes tens of seconds in both.

Timings (`thrumline-check bench`, best of three) on 100,000-line generated code-like files. Every
output was identical to git's. The Thrumline column is the library call on text already in memory;
the git column is a whole `git diff --no-index` process, including start-up and reading the files,
so it is not a like-for-like comparison and the numbers say only that both are in the same range:

| case | algorithm | thrumline (s) | git diff (s) |
|---|---|---|---|
| 100k lines, 10 changes | myers | 0.140 | 0.192 |
| 100k lines, 10 changes | minimal | 0.130 | 0.189 |
| 100k lines, 10 changes | patience | 0.127 | 0.198 |
| 100k lines, 10 changes | histogram | 0.151 | 0.205 |
| 100k lines, 5000 changes | myers | 0.141 | 0.213 |
| 100k lines, 5000 changes | minimal | 0.142 | 0.208 |
| 100k lines, 5000 changes | patience | 0.135 | 0.216 |
| 100k lines, 5000 changes | histogram | 0.338 | 0.230 |
| 100k lines, 20 moved blocks | myers | 0.163 | 0.213 |
| 100k lines, 20 moved blocks | minimal | 0.370 | 0.359 |
| 100k lines, 20 moved blocks | patience | 0.125 | 0.206 |
| 100k lines, 20 moved blocks | histogram | 0.165 | 0.198 |

## Limitations

- Agreement with git is shown on generated inputs and git 2.50.1; other git versions may differ
  where git changed its heuristics. Against git 2.56.1 (the macOS CI runner's Homebrew git),
  histogram output differed on 5 of 1,000 generated cases (seeds 15, 153, 271, 636 and 695, which
  match git 2.50.1 exactly); the cause has not been identified. So when the oracle is newer than
  2.50.1, `scripts/differential.sh` still compares histogram and prints each difference (input
  sizes and a diff of git's output against Thrumline's) but does not fail on it. Every other
  algorithm and every merge style fails the run on any difference, whatever the git version. The Linux CI job compares against the distribution's git,
  which is older. `--ignore-cr-at-eol` is not implemented.
- Binary files are only detected: diffs report them, merges refuse them (as git does); there are no binary patches. The word-diff and
  side-by-side views decode lines as UTF-8, so invalid bytes show as U+FFFD there.
- Not implemented: rename detection, `--ignore-blank-lines`, `-I`, `--anchored`,
  function context (`-W`), custom function-name patterns, `--inter-hunk-context`, and merge
  `--ours/--theirs/--union`.
- The histogram index is a dictionary, so git's rare "chain longer than 64 in one hash bucket"
  failure path is not reproduced.
- Patch application has no three-way fallback and does not handle git's rename, mode or binary
  sections; it reads only `---`/`+++` file headers and hunks.
- The demo page replays recordings; it does not diff your own text.

## License

MIT
