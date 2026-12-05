/// Slider post-processing (git's `xdl_change_compact`).
///
/// A group of added or removed lines can often slide up or down without changing the diff's
/// meaning, because the line just before the group equals its last line (or the line after it
/// equals its first). Each group is slid as far up as possible, then down, merging with any
/// group it touches. Then it is placed: aligned with a change in the other file if it can be,
/// otherwise at the position the indent heuristic scores best (blank lines and indentation
/// around both split points), so hunks start and end on natural boundaries.
func changeCompact(_ xdf: inout Marked, _ xdfo: inout Marked, indentHeuristic: Bool) {
    var g = Group(start: 0, end: 0)
    var go = Group(start: 0, end: 0)
    groupInit(xdf, &g)
    groupInit(xdfo, &go)
    while true {
        if g.end != g.start {
            var groupsize: Int
            var earliestEnd: Int
            var endMatchingOther: Int
            repeat {
                groupsize = g.end - g.start
                endMatchingOther = -1
                while groupSlideUp(&xdf, &g) { groupPrevious(xdfo, &go) }
                earliestEnd = g.end
                if go.end > go.start { endMatchingOther = g.end }
                while groupSlideDown(&xdf, &g) {
                    groupNext(xdfo, &go)
                    if go.end > go.start { endMatchingOther = g.end }
                }
            } while groupsize != g.end - g.start

            if g.end == earliestEnd {
                // no shifting was possible
            } else if endMatchingOther != -1 {
                while go.end == go.start {
                    _ = groupSlideUp(&xdf, &g)
                    groupPrevious(xdfo, &go)
                }
            } else if indentHeuristic {
                var shift = earliestEnd
                if g.end - groupsize - 1 > shift { shift = g.end - groupsize - 1 }
                if g.end - 100 > shift { shift = g.end - 100 }
                var bestShift = -1
                var best = SplitScore()
                while shift <= g.end {
                    var score = SplitScore()
                    scoreAddSplit(measureSplit(xdf, shift), &score)
                    scoreAddSplit(measureSplit(xdf, shift - groupsize), &score)
                    if bestShift == -1 || scoreCmp(score, best) <= 0 {
                        best = score
                        bestShift = shift
                    }
                    shift += 1
                }
                while g.end > bestShift {
                    _ = groupSlideUp(&xdf, &g)
                    groupPrevious(xdfo, &go)
                }
            }
        }
        if !groupNext(xdf, &g) { break }
        groupNext(xdfo, &go)
    }
}

struct Group { var start: Int, end: Int }

private func groupInit(_ f: Marked, _ g: inout Group) {
    g.start = 0
    g.end = 0
    while f.chg(g.end) { g.end += 1 }
}

@discardableResult
private func groupNext(_ f: Marked, _ g: inout Group) -> Bool {
    if g.end == f.n { return false }
    g.start = g.end + 1
    g.end = g.start
    while f.chg(g.end) { g.end += 1 }
    return true
}

@discardableResult
private func groupPrevious(_ f: Marked, _ g: inout Group) -> Bool {
    if g.start == 0 { return false }
    g.end = g.start - 1
    g.start = g.end
    while f.chg(g.start - 1) { g.start -= 1 }
    return true
}

private func groupSlideDown(_ f: inout Marked, _ g: inout Group) -> Bool {
    if g.end < f.n && f.ha[g.start] == f.ha[g.end] {
        f.set(g.start, false)
        g.start += 1
        f.set(g.end, true)
        g.end += 1
        while f.chg(g.end) { g.end += 1 }
        return true
    }
    return false
}

private func groupSlideUp(_ f: inout Marked, _ g: inout Group) -> Bool {
    if g.start > 0 && f.ha[g.start - 1] == f.ha[g.end - 1] {
        g.start -= 1
        f.set(g.start, true)
        g.end -= 1
        f.set(g.end, false)
        while f.chg(g.start - 1) { g.start -= 1 }
        return true
    }
    return false
}

// MARK: indent heuristic

private let maxIndent = 200
private let maxBlanks = 20

struct SplitMeasurement {
    var endOfFile = false
    var indent = -1, preBlank = 0, preIndent = -1, postBlank = 0, postIndent = -1
}

struct SplitScore { var effectiveIndent = 0, penalty = 0 }

/// Indentation width of a line (tabs to multiples of 8), or -1 for a blank line.
func indentOf(_ line: [UInt8]) -> Int {
    var ret = 0
    for c in line {
        if !isSpace(c) { return ret }
        if c == 32 { ret += 1 } else if c == 9 { ret += 8 - ret % 8 }
        if ret >= maxIndent { return maxIndent }
    }
    return -1
}

func measureSplit(_ f: Marked, _ split: Int) -> SplitMeasurement {
    var m = SplitMeasurement()
    if split >= f.n {
        m.endOfFile = true
        m.indent = -1
    } else {
        m.indent = indentOf(f.recs[split])
    }
    var i = split - 1
    while i >= 0 {
        m.preIndent = indentOf(f.recs[i])
        if m.preIndent != -1 { break }
        m.preBlank += 1
        if m.preBlank == maxBlanks { m.preIndent = 0; break }
        i -= 1
    }
    i = split + 1
    while i < f.n {
        m.postIndent = indentOf(f.recs[i])
        if m.postIndent != -1 { break }
        m.postBlank += 1
        if m.postBlank == maxBlanks { m.postIndent = 0; break }
        i += 1
    }
    return m
}

func scoreAddSplit(_ m: SplitMeasurement, _ s: inout SplitScore) {
    if m.preIndent == -1 && m.preBlank == 0 { s.penalty += 1 }   // start of file
    if m.endOfFile { s.penalty += 21 }
    let postBlank = m.indent == -1 ? 1 + m.postBlank : 0
    let totalBlank = m.preBlank + postBlank
    s.penalty += -30 * totalBlank
    s.penalty += 6 * postBlank
    let indent = m.indent != -1 ? m.indent : m.postIndent
    let anyBlanks = totalBlank != 0
    s.effectiveIndent += indent
    if indent == -1 || m.preIndent == -1 {
        // no adjustment
    } else if indent > m.preIndent {
        s.penalty += anyBlanks ? 10 : -4
    } else if indent == m.preIndent {
        // no adjustment
    } else if m.postIndent != -1 && m.postIndent > indent {
        s.penalty += anyBlanks ? 17 : 24
    } else {
        s.penalty += anyBlanks ? 17 : 23
    }
}

func scoreCmp(_ s1: SplitScore, _ s2: SplitScore) -> Int {
    let cmpIndents = (s1.effectiveIndent > s2.effectiveIndent ? 1 : 0) - (s1.effectiveIndent < s2.effectiveIndent ? 1 : 0)
    return 60 * cmpIndents + (s1.penalty - s2.penalty)
}
