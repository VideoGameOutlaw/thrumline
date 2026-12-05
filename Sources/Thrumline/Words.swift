public enum Granularity: String, Sendable, CaseIterable { case line, word, char }

public enum SegmentKind: String, Sendable { case equal, removed, added }

public struct Segment: Sendable, Equatable {
    public var kind: SegmentKind
    public var text: String
}

/// Splits text into tokens. Words are runs of letters, digits and `_`; whitespace runs and
/// every other character are tokens of their own. Characters are Unicode scalars.
public func tokenize(_ s: String, _ g: Granularity) -> [String] {
    switch g {
    case .line:
        return TextLines(s).lines.map { String(decoding: $0, as: UTF8.self) }
    case .char:
        return s.unicodeScalars.map { String($0) }
    case .word:
        var out: [String] = []
        var cur = ""
        var curClass = -1
        for u in s.unicodeScalars {
            let cls: Int
            if u.properties.isAlphabetic || u.properties.numericType != nil || u == "_" { cls = 0 }
            else if u.properties.isWhitespace { cls = 1 }
            else { cls = 2 }
            if cls != curClass || cls == 2 {
                if !cur.isEmpty { out.append(cur) }
                cur = ""
                curClass = cls
            }
            cur.unicodeScalars.append(u)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// Diffs two strings at the given granularity with the minimal Myers algorithm. Adjacent
/// segments of the same kind are joined; removals come before additions in each run.
public func diffSegments(_ old: String, _ new: String, _ g: Granularity, ignoreWhitespace: Bool = false) -> [Segment] {
    let ta = tokenize(old, g), tb = tokenize(new, g)
    var ids: [String: Int] = [:]
    func id(_ t: String) -> Int {
        let key = ignoreWhitespace && t.unicodeScalars.allSatisfy({ $0.properties.isWhitespace }) ? " " : t
        if let v = ids[key] { return v }
        ids[key] = ids.count
        return ids.count - 1
    }
    let a = ta.map(id), b = tb.map(id)
    let marks = myersMarks(a, b, minimal: true)
    var out: [Segment] = []
    func push(_ k: SegmentKind, _ t: String) {
        if let last = out.last, last.kind == k { out[out.count - 1].text += t } else { out.append(Segment(kind: k, text: t)) }
    }
    var i = 0, j = 0
    while i < ta.count || j < tb.count {
        if i < ta.count && marks.a[i] { push(.removed, ta[i]); i += 1; continue }
        if j < tb.count && marks.b[j] { push(.added, tb[j]); j += 1; continue }
        push(.equal, tb[j])
        i += 1
        j += 1
    }
    return out
}

/// git's `--word-diff=plain` notation: `[-removed-]{+added+}`.
public func plainWordDiff(_ segments: [Segment]) -> String {
    segments.map { s in
        switch s.kind {
        case .equal: return s.text
        case .removed: return "[-\(s.text)-]"
        case .added: return "{+\(s.text)+}"
        }
    }.joined()
}

/// The diff as two columns. Each changed run pairs removed lines with added lines; `|` marks
/// a changed pair, `<` a removed line and `>` an added line. Lines are cut to fit `width`.
public func sideBySide(_ diff: LineDiff, width: Int = 120, context: Int = 3) -> String {
    let col = max(8, (width - 3) / 2)
    func cell(_ line: [UInt8]?) -> String {
        guard let line else { return String(repeating: " ", count: col) }
        var s = String(decoding: line, as: UTF8.self)
        while s.hasSuffix("\n") || s.hasSuffix("\r") { s.removeLast() }
        s = s.replacingTabs()
        var scalars = Array(s.unicodeScalars)
        if scalars.count > col { scalars = Array(scalars.prefix(col)) }
        var r = String(String.UnicodeScalarView(scalars))
        r += String(repeating: " ", count: col - scalars.count)
        return r
    }
    var out = ""
    for h in hunks(of: diff, context: context) {
        out += String(decoding: hunkHeader(h), as: UTF8.self)
        var s1 = h.start1, s2 = h.start2
        for c in h.changes {
            while s1 < c.start1 {
                out += cell(diff.old.lines[s1]) + "   " + cell(diff.new.lines[s2]) + "\n"
                s1 += 1; s2 += 1
            }
            for k in 0..<max(c.count1, c.count2) {
                let l = k < c.count1 ? diff.old.lines[c.start1 + k] : nil
                let r = k < c.count2 ? diff.new.lines[c.start2 + k] : nil
                let mark = l != nil && r != nil ? " | " : (l != nil ? " < " : " > ")
                out += cell(l) + mark + cell(r) + "\n"
            }
            s1 = c.start1 + c.count1
            s2 = c.start2 + c.count2
        }
        while s1 < h.start1 + h.count1 {
            out += cell(diff.old.lines[s1]) + "   " + cell(diff.new.lines[s2]) + "\n"
            s1 += 1; s2 += 1
        }
    }
    return out.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
        var l = String(line)
        while l.hasSuffix(" ") { l.removeLast() }
        return l
    }.joined(separator: "\n")
}

extension String {
    func replacingTabs() -> String {
        var out = ""
        var column = 0
        for u in unicodeScalars {
            if u == "\t" {
                let n = 8 - column % 8
                out += String(repeating: " ", count: n)
                column += n
            } else {
                out.unicodeScalars.append(u)
                column += 1
            }
        }
        return out
    }
}

/// Word-level highlight of a line diff: each changed run is rendered as one block in which
/// the removed and added text are diffed by words.
public func inlineWordDiff(_ diff: LineDiff, granularity: Granularity = .word) -> [[Segment]] {
    diff.changes.map { c in
        let old = diff.old.lines[c.start1..<(c.start1 + c.count1)].flatMap { $0 }
        let new = diff.new.lines[c.start2..<(c.start2 + c.count2)].flatMap { $0 }
        return diffSegments(String(decoding: old, as: UTF8.self), String(decoding: new, as: UTF8.self), granularity)
    }
}
