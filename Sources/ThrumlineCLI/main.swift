import Foundation
import Thrumline

func out(_ bytes: [UInt8]) { FileHandle.standardOutput.write(Data(bytes)) }
func out(_ s: String) { out(Array(s.utf8)) }
func fail(_ s: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data("thrumline: \(s)\n".utf8))
    exit(code)
}

let usage = """
usage:
  thrumline diff [--algorithm myers|minimal|patience|histogram] [-U n] [-w | -b | --ignore-space-at-eol]
                 [--no-indent-heuristic] [--side-by-side [--width n]] [--word-diff [--char]] a b
  thrumline merge [--style merge|diff3|zdiff3] [--marker-size n] [-L mine -L base -L theirs]
                  [-o file] mine base theirs
  thrumline apply [-R] [--fuzz n] [-p n] [--directory dir] [--dry-run] [--stdout file] patch
  thrumline record trace|compare a b    |    thrumline record merge mine base theirs

"""

func readFile(_ path: String) -> [UInt8] {
    guard let d = FileManager.default.contents(atPath: path) else { fail("cannot read \(path)") }
    return [UInt8](d)
}

func fileMode(_ path: String) -> String {
    let attrs = try? FileManager.default.attributesOfItem(atPath: path)
    let perm = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
    return perm & 0o100 != 0 ? "100755" : "100644"
}

/// Splits arguments into options (with values for the names in `valued`) and operands.
func parse(_ args: [String], valued: Set<String>) -> (opts: [(String, String)], rest: [String]) {
    var opts: [(String, String)] = [], rest: [String] = []
    var i = 0
    while i < args.count {
        let a = args[i]
        if a == "--" { rest += args[(i + 1)...]; break }
        if a.hasPrefix("-") && a.count > 1 {
            if let eq = a.firstIndex(of: "="), a.hasPrefix("--") {
                opts.append((String(a[..<eq]), String(a[a.index(after: eq)...])))
            } else if valued.contains(a) {
                guard i + 1 < args.count else { fail("\(a) needs a value") }
                opts.append((a, args[i + 1]))
                i += 1
            } else if a.hasPrefix("-U") && a.count > 2 {
                opts.append(("-U", String(a.dropFirst(2))))
            } else {
                opts.append((a, ""))
            }
        } else {
            rest.append(a)
        }
        i += 1
    }
    return (opts, rest)
}

func intValue(_ s: String, _ name: String) -> Int {
    guard let v = Int(s), v >= 0 else { fail("\(name) wants a number, got \(s)") }
    return v
}

func runDiff(_ args: [String]) -> Int32 {
    let (opts, rest) = parse(args, valued: ["--algorithm", "-U", "--unified", "--width"])
    guard rest.count == 2 else { fail("diff needs two files\n" + usage) }
    var options = DiffOptions()
    var context = 3, sbs = false, width = 120, wordDiff = false, granularity = Granularity.word
    for (k, v) in opts {
        switch k {
        case "--algorithm", "--diff-algorithm":
            guard let a = Algorithm(rawValue: v) else { fail("unknown algorithm \(v)") }
            options.algorithm = a
        case "--minimal": options.algorithm = .minimal
        case "--patience": options.algorithm = .patience
        case "--histogram": options.algorithm = .histogram
        case "-U", "--unified": context = intValue(v, k)
        case "-w", "--ignore-all-space": options.whitespace = .ignoreAll
        case "-b", "--ignore-space-change": options.whitespace = .ignoreChange
        case "--ignore-space-at-eol": options.whitespace = .ignoreAtEOL
        case "--no-indent-heuristic": options.indentHeuristic = false
        case "--indent-heuristic": options.indentHeuristic = true
        case "--side-by-side", "-y": sbs = true
        case "--width": width = intValue(v, k)
        case "--word-diff": wordDiff = true
        case "--char": granularity = .char
        default: fail("unknown option \(k)")
        }
    }
    let a = TextLines(readFile(rest[0])), b = TextLines(readFile(rest[1]))
    let d = diffLines(a, b, options: options)
    if isBinary(a.bytes) || isBinary(b.bytes) || !(sbs || wordDiff) {
        // the git-style patch; binary files never get the side-by-side or word views
        let patch = gitPatch(d, oldPath: rest[0], newPath: rest[1], oldMode: fileMode(rest[0]),
                             newMode: fileMode(rest[1]), context: context)
        out(patch)
        return patch.isEmpty ? 0 : 1
    }
    if d.isEmpty { return 0 }
    if sbs {
        out(sideBySide(d, width: width, context: context) + "\n")
    } else {
        for h in hunks(of: d, context: context) {
            out(hunkHeader(h))
            var s1 = h.start1
            for c in h.changes {
                while s1 < c.start1 { out(d.old.lines[s1]); s1 += 1 }
                let old = d.old.lines[c.start1..<(c.start1 + c.count1)].flatMap { $0 }
                let new = d.new.lines[c.start2..<(c.start2 + c.count2)].flatMap { $0 }
                var text = plainWordDiff(diffSegments(String(decoding: old, as: UTF8.self),
                                                      String(decoding: new, as: UTF8.self), granularity))
                if !text.hasSuffix("\n") { text += "\n" }
                out(text)
                s1 = c.start1 + c.count1
            }
            while s1 < h.start1 + h.count1 { out(d.old.lines[s1]); s1 += 1 }
        }
    }
    return 1
}

