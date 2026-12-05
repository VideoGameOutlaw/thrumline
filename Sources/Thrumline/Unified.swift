/// A unified-diff hunk: a run of changes close enough to share context.
public struct Hunk: Sendable, Equatable {
    /// 0-based start and line count of the hunk in each file, context included.
    public var start1: Int, count1: Int, start2: Int, count2: Int
    /// The changes covered by the hunk.
    public var changes: [Change]
    /// The function line shown after the second `@@`, if any.
    public var function: [UInt8]
}

/// Groups changes into hunks as xdiff's `xdl_get_hunk` / `xdl_emit_diff` do: two changes
/// share a hunk when at most `2 * context` unchanged lines separate them.
public func hunks(of diff: LineDiff, context: Int = 3) -> [Hunk] {
    var out: [Hunk] = []
    let ch = diff.changes
    let n1 = diff.old.count, n2 = diff.new.count
    var k = 0
    var funcLinePrev = -1
    var function: [UInt8] = []
    while k < ch.count {
        var last = k
        while last + 1 < ch.count {
            let distance = ch[last + 1].start1 - (ch[last].start1 + ch[last].count1)
            if distance > 2 * context { break }
            last += 1
        }
        let first = ch[k], end = ch[last]
        let s1 = max(first.start1 - context, 0), s2 = max(first.start2 - context, 0)
        var lctx = context
        lctx = min(lctx, n1 - (end.start1 + end.count1))
        lctx = min(lctx, n2 - (end.start2 + end.count2))
        let e1 = end.start1 + end.count1 + lctx, e2 = end.start2 + end.count2 + lctx
        // get_func_line: search the old file backwards from just before the hunk
        var l = s1 - 1
        while l != funcLinePrev && l >= 0 && l < n1 {
            if let f = functionName(diff.old.lines[l]) { function = f; break }
            l -= 1
        }
        funcLinePrev = s1 - 1
        out.append(Hunk(start1: s1, count1: e1 - s1, start2: s2, count2: e2 - s2,
                        changes: Array(ch[k...last]), function: function))
        k = last + 1
    }
    return out
}

/// git's default function-line rule: the line starts with a letter, `_` or `$`; at most 80
/// bytes are kept, then trailing whitespace is dropped.
func functionName(_ line: [UInt8]) -> [UInt8]? {
    guard let c = line.first else { return nil }
    let alpha = (c >= 65 && c <= 90) || (c >= 97 && c <= 122)
    guard alpha || c == 95 || c == 36 else { return nil }
    var f = Array(line.prefix(80))
    while let last = f.last, isSpace(last) { f.removeLast() }
    return f
}

/// The `@@ -a,b +c,d @@` header. A count of one is omitted; an empty side shows the line
/// before the hunk (start - 1, i.e. 0-based start) as git does.
public func hunkHeader(_ h: Hunk) -> [UInt8] {
    func range(_ start: Int, _ count: Int) -> String {
        let s = count == 0 ? start : start + 1
        return count == 1 ? "\(s)" : "\(s),\(count)"
    }
    var out = Array("@@ -\(range(h.start1, h.count1)) +\(range(h.start2, h.count2)) @@".utf8)
    if !h.function.isEmpty {
        out.append(32)
        out += h.function
    }
    out.append(10)
    return out
}

private func emitLine(_ out: inout [UInt8], _ prefix: UInt8, _ line: [UInt8]) {
    out.append(prefix)
    out += line
    if line.last != 10 {
        out += Array("\n\\ No newline at end of file\n".utf8)
    }
}

/// The hunks of a unified diff (everything from the first `@@`), formatted like git.
/// Context lines are printed from the new file, as git does.
public func unifiedBody(_ diff: LineDiff, context: Int = 3) -> [UInt8] {
    var out: [UInt8] = []
    for h in hunks(of: diff, context: context) {
        out += hunkHeader(h)
        var s2 = h.start2
        let first = h.changes[0]
        while s2 < first.start2 { emitLine(&out, 32, diff.new.lines[s2]); s2 += 1 }
        var s1 = first.start1
        s2 = first.start2
        for c in h.changes {
            while s1 < c.start1 && s2 < c.start2 { emitLine(&out, 32, diff.new.lines[s2]); s1 += 1; s2 += 1 }
            for i in c.start1..<(c.start1 + c.count1) { emitLine(&out, 45, diff.old.lines[i]) }
            for i in c.start2..<(c.start2 + c.count2) { emitLine(&out, 43, diff.new.lines[i]) }
            s1 = c.start1 + c.count1
            s2 = c.start2 + c.count2
        }
        while s2 < h.start2 + h.count2 { emitLine(&out, 32, diff.new.lines[s2]); s2 += 1 }
    }
    return out
}

/// A full `git diff --no-index` style patch, including the `diff --git` and `index` lines
/// (blob ids are git's SHA-1 object names, abbreviated to 7 digits). Returns an empty array
/// when there is nothing to show.
public func gitPatch(_ diff: LineDiff, oldPath: String, newPath: String,
                     oldMode: String = "100644", newMode: String = "100644", context: Int = 3) -> [UInt8] {
    let oldBytes = diff.old.bytes, newBytes = diff.new.bytes
    let binary = (isBinary(oldBytes) || isBinary(newBytes)) && oldBytes != newBytes
    // with whitespace ignored, different bytes can still give no hunks: git then prints nothing
    if diff.changes.isEmpty && !binary && oldMode == newMode { return [] }
    var head = "diff --git a/\(oldPath) b/\(newPath)\n"
    if oldMode != newMode { head += "old mode \(oldMode)\nnew mode \(newMode)\n" }
    if diff.changes.isEmpty && !binary { return Array(head.utf8) }
    let o = String(gitBlobID(oldBytes).prefix(7)), n = String(gitBlobID(newBytes).prefix(7))
    head += oldMode == newMode ? "index \(o)..\(n) \(oldMode)\n" : "index \(o)..\(n)\n"
    if binary { return Array((head + "Binary files a/\(oldPath) and b/\(newPath) differ\n").utf8) }
    head += "--- a/\(oldPath)\n+++ b/\(newPath)\n"
    return Array(head.utf8) + unifiedBody(diff, context: context)
}

/// git's `buffer_is_binary`: a NUL byte in the first 8,000 bytes marks a file as binary.
/// Binary files are reported with one `Binary files ... differ` line instead of hunks.
public func isBinary(_ bytes: [UInt8]) -> Bool {
    bytes.prefix(8000).contains(0)
}

/// git's object name for a blob: SHA-1 of "blob <size>\0" + content.
public func gitBlobID(_ content: [UInt8]) -> String {
    sha1Hex(Array("blob \(content.count)".utf8) + [0] + content)
}
