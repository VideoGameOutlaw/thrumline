/// A record of the greedy forward Myers search, for visualisation: for every edit cost d the
/// furthest-reaching x on each diagonal k = x - y, plus the snake each step followed.
public struct MyersTrace: Sendable {
    public struct Point: Sendable, Equatable { public var x: Int, y: Int }
    public struct Step: Sendable {
        public var d: Int
        /// (k, x) for each diagonal reached with cost d.
        public var frontier: [(k: Int, x: Int)]
        /// For each diagonal: where the step started, where the edit landed, where its snake ended.
        public var moves: [(from: Point, mid: Point, to: Point)]
    }
    public var n: Int, m: Int
    public var steps: [Step]
    /// The optimal path from (0,0) to (n,m), one point per vertex.
    public var path: [Point]
    public var distance: Int { steps.last?.d ?? 0 }
}

/// Runs the O((N+M)D) greedy forward search keeping every V array, then backtracks the path.
/// Only meant for small inputs (it keeps O(D^2) state).
public func traceMyers(_ a: [Int], _ b: [Int]) -> MyersTrace {
    let n = a.count, m = b.count
    let maxD = n + m
    let off = maxD + 1
    var v = Array(repeating: 0, count: 2 * maxD + 3)
    var history: [[Int]] = []
    var steps: [MyersTrace.Step] = []
    var found = false
    var d = 0
    while d <= maxD && !found {
        var step = MyersTrace.Step(d: d, frontier: [], moves: [])
        var k = -d
        while k <= d {
            let down = k == -d || (k != d && v[off + k - 1] < v[off + k + 1])
            let xStart = down ? v[off + k + 1] : v[off + k - 1]
            let yStart = xStart - (down ? k + 1 : k - 1)
            var x = down ? xStart : xStart + 1
            var y = x - k
            let mid = MyersTrace.Point(x: x, y: y)
            while x < n && y < m && a[x] == b[y] { x += 1; y += 1 }
            v[off + k] = x
            step.frontier.append((k, x))
            let from = d == 0 ? MyersTrace.Point(x: 0, y: 0) : MyersTrace.Point(x: xStart, y: yStart)
            step.moves.append((from, d == 0 ? from : mid, MyersTrace.Point(x: x, y: y)))
            if x >= n && y >= m { found = true }
            k += 2
        }
        history.append(v)
        steps.append(step)
        d += 1
    }
    // backtrack
    var path = [MyersTrace.Point(x: n, y: m)]
    var x = n, y = m
    var dd = steps.count - 1
    while dd > 0 {
        let vp = history[dd - 1]
        let k = x - y
        let down = k == -dd || (k != dd && vp[off + k - 1] < vp[off + k + 1])
        let pk = down ? k + 1 : k - 1
        let px = vp[off + pk], py = px - pk
        let midX = down ? px : px + 1, midY = midX - k
        while x > midX && y > midY { x -= 1; y -= 1; path.append(.init(x: x, y: y)) }
        x = px; y = py
        path.append(.init(x: x, y: y))
        dd -= 1
    }
    while x > 0 && y > 0 { x -= 1; y -= 1; path.append(.init(x: x, y: y)) }
    return MyersTrace(n: n, m: m, steps: steps, path: path.reversed())
}
