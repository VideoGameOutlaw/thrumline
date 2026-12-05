/// The line-diff algorithms. `myers` and `minimal` are the same algorithm; `myers` may stop
/// searching early on expensive inputs (as git's default does), `minimal` never does.
public enum Algorithm: String, Sendable, CaseIterable {
    case myers, minimal, patience, histogram
}

public struct DiffOptions: Sendable {
    public var algorithm: Algorithm
    public var whitespace: Whitespace
    /// git's indent heuristic (on by default in git since 2.14).
    public var indentHeuristic: Bool

    public init(algorithm: Algorithm = .myers, whitespace: Whitespace = .exact, indentHeuristic: Bool = true) {
        self.algorithm = algorithm
        self.whitespace = whitespace
        self.indentHeuristic = indentHeuristic
    }
}

/// One change: `count1` lines of the old file at `start1` replaced by `count2` lines of the
/// new file at `start2` (0-based). Either count may be zero.
public struct Change: Sendable, Equatable {
    public var start1: Int, count1: Int, start2: Int, count2: Int
    public init(start1: Int, count1: Int, start2: Int, count2: Int) {
        self.start1 = start1
        self.count1 = count1
        self.start2 = start2
        self.count2 = count2
    }
}

/// A computed line diff: both texts, their change marks and the edit script.
public struct LineDiff: Sendable {
    public let old: TextLines
    public let new: TextLines
    public let changes: [Change]

    public var isEmpty: Bool { changes.isEmpty }
}

/// Runs the chosen algorithm and returns change marks for each side, before compaction.
func rawMarks(_ a: [Int], _ b: [Int], _ algorithm: Algorithm) -> (a: [Bool], b: [Bool]) {
    switch algorithm {
    case .myers, .minimal:
        return xdlMyers(a[...], b[...], minimal: algorithm == .minimal)
    case .patience:
        var p = PatienceDiff(a, b, minimal: false)
        p.run(1, a.count, 1, b.count)
        return (p.rchg1, p.rchg2)
    case .histogram:
        var h = HistogramDiff(a, b, minimal: false)
        h.run(1, a.count, 1, b.count)
        return (h.rchg1, h.rchg2)
    }
}

/// Diffs two texts the way `git diff` does: algorithm, then slider compaction (with the
/// indent heuristic), then the edit script.
public func diffLines(_ old: TextLines, _ new: TextLines, options: DiffOptions = DiffOptions()) -> LineDiff {
    var cls = Classifier(whitespace: options.whitespace)
    let a = cls.classify(old), b = cls.classify(new)
    let marks = rawMarks(a, b, options.algorithm)
    let changes = compactAndScript(marks, a, b, old, new, indentHeuristic: options.indentHeuristic)
    return LineDiff(old: old, new: new, changes: changes)
}

func compactAndScript(_ marks: (a: [Bool], b: [Bool]), _ a: [Int], _ b: [Int],
                      _ old: TextLines, _ new: TextLines, indentHeuristic: Bool) -> [Change] {
    var f1 = Marked(marks.a, a, old.lines), f2 = Marked(marks.b, b, new.lines)
    changeCompact(&f1, &f2, indentHeuristic: indentHeuristic)
    changeCompact(&f2, &f1, indentHeuristic: indentHeuristic)
    return buildScript(f1.rchg, f2.rchg, f1.n, f2.n)
}

/// A file's change marks padded with a false sentinel on each side, as in xdiff.
struct Marked {
    var rchg: [Bool]   // index i+1 is line i
    let ha: [Int]
    let recs: [[UInt8]]
    var n: Int { ha.count }

    init(_ marks: [Bool], _ ha: [Int], _ recs: [[UInt8]]) {
        rchg = [false] + marks + [false]
        self.ha = ha
        self.recs = recs
    }

    @inline(__always) func chg(_ i: Int) -> Bool { rchg[i + 1] }
    @inline(__always) mutating func set(_ i: Int, _ v: Bool) { rchg[i + 1] = v }
}

/// xdl_build_script: walk both mark arrays from the end, collecting groups.
func buildScript(_ r1: [Bool], _ r2: [Bool], _ n1: Int, _ n2: Int) -> [Change] {
    var out: [Change] = []
    var i1 = n1, i2 = n2
    // r[k + 1] is line k; r[0] is the leading false sentinel
    while i1 >= 0 || i2 >= 0 {
        let c1 = i1 >= 0 && r1[i1], c2 = i2 >= 0 && r2[i2]
        if c1 || c2 {
            let l1 = i1, l2 = i2
            while i1 > 0 && r1[i1] { i1 -= 1 }
            while i2 > 0 && r2[i2] { i2 -= 1 }
            out.append(Change(start1: i1, count1: l1 - i1, start2: i2, count2: l2 - i2))
        }
        i1 -= 1
        i2 -= 1
    }
    return out.reversed()
}
