/// How conflicts are written.
public enum MergeStyle: String, Sendable, CaseIterable {
    /// `<<<<<<<` mine `=======` theirs `>>>>>>>`; conflicts are shrunk to the lines that differ.
    case merge
    /// Also shows the base between `|||||||` and `=======`; conflicts are not shrunk.
    case diff3
    /// diff3, but lines common to the start or end of both sides move out of the conflict.
    case zdiff3
}

public struct MergeLabels: Sendable {
    public var mine: String, base: String, theirs: String
    public init(mine: String, base: String, theirs: String) {
        self.mine = mine
        self.base = base
        self.theirs = theirs
    }
}

public struct MergeResult: Sendable {
    public var text: [UInt8]
    public var conflicts: Int
    /// Set when an input is binary (a NUL byte in its first 8,000 bytes). Like
    /// `git merge-file`, nothing is merged then: `text` is empty.
    public var binaryInput: Bool = false
}

/// One region of the merge, in the xdiff convention: `i0/chg0` base, `i1/chg1` mine,
/// `i2/chg2` theirs. Mode 0 is a conflict, 1 takes mine, 2 takes theirs, 3 both, 4 both sides
/// made the same change.
public struct MergeRegion: Sendable, Equatable {
    public var mode: Int
    public var i0: Int, chg0: Int, i1: Int, chg1: Int, i2: Int, chg2: Int
}

/// Three-way merge following git's `xdl_merge` (the algorithm behind `git merge-file`):
/// diff base against each side, walk both edit scripts in base order, take changes that touch
/// only one side, and mark overlapping changes as conflicts unless both sides made the same
/// change. In `merge` style each conflict is then re-diffed between the two sides to shrink
/// it, and conflicts separated by three or fewer lines (or only lines with no letters or
/// digits) are joined.
public func merge3(base: TextLines, mine: TextLines, theirs: TextLines, style: MergeStyle = .merge,
                   labels: MergeLabels = MergeLabels(mine: "mine", base: "base", theirs: "theirs"),
                   indentHeuristic: Bool = false, markerSize: Int = 7) -> MergeResult {
    if isBinary(base.bytes) || isBinary(mine.bytes) || isBinary(theirs.bytes) {
        return MergeResult(text: [], conflicts: 0, binaryInput: true)
    }
    var cls = Classifier()
    let b = cls.classify(base), m = cls.classify(mine), t = cls.classify(theirs)
    let x1 = scriptFor(b, m, base, mine, indentHeuristic)
    let x2 = scriptFor(b, t, base, theirs, indentHeuristic)
    if x1.isEmpty { return MergeResult(text: theirs.bytes, conflicts: 0) }
    if x2.isEmpty { return MergeResult(text: mine.bytes, conflicts: 0) }
    var regions = mergeRegions(x1, x2, m, t, baseCount: base.count, mineCount: mine.count, theirsCount: theirs.count)
    switch style {
    case .merge:
        refineConflicts(&regions, m, t, mine, theirs, indentHeuristic)
        simplifyNonConflicts(&regions, mine, alnumAware: true)
    case .zdiff3:
        for k in regions.indices where regions[k].mode == 0 {
            var r = regions[k]
            while r.chg1 > 0 && r.chg2 > 0 && m[r.i1] == t[r.i2] {
                r.chg1 -= 1; r.chg2 -= 1; r.i1 += 1; r.i2 += 1
            }
            while r.chg1 > 0 && r.chg2 > 0 && m[r.i1 + r.chg1 - 1] == t[r.i2 + r.chg2 - 1] {
                r.chg1 -= 1; r.chg2 -= 1
            }
            regions[k] = r
        }
    case .diff3:
        break
    }
    return fillMerge(regions, base, mine, theirs, style, labels, markerSize: markerSize > 0 ? markerSize : 7)
}

func scriptFor(_ a: [Int], _ b: [Int], _ ta: TextLines, _ tb: TextLines, _ indent: Bool) -> [Change] {
    let marks = xdlMyers(a[...], b[...], minimal: false)
    return compactAndScript(marks, a, b, ta, tb, indentHeuristic: indent)
}

