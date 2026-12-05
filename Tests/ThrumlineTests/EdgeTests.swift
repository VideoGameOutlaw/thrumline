import Testing
@testable import Thrumline

func b(_ bytes: [UInt8]) -> TextLines { TextLines(bytes) }

/// Edge cases, with expected outputs recorded from git 2.50.1 (`git diff --no-index` and
/// `git merge-file -p`).
@Suite struct EdgeTests {
    @Test func testEmptyAndNewlineOnlyFiles() {
        expectEqual(str(unifiedBody(diffLines(t(""), t("\n")))), "@@ -0,0 +1 @@\n+\n")
        expectEqual(str(unifiedBody(diffLines(t("\n"), t("")))), "@@ -1 +0,0 @@\n-\n")
        expectTrue(diffLines(t(""), t("")).isEmpty)
        expectTrue(diffLines(t("\n"), t("\n")).isEmpty)
        expectEqual(str(unifiedBody(diffLines(t("a\nb"), t("a\nx")), context: 0)),
                    "@@ -2 +2 @@ a\n-b\n\\ No newline at end of file\n+x\n\\ No newline at end of file\n")
        expectEqual(str(unifiedBody(diffLines(t("a\nb\n"), t("a\nb")))),
                    "@@ -1,2 +1,2 @@\n a\n-b\n+b\n\\ No newline at end of file\n")
    }

    @Test func testCarriageReturnsAndInvalidUTF8StayVerbatim() {
        let crlf = unifiedBody(diffLines(t("a\r\nb\r\nc\r\n"), t("a\r\nB\r\nc\r\n")))
        expectEqual(crlf, Array("@@ -1,3 +1,3 @@\n a\r\n-b\r\n+B\r\n c\r\n".utf8))
        // 0xFF, 0xFE, a lone continuation byte and a truncated sequence: not UTF-8, still text
        let x: [UInt8] = [0xFF, 0xFE, 0x80, 0x61, 10, 0xC3, 0x28, 10]
        var y = x
        y[3] = 0x62
        let d = diffLines(b(x), b(y))
        var want: [UInt8] = Array("@@ -1,2 +1,2 @@\n-".utf8)
        want += x[0..<5]
        want.append(43)
        want += y[0..<5]
        want.append(32)
        want += x[5...]
        expectEqual(unifiedBody(d), want)
        let m = merge3(base: b(x), mine: b(y), theirs: b(x + [0x99, 10]))
        expectEqual(m.text, y + [0x99, 10])
    }

    @Test func testBinaryFilesAreReportedLikeGit() {
        let nul1 = b([0x61, 0, 0x62, 10]), nul2 = b([0x61, 0, 0x63, 10])
        expectEqual(str(gitPatch(diffLines(nul1, nul2), oldPath: "nul1", newPath: "nul2")), """
            diff --git a/nul1 b/nul2
            index 1a23e4b..659b724 100644
            Binary files a/nul1 and b/nul2 differ

            """)
        expectEqual(str(gitPatch(diffLines(t(""), nul1), oldPath: "empty", newPath: "nul1")), """
            diff --git a/empty b/nul1
            index e69de29..1a23e4b 100644
            Binary files a/empty and b/nul1 differ

            """)
        expectEqual(gitPatch(diffLines(nul1, nul1), oldPath: "x", newPath: "x"), [])
        // a NUL after the first 8,000 bytes does not make a file binary
        expectTrue(!isBinary(Array(repeating: 0x61, count: 8000) + [0]))
        // git merge-file refuses binary input (exit 255) instead of merging bytes
        let m = merge3(base: t("a\n"), mine: nul1, theirs: t("\n"))
        expectTrue(m.binaryInput)
        expectEqual(m.text, [])
    }

    @Test func testCRLFConflictMarkersFollowTheFile() {
        // git's is_cr_needed: markers end in CR LF when the surrounding lines do
        let r = merge3(base: t("a\r\nb\r\nc\r\n"), mine: t("a\r\nB\r\nc\r\n"), theirs: t("a\r\nX\r\nc\r\n"),
                       labels: MergeLabels(mine: "cm3", base: "cb3", theirs: "ct3"))
        expectEqual(str(r.text), "a\r\n<<<<<<< cm3\r\nB\r\n=======\r\nX\r\n>>>>>>> ct3\r\nc\r\n")
        // without final newlines the merge adds CR LF, the base section too
        let e = merge3(base: t("a\r\nb"), mine: t("a\r\nB"), theirs: t("a\r\nX"), style: .diff3,
                       labels: MergeLabels(mine: "em", base: "eb", theirs: "et"))
        expectEqual(str(e.text), "a\r\n<<<<<<< em\r\nB\r\n||||||| eb\r\nb\r\n=======\r\nX\r\n>>>>>>> et\r\n")
        // one side with LF lines: markers use LF
        let mixed = merge3(base: t("a\r\nb\r\nc\r\n"), mine: t("a\r\nB\r\nc\r\n"), theirs: t("a\nX\nc\n"), labels: labels)
        expectEqual(str(mixed.text), "<<<<<<< mine\na\r\nB\r\nc\r\n=======\na\nX\nc\n>>>>>>> theirs\n")
    }

