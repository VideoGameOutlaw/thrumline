import Foundation
import Thrumline

// Differential tests against git and timing comparisons. git is only an oracle here; the
// library never calls it.

func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }

let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("thrumline-check-\(getpid())")
try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
/// Removes the scratch directory and exits (a top-level `defer` would not run on `exit`).
func finish(_ code: Int32) -> Never {
    try? FileManager.default.removeItem(at: scratch)
    exit(code)
}

func write(_ name: String, _ bytes: [UInt8]) {
    FileManager.default.createFile(atPath: scratch.appendingPathComponent(name).path, contents: Data(bytes))
}

/// The git binary itself (on macOS /usr/bin/git is a slow shim), found once via --exec-path.
let gitBinary: [String] = {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = ["git", "--exec-path"]
    let pipe = Pipe()
    p.standardOutput = pipe
    guard (try? p.run()) != nil else { return ["/usr/bin/env", "git"] }
    let path = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .trimmingCharacters(in: .whitespacesAndNewlines) + "/git"
    p.waitUntilExit()
    return FileManager.default.isExecutableFile(atPath: path) ? [path] : ["/usr/bin/env", "git"]
}()

/// Runs git in the scratch directory with all user and system configuration disabled.
func git(_ args: [String]) -> (out: [UInt8], status: Int32) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: gitBinary[0])
    p.arguments = Array(gitBinary.dropFirst()) + args
    p.currentDirectoryURL = scratch
    var env = ProcessInfo.processInfo.environment
    env["GIT_CONFIG_NOSYSTEM"] = "1"
    env["GIT_CONFIG_GLOBAL"] = "/dev/null"
    env["HOME"] = scratch.path
    env["LC_ALL"] = "C"
    p.environment = env
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { say("cannot run git: \(error)"); finish(2) }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return ([UInt8](data), p.terminationStatus)
}

func saveFailure(_ kind: String, _ seed: UInt64, _ files: [(String, [UInt8])]) {
    let dir = scratch.deletingLastPathComponent().appendingPathComponent("thrumline-failures/\(kind)-\(seed)")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    for (n, b) in files { FileManager.default.createFile(atPath: dir.appendingPathComponent(n).path, contents: Data(b)) }
}

/// The git version the README documents agreement with. Histogram output from a newer git is
/// still compared and printed, but does not fail the run (see the README's Limitations).
let documentedGit = [2, 50, 1]

/// The oracle's version numbers, e.g. [2, 56, 1] from "git version 2.56.1 (Apple Git-155)".
let oracleVersion: [Int] = {
    let text = String(decoding: git(["--version"]).out, as: UTF8.self)
    let word = text.split(separator: " ").dropFirst(2).first ?? ""
    return word.split(separator: ".").prefix(3).map { Int($0.prefix { $0.isNumber }) ?? 0 }
}()

/// Whether mismatches for this algorithm only inform: histogram against a git newer than the
/// documented one. Every other algorithm and every merge style always counts.
func informational(_ alg: Algorithm) -> Bool {
    alg == .histogram && documentedGit.lexicographicallyPrecedes(oracleVersion)
}

/// Prints one mismatch: how to rerun it, the input sizes, and a unified diff from git's output
/// to Thrumline's (at most 60 lines), so a CI log shows exactly what differs.
func report(_ what: String, seed: UInt64, first: UInt64?, index: Int?, inputs: [(String, [UInt8])],
            git gitOut: [UInt8], ours: [UInt8], note: String = "") {
    var head = "  mismatch: \(what), seed \(seed)\(note)"
    if let first, let index { head += " (rerun: thrumline-check differential \(index + 1) \(first) \(index))" }
    say(head)
    say("    | inputs: " + inputs.map { "\($0.0) \($0.1.count) bytes, \(TextLines($0.1).count) lines" }.joined(separator: "; "))
    let d = diffLines(TextLines(gitOut), TextLines(ours))
    var lines = String(decoding: unifiedBody(d), as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false)
    if lines.last == "" { lines.removeLast() }
    say("    | --- git output (\(gitOut.count) bytes)")
    say("    | +++ thrumline output (\(ours.count) bytes)")
    for l in lines.prefix(60) { say("    | " + l) }
    if lines.count > 60 { say("    | ... \(lines.count - 60) more lines") }
}

