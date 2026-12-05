/// Myers' O(ND) difference algorithm in linear space: find the middle snake of an optimal
/// D-path by running the forward and backward searches at once, split the problem there and
/// recurse on both halves. The structure, cost limits and heuristics follow git's xdiff
/// (`xdl_split` / `xdl_recs_cmp`) so that the output matches git line for line.
///
/// With `minimal` the search never gives up early and the edit script is the shortest one.
/// Without it, two heuristics from xdiff cut long searches short once the edit cost passes
/// 256 (or the square root of the input size, if larger): a long snake far along a diagonal is
/// accepted as the split point, and failing that the furthest-reaching path is.
struct MyersCore {
    static let snakeCount = 20
    static let heuristicMinCost = 256
    static let maxCostMin = 256
    static let kHeuristic = 4

    let ha1: [Int]
    let ha2: [Int]
    let mxcost: Int
    private var kvd: [Int]
    private let fBase: Int
    private let bBase: Int

    init(_ a: [Int], _ b: [Int]) {
        ha1 = a
        ha2 = b
        let ndiags = a.count + b.count + 3
        kvd = Array(repeating: 0, count: 2 * ndiags + 2)
        fBase = b.count + 1
        bBase = ndiags + b.count + 1
        mxcost = max(bogosqrt(ndiags), MyersCore.maxCostMin)
    }

    struct Split { var i1 = 0, i2 = 0, minLo = false, minHi = false }

    /// Finds a split point of the box [off1, lim1) x [off2, lim2). Both ends of the box differ.
    mutating func split(_ off1: Int, _ lim1: Int, _ off2: Int, _ lim2: Int, needMin: Bool) -> Split {
        let dmin = off1 - lim2, dmax = lim1 - off2
        let fmid = off1 - off2, bmid = lim1 - lim2
        let odd = (fmid - bmid) & 1 != 0
        var fmin = fmid, fmax = fmid, bmin = bmid, bmax = bmid
        let fb = fBase, bb = bBase
        var spl = Split()
        return kvd.withUnsafeMutableBufferPointer { kv -> Split in
            ha1.withUnsafeBufferPointer { h1 in
                ha2.withUnsafeBufferPointer { h2 in
                    kv[fb + fmid] = off1
                    kv[bb + bmid] = lim1
                    var ec = 1
                    while true {
                        var gotSnake = false
                        if fmin > dmin { fmin -= 1; kv[fb + fmin - 1] = -1 } else { fmin += 1 }
                        if fmax < dmax { fmax += 1; kv[fb + fmax + 1] = -1 } else { fmax -= 1 }
                        var d = fmax
                        while d >= fmin {
                            var i1 = kv[fb + d - 1] >= kv[fb + d + 1] ? kv[fb + d - 1] + 1 : kv[fb + d + 1]
                            let prev1 = i1
                            var i2 = i1 - d
                            while i1 < lim1 && i2 < lim2 && h1[i1] == h2[i2] { i1 += 1; i2 += 1 }
                            if i1 - prev1 > MyersCore.snakeCount { gotSnake = true }
                            kv[fb + d] = i1
                            if odd && bmin <= d && d <= bmax && kv[bb + d] <= i1 {
                                return Split(i1: i1, i2: i2, minLo: true, minHi: true)
                            }
                            d -= 2
                        }
                        if bmin > dmin { bmin -= 1; kv[bb + bmin - 1] = Int.max } else { bmin += 1 }
                        if bmax < dmax { bmax += 1; kv[bb + bmax + 1] = Int.max } else { bmax -= 1 }
                        d = bmax
                        while d >= bmin {
                            var i1 = kv[bb + d - 1] < kv[bb + d + 1] ? kv[bb + d - 1] : kv[bb + d + 1] - 1
                            let prev1 = i1
                            var i2 = i1 - d
                            while i1 > off1 && i2 > off2 && h1[i1 - 1] == h2[i2 - 1] { i1 -= 1; i2 -= 1 }
                            if prev1 - i1 > MyersCore.snakeCount { gotSnake = true }
                            kv[bb + d] = i1
                            if !odd && fmin <= d && d <= fmax && i1 <= kv[fb + d] {
                                return Split(i1: i1, i2: i2, minLo: true, minHi: true)
                            }
                            d -= 2
                        }
                        if needMin { ec += 1; continue }

                        if gotSnake && ec > MyersCore.heuristicMinCost {
                            var best = 0
                            d = fmax
                            while d >= fmin {
                                let dd = d > fmid ? d - fmid : fmid - d
                                let i1 = kv[fb + d], i2 = i1 - d
                                let v = (i1 - off1) + (i2 - off2) - dd
                                if v > MyersCore.kHeuristic * ec && v > best
                                    && off1 + MyersCore.snakeCount <= i1 && i1 < lim1
                                    && off2 + MyersCore.snakeCount <= i2 && i2 < lim2 {
                                    var k = 1
                                    while h1[i1 - k] == h2[i2 - k] {
                                        if k == MyersCore.snakeCount { best = v; spl.i1 = i1; spl.i2 = i2; break }
                                        k += 1
                                    }
                                }
                                d -= 2
                            }
                            if best > 0 { spl.minLo = true; spl.minHi = false; return spl }
                            best = 0
                            d = bmax
                            while d >= bmin {
                                let dd = d > bmid ? d - bmid : bmid - d
                                let i1 = kv[bb + d], i2 = i1 - d
                                let v = (lim1 - i1) + (lim2 - i2) - dd
                                if v > MyersCore.kHeuristic * ec && v > best
                                    && off1 < i1 && i1 <= lim1 - MyersCore.snakeCount
                                    && off2 < i2 && i2 <= lim2 - MyersCore.snakeCount {
                                    var k = 0
                                    while h1[i1 + k] == h2[i2 + k] {
                                        if k == MyersCore.snakeCount - 1 { best = v; spl.i1 = i1; spl.i2 = i2; break }
                                        k += 1
                                    }
                                }
                                d -= 2
                            }
                            if best > 0 { spl.minLo = false; spl.minHi = true; return spl }
                        }

                        if ec >= mxcost {
                            var fbest = -1, fbest1 = -1
                            d = fmax
                            while d >= fmin {
                                var i1 = min(kv[fb + d], lim1)
                                var i2 = i1 - d
                                if lim2 < i2 { i1 = lim2 + d; i2 = lim2 }
                                if fbest < i1 + i2 { fbest = i1 + i2; fbest1 = i1 }
                                d -= 2
                            }
                            var bbest = Int.max, bbest1 = Int.max
                            d = bmax
                            while d >= bmin {
                                var i1 = max(off1, kv[bb + d])
                                var i2 = i1 - d
                                if i2 < off2 { i1 = off2 + d; i2 = off2 }
                                if i1 + i2 < bbest { bbest = i1 + i2; bbest1 = i1 }
                                d -= 2
                            }
                            if (lim1 + lim2) - bbest < fbest - (off1 + off2) {
                                return Split(i1: fbest1, i2: fbest - fbest1, minLo: true, minHi: false)
                            }
                            return Split(i1: bbest1, i2: bbest - bbest1, minLo: false, minHi: true)
                        }
                        ec += 1
                    }
                }
            }
        }
    }

