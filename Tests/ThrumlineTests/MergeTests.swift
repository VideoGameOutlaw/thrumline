import Testing
@testable import Thrumline

let labels = MergeLabels(mine: "mine", base: "base", theirs: "theirs")

@Suite struct MergeTests {
    // recorded from git 2.50.1 `git merge-file -p [--diff3|--zdiff3] mine base theirs`
    let base = t("a\nb\nc\nd\ne\nf\ng\n")
    let mine = t("a\nX\nY\nc\nd\ne\nf\ng\n")
    let theirs = t("a\nX\nZ\nc\nd\ne\nF\ng\n")

    @Test func testMergeStyleMatchesGit() {
        let r = merge3(base: base, mine: mine, theirs: theirs, style: .merge, labels: labels)
        expectEqual(r.conflicts, 1)
        expectEqual(str(r.text), "a\nX\n<<<<<<< mine\nY\n=======\nZ\n>>>>>>> theirs\nc\nd\ne\nF\ng\n")
    }

    @Test func testDiff3StyleMatchesGit() {
        let r = merge3(base: base, mine: mine, theirs: theirs, style: .diff3, labels: labels)
        expectEqual(str(r.text), "a\n<<<<<<< mine\nX\nY\n||||||| base\nb\n=======\nX\nZ\n>>>>>>> theirs\nc\nd\ne\nF\ng\n")
    }

    @Test func testZdiff3StyleMatchesGit() {
        let r = merge3(base: base, mine: mine, theirs: theirs, style: .zdiff3, labels: labels)
        expectEqual(str(r.text), "a\nX\n<<<<<<< mine\nY\n||||||| base\nb\n=======\nZ\n>>>>>>> theirs\nc\nd\ne\nF\ng\n")
    }

    @Test func testChangesOneCommonLineApartMergeCleanly() {
        // mine edits line 2, theirs edits line 4; line 3 is common and must stay outside any conflict
        let b = t("1\n2\n3\n4\n5\n"), m = t("1\nTWO\n3\n4\n5\n"), th = t("1\n2\n3\nFOUR\n5\n")
        for style in MergeStyle.allCases {
            let r = merge3(base: b, mine: m, theirs: th, style: style, labels: labels)
            expectEqual(r.conflicts, 0, "\(style)")
            expectEqual(str(r.text), "1\nTWO\n3\nFOUR\n5\n", "\(style)")
        }
    }

    @Test func testUnchangedSideYieldsTheOtherSide() {
        for seed in 0..<300 {
            let c = GeneratedCase(seed: UInt64(seed))
            for style in MergeStyle.allCases {
                let r1 = merge3(base: c.base, mine: c.base, theirs: c.mine, style: style)
                expectEqual(r1.text, c.mine.bytes)
                expectEqual(r1.conflicts, 0)
                let r2 = merge3(base: c.base, mine: c.theirs, theirs: c.base, style: style)
                expectEqual(r2.text, c.theirs.bytes)
                expectEqual(r2.conflicts, 0)
                let same = merge3(base: c.base, mine: c.mine, theirs: c.mine, style: style)
                expectEqual(same.text, c.mine.bytes)
            }
        }
    }

    /// Swapping the sides swaps the two halves of every conflict and keeps clean merges equal.
    @Test func testMergeIsSymmetricInItsSides() {
        var clean = 0
        for seed in 0..<400 {
            let c = GeneratedCase(seed: UInt64(seed))
            let ab = merge3(base: c.base, mine: c.mine, theirs: c.theirs, style: .diff3, labels: labels)
            let ba = merge3(base: c.base, mine: c.theirs, theirs: c.mine, style: .diff3, labels: labels)
            expectEqual(ab.conflicts, ba.conflicts, "seed \(seed)")
            if ab.conflicts == 0 {
                clean += 1
                expectEqual(ab.text, ba.text, "seed \(seed)")
            } else {
                expectEqual(swapSides(str(ab.text)), str(ba.text), "seed \(seed)")
            }
        }
        expectGreater(clean, 50)
    }

