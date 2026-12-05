/// SplitMix64: a small seeded generator so every test input can be reproduced from its seed.
public struct SplitMix: Sendable {
    var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Uniform in 0..<n (n > 0).
    public mutating func below(_ n: Int) -> Int { Int(next() % UInt64(n)) }
    public mutating func chance(_ percent: Int) -> Bool { below(100) < percent }
}

/// Random text in several flavours: tiny alphabets (many repeated lines, hard for the
/// algorithms), code-like lines with indentation and blank lines (exercises the slider
/// heuristics) and mostly unique lines.
public struct TextGenerator: Sendable {
    public enum Flavor: Int, Sendable, CaseIterable { case tiny, code, unique, mixed }
    public var rng: SplitMix
    public var flavor: Flavor

    public init(seed: UInt64) {
        rng = SplitMix(seed: seed)
        let f = rng.below(Flavor.allCases.count)
        flavor = Flavor(rawValue: f)!
    }

    static let code = [
        "func run() {", "    let x = 1", "    let y = 2", "    if x > y {", "        return", "    }",
        "}", "", "", "    // comment", "\treturn x", "struct Item {", "    var name: String", "x", "{", "}",
        "    print(x)", "    for i in 0..<n {", "        total += i", "  ",
    ]

    public mutating func line() -> [UInt8] {
        let pick: Flavor = flavor == .mixed ? Flavor(rawValue: rng.below(3))! : flavor
        let s: String
        switch pick {
        case .tiny:
            let letters = ["a", "b", "c", "d", "", "a", "b"]
            s = letters[rng.below(letters.count)]
        case .code:
            s = TextGenerator.code[rng.below(TextGenerator.code.count)]
        default:
            let n = rng.below(1000)
            s = "line \(n)"
        }
        return Array((s + "\n").utf8)
    }

    public mutating func text(maxLines: Int) -> TextLines {
        let n = rng.below(maxLines + 1)
        var lines: [[UInt8]] = []
        for _ in 0..<n { lines.append(line()) }
        if !lines.isEmpty && rng.chance(15) { lines[lines.count - 1].removeLast() }
        return TextLines(lines.flatMap { $0 })
    }

    /// Applies 1-4 random edits: insert, delete, replace, move a block, duplicate a block,
    /// or toggle the final newline.
    public mutating func mutate(_ t: TextLines) -> TextLines {
        var lines = t.lines
        // keep the final newline state separate so edits do not move a newline-less line
        let lastHadNewline = lines.last.map { $0.last == 10 } ?? true
        if !lastHadNewline { lines[lines.count - 1].append(10) }
        let edits = 1 + rng.below(4)
        for _ in 0..<edits {
            let op = rng.below(6)
            let pos = rng.below(lines.count + 1)
            let len = 1 + rng.below(4)
            switch op {
            case 0:
                for _ in 0..<len { lines.insert(line(), at: pos) }
            case 1:
                lines.removeSubrange(pos..<min(lines.count, pos + len))
            case 2:
                let end = min(lines.count, pos + len)
                lines.removeSubrange(pos..<end)
                for _ in 0..<(1 + rng.below(3)) { lines.insert(line(), at: min(pos, lines.count)) }
            case 3:
                let end = min(lines.count, pos + len)
                let block = Array(lines[pos..<end])
                lines.removeSubrange(pos..<end)
                lines.insert(contentsOf: block, at: rng.below(lines.count + 1))
            case 4:
                let end = min(lines.count, pos + len)
                let block = Array(lines[pos..<end])
                lines.insert(contentsOf: block, at: rng.below(lines.count + 1))
            default:
                break
            }
        }
        let dropNewline = rng.chance(10) ? lastHadNewline : !lastHadNewline
        if dropNewline && !lines.isEmpty { lines[lines.count - 1].removeLast() }
        return TextLines(lines.flatMap { $0 })
    }
}

/// One reproducible test case: a base text, an edited copy for two-way diffs, and two
/// independently edited copies for three-way merges (one time in five both sides are equal).
public struct GeneratedCase: Sendable {
    public var base: TextLines, edited: TextLines, mine: TextLines, theirs: TextLines

    public init(base: TextLines, edited: TextLines, mine: TextLines, theirs: TextLines) {
        self.base = base
        self.edited = edited
        self.mine = mine
        self.theirs = theirs
    }

    public init(seed: UInt64, maxLines: Int = 40) {
        var g = TextGenerator(seed: seed)
        base = g.text(maxLines: maxLines)
        edited = g.mutate(base)
        mine = g.mutate(base)
        theirs = g.rng.chance(20) ? mine : g.mutate(base)
    }
}
