/// Patience diff (Bram Cohen), as implemented in git's xpatience.c.
///
/// Lines that occur exactly once in each side of the current range are anchors. The longest
/// increasing subsequence of anchors (ordered by first-file position, increasing in second-file
/// position) splits the range; the gaps between anchors are diffed recursively, after growing
/// the common runs around each anchor. A range with matching lines but no unique ones falls
/// back to the Myers algorithm.
struct PatienceDiff {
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

    private struct Entry {
        var line1: Int
        var line2: Int  // 0: no match yet, -1: not unique
        var previous: Int  // index into entries, -1 for none
    }

    /// Lines are 1-based as in xpatience.c.
    mutating func run(_ line1: Int, _ count1: Int, _ line2: Int, _ count2: Int) {
        if count1 == 0 {
            for i in 0..<count2 { rchg2[line2 - 1 + i] = true }
            return
        }
        if count2 == 0 {
            for i in 0..<count1 { rchg1[line1 - 1 + i] = true }
            return
        }
        // fill_hashmap: entries in first-file order of first occurrence
        var entries: [Entry] = []
        var slot: [Int: Int] = [:]
        for l in line1..<(line1 + count1) {
            let h = a[l - 1]
            if let s = slot[h] {
                entries[s].line2 = -1
            } else {
                slot[h] = entries.count
                entries.append(Entry(line1: l, line2: 0, previous: -1))
            }
        }
        var hasMatches = false
        for l in line2..<(line2 + count2) {
            if let s = slot[b[l - 1]] {
                hasMatches = true
                entries[s].line2 = entries[s].line2 != 0 ? -1 : l
            }
        }
        if !hasMatches {
            for i in 0..<count1 { rchg1[line1 - 1 + i] = true }
            for i in 0..<count2 { rchg2[line2 - 1 + i] = true }
            return
        }
        // find_longest_common_sequence (patience sorting with binary search)
        var sequence: [Int] = []
        for e in entries.indices {
            let l2 = entries[e].line2
            if l2 <= 0 { continue }
            var left = -1, right = sequence.count
            while left + 1 < right {
                let middle = left + (right - left) / 2
                if entries[sequence[middle]].line2 > l2 { right = middle } else { left = middle }
            }
            entries[e].previous = left < 0 ? -1 : sequence[left]
            let i = left + 1
            if i == sequence.count { sequence.append(e) } else { sequence[i] = e }
        }
        if sequence.isEmpty {
            let fb = xdlMyers(a[(line1 - 1)..<(line1 - 1 + count1)], b[(line2 - 1)..<(line2 - 1 + count2)], minimal: minimal)
            for i in 0..<count1 where fb.a[i] { rchg1[line1 - 1 + i] = true }
            for i in 0..<count2 where fb.b[i] { rchg2[line2 - 1 + i] = true }
            return
        }
        var chain: [(Int, Int)] = []
        var e = sequence[sequence.count - 1]
        while e >= 0 {
            chain.append((entries[e].line1, entries[e].line2))
            e = entries[e].previous
        }
        chain.reverse()
        walk(chain, line1, count1, line2, count2)
    }

    /// walk_common_sequence
    private mutating func walk(_ chain: [(Int, Int)], _ l1: Int, _ count1: Int, _ l2: Int, _ count2: Int) {
        let end1 = l1 + count1, end2 = l2 + count2
        var line1 = l1, line2 = l2
        var k = 0
        while true {
            var next1: Int, next2: Int
            if k < chain.count {
                next1 = chain[k].0
                next2 = chain[k].1
                while next1 > line1 && next2 > line2 && a[next1 - 2] == b[next2 - 2] {
                    next1 -= 1
                    next2 -= 1
                }
            } else {
                next1 = end1
                next2 = end2
            }
            while line1 < next1 && line2 < next2 && a[line1 - 1] == b[line2 - 1] {
                line1 += 1
                line2 += 1
            }
            if next1 > line1 || next2 > line2 {
                run(line1, next1 - line1, line2, next2 - line2)
            }
            if k >= chain.count { return }
            while k + 1 < chain.count && chain[k + 1].0 == chain[k].0 + 1 && chain[k + 1].1 == chain[k].1 + 1 {
                k += 1
            }
            line1 = chain[k].0 + 1
            line2 = chain[k].1 + 1
            k += 1
        }
    }
}