func runMerge(_ args: [String]) -> Int32 {
    let (opts, rest) = parse(args, valued: ["--style", "-L", "-o", "--output", "--marker-size"])
    guard rest.count == 3 else { fail("merge needs mine, base and theirs\n" + usage) }
    var style = MergeStyle.merge
    var labels: [String] = []
    var output: String?
    var markerSize = 7
    for (k, v) in opts {
        switch k {
        case "--marker-size": markerSize = intValue(v, k)
        case "--style":
            guard let s = MergeStyle(rawValue: v) else { fail("unknown style \(v)") }
            style = s
        case "--diff3": style = .diff3
        case "--zdiff3": style = .zdiff3
        case "-L": labels.append(v)
        case "-o", "--output": output = v
        case "-p", "--stdout": output = nil
        default: fail("unknown option \(k)")
        }
    }
    while labels.count < 3 { labels.append(rest[labels.count]) }
    let r = merge3(base: TextLines(readFile(rest[1])), mine: TextLines(readFile(rest[0])),
                   theirs: TextLines(readFile(rest[2])), style: style,
                   labels: MergeLabels(mine: labels[0], base: labels[1], theirs: labels[2]),
                   markerSize: markerSize)
    if r.binaryInput { fail("cannot merge binary files", code: 255) }
    if let output {
        guard FileManager.default.createFile(atPath: output, contents: Data(r.text)) else { fail("cannot write \(output)") }
    } else {
        out(r.text)
    }
    return Int32(min(r.conflicts, 127))
}

func stripPath(_ p: String, _ n: Int) -> String {
    var parts = p.split(separator: "/", omittingEmptySubsequences: false)
    if parts.count <= n { return String(parts.last ?? "") }
    parts.removeFirst(n)
    return parts.joined(separator: "/")
}

func runApply(_ args: [String]) -> Int32 {
    let (opts, rest) = parse(args, valued: ["--fuzz", "-p", "--directory", "--stdout"])
    guard rest.count == 1 else { fail("apply needs a patch file\n" + usage) }
    var reverse = false, fuzz = 2, strip = 1, dir = ".", dry = false
    var stdoutFile: String?
    for (k, v) in opts {
        switch k {
        case "-R", "--reverse": reverse = true
        case "--fuzz": fuzz = intValue(v, k)
        case "-p": strip = intValue(v, k)
        case "--directory": dir = v
        case "--dry-run", "--check": dry = true
        case "--stdout": stdoutFile = v
        default: fail("unknown option \(k)")
        }
    }
    let patches: [FilePatch]
    do { patches = try parsePatch(readFile(rest[0])) } catch { fail("\(error)") }
    if patches.isEmpty { fail("no patch found in \(rest[0])") }
    var status: Int32 = 0
    for p in patches {
        let target = stdoutFile ?? (dir + "/" + stripPath(p.targetPath(reverse: reverse), strip))
        let exists = FileManager.default.fileExists(atPath: target)
        if exists && stdoutFile == nil && p.deletesFile(reverse: !reverse) {
            FileHandle.standardError.write(Data("\(target): already exists, the patch creates it\n".utf8))
            status = 1
            continue
        }
        let original = exists ? TextLines(readFile(target)) : TextLines(lines: [])
        do {
            let r = try applyPatch(p, to: original, fuzz: fuzz, reverse: reverse)
            for (i, rep) in r.reports.enumerated() where rep.offset != 0 || rep.fuzz != 0 {
                FileHandle.standardError.write(Data("\(target): hunk #\(i + 1) applied with offset \(rep.offset), fuzz \(rep.fuzz)\n".utf8))
            }
            if stdoutFile != nil {
                out(r.text.bytes)
            } else if dry {
                continue
            } else if p.deletesFile(reverse: reverse) && r.text.count == 0 {
                do { try FileManager.default.removeItem(atPath: target) } catch { fail("cannot delete \(target)") }
            } else {
                guard FileManager.default.createFile(atPath: target, contents: Data(r.text.bytes)) else { fail("cannot write \(target)") }
            }
        } catch {
            FileHandle.standardError.write(Data("\(target): \(error)\n".utf8))
            status = 1
        }
    }
    return status
}

func runRecord(_ args: [String]) -> Int32 {
    guard let kind = args.first else { fail(usage) }
    let files = args.dropFirst().map { TextLines(readFile($0)) }
    switch (kind, files.count) {
    case ("trace", 2): out(traceJSON(files[0], files[1]).text + "\n")
    case ("compare", 2): out(compareJSON(files[0], files[1]).text + "\n")
    case ("merge", 3): out(mergeJSON(base: files[1], mine: files[0], theirs: files[2]).text + "\n")
    default: fail(usage)
    }
    return 0
}

var argv = Array(CommandLine.arguments.dropFirst())
guard let command = argv.first else { out(usage); exit(2) }
argv.removeFirst()
switch command {
case "diff": exit(runDiff(argv))
case "merge": exit(runMerge(argv))
case "apply": exit(runApply(argv))
case "record": exit(runRecord(argv))
case "-h", "--help", "help": out(usage); exit(0)
default: fail("unknown command \(command)\n" + usage)
}
