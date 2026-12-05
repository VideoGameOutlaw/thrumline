/// SHA-1 (FIPS 180-4), used only to print git's blob ids in `index` lines.
func sha1Hex(_ message: [UInt8]) -> String {
    var h0: UInt32 = 0x67452301, h1: UInt32 = 0xEFCDAB89, h2: UInt32 = 0x98BADCFE
    var h3: UInt32 = 0x10325476, h4: UInt32 = 0xC3D2E1F0
    var msg = message
    let bitLength = UInt64(message.count) &* 8
    msg.append(0x80)
    while msg.count % 64 != 56 { msg.append(0) }
    for i in (0..<8).reversed() { msg.append(UInt8(truncatingIfNeeded: bitLength >> (UInt64(i) * 8))) }
    var w = [UInt32](repeating: 0, count: 80)
    var chunk = 0
    while chunk < msg.count {
        for i in 0..<16 {
            let b = chunk + i * 4
            w[i] = UInt32(msg[b]) << 24 | UInt32(msg[b + 1]) << 16 | UInt32(msg[b + 2]) << 8 | UInt32(msg[b + 3])
        }
        for i in 16..<80 {
            let x = w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]
            w[i] = (x << 1) | (x >> 31)
        }
        var a = h0, b = h1, c = h2, d = h3, e = h4
        for i in 0..<80 {
            let f: UInt32, k: UInt32
            switch i {
            case 0..<20: f = (b & c) | (~b & d); k = 0x5A827999
            case 20..<40: f = b ^ c ^ d; k = 0x6ED9EBA1
            case 40..<60: f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC
            default: f = b ^ c ^ d; k = 0xCA62C1D6
            }
            let t = ((a << 5) | (a >> 27)) &+ f &+ e &+ k &+ w[i]
            e = d
            d = c
            c = (b << 30) | (b >> 2)
            b = a
            a = t
        }
        h0 = h0 &+ a; h1 = h1 &+ b; h2 = h2 &+ c; h3 = h3 &+ d; h4 = h4 &+ e
        chunk += 64
    }
    let hex = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    for v in [h0, h1, h2, h3, h4] {
        for s in stride(from: 28, through: 0, by: -4) { out.append(hex[Int((v >> UInt32(s)) & 0xF)]) }
    }
    return String(decoding: out, as: UTF8.self)
}
