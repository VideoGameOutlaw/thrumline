import Testing
@testable import Thrumline

func t(_ s: String) -> TextLines { TextLines(s) }
func str(_ b: [UInt8]) -> String { String(decoding: b, as: UTF8.self) }

/// Length of the longest common subsequence by the O(NM) dynamic program.
func lcsLength(_ a: [Int], _ b: [Int]) -> Int {
    var prev = Array(repeating: 0, count: b.count + 1)
    for x in a {
        var cur = Array(repeating: 0, count: b.count + 1)
        for j in 0..<b.count { cur[j + 1] = x == b[j] ? prev[j] + 1 : max(prev[j + 1], cur[j]) }
        prev = cur
    }
    return prev[b.count]
}

/// The marks must describe a common subsequence: unmarked lines pair up in order and are equal.
func unmarkedPairsMatch(_ a: [Int], _ b: [Int], _ ma: [Bool], _ mb: [Bool]) -> Bool {
    let ka = a.indices.filter { !ma[$0] }.map { a[$0] }
    let kb = b.indices.filter { !mb[$0] }.map { b[$0] }
    return ka == kb
}

@Suite struct DiffTests {
    @Test func testMyersIsMinimalAgainstDynamicProgramming() {
        var rng = SplitMix(seed: 42)
        for _ in 0..<1500 {
            let n = rng.below(14), m = rng.below(14), alphabet = 1 + rng.below(4)
            var a: [Int] = [], b: [Int] = []
            for _ in 0..<n { a.append(rng.below(alphabet)) }
            for _ in 0..<m { b.append(rng.below(alphabet)) }
            let marks = myersMarks(a, b, minimal: true)
            expectTrue(unmarkedPairsMatch(a, b, marks.a, marks.b), "\(a) \(b)")
            let edits = marks.a.filter { $0 }.count + marks.b.filter { $0 }.count
            expectEqual(edits, n + m - 2 * lcsLength(a, b), "\(a) \(b)")
            let trace = traceMyers(a, b)
            expectEqual(trace.distance, edits)
            expectEqual(trace.path.first, MyersTrace.Point(x: 0, y: 0))
            expectEqual(trace.path.last, MyersTrace.Point(x: n, y: m))
        }
    }

    @Test func testEveryAlgorithmProducesAValidScript() {
        for seed in 0..<400 {
            let c = GeneratedCase(seed: UInt64(seed))
            var cls = Classifier()
            let a = cls.classify(c.base), b = cls.classify(c.edited)
            for alg in Algorithm.allCases {
                let m = rawMarks(a, b, alg)
                expectTrue(unmarkedPairsMatch(a, b, m.a, m.b), "seed \(seed) \(alg)")
            }
        }
    }

    @Test func testIdenticalFilesGiveAnEmptyDiff() {
        for seed in 0..<200 {
            let c = GeneratedCase(seed: UInt64(seed))
            for alg in Algorithm.allCases {
                let d = diffLines(c.base, c.base, options: DiffOptions(algorithm: alg))
                expectTrue(d.isEmpty)
                expectEqual(gitPatch(d, oldPath: "x", newPath: "x"), [])
            }
        }
    }

    @Test func testApplyingTheDiffReproducesTheTarget() throws {
        for seed in 0..<400 {
            let c = GeneratedCase(seed: UInt64(seed))
            for alg in Algorithm.allCases {
                let d = diffLines(c.base, c.edited, options: DiffOptions(algorithm: alg))
                let patch = gitPatch(d, oldPath: "f", newPath: "f")
                if d.isEmpty { continue }
                let files = try parsePatch(patch)
                expectEqual(files.count, 1)
                let forward = try applyPatch(files[0], to: c.base, fuzz: 0)
                expectEqual(forward.text, c.edited, "seed \(seed) \(alg)")
                expectTrue(forward.reports.allSatisfy { $0.offset == 0 && $0.fuzz == 0 })
                let back = try applyPatch(files[0], to: c.edited, fuzz: 0, reverse: true)
                expectEqual(back.text, c.base, "reverse seed \(seed) \(alg)")
            }
        }
    }

