/// Minimal JSON writing for the recordings the browser page replays.
public indirect enum JSON: Sendable {
    case int(Int)
    case string(String)
    case array([JSON])
    case object([(String, JSON)])

    public var text: String {
        var out = ""
        write(&out)
        return out
    }

    func write(_ out: inout String) {
        switch self {
        case .int(let v): out += String(v)
        case .string(let s):
            out += "\""
            for u in s.unicodeScalars {
                switch u {
                case "\"": out += "\\\""
                case "\\": out += "\\\\"
                case "\n": out += "\\n"
                case "\t": out += "\\t"
                case "\r": out += "\\r"
                default:
                    if u.value < 0x20 {
                        let hex = String(u.value, radix: 16)
                        out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                    } else {
                        out.unicodeScalars.append(u)
                    }
                }
            }
            out += "\""
        case .array(let a):
            out += "["
            for (i, x) in a.enumerated() {
                if i > 0 { out += "," }
                x.write(&out)
            }
            out += "]"
        case .object(let o):
            out += "{"
            for (i, (k, x)) in o.enumerated() {
                if i > 0 { out += "," }
                JSON.string(k).write(&out)
                out += ":"
                x.write(&out)
            }
            out += "}"
        }
    }
}

func lineStrings(_ t: TextLines) -> JSON {
    .array(t.lines.map { l in
        var s = String(decoding: l, as: UTF8.self)
        if s.hasSuffix("\n") { s.removeLast() }
        return .string(s)
    })
}

/// The Myers search on two texts, as JSON: lines, the frontier per step and the final path.
public func traceJSON(_ old: TextLines, _ new: TextLines) -> JSON {
    var cls = Classifier()
    let t = traceMyers(cls.classify(old), cls.classify(new))
    func pt(_ p: MyersTrace.Point) -> JSON { .array([.int(p.x), .int(p.y)]) }
    return .object([
        ("a", lineStrings(old)), ("b", lineStrings(new)),
        ("steps", .array(t.steps.map { s in
            .object([
                ("d", .int(s.d)),
                ("frontier", .array(s.frontier.map { .array([.int($0.k), .int($0.x)]) })),
                ("moves", .array(s.moves.map { .array([pt($0.from), pt($0.mid), pt($0.to)]) })),
            ])
        })),
        ("path", .array(t.path.map(pt))),
        ("distance", .int(t.distance)),
    ])
}

/// The hunks each algorithm produces for the same pair of texts, plus the unified text.
public func compareJSON(_ old: TextLines, _ new: TextLines) -> JSON {
    .object([
        ("a", lineStrings(old)), ("b", lineStrings(new)),
        ("algorithms", .object(Algorithm.allCases.map { alg in
            let d = diffLines(old, new, options: DiffOptions(algorithm: alg))
            return (alg.rawValue, .object([
                ("changes", .array(d.changes.map { .array([.int($0.start1), .int($0.count1), .int($0.start2), .int($0.count2)]) })),
                ("unified", .string(String(decoding: unifiedBody(d), as: UTF8.self))),
            ]))
        })),
    ])
}

/// A three-way merge in every style, with the regions behind the default style.
public func mergeJSON(base: TextLines, mine: TextLines, theirs: TextLines) -> JSON {
    let labels = MergeLabels(mine: "mine", base: "base", theirs: "theirs")
    return .object([
        ("base", lineStrings(base)), ("mine", lineStrings(mine)), ("theirs", lineStrings(theirs)),
        ("styles", .object(MergeStyle.allCases.map { st in
            let r = merge3(base: base, mine: mine, theirs: theirs, style: st, labels: labels)
            return (st.rawValue, .object([
                ("text", .string(String(decoding: r.text, as: UTF8.self))),
                ("conflicts", .int(r.conflicts)),
            ]))
        })),
    ])
}