func differential(count: Int, seed: UInt64, first: Int = 0) -> Bool {
    let version = String(decoding: git(["--version"]).out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    say("oracle: \(version)")
    if informational(.histogram) {
        say("note: git is newer than \(documentedGit.map(String.init).joined(separator: ".")); histogram differences are printed but do not fail the run")
    }
    var allOK = true
    var agree: [String: Int] = [:]
    var shown: [String: Int] = [:]
    func show(_ key: String) -> Bool {
        shown[key, default: 0] += 1
        return shown[key]! <= 5
    }
    for i in first..<count {
        let s = seed &+ UInt64(i)
        var gc = GeneratedCase(seed: s, maxLines: i % 10 == 0 ? 200 : 40)
        // CR LF line ends: every seventh case in all files, every thirteenth in mine only
        if i % 7 == 3 { gc = GeneratedCase(base: crlf(gc.base), edited: crlf(gc.edited), mine: crlf(gc.mine), theirs: crlf(gc.theirs)) }
        if i % 13 == 5 { gc.mine = crlf(gc.mine) }
        let a = gc.base, b = gc.edited
        write("a.txt", a.bytes)
        write("b.txt", b.bytes)
        for alg in Algorithm.allCases {
            let ours = gitPatch(diffLines(a, b, options: DiffOptions(algorithm: alg)), oldPath: "a.txt", newPath: "b.txt")
            let theirs = git(["diff", "--no-index", "--no-color", "--diff-algorithm=\(alg.rawValue)", "a.txt", "b.txt"]).out
            if ours == theirs {
                agree[alg.rawValue, default: 0] += 1
            } else if show(alg.rawValue) {
                report("diff \(alg.rawValue)", seed: s, first: seed, index: i, inputs: [("a.txt", a.bytes), ("b.txt", b.bytes)],
                       git: theirs, ours: ours, note: informational(alg) ? " (informational)" : "")
                saveFailure("diff-\(alg.rawValue)", s, [("a.txt", a.bytes), ("b.txt", b.bytes), ("git.patch", theirs), ("ours.patch", ours)])
            }
        }
        // fewer context lines on every fourth pair
        if i % 4 == 0 {
            for u in [0, 1] {
                let ours = gitPatch(diffLines(a, b), oldPath: "a.txt", newPath: "b.txt", context: u)
                let theirs = git(["diff", "--no-index", "--no-color", "-U\(u)", "a.txt", "b.txt"]).out
                let key = "diff -U\(u)"
                if ours == theirs { agree[key, default: 0] += 1 } else if show(key) {
                    report(key, seed: s, first: seed, index: i, inputs: [("a.txt", a.bytes), ("b.txt", b.bytes)], git: theirs, ours: ours)
                    saveFailure("U\(u)", s, [("a.txt", a.bytes), ("b.txt", b.bytes), ("git.patch", theirs), ("ours.patch", ours)])
                }
            }
        }
        // whitespace options on every fifth pair
        if i % 5 == 0 {
            let w = TextLines(Array(String(decoding: b.bytes, as: UTF8.self).replacingOccurrences(of: "    ", with: "\t").utf8))
            write("w.txt", w.bytes)
            for (ws, flag) in [(Whitespace.ignoreAll, "-w"), (.ignoreChange, "-b"), (.ignoreAtEOL, "--ignore-space-at-eol")] {
                let ours = gitPatch(diffLines(a, w, options: DiffOptions(whitespace: ws)), oldPath: "a.txt", newPath: "w.txt")
                let theirs = git(["diff", "--no-index", "--no-color", flag, "a.txt", "w.txt"]).out
                let key = "whitespace \(flag)"
                if ours == theirs { agree[key, default: 0] += 1 }
                else if show(key) {
                    report(key, seed: s, first: seed, index: i, inputs: [("a.txt", a.bytes), ("w.txt", w.bytes)], git: theirs, ours: ours)
                    saveFailure("ws\(flag)", s, [("a.txt", a.bytes), ("w.txt", w.bytes), ("git.patch", theirs), ("ours.patch", ours)])
                }
            }
        }
        // three-way merges
        let mine = gc.mine, theirs = gc.theirs
        write("base", a.bytes)
        write("mine", mine.bytes)
        write("theirs", theirs.bytes)
        // every third merge uses another marker size and labels with spaces
        let size = i % 3 == 0 ? 1 + i % 12 : 7
        let names = i % 3 == 0 ? ["my side", "the base", "their side"] : ["mine", "base", "theirs"]
        for style in MergeStyle.allCases {
            let r = merge3(base: a, mine: mine, theirs: theirs, style: style,
                           labels: MergeLabels(mine: names[0], base: names[1], theirs: names[2]), markerSize: size)
            var args = ["merge-file", "-p", "--marker-size=\(size)", "-L", names[0], "-L", names[1], "-L", names[2]]
            if style != .merge { args.append("--\(style.rawValue)") }
            let o = git(args + ["mine", "base", "theirs"])
            let key = "merge-file \(style.rawValue)"
            if o.out == r.text && Int(o.status) == (r.binaryInput ? 255 : min(r.conflicts, 127)) {
                agree[key, default: 0] += 1
            } else if show(key) {
                report(key + " (git exit \(o.status), ours \(r.binaryInput ? 255 : min(r.conflicts, 127)))", seed: s, first: seed, index: i,
                       inputs: [("base", a.bytes), ("mine", mine.bytes), ("theirs", theirs.bytes)], git: o.out, ours: r.text)
                saveFailure("merge-\(style.rawValue)", s, [("base", a.bytes), ("mine", mine.bytes), ("theirs", theirs.bytes),
                                                           ("git.out", o.out), ("ours.out", r.text)])
            }
        }
    }
    let keys = Algorithm.allCases.map { "\($0.rawValue)" } + ["diff -U0", "diff -U1", "whitespace -w", "whitespace -b",
        "whitespace --ignore-space-at-eol"] + MergeStyle.allCases.map { "merge-file \($0.rawValue)" }
    for k in keys {
        let run = first..<count
        let total = k.hasPrefix("whitespace") ? run.filter { $0 % 5 == 0 }.count
            : k.hasPrefix("diff -U") ? run.filter { $0 % 4 == 0 }.count : run.count
        let n = agree[k, default: 0]
        if n != total && !(Algorithm(rawValue: k).map(informational) ?? false) { allOK = false }
        let label = Algorithm(rawValue: k) != nil ? "diff --diff-algorithm=\(k)" : k
        say("\(label): \(n)/\(total) identical")
    }
    return allOK
}

func crlf(_ t: TextLines) -> TextLines {
    TextLines(lines: t.lines.map { l in l.last == 10 ? Array(l.dropLast()) + [13, 10] : l })
}

/// Fixed awkward inputs: every ordered pair diffed with each algorithm (and with Myers at
/// context 1 and 0), and every eighth triple merged in each style: empty files, a lone newline, no final newline, CR LF,
/// bytes that are not UTF-8, NUL bytes (binary), a 100,000-byte line.
func edgeCases() -> Bool {
    let long = Array(repeating: UInt8(120), count: 100_000)
    let files: [[UInt8]] = [
        [], [10], Array("a\nb\nc".utf8), Array("a\nx\nc".utf8), Array("a\nb\nc\n".utf8),
        Array("a\r\nb\r\nc\r\n".utf8), Array("a\r\nB\r\nc".utf8), [0xFF, 0xFE, 0x80, 10, 0x61, 10, 0xC3, 0x28, 10],
        [0xFF, 0xFE, 0x81, 10, 0x61, 10, 0xC3, 0x28], [0x61, 0, 0x62, 10], long + [10], long + [121, 10],
    ]
    var diffs = 0, diffOK = 0, diffInfo = 0, merges = 0, mergeOK = 0
    for (x, fa) in files.enumerated() {
        for (y, fb) in files.enumerated() {
            write("a.txt", fa)
            write("b.txt", fb)
            for alg in Algorithm.allCases {
                for u in alg == .myers ? [3, 1, 0] : [3] {
                    diffs += 1
                    let ours = gitPatch(diffLines(TextLines(fa), TextLines(fb), options: DiffOptions(algorithm: alg)),
                                        oldPath: "a.txt", newPath: "b.txt", context: u)
                    let theirs = git(["diff", "--no-index", "--no-color", "--diff-algorithm=\(alg.rawValue)", "-U\(u)", "a.txt", "b.txt"]).out
                    if ours == theirs { diffOK += 1 } else if informational(alg) {
                        diffInfo += 1
                        report("edge diff \(x) \(y) \(alg.rawValue) -U\(u)", seed: 0, first: nil, index: nil,
                               inputs: [("a.txt", fa), ("b.txt", fb)], git: theirs, ours: ours, note: " (informational)")
                    } else {
                        report("edge diff \(x) \(y) \(alg.rawValue) -U\(u)", seed: 0, first: nil, index: nil,
                               inputs: [("a.txt", fa), ("b.txt", fb)], git: theirs, ours: ours)
                    }
                }
            }
            for (z, fc) in files.enumerated() where (x + 2 * y + 3 * z) % 8 == 0 {
                write("base", fb)
                write("mine", fa)
                write("theirs", fc)
                for style in MergeStyle.allCases {
                    merges += 1
                    let r = merge3(base: TextLines(fb), mine: TextLines(fa), theirs: TextLines(fc), style: style)
                    var args = ["merge-file", "-p", "-L", "mine", "-L", "base", "-L", "theirs"]
                    if style != .merge { args.append("--\(style.rawValue)") }
                    let o = git(args + ["mine", "base", "theirs"])
                    if o.out == r.text && Int(o.status) == (r.binaryInput ? 255 : min(r.conflicts, 127)) { mergeOK += 1 }
                    else {
                        report("edge merge \(x) \(y) \(z) \(style.rawValue) (git exit \(o.status))", seed: 0, first: nil, index: nil,
                               inputs: [("base", fb), ("mine", fa), ("theirs", fc)], git: o.out, ours: r.text)
                    }
                }
            }
        }
    }
    say("edge-case diffs: \(diffOK)/\(diffs) identical")
    if diffInfo > 0 { say("note: \(diffInfo) edge-case histogram differences against a newer git are informational") }
    say("edge-case merges: \(mergeOK)/\(merges) identical")
    return diffOK + diffInfo == diffs && mergeOK == merges
}

/// Prints a Swift source file of short SHA-1s of git's outputs for generated cases, so the
/// unit tests can check exact agreement with git without running it.
func golden(count: Int, seed: UInt64) {
    let version = String(decoding: git(["--version"]).out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    say("// Generated by `thrumline-check golden \(count) \(seed)` with \(version). For each seed: the")
    say("// first 12 hex digits of the SHA-1 of git's output for diff --diff-algorithm=myers, minimal,")
    say("// patience, histogram, then merge-file in merge, diff3 and zdiff3 style.")
    say("let goldenSeed: UInt64 = \(seed)")
    say("let golden: [String] = [")
    for i in 0..<count {
        let gc = GeneratedCase(seed: seed &+ UInt64(i))
        write("a.txt", gc.base.bytes)
        write("b.txt", gc.edited.bytes)
        write("base", gc.base.bytes)
        write("mine", gc.mine.bytes)
        write("theirs", gc.theirs.bytes)
        var hashes: [String] = []
        for alg in Algorithm.allCases {
            hashes.append(String(gitBlobID(git(["diff", "--no-index", "--no-color", "--diff-algorithm=\(alg.rawValue)", "a.txt", "b.txt"]).out).prefix(12)))
        }
        for style in MergeStyle.allCases {
            var args = ["merge-file", "-p"]
            if style != .merge { args.append("--\(style.rawValue)") }
            hashes.append(String(gitBlobID(git(args + ["mine", "base", "theirs"]).out).prefix(12)))
        }
        say("    \"\(hashes.joined(separator: " "))\",")
    }
    say("]")
}

// MARK: benchmarks

func time(_ body: () -> Void) -> Double {
    let clock = ContinuousClock()
    var best = Double.infinity
    for _ in 0..<3 {
        let d = clock.measure(body)
        let s = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        best = min(best, s)
    }
    return best
}

func bigFile(lines: Int, seed: UInt64) -> [[UInt8]] {
    var rng = SplitMix(seed: seed)
    var out: [[UInt8]] = []
    out.reserveCapacity(lines)
    for i in 0..<lines {
        // code-like: indentation, some repeated lines, mostly unique
        switch rng.below(10) {
        case 0: out.append(Array("\n".utf8))
        case 1: out.append(Array("    }\n".utf8))
        default: out.append(Array("    value_\(i) = compute(\(rng.below(100000)))\n".utf8))
        }
    }
    return out
}

func bench() {
    let base = bigFile(lines: 100_000, seed: 7)
    var rng = SplitMix(seed: 99)
    func edited(_ changes: Int) -> [[UInt8]] {
        var l = base
        for c in 0..<changes {
            let p = rng.below(l.count)
            if rng.chance(50) { l[p] = Array("    changed_\(c)\n".utf8) } else { l.insert(Array("    inserted_\(c)\n".utf8), at: p) }
        }
        return l
    }
    func moved() -> [[UInt8]] {
        var l = base
        for _ in 0..<20 {
            let p = rng.below(l.count - 500), len = 50 + rng.below(400)
            let block = Array(l[p..<(p + len)])
            l.removeSubrange(p..<(p + len))
            l.insert(contentsOf: block, at: rng.below(l.count))
        }
        return l
    }
    let cases: [(String, [[UInt8]])] = [("100k lines, 10 changes", edited(10)), ("100k lines, 5000 changes", edited(5000)),
                                         ("100k lines, 20 moved blocks", moved())]
    let a = TextLines(lines: base)
    write("big-a.txt", a.bytes)
    say("| case | algorithm | thrumline (s) | git diff (s) |")
    say("|---|---|---|---|")
    for (name, lines) in cases {
        let b = TextLines(lines: lines)
        write("big-b.txt", b.bytes)
        for alg in Algorithm.allCases {
            let ours = time { _ = gitPatch(diffLines(a, b, options: DiffOptions(algorithm: alg)), oldPath: "big-a.txt", newPath: "big-b.txt") }
            let theirs = time { _ = git(["diff", "--no-index", "--no-color", "--diff-algorithm=\(alg.rawValue)", "big-a.txt", "big-b.txt"]) }
            let same = gitPatch(diffLines(a, b, options: DiffOptions(algorithm: alg)), oldPath: "big-a.txt", newPath: "big-b.txt")
                == git(["diff", "--no-index", "--no-color", "--diff-algorithm=\(alg.rawValue)", "big-a.txt", "big-b.txt"]).out
            say("| \(name) | \(alg.rawValue) | \(String(format: "%.3f", ours)) | \(String(format: "%.3f", theirs))\(same ? "" : " (output differs)") |")
        }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first {
case "differential":
    let count = args.count > 1 ? Int(args[1]) ?? 1000 : 1000
    let seed = args.count > 2 ? UInt64(args[2]) ?? 1 : 1
    let first = args.count > 3 ? Int(args[3]) ?? 0 : 0
    finish(differential(count: count, seed: seed, first: first) ? 0 : 1)
case "edge":
    finish(edgeCases() ? 0 : 1)
case "golden":
    golden(count: args.count > 1 ? Int(args[1]) ?? 200 : 200, seed: args.count > 2 ? UInt64(args[2]) ?? 1 : 1)
case "bench":
    bench()
default:
    say("usage: thrumline-check differential [count] [seed] [first-index] | edge | golden [count] [seed] | bench")
    finish(2)
}
finish(0)