/// The main loop of `xdl_do_merge`.
func mergeRegions(_ s1: [Change], _ s2: [Change], _ m: [Int], _ t: [Int],
                  baseCount: Int, mineCount: Int, theirsCount: Int) -> [MergeRegion] {
    var out: [MergeRegion] = []
    func append(_ mode: Int, _ i0: Int, _ chg0: Int, _ i1: Int, _ chg1: Int, _ i2: Int, _ chg2: Int) {
        if var last = out.last, i1 <= last.i1 + last.chg1 || i2 <= last.i2 + last.chg2 {
            if mode != last.mode { last.mode = 0 }
            last.chg0 = i0 + chg0 - last.i0
            last.chg1 = i1 + chg1 - last.i1
            last.chg2 = i2 + chg2 - last.i2
            out[out.count - 1] = last
        } else {
            out.append(MergeRegion(mode: mode, i0: i0, chg0: chg0, i1: i1, chg1: chg1, i2: i2, chg2: chg2))
        }
    }
    var p = 0, q = 0
    while p < s1.count && q < s2.count {
        let x1 = s1[p], x2 = s2[q]
        if x1.start1 + x1.count1 < x2.start1 {
            append(1, x1.start1, x1.count1, x1.start2, x1.count2, x2.start2 - x2.start1 + x1.start1, x1.count1)
            p += 1
            continue
        }
        if x2.start1 + x2.count1 < x1.start1 {
            append(2, x2.start1, x2.count1, x1.start2 - x1.start1 + x2.start1, x2.count1, x2.start2, x2.count2)
            q += 1
            continue
        }
        if x1.start1 != x2.start1 || x1.count1 != x2.count1 || x1.count2 != x2.count2
            || !(0..<x1.count2).allSatisfy({ m[x1.start2 + $0] == t[x2.start2 + $0] }) {
            let off = x1.start1 - x2.start1
            let ffo = off + x1.count1 - x2.count1
            var i0 = x1.start1, i1 = x1.start2, i2 = x2.start2
            if off > 0 { i0 -= off; i1 -= off } else { i2 += off }
            var chg0 = x1.start1 + x1.count1 - i0
            var chg1 = x1.start2 + x1.count2 - i1
            var chg2 = x2.start2 + x2.count2 - i2
            if ffo < 0 { chg0 -= ffo; chg1 -= ffo } else { chg2 += ffo }
            append(0, i0, chg0, i1, chg1, i2, chg2)
        }
        let e1 = x1.start1 + x1.count1, e2 = x2.start1 + x2.count1
        if e1 >= e2 { q += 1 }
        if e2 >= e1 { p += 1 }
    }
    while p < s1.count {
        let x1 = s1[p]
        append(1, x1.start1, x1.count1, x1.start2, x1.count2, x1.start1 + theirsCount - baseCount, x1.count1)
        p += 1
    }
    while q < s2.count {
        let x2 = s2[q]
        append(2, x2.start1, x2.count1, x2.start1 + mineCount - baseCount, x2.count1, x2.start2, x2.count2)
        q += 1
    }
    return out
}

/// `xdl_refine_conflicts`: diff the two sides of each conflict and keep only what differs.
func refineConflicts(_ regions: inout [MergeRegion], _ m: [Int], _ t: [Int],
                     _ mine: TextLines, _ theirs: TextLines, _ indent: Bool) {
    var out: [MergeRegion] = []
    for r in regions {
        if r.mode != 0 || r.chg1 == 0 || r.chg2 == 0 { out.append(r); continue }
        let a = Array(m[r.i1..<(r.i1 + r.chg1)]), b = Array(t[r.i2..<(r.i2 + r.chg2)])
        let ta = TextLines(lines: Array(mine.lines[r.i1..<(r.i1 + r.chg1)]))
        let tb = TextLines(lines: Array(theirs.lines[r.i2..<(r.i2 + r.chg2)]))
        let script = scriptFor(a, b, ta, tb, indent)
        if script.isEmpty {
            var same = r
            same.mode = 4
            out.append(same)
            continue
        }
        for (n, c) in script.enumerated() {
            var piece = r
            if n > 0 { piece.i0 = 0; piece.chg0 = 0 }
            piece.i1 = c.start1 + r.i1
            piece.chg1 = c.count1
            piece.i2 = c.start2 + r.i2
            piece.chg2 = c.count2
            out.append(piece)
        }
    }
    regions = out
}

