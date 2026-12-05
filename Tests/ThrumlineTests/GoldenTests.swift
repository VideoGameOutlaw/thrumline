import Testing
@testable import Thrumline

/// Exact agreement with git on generated cases, checked against the SHA-1s of git's own
/// outputs in Golden.swift (recorded once with `thrumline-check golden`), so these tests do
/// not need git installed.
@Suite struct GoldenTests {
    @Test func testDiffsAndMergesMatchRecordedGitOutput() {
        expectGreater(golden.count, 100)
        var failures = 0
        for (i, line) in golden.enumerated() {
            let seed = goldenSeed &+ UInt64(i)
            let c = GeneratedCase(seed: seed)
            let want = line.split(separator: " ").map(String.init)
            var got: [String] = Algorithm.allCases.map { alg in
                String(gitBlobID(gitPatch(diffLines(c.base, c.edited, options: DiffOptions(algorithm: alg)),
                                          oldPath: "a.txt", newPath: "b.txt")).prefix(12))
            }
            got += MergeStyle.allCases.map { style in
                String(gitBlobID(merge3(base: c.base, mine: c.mine, theirs: c.theirs, style: style,
                                        labels: MergeLabels(mine: "mine", base: "base", theirs: "theirs")).text).prefix(12))
            }
            let names = Algorithm.allCases.map { "diff \($0.rawValue)" } + MergeStyle.allCases.map { "merge-file \($0.rawValue)" }
            for k in 0..<want.count where want[k] != got[k] {
                failures += 1
                if failures <= 10 { Issue.record("seed \(seed): \(names[k]) differs from git") }
            }
        }
        expectEqual(failures, 0)
    }
}