    /// Compares the boxes and calls the marking closures for every changed position.
    /// Uses an explicit work stack so that deep splits cannot overflow the thread stack.
    mutating func compare(needMin: Bool, mark1: (Int) -> Void, mark2: (Int) -> Void) {
        var work: [(Int, Int, Int, Int, Bool)] = [(0, ha1.count, 0, ha2.count, needMin)]
        while let (o1, l1, o2, l2, nm) = work.popLast() {
            var off1 = o1, lim1 = l1, off2 = o2, lim2 = l2
            while off1 < lim1 && off2 < lim2 && ha1[off1] == ha2[off2] { off1 += 1; off2 += 1 }
            while off1 < lim1 && off2 < lim2 && ha1[lim1 - 1] == ha2[lim2 - 1] { lim1 -= 1; lim2 -= 1 }
            if off1 == lim1 {
                for i in off2..<lim2 { mark2(i) }
            } else if off2 == lim2 {
                for i in off1..<lim1 { mark1(i) }
            } else {
                let s = split(off1, lim1, off2, lim2, needMin: nm)
                work.append((s.i1, lim1, s.i2, lim2, s.minHi))
                work.append((off1, s.i1, off2, s.i2, s.minLo))
            }
        }
    }
}

/// xdiff's integer "square root": 2^ceil(log4(n+1)).
func bogosqrt(_ n: Int) -> Int {
    var i = 1, v = n
    while v > 0 { i <<= 1; v >>= 2 }
    return i
}