    func swapSides(_ s: String) -> String {
        var out: [String] = []
        var mineLines: [String] = [], baseLines: [String] = [], theirLines: [String] = []
        var state = 0
        for line in s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            switch (state, line) {
            case (0, "<<<<<<< mine"): state = 1
            case (1, "||||||| base"): state = 2
            case (1, "======="), (2, "======="): state = 3
            case (3, ">>>>>>> theirs"):
                out.append("<<<<<<< mine")
                out += theirLines
                out.append("||||||| base")
                out += baseLines
                out.append("=======")
                out += mineLines
                out.append(">>>>>>> theirs")
                mineLines = []; baseLines = []; theirLines = []
                state = 0
            case (1, _): mineLines.append(line)
            case (2, _): baseLines.append(line)
            case (3, _): theirLines.append(line)
            default: out.append(line)
            }
        }
        return out.joined(separator: "\n")
    }

    @Test func testMissingFinalNewlineInsideAConflict() {
        let r = merge3(base: t("a\nb"), mine: t("a\nc"), theirs: t("a\nd"), style: .merge, labels: labels)
        expectEqual(str(r.text), "a\n<<<<<<< mine\nc\n=======\nd\n>>>>>>> theirs\n")
    }
}

@Suite struct PatchTests {
    @Test func testOffsetAndFuzz() throws {
        let a = t("1\n2\n3\n4\n5\n6\n7\n8\n9\n")
        let b = t("1\n2\n3\n4\nFIVE\n6\n7\n8\n9\n")
        let patch = try parsePatch(gitPatch(diffLines(a, b), oldPath: "f", newPath: "f"))[0]
        // three lines added at the top: same hunk, offset 3
        let shifted = t("x\ny\nz\n1\n2\n3\n4\n5\n6\n7\n8\n9\n")
        let r1 = try applyPatch(patch, to: shifted)
        expectEqual(r1.text, t("x\ny\nz\n1\n2\n3\n4\nFIVE\n6\n7\n8\n9\n"))
        expectEqual(r1.reports, [HunkReport(offset: 3, fuzz: 0)])
        // an outer context line changed: needs fuzz 1
        let drifted = t("1\nTWO\n3\n4\n5\n6\n7\n8\n9\n")
        let r2 = try applyPatch(patch, to: drifted)
        expectEqual(r2.text, t("1\nTWO\n3\n4\nFIVE\n6\n7\n8\n9\n"))
        expectEqual(r2.reports, [HunkReport(offset: 0, fuzz: 1)])
        expectThrows(try applyPatch(patch, to: drifted, fuzz: 0))
        // the changed line itself is gone: no fuzz can help
        expectThrows(try applyPatch(patch, to: t("1\n2\n3\n4\nfive\n6\n7\n8\n9\n")))
    }

    @Test func testReverseAndNoNewline() throws {
        let a = t("x\ny"), b = t("x\nz\n")
        let patch = try parsePatch(gitPatch(diffLines(a, b), oldPath: "f", newPath: "f"))[0]
        expectEqual(try applyPatch(patch, to: a).text, b)
        expectEqual(try applyPatch(patch, to: b, reverse: true).text, a)
        expectEqual(patch.hunks[0].lines.map(\.kind), [.context, .removed, .added])
    }

    @Test func testMultiFilePatchParses() throws {
        let p1 = gitPatch(diffLines(t("a\n"), t("b\n")), oldPath: "one", newPath: "one")
        let p2 = gitPatch(diffLines(t(""), t("c\n")), oldPath: "two", newPath: "two")
        let files = try parsePatch(p1 + p2)
        expectEqual(files.map(\.newPath), ["b/one", "b/two"])
        expectEqual(files[1].hunks[0].oldStart, 0)
        expectEqual(try applyPatch(files[1], to: t("")).text, t("c\n"))
    }
}
