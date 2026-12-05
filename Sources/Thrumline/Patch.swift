public enum PatchLineKind: Sendable, Equatable { case context, removed, added }

public struct PatchLine: Sendable, Equatable {
    public var kind: PatchLineKind
    public var text: [UInt8]   // including its newline, unless "\ No newline" followed it
}

public struct PatchHunk: Sendable, Equatable {
    public var oldStart: Int, oldCount: Int, newStart: Int, newCount: Int
    public var lines: [PatchLine]

    /// The same hunk applied in the other direction.
    public var reversed: PatchHunk {
        PatchHunk(oldStart: newStart, oldCount: newCount, newStart: oldStart, newCount: oldCount,
                  lines: lines.map { l in
                      switch l.kind {
                      case .added: return PatchLine(kind: .removed, text: l.text)
                      case .removed: return PatchLine(kind: .added, text: l.text)
                      case .context: return l
                      }
                  })
    }
}

public struct FilePatch: Sendable, Equatable {
    public var oldPath: String
    public var newPath: String
    public var hunks: [PatchHunk]

    /// The path of the file the patch changes. A side named `/dev/null` (a created or
    /// deleted file) never is the target: the other side's name is used.
    public func targetPath(reverse: Bool = false) -> String {
        let first = reverse ? oldPath : newPath, second = reverse ? newPath : oldPath
        return first == "/dev/null" ? second : first
    }

    /// Whether applying the patch (in the given direction) deletes the file.
    public func deletesFile(reverse: Bool = false) -> Bool {
        (reverse ? oldPath : newPath) == "/dev/null"
    }
}

public struct PatchError: Error, CustomStringConvertible, Sendable {
    public var description: String
}

/// Parses a unified diff (one or more files, as written by git or GNU diff).
public func parsePatch(_ bytes: [UInt8]) throws -> [FilePatch] {
    let lines = TextLines(bytes).lines
    var files: [FilePatch] = []
    var i = 0
    func str(_ l: [UInt8]) -> String {
        var s = String(decoding: l, as: UTF8.self)
        while s.hasSuffix("\n") || s.hasSuffix("\r") { s.removeLast() }
        return s
    }
    func path(_ l: [UInt8]) -> String {
        var s = String(str(l).dropFirst(4))
        if let tab = s.firstIndex(of: "\t") { s = String(s[..<tab]) }
        return s
    }
    while i < lines.count {
        let l = lines[i]
        if l.starts(with: Array("--- ".utf8)) && i + 1 < lines.count && lines[i + 1].starts(with: Array("+++ ".utf8)) {
            files.append(FilePatch(oldPath: path(l), newPath: path(lines[i + 1]), hunks: []))
            i += 2
            continue
        }
        if l.starts(with: Array("@@ ".utf8)) {
            guard !files.isEmpty else { throw PatchError(description: "hunk before file header at line \(i + 1)") }
            let parts = str(l).split(separator: " ")
            guard parts.count >= 4, parts[1].hasPrefix("-"), parts[2].hasPrefix("+") else {
                throw PatchError(description: "bad hunk header at line \(i + 1)")
            }
            func range(_ s: Substring) throws -> (Int, Int) {
                let nums = s.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
                guard let a = Int(nums[0]) else { throw PatchError(description: "bad hunk range \(s)") }
                if nums.count > 1 {
                    guard let b = Int(nums[1]) else { throw PatchError(description: "bad hunk range \(s)") }
                    return (a, b)
                }
                return (a, 1)
            }
            let (os, oc) = try range(parts[1]), (ns, nc) = try range(parts[2])
            var hunk = PatchHunk(oldStart: os, oldCount: oc, newStart: ns, newCount: nc, lines: [])
            var seenOld = 0, seenNew = 0
            i += 1
            while i < lines.count && (seenOld < oc || seenNew < nc || lines[i].first == 92) {
                let h = lines[i]
                switch h.first {
                case 32: hunk.lines.append(PatchLine(kind: .context, text: Array(h.dropFirst()))); seenOld += 1; seenNew += 1
                case 45: hunk.lines.append(PatchLine(kind: .removed, text: Array(h.dropFirst()))); seenOld += 1
                case 43: hunk.lines.append(PatchLine(kind: .added, text: Array(h.dropFirst()))); seenNew += 1
                case 92:  // "\ No newline at end of file"
                    if !hunk.lines.isEmpty, hunk.lines[hunk.lines.count - 1].text.last == 10 {
                        hunk.lines[hunk.lines.count - 1].text.removeLast()
                    }
                case 10:  // an empty line some tools write for an empty context line
                    hunk.lines.append(PatchLine(kind: .context, text: [10])); seenOld += 1; seenNew += 1
                default:
                    throw PatchError(description: "unexpected line \(i + 1) inside hunk")
                }
                i += 1
            }
            guard seenOld == oc && seenNew == nc else {
                throw PatchError(description: "hunk ending at line \(i) is shorter than its header says")
            }
            files[files.count - 1].hunks.append(hunk)
            continue
        }
        i += 1
    }
    return files
}