/// `xdl_simplify_non_conflicts`: join conflicts separated by at most three lines, or by lines
/// without any letter or digit.
func simplifyNonConflicts(_ regions: inout [MergeRegion], _ mine: TextLines, alnumAware: Bool) {
    var k = 0
    while k + 1 < regions.count {
        let m = regions[k], next = regions[k + 1]
        let begin = m.i1 + m.chg1, end = next.i1
        let hasAlnum = (begin..<max(begin, end)).contains { i in
            mine.lines[i].contains { c in (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
        }
        if m.mode != 0 || next.mode != 0 || (end - begin > 3 && (!alnumAware || hasAlnum)) {
            k += 1
        } else {
            regions[k].chg1 = next.i1 + next.chg1 - m.i1
            regions[k].chg2 = next.i2 + next.chg2 - m.i2
            regions.remove(at: k + 1)
        }
    }
}

/// `xdl_fill_merge_buffer`: copy mine between regions and write each region.
func fillMerge(_ regions: [MergeRegion], _ base: TextLines, _ mine: TextLines, _ theirs: TextLines,
               _ style: MergeStyle, _ labels: MergeLabels, markerSize: Int = 7) -> MergeResult {
    var out: [UInt8] = []
    var conflicts = 0
    func copy(_ t: TextLines, _ start: Int, _ count: Int, addNewline: Bool, cr: Bool = false) {
        guard count > 0 else { return }
        for i in start..<(start + count) { out += t.lines[i] }
        if addNewline && t.lines[start + count - 1].last != 10 {
            if cr { out.append(13) }
            out.append(10)
        }
    }
    func marker(_ c: UInt8, _ label: String?, _ cr: Bool) {
        out += Array(repeating: c, count: markerSize)
        if let label { out.append(32); out += Array(label.utf8) }
        if cr { out.append(13) }
        out.append(10)
    }
    var i = 0
    for r in regions {
        if r.mode == 0 {
            conflicts += 1
            let cr = needsCR(base, mine, theirs, r)
            copy(mine, i, r.i1 - i, addNewline: false)
            marker(60, labels.mine, cr)
            copy(mine, r.i1, r.chg1, addNewline: true, cr: cr)
            if style != .merge {
                marker(124, labels.base, cr)
                copy(base, r.i0, r.chg0, addNewline: true, cr: cr)
            }
            marker(61, nil, cr)
            copy(theirs, r.i2, r.chg2, addNewline: true, cr: cr)
            marker(62, labels.theirs, cr)
        } else if r.mode & 3 != 0 {
            copy(mine, i, r.i1 - i, addNewline: false)
            if r.mode & 1 != 0 {
                copy(mine, r.i1, r.chg1, addNewline: r.mode & 2 != 0, cr: needsCR(base, mine, theirs, r))
            }
            if r.mode & 2 != 0 { copy(theirs, r.i2, r.chg2, addNewline: false) }
        } else {
            continue
        }
        i = r.i1 + r.chg1
    }
    copy(mine, i, mine.count - i, addNewline: false)
    return MergeResult(text: out, conflicts: conflicts)
}

/// git's `is_eol_crlf`: whether line `i` of a file ends in CR LF (1), LF (0), or the file
/// cannot tell (-1: empty, or a single line without a newline). A last line without a
/// newline takes the style of the line before it.
func eolIsCRLF(_ t: TextLines, _ i: Int) -> Int {
    func crlf(_ l: [UInt8]) -> Int { l.count > 1 && l[l.count - 2] == 13 ? 1 : 0 }
    if i < t.count - 1 { return crlf(t.lines[i]) }
    if t.count == 0 { return -1 }
    if t.lines[i].last == 10 { return crlf(t.lines[i]) }
    if i == 0 { return -1 }
    return crlf(t.lines[i - 1])
}

/// git's `is_cr_needed`: conflict markers (and newlines the merge has to add) use CR LF only
/// when the lines before the conflict in both sides, and the first line of the base, do.
func needsCR(_ base: TextLines, _ mine: TextLines, _ theirs: TextLines, _ r: MergeRegion) -> Bool {
    var v = eolIsCRLF(mine, r.i1 > 0 ? r.i1 - 1 : 0)
    if v != 0 { v = eolIsCRLF(theirs, r.i2 > 0 ? r.i2 - 1 : 0) }
    if v != 0 { v = eolIsCRLF(base, 0) }
    return v == 1
}
