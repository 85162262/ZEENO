import Foundation

/// 极简 ZIP 读取器：只为「从 ZIP 里取出 GEMINI_PACK.BIN」服务。
/// 支持 store(0) 与 deflate(8)，不支持 ZIP64 / 加密 / 分卷。
/// iOS 没有系统解压 API，ZEEWHO 的「含 GEMINI_PACK.BIN 的 ZIP」通道也是自己实现的。
enum MiniZip {
    struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localOffset: Int
    }

    enum ZipError: LocalizedError {
        case notZip
        case zip64
        case encrypted
        case badStructure
        case unsupportedMethod(UInt16)
        case inflateFailed
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notZip: return "不是合法的 ZIP 文件"
            case .zip64: return "暂不支持 ZIP64 条目，请直接选择解压后的 GEMINI_PACK.BIN"
            case .encrypted: return "暂不支持加密 ZIP，请解压后再选 GEMINI_PACK.BIN"
            case .badStructure: return "ZIP 目录结构损坏"
            case .unsupportedMethod(let m): return "ZIP 压缩方式 \(m) 不受支持，请用标准 Deflate 重新压缩"
            case .inflateFailed: return "ZIP 解压失败"
            case .tooLarge: return "ZIP 解压后体积异常，已拦截"
            }
        }
    }

    static func isZip(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        return data[0] == 0x50 && data[1] == 0x4B
            && (data[2] == 0x03 || data[2] == 0x05 || data[2] == 0x07)
            && (data[3] == 0x04 || data[3] == 0x06 || data[3] == 0x08)
    }

    /// 找出 ZIP 里的 GEMINI_PACK.BIN（大小写不敏感，允许任意目录层级）。
    static func geminiPackage(in data: Data) -> Data? {
        guard let list = entries(data) else { return nil }
        let target = list.first { entry in
            let upper = entry.name.uppercased()
            return upper.hasSuffix("GEMINI_PACK.BIN") || upper.hasSuffix("/GEMINI_PACK.BIN")
        } ?? list.first { $0.name.uppercased().contains("GEMINI_PACK.BIN") }
        guard let entry = target else { return nil }
        return extract(entry, from: data)
    }

    static func entries(_ data: Data) -> [Entry]? {
        guard isZip(data) else { return nil }
        let n = data.count
        guard n >= 22 else { return nil }

        // 1) 从尾部找 EOCD（0x06054b50），最多回看 65557 字节（含注释）。
        var eocd = -1
        let lowerBound = max(0, n - 65_557)
        var i = n - 22
        while i >= lowerBound {
            if data[i] == 0x50, data[i + 1] == 0x4B, data[i + 2] == 0x05, data[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { return nil }

        guard let total = u16(data, eocd + 10),
              let cdSize = u32(data, eocd + 12),
              let cdOffset = u32(data, eocd + 16) else { return nil }
        guard cdOffset != 0xFFFF_FFFF, cdSize != 0xFFFF_FFFF else { return nil }

        var list: [Entry] = []
        var p = cdOffset
        var guardCount = 0
        while p + 46 <= n && guardCount < max(total, 1) + 8 {
            guardCount += 1
            guard data[p] == 0x50, data[p + 1] == 0x4B, data[p + 2] == 0x01, data[p + 3] == 0x02 else { break }
            guard let flags = u16(data, p + 8),
                  let method = u16(data, p + 10),
                  let comp = u32(data, p + 20),
                  let uncomp = u32(data, p + 24),
                  let nameLen = u16(data, p + 28),
                  let extraLen = u16(data, p + 30),
                  let commentLen = u16(data, p + 32),
                  let local = u32(data, p + 42) else { return nil }
            guard comp != 0xFFFF_FFFF, uncomp != 0xFFFF_FFFF, local != 0xFFFF_FFFF else {
                return nil
            }
            guard p + 46 + nameLen <= n else { return nil }
            let nameData = data.subdata(in: (p + 46)..<(p + 46 + nameLen))
            let name = String(data: nameData, encoding: .utf8) ?? ""
            list.append(Entry(name: name,
                              method: UInt16(method),
                              flags: UInt16(flags),
                              compressedSize: comp,
                              uncompressedSize: uncomp,
                              localOffset: local))
            p += 46 + nameLen + extraLen + commentLen
        }

        if list.isEmpty { return nil }
        if list.contains(where: { $0.flags & 0x0001 != 0 }) { return nil }
        return list
    }

    static func extract(_ entry: Entry, from data: Data) -> Data? {
        let local = entry.localOffset
        let n = data.count
        guard local >= 0, local + 30 <= n,
              data[local] == 0x50, data[local + 1] == 0x4B,
              data[local + 2] == 0x03, data[local + 3] == 0x04 else { return nil }
        guard let nameLen = u16(data, local + 26), let extraLen = u16(data, local + 28) else { return nil }
        let start = local + 30 + nameLen + extraLen
        guard start >= 0, start + entry.compressedSize <= n else { return nil }

        if entry.flags & 0x0001 != 0 { return nil }

        let payload = data.subdata(in: start..<(start + entry.compressedSize))
        switch entry.method {
        case 0:
            return payload
        case 8:
            guard let out = Inflate.decode(payload, expectedSize: entry.uncompressedSize) else { return nil }
            return out
        default:
            return nil
        }
    }

    // MARK: - 字节读取

    private static func u16(_ data: Data, _ offset: Int) -> Int? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return Int(data[offset]) | (Int(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> Int? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return Int(data[offset])
            | (Int(data[offset + 1]) << 8)
            | (Int(data[offset + 2]) << 16)
            | (Int(data[offset + 3]) << 24)
    }
}

/// RFC1951 raw deflate 解码（ZIP method 8）。输出上限按 ZIP 目录声明值约束。
enum Inflate {
    private struct BitReader {
        let data: Data
        var pos: Int = 0
        var bitBuffer: UInt32 = 0
        var bitCount: Int = 0

        init(_ data: Data) {
            self.data = data
        }

        mutating func bits(_ count: Int) -> Int? {
            if count == 0 { return 0 }
            while bitCount < count {
                guard pos < data.count else { return nil }
                bitBuffer |= UInt32(data[pos]) << UInt32(bitCount)
                pos += 1
                bitCount += 8
            }
            let mask: UInt32 = count >= 32 ? 0xFFFF_FFFF : (1 << UInt32(count)) - 1
            let value = Int(bitBuffer & mask)
            bitBuffer >>= UInt32(count)
            bitCount -= count
            return value
        }

        mutating func alignToByte() {
            bitBuffer = 0
            bitCount = 0
        }

        mutating func takeBytes(_ count: Int) -> [UInt8]? {
            guard count >= 0, pos + count <= data.count else { return nil }
            let start = pos
            pos += count
            return Array(data[start..<(start + count)])
        }
    }

    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init?(lengths: [Int]) {
            for len in lengths where len > 0 {
                guard len < 16 else { return nil }
                counts[len] += 1
            }
            var offsets = [Int](repeating: 0, count: 16)
            for len in 1..<15 {
                offsets[len + 1] = offsets[len] + counts[len]
            }
            let total = lengths.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
            guard total > 0 else { return nil }
            symbols = [Int](repeating: 0, count: total)
            for (symbol, len) in lengths.enumerated() where len > 0 {
                symbols[offsets[len]] = symbol
                offsets[len] += 1
            }
        }

        func decode(_ reader: inout BitReader) -> Int? {
            var code = 0
            var first = 0
            var index = 0
            for len in 1...15 {
                guard let bit = reader.bits(1) else { return nil }
                code |= bit
                let count = counts[len]
                if code - first < count {
                    let at = index + (code - first)
                    guard at >= 0, at < symbols.count else { return nil }
                    return symbols[at]
                }
                index += count
                first = (first + count) << 1
                code <<= 1
            }
            return nil
        }
    }

    private static let lengthBase: [Int] = [
        3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31,
        35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258
    ]
    private static let lengthExtra: [Int] = [
        0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2,
        3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0
    ]
    private static let distBase: [Int] = [
        1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129,
        193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097,
        6145, 8193, 12289, 16385, 24577
    ]
    private static let distExtra: [Int] = [
        0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6,
        6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13
    ]
    private static let codeLengthOrder: [Int] = [
        16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15
    ]

    static func decode(_ data: Data, expectedSize: Int) -> Data? {
        var reader = BitReader(data)
        var out = [UInt8]()
        if expectedSize > 0, expectedSize < 400_000_000 {
            out.reserveCapacity(expectedSize)
        }
        let limit = max(expectedSize, 1024) + 16_384

        var isFinal = false
        while !isFinal {
            guard let final = reader.bits(1), let type = reader.bits(2) else { return nil }
            isFinal = final == 1
            switch type {
            case 0:
                reader.alignToByte()
                guard let len = reader.bits(16), let nlen = reader.bits(16) else { return nil }
                guard (len ^ nlen) == 0xFFFF else { return nil }
                guard let raw = reader.takeBytes(len) else { return nil }
                out.append(contentsOf: raw)
            case 1:
                guard let lit = Huffman(lengths: fixedLiteralLengths),
                      let dist = Huffman(lengths: fixedDistanceLengths) else { return nil }
                guard inflateBlock(&reader, lit: lit, dist: dist, out: &out, limit: limit) else { return nil }
            case 2:
                guard let pair = dynamicTables(&reader) else { return nil }
                guard inflateBlock(&reader, lit: pair.0, dist: pair.1, out: &out, limit: limit) else { return nil }
            default:
                return nil
            }
            if out.count > limit { return nil }
        }

        if expectedSize > 0, out.count != expectedSize { return nil }
        return Data(out)
    }

    private static let fixedLiteralLengths: [Int] = {
        var lengths = [Int](repeating: 8, count: 288)
        for i in 144...255 { lengths[i] = 9 }
        for i in 256...279 { lengths[i] = 7 }
        return lengths
    }()

    private static let fixedDistanceLengths: [Int] = [Int](repeating: 5, count: 30)

    private static func dynamicTables(_ reader: inout BitReader) -> (Huffman, Huffman)? {
        guard let hlit = reader.bits(5), let hdist = reader.bits(5), let hclen = reader.bits(4) else { return nil }
        let litCount = hlit + 257
        let distCount = hdist + 1
        let codeCount = hclen + 4
        guard litCount <= 286, distCount <= 30 else { return nil }

        var codeLengths = [Int](repeating: 0, count: 19)
        for i in 0..<codeCount {
            guard let v = reader.bits(3) else { return nil }
            codeLengths[codeLengthOrder[i]] = v
        }
        guard let codeHuffman = Huffman(lengths: codeLengths) else { return nil }

        var lengths = [Int](repeating: 0, count: litCount + distCount)
        var i = 0
        while i < lengths.count {
            guard let symbol = codeHuffman.decode(&reader) else { return nil }
            switch symbol {
            case 0...15:
                lengths[i] = symbol
                i += 1
            case 16:
                guard i > 0, let extra = reader.bits(2) else { return nil }
                let repeatCount = 3 + extra
                guard i + repeatCount <= lengths.count else { return nil }
                let value = lengths[i - 1]
                for _ in 0..<repeatCount { lengths[i] = value; i += 1 }
            case 17:
                guard let extra = reader.bits(3) else { return nil }
                let repeatCount = 3 + extra
                guard i + repeatCount <= lengths.count else { return nil }
                for _ in 0..<repeatCount { lengths[i] = 0; i += 1 }
            case 18:
                guard let extra = reader.bits(7) else { return nil }
                let repeatCount = 11 + extra
                guard i + repeatCount <= lengths.count else { return nil }
                for _ in 0..<repeatCount { lengths[i] = 0; i += 1 }
            default:
                return nil
            }
        }

        guard let lit = Huffman(lengths: Array(lengths[0..<litCount])),
              let dist = Huffman(lengths: Array(lengths[litCount..<lengths.count])) else { return nil }
        return (lit, dist)
    }

    private static func inflateBlock(_ reader: inout BitReader,
                                     lit: Huffman,
                                     dist: Huffman,
                                     out: inout [UInt8],
                                     limit: Int) -> Bool {
        while true {
            guard let symbol = lit.decode(&reader) else { return false }
            if symbol < 256 {
                out.append(UInt8(symbol))
            } else if symbol == 256 {
                return true
            } else {
                let index = symbol - 257
                guard index >= 0, index < lengthBase.count else { return false }
                let extraBits = lengthExtra[index]
                let extra = extraBits > 0 ? (reader.bits(extraBits) ?? -1) : 0
                guard extra >= 0 else { return false }
                let length = lengthBase[index] + extra

                guard let distSymbol = dist.decode(&reader), distSymbol >= 0, distSymbol < distBase.count else { return false }
                let distBits = distExtra[distSymbol]
                let distAdd = distBits > 0 ? (reader.bits(distBits) ?? -1) : 0
                guard distAdd >= 0 else { return false }
                let distance = distBase[distSymbol] + distAdd
                guard distance > 0, distance <= out.count else { return false }

                let start = out.count - distance
                for offset in 0..<length {
                    out.append(out[start + offset])
                    if out.count > limit { return false }
                }
            }
            if out.count > limit { return false }
        }
    }
}
