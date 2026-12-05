/// Histogram diff, as in JGit and git's xhistogram.c.
///
/// The first range is indexed by line, with an occurrence count per distinct line. Scanning
/// the second range, every match is grown into the longest common run around it, and the run
/// whose rarest line is least frequent wins (ties go to the longer run). The range is split
/// around that run and both sides are diffed again. Lines seen more than 64 times are never
/// used as split points; if only such lines are common, the range falls back to Myers.
struct HistogramDiff {
    static let maxChainLength = 64
    let a: [Int]
    let b: [Int]
    let minimal: Bool
    var rchg1: [Bool]
    var rchg2: [Bool]

    init(_ a: [Int], _ b: [Int], minimal: Bool) {
        self.a = a
        self.b = b
        self.minimal = minimal
        rchg1 = Array(repeating: false, count: a.count)
        rchg2 = Array(repeating: false, count: b.count)
    }

    private struct Region { var begin1 = 0, end1 = 0, begin2 = 0, end2 = 0 }

    /// find_lcs. Returns nil when the range must fall back to Myers.
    private func findLCS(_ line1: Int, _ count1: Int, _ line2: Int, _ count2: Int) -> Region? {
        let end1 = line1 + count1 - 1, end2 = line2 + count2 - 1
        // scanA: per distinct line, its occurrences in ascending order and a count.
        var first: [Int: Int] = [:]        // line class -> first occurrence
        var count: [Int: Int] = [:]
        var nextPtr = Array(repeating: 0, count: count1)  // 0 terminates the chain
        var ptr = end1
        while ptr >= line1 {
            let h = a[ptr - 1]
            if let f = first[h] {
                nextPtr[ptr - line1] = f
                count[h]! += 1
            } else {
                count[h] = 1
            }
            first[h] = ptr
            ptr -= 1
        }
        var lcs = Region()
        var indexCnt = HistogramDiff.maxChainLength + 1
        var hasCommon = false
        var bPtr = line2
        while bPtr <= end2 {
            var bNext = bPtr + 1
            let h = b[bPtr - 1]
            if let start = first[h] {
                let recCnt = count[h]!
                if recCnt > indexCnt {
                    hasCommon = true
                } else {
                    hasCommon = true
                    var as_ = start
                    while true {
                        let np = nextPtr[as_ - line1]
                        var bs = bPtr, ae = as_, be = bs
                        var rc = recCnt
                        while line1 < as_ && line2 < bs && a[as_ - 2] == b[bs - 2] {
                            as_ -= 1
                            bs -= 1
                            if 1 < rc { rc = min(rc, count[a[as_ - 1]]!) }
                        }
                        while ae < end1 && be < end2 && a[ae] == b[be] {
                            ae += 1
                            be += 1
                            if 1 < rc { rc = min(rc, count[a[ae - 1]]!) }
                        }
                        if bNext <= be { bNext = be + 1 }
                        if lcs.end1 - lcs.begin1 < ae - as_ || rc < indexCnt {
                            lcs = Region(begin1: as_, end1: ae, begin2: bs, end2: be)
                            indexCnt = rc
                        }
                        if np == 0 { break }
                        var n = np
                        var stop = false
                        while n <= ae {
                            n = nextPtr[n - line1]
                            if n == 0 { stop = true; break }
                        }
                        if stop { break }
                        as_ = n
                    }
                }
            }
            bPtr = bNext
        }
        if hasCommon && HistogramDiff.maxChainLength < indexCnt { return nil }
        return lcs
    }

    mutating func run(_ l1: Int, _ c1: Int, _ l2: Int, _ c2: Int) {
        var line1 = l1, count1 = c1, line2 = l2, count2 = c2
        while true {
            if count1 <= 0 && count2 <= 0 { return }
            if count1 == 0 {
                for i in 0..<count2 { rchg2[line2 - 1 + i] = true }
                return
            }
            if count2 == 0 {
                for i in 0..<count1 { rchg1[line1 - 1 + i] = true }
                return
            }
            guard let lcs = findLCS(line1, count1, line2, count2) else {
                let fb = xdlMyers(a[(line1 - 1)..<(line1 - 1 + count1)], b[(line2 - 1)..<(line2 - 1 + count2)], minimal: minimal)
                for i in 0..<count1 where fb.a[i] { rchg1[line1 - 1 + i] = true }
                for i in 0..<count2 where fb.b[i] { rchg2[line2 - 1 + i] = true }
                return
            }
            if lcs.begin1 == 0 && lcs.begin2 == 0 {
                for i in 0..<count1 { rchg1[line1 - 1 + i] = true }
                for i in 0..<count2 { rchg2[line2 - 1 + i] = true }
                return
            }
            run(line1, lcs.begin1 - line1, line2, lcs.begin2 - line2)
            let end1 = line1 + count1 - 1, end2 = line2 + count2 - 1
            count1 = end1 - lcs.end1
            line1 = lcs.end1 + 1
            count2 = end2 - lcs.end2
            line2 = lcs.end2 + 1
        }
    }
}