public struct HunkReport: Sendable, Equatable {
    /// Lines between where the header said the hunk goes and where it was applied.
    public var offset: Int
    /// Context lines ignored at each end to make it fit.
    public var fuzz: Int
}

public struct ApplyResult: Sendable {
    public var text: TextLines
    public var reports: [HunkReport]
}

/// Applies a file patch the way GNU patch does. Each hunk is first tried where its header
/// says (shifted by the offset of earlier hunks), then at growing distances above and below.
/// If no exact place exists, up to `fuzz` context lines are dropped from each end and the
/// search repeats. Hunks never overlap text an earlier hunk produced.
public func applyPatch(_ patch: FilePatch, to original: TextLines, fuzz maxFuzz: Int = 2,
                       reverse: Bool = false) throws -> ApplyResult {
    var src = original.lines
    var out: [[UInt8]] = []
    var srcPos = 0
    var lastOffset = 0
    var reports: [HunkReport] = []
    for (n, h0) in patch.hunks.enumerated() {
        let h = reverse ? h0.reversed : h0
        var placed = false
        for fuzz in 0...maxFuzz {
            let lead = h.lines.prefix { $0.kind == .context }.count
            let trail = h.lines.reversed().prefix { $0.kind == .context }.count
            let dropTop = min(fuzz, lead), dropBottom = min(fuzz, trail)
            if fuzz > 0 && dropTop == 0 && dropBottom == 0 { continue }
            let body = Array(h.lines[dropTop..<(h.lines.count - dropBottom)])
            let old = body.filter { $0.kind != .added }.map(\.text)
            let new = body.filter { $0.kind != .removed }.map(\.text)
            let wanted = (h.oldCount == 0 ? h.oldStart : h.oldStart - 1) + dropTop + lastOffset
            guard let at = findPlace(old, in: src, near: wanted, from: srcPos) else { continue }
            out += src[srcPos..<at]
            out += new
            srcPos = at + old.count
            lastOffset = at - dropTop - (h.oldCount == 0 ? h.oldStart : h.oldStart - 1)
            reports.append(HunkReport(offset: lastOffset, fuzz: fuzz))
            placed = true
            break
        }
        if !placed {
            throw PatchError(description: "hunk #\(n + 1) does not apply")
        }
    }
    out += src[srcPos...]
    src = out
    return ApplyResult(text: TextLines(lines: src), reports: reports)
}

private func findPlace(_ old: [[UInt8]], in src: [[UInt8]], near wanted: Int, from low: Int) -> Int? {
    let high = src.count - old.count
    if high < low { return nil }
    func matches(_ at: Int) -> Bool {
        for k in 0..<old.count where src[at + k] != old[k] { return false }
        return true
    }
    let start = min(max(wanted, low), high)
    var d = 0
    while start - d >= low || start + d <= high {
        if start + d <= high && matches(start + d) { return start + d }
        if d > 0 && start - d >= low && matches(start - d) { return start - d }
        d += 1
    }
    return nil
}
