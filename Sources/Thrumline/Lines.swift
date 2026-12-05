/// How whitespace takes part in line comparison. The rules follow git's `xdl_recmatch`.
public enum Whitespace: Sendable, Equatable {
    /// Lines must be byte-identical, including the line terminator.
    case exact
    /// `--ignore-space-at-eol`: trailing whitespace (and the newline) is ignored.
    case ignoreAtEOL
    /// `-b`: runs of whitespace compare equal to each other; trailing whitespace is ignored.
    case ignoreChange
    /// `-w`: all whitespace is ignored.
    case ignoreAll
}

@inline(__always) func isSpace(_ c: UInt8) -> Bool {
    c == 32 || (c >= 9 && c <= 13)
}

/// A text split into lines. Every line keeps its terminator, so a final line without a
/// newline is a different line from the same text with one (as in git).
public struct TextLines: Sendable, Equatable {
    public var lines: [[UInt8]]

    public init(lines: [[UInt8]]) { self.lines = lines }

    public init(_ bytes: [UInt8]) {
        var out: [[UInt8]] = []
        var start = 0
        for i in 0..<bytes.count where bytes[i] == 10 {
            out.append(Array(bytes[start...i]))
            start = i + 1
        }
        if start < bytes.count { out.append(Array(bytes[start...])) }
        lines = out
    }

    public init(_ text: String) { self.init(Array(text.utf8)) }

    public var count: Int { lines.count }
    public var bytes: [UInt8] { lines.flatMap { $0 } }
    public var text: String { String(decoding: bytes, as: UTF8.self) }
}

/// The comparison key of a line under a whitespace mode.
func lineKey(_ line: [UInt8], _ ws: Whitespace) -> [UInt8] {
    switch ws {
    case .exact:
        return line
    case .ignoreAll:
        return line.filter { !isSpace($0) }
    case .ignoreAtEOL:
        var end = line.count
        while end > 0 && isSpace(line[end - 1]) { end -= 1 }
        return Array(line[0..<end])
    case .ignoreChange:
        var out: [UInt8] = []
        out.reserveCapacity(line.count)
        var inSpace = false
        for c in line {
            if isSpace(c) { inSpace = true; continue }
            if inSpace { out.append(32); inSpace = false }
            out.append(c)
        }
        return out
    }
}

/// Assigns one integer id per distinct line key, shared by every file classified with it.
/// Equal ids mean equal lines; the ids carry no other meaning.
public struct Classifier {
    private var ids: [[UInt8]: Int] = [:]
    public let whitespace: Whitespace

    public init(whitespace: Whitespace = .exact) { self.whitespace = whitespace }

    public mutating func classify(_ text: TextLines) -> [Int] {
        text.lines.map { id(for: $0) }
    }

    public mutating func id(for line: [UInt8]) -> Int {
        let key = lineKey(line, whitespace)
        if let v = ids[key] { return v }
        let v = ids.count
        ids[key] = v
        return v
    }
}