    @Test func testUnifiedFormatMatchesGit() {
        // outputs recorded from git 2.50.1 `git diff --no-index`
        let d = diffLines(t("x\ny"), t("x\nz\n"))
        expectEqual(str(gitPatch(d, oldPath: "c", newPath: "d")), """
            diff --git a/c b/d
            index 1b32298..206b378 100644
            --- a/c
            +++ b/d
            @@ -1,2 +1,2 @@
             x
            -y
            \\ No newline at end of file
            +z

            """)
        expectEqual(str(unifiedBody(diffLines(t(""), t("x\ny")))), "@@ -0,0 +1,2 @@\n+x\n+y\n\\ No newline at end of file\n")
        expectEqual(str(unifiedBody(diffLines(t("x\ny\n"), t("")))), "@@ -1,2 +0,0 @@\n-x\n-y\n")
        expectEqual(str(unifiedBody(diffLines(t("a\nb\nc\n"), t("a\nc\n")))), "@@ -1,3 +1,2 @@\n a\n-b\n c\n")
        expectEqual(str(unifiedBody(diffLines(t("1\n2\n3\n4\n5\n6\n7\n8\n"), t("1\n2\n3\n4\n5\n6\n7\n")))),
                       "@@ -5,4 +5,3 @@\n 5\n 6\n 7\n-8\n")
    }

    @Test func testFunctionLineInHunkHeader() {
        let long = String(repeating: "f", count: 78)
        let a = t("\(long)  zzzz\n1\n2\n3\n4\n5\n"), b = t("\(long)  zzzz\n1\n2\n3\n4\nX\n")
        expectEqual(str(hunkHeader(hunks(of: diffLines(a, b))[0])), "@@ -3,4 +3,4 @@ \(long)\n")
        let c = t("int main() {   \n  a\n  b\n  c\n  d\n  e\n"), e = t("int main() {   \n  a\n  b\n  c\n  D\n  e\n")
        expectEqual(str(hunkHeader(hunks(of: diffLines(c, e))[0])), "@@ -2,5 +2,5 @@ int main() {\n")
    }

    @Test func testInsertedBlockLandsOnItsBoundary() {
        // recorded from git 2.50.1
        let a = t("if (a) {\n    one();\n}\n\nif (c) {\n    three();\n}\n")
        let b = t("if (a) {\n    one();\n}\n\nif (b) {\n    two();\n}\n\nif (c) {\n    three();\n}\n")
        expectEqual(str(unifiedBody(diffLines(a, b))), """
            @@ -2,6 +2,10 @@ if (a) {
                 one();
             }
             \n+if (b) {
            +    two();
            +}
            +
             if (c) {
                 three();
             }

            """)
    }

    @Test func testWhitespaceModes() {
        let a = t("if  x {\n\treturn 1 \n}\n"), b = t("if x {\n    return 1\n}\n")
        expectTrue(diffLines(a, b, options: DiffOptions(whitespace: .ignoreAll)).isEmpty)
        expectEqual(diffLines(a, b, options: DiffOptions(whitespace: .ignoreChange)).changes.count, 0)
        expectEqual(diffLines(t("x\n"), t(" x\n"), options: DiffOptions(whitespace: .ignoreChange)).changes.count, 1)
        expectEqual(diffLines(t("a \n"), t("a\n"), options: DiffOptions(whitespace: .ignoreAtEOL)).changes.count, 0)
        expectEqual(diffLines(t("a b\n"), t("ab\n"), options: DiffOptions(whitespace: .ignoreChange)).changes.count, 1)
    }

    @Test func testBlobIDs() {
        expectEqual(gitBlobID([]), "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391")
        expectEqual(gitBlobID(Array("hello world\n".utf8)), "3b18e512dba79e4c8300dd08aeb37f8e728b8dad")
    }

    @Test func testWordAndCharacterSegments() {
        let s = diffSegments("the quick brown fox\n", "the slow brown dog\n", .word)
        expectEqual(plainWordDiff(s), "the [-quick-]{+slow+} brown [-fox-]{+dog+}\n")
        let c = diffSegments("kitten", "sitting", .char)
        expectEqual(c.filter { $0.kind != .equal }.map(\.text).joined().count, 5)
        expectEqual(tokenize("a+=b_c  d", .word), ["a", "+", "=", "b_c", "  ", "d"])
    }

    @Test func testSideBySide() {
        let out = sideBySide(diffLines(t("a\nb\nc\n"), t("a\nB\nc\nd\n")), width: 21)
        expectEqual(out, """
            @@ -1,3 +1,4 @@
            a           a
            b         | B
            c           c
                      > d

            """)
    }
}