    @Test func testMarkerSizeAndLabelsWithSpaces() {
        let base = t("a\nb\nc\nd\ne\n"), mine = t("a\nB\nc\nd\ne\n"), theirs = t("a\nX\nc\nd\ne\n")
        let r = merge3(base: base, mine: mine, theirs: theirs, labels: MergeLabels(mine: "m", base: "b", theirs: "t"),
                       markerSize: 3)
        expectEqual(str(r.text), "a\n<<< m\nB\n===\nX\n>>> t\nc\nd\ne\n")
        let s = merge3(base: base, mine: mine, theirs: theirs, style: .diff3,
                       labels: MergeLabels(mine: "my side", base: "the base", theirs: "their side"), markerSize: 12)
        expectEqual(str(s.text), "a\n<<<<<<<<<<<< my side\nB\n|||||||||||| the base\nb\n============\nX\n>>>>>>>>>>>> their side\nc\nd\ne\n")
    }

    @Test func testIdenticalAndAdjacentChangesInAMerge() {
        let base = t("a\nb\nc\nd\ne\n")
        // both sides make the same change: clean, taken once
        for style in MergeStyle.allCases {
            let r = merge3(base: base, mine: t("a\nZ\nc\nd\ne\n"), theirs: t("a\nZ\nc\nd\ne\n"), style: style)
            expectEqual(r.conflicts, 0)
            expectEqual(str(r.text), "a\nZ\nc\nd\ne\n")
        }
        // changes on adjacent lines touch, so git reports a conflict
        let adj = merge3(base: base, mine: t("a\nB\nc\nd\ne\n"), theirs: t("a\nb\nC\nd\ne\n"), labels: labels)
        expectEqual(str(adj.text), "a\n<<<<<<< mine\nB\nc\n=======\nb\nC\n>>>>>>> theirs\nd\ne\n")
    }

    @Test func testPatchesThatCreateOrDeleteTargetTheRealFile() throws {
        let create = try parsePatch(Array("--- /dev/null\n+++ b/new.txt\n@@ -0,0 +1 @@\n+one\n".utf8))[0]
        expectEqual(create.targetPath(), "b/new.txt")
        expectEqual(create.targetPath(reverse: true), "b/new.txt")
        expectTrue(!create.deletesFile())
        expectTrue(create.deletesFile(reverse: true))
        expectEqual(try applyPatch(create, to: t("")).text, t("one\n"))
        expectEqual(try applyPatch(create, to: t("one\n"), reverse: true).text.count, 0)
        let delete = try parsePatch(Array("--- a/old.txt\n+++ /dev/null\n@@ -1 +0,0 @@\n-gone\n".utf8))[0]
        expectEqual(delete.targetPath(), "a/old.txt")
        expectTrue(delete.deletesFile())
        expectEqual(try applyPatch(delete, to: t("gone\n")).text.count, 0)
    }

    @Test func testZeroContextPatchesRoundTrip() throws {
        for seed in 0..<300 {
            let c = GeneratedCase(seed: UInt64(seed))
            let d = diffLines(c.base, c.edited)
            if d.isEmpty { continue }
            let p = try parsePatch(gitPatch(d, oldPath: "f", newPath: "f", context: 0))[0]
            expectEqual(try applyPatch(p, to: c.base, fuzz: 0).text, c.edited, "seed \(seed)")
            expectEqual(try applyPatch(p, to: c.edited, fuzz: 0, reverse: true).text, c.base, "reverse seed \(seed)")
        }
    }

    @Test func testAmbiguousOffsetPrefersTheNearestThenLaterPlace() throws {
        // the hunk says line 4, but the file has the context at lines 2 and 6: both 2 away,
        // and like GNU patch the later place wins the tie
        let patch = try parsePatch(Array("--- a/f\n+++ b/f\n@@ -4,2 +4,2 @@\n k\n-v\n+V\n".utf8))[0]
        let r = try applyPatch(patch, to: t("x\nk\nv\nx\nx\nk\nv\nx\n"))
        expectEqual(r.text, t("x\nk\nv\nx\nx\nk\nV\nx\n"))
        expectEqual(r.reports, [HunkReport(offset: 2, fuzz: 0)])
        // a hunk never reaches back into text an earlier hunk already passed
        let two = try parsePatch(Array("--- a/f\n+++ b/f\n@@ -6,2 +6,2 @@\n k\n-v\n+V\n@@ -2,2 +2,2 @@\n k\n-v\n+W\n".utf8))[0]
        expectThrows(try applyPatch(two, to: t("x\nk\nv\nx\nx\nk\nv\nx\n")))
    }
}