/// The plain linear-space Myers algorithm on two sequences, with no preprocessing.
/// With `minimal: true` the number of marked positions is the minimum possible
/// (n + m - 2 * LCS). Returns the change marks for each side.
public func myersMarks(_ a: [Int], _ b: [Int], minimal: Bool = true) -> (a: [Bool], b: [Bool]) {
    var ra = Array(repeating: false, count: a.count)
    var rb = Array(repeating: false, count: b.count)
    var core = MyersCore(a, b)
    core.compare(needMin: minimal, mark1: { ra[$0] = true }, mark2: { rb[$0] = true })
    return (ra, rb)
}

/// git's `xdl_do_diff` for the Myers algorithm: trim the common head and tail, discard lines
/// that cannot match (and runs of over-frequent lines among them), then run the core
/// algorithm on what is left.
func xdlMyers(_ a: ArraySlice<Int>, _ b: ArraySlice<Int>, minimal: Bool) -> (a: [Bool], b: [Bool]) {
    let n1 = a.count, n2 = b.count
    let a0 = a.startIndex, b0 = b.startIndex
    var rchg1 = Array(repeating: false, count: n1)
    var rchg2 = Array(repeating: false, count: n2)
    var count1: [Int: Int] = [:], count2: [Int: Int] = [:]
    for x in a { count1[x, default: 0] += 1 }
    for x in b { count2[x, default: 0] += 1 }

    // xdl_trim_ends
    var i = 0
    let lim = min(n1, n2)
    while i < lim && a[a0 + i] == b[b0 + i] { i += 1 }
    let dstart = i
    var j = 0
    while j < lim - dstart && a[a0 + n1 - 1 - j] == b[b0 + n2 - 1 - j] { j += 1 }
    let dend1 = n1 - j - 1, dend2 = n2 - j - 1

    // xdl_cleanup_records
    var dis1 = Array(repeating: UInt8(0), count: n1 + 1)
    var dis2 = Array(repeating: UInt8(0), count: n2 + 1)
    let mlim1 = min(bogosqrt(n1), 1024), mlim2 = min(bogosqrt(n2), 1024)
    if dstart <= dend1 {
        for k in dstart...dend1 {
            let nm = count2[a[a0 + k]] ?? 0
            dis1[k] = nm == 0 ? 0 : (nm >= mlim1 ? 2 : 1)
        }
    }
    if dstart <= dend2 {
        for k in dstart...dend2 {
            let nm = count1[b[b0 + k]] ?? 0
            dis2[k] = nm == 0 ? 0 : (nm >= mlim2 ? 2 : 1)
        }
    }
    var ha1: [Int] = [], idx1: [Int] = [], ha2: [Int] = [], idx2: [Int] = []
    if dstart <= dend1 {
        for k in dstart...dend1 {
            if dis1[k] == 1 || (dis1[k] == 2 && !cleanMultimatch(dis1, k, dstart, dend1)) {
                idx1.append(k); ha1.append(a[a0 + k])
            } else { rchg1[k] = true }
        }
    }
    if dstart <= dend2 {
        for k in dstart...dend2 {
            if dis2[k] == 1 || (dis2[k] == 2 && !cleanMultimatch(dis2, k, dstart, dend2)) {
                idx2.append(k); ha2.append(b[b0 + k])
            } else { rchg2[k] = true }
        }
    }
    var core = MyersCore(ha1, ha2)
    core.compare(needMin: minimal, mark1: { rchg1[idx1[$0]] = true }, mark2: { rchg2[idx2[$0]] = true })
    return (rchg1, rchg2)
}

/// `xdl_clean_mmatch`: an over-frequent line is discarded only when it sits inside a run that
/// is mostly made of lines with no match at all.
private func cleanMultimatch(_ dis: [UInt8], _ i: Int, _ start: Int, _ end: Int) -> Bool {
    let window = 100, keepRun = 4
    let s = i - start > window ? i - window : start
    let e = end - i > window ? i + window : end
    var rdis0 = 0, rpdis0 = 1, r = 1
    while i - r >= s {
        if dis[i - r] == 0 { rdis0 += 1 } else if dis[i - r] == 2 { rpdis0 += 1 } else { break }
        r += 1
    }
    if rdis0 == 0 { return false }
    var rdis1 = 0, rpdis1 = 1
    r = 1
    while i + r <= e {
        if dis[i + r] == 0 { rdis1 += 1 } else if dis[i + r] == 2 { rpdis1 += 1 } else { break }
        r += 1
    }
    if rdis1 == 0 { return false }
    rdis1 += rdis0
    rpdis1 += rpdis0
    return rpdis1 * keepRun < rpdis1 + rdis1
}
