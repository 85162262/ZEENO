import CryptoKit
import Foundation

// MARK: - AE5 固件出包交付标准（8 条硬门禁）
//
// 规则与 `AE5_出包工具链/check_gemini_pack.py` 一一对应。任一规则不通过，
// FirmwareAnalysis.compliance.passed 即为 false，Key OTA 与 P2P 两条推送
// 路径都会被锁死，避免把结构不完整的包写进车机。
//
// 规则清单：
// 1. 文件头 GEMINI + 总长 128,094,208 B + 0x0D8 总长字段
// 2. 0x0EA 的 32 位 HEX == MD5(file[0x400:])
// 3. uImage dataCRC（脚本载荷 CRC32）
// 4. uImage headerCRC（64 B 头 CRC32）
// 5. 0x0C80 镜像表 19 条 × 128 B，逐条 MD5
// 6. 16 个分区按 0x200000 切块，块 MD5 必须出现在脚本载荷
// 7. spapp SquashFS 超级块 inodes=72 / flags=0x440 / LZO / 0x8000
// 8. spapp 内软链接 24 条（8 个库 × 3 条）

struct FirmwareRuleCheck: Identifiable {
    let id: Int
    let title: String
    let detail: String
    let passed: Bool
}

struct FirmwareComplianceResult {
    let rules: [FirmwareRuleCheck]
    let elapsed: TimeInterval

    var passedCount: Int { rules.filter { $0.passed }.count }
    var failedCount: Int { rules.count - passedCount }
    var passed: Bool { rules.count == 8 && failedCount == 0 }
    var summary: String { passed ? "8/8 通过" : "\(passedCount)/8 通过 · \(failedCount) 条不通过" }
    var failedTitles: [String] { rules.filter { !$0.passed }.map { $0.title } }
}

enum AE5FirmwareCompliance {
    // 与 check_gemini_pack.py 完全一致的常量
    // 注意：文件总长 128,094,208（0x07A29000），而 0x0D8 的总长字段是
    // 总长减去包头 0x400 = 128,093,184（0x07A28C00）；两者不是同一个数。
    static let expectedFileSize = 128_094_208
    static let expectedTotalField = 0x07A28C00
    static let totalSizeFieldOffset = 0x0D8
    static let headerMD5Offset = 0x0EA
    static let scriptOffset = 0x07A11400
    static let metadataOffset = 0x0C80
    static let metadataCount = 19
    static let metadataRecordSize = 128
    static let chunkSize = 0x200000
    static let spappOffset = 0x3399C00
    static let spappLength = 0x3AF0000
    static let squashfsBlockSize = 0x8000
    static let expectedInodes = 72
    static let expectedSymlinks = 24
    static let expectedFlags: UInt16 = 0x440
    static let expectedCompression: UInt16 = 3

    private struct Partition {
        let name: String
        let offset: Int
        let length: Int
        let partialLength: Int?
    }

    private static let partitions: [Partition] = [
        Partition(name: "uboot2", offset: 0x0004400, length: 0x00082400, partialLength: nil),
        Partition(name: "ecos", offset: 0x0086800, length: 0x002C0000, partialLength: nil),
        Partition(name: "kernel", offset: 0x0346800, length: 0x0042E400, partialLength: nil),
        Partition(name: "rootfs", offset: 0x0774C00, length: 0x00416000, partialLength: nil),
        Partition(name: "spsdk", offset: 0x0B8AC00, length: 0x0280F000, partialLength: nil),
        Partition(name: "spapp", offset: 0x3399C00, length: 0x03AF0000, partialLength: nil),
        Partition(name: "pq", offset: 0x6E89C00, length: 0x00001000, partialLength: nil),
        Partition(name: "tcon", offset: 0x6E8AC00, length: 0x0000B400, partialLength: nil),
        Partition(name: "runtime_cfg", offset: 0x6E96000, length: 0x00003C00, partialLength: nil),
        Partition(name: "vi", offset: 0x6E99C00, length: 0x00000400, partialLength: nil),
        Partition(name: "isp_logo", offset: 0x6E9A000, length: 0x00546800, partialLength: nil),
        Partition(name: "pat_logo", offset: 0x73E0800, length: 0x004B0400, partialLength: nil),
        Partition(name: "version_info", offset: 0x7890C00, length: 0x00000400, partialLength: nil),
        Partition(name: "anm_logo", offset: 0x7891000, length: 0x0000DC00, partialLength: nil),
        Partition(name: "anm_logo1", offset: 0x789EC00, length: 0x00054000, partialLength: nil),
        Partition(name: "anm_logo2", offset: 0x78F2C00, length: 0x0011E800, partialLength: 0x37C00)
    ]

    /// 只有真正的 AE5 GEMINI_PACK 才套 8 条规则；音频 ZIP、旧版单分区镜像不套。
    static func isApplicable(data: Data, fileName: String) -> Bool {
        if data.count >= 6, Data(data.prefix(6)) == Data("GEMINI".utf8) { return true }
        let upper = fileName.uppercased()
        return upper.contains("GEMINI_PACK") || data.count == expectedFileSize
    }

    static func validate(data: Data, fileName: String) -> FirmwareComplianceResult {
        let started = Date()
        var rules: [FirmwareRuleCheck] = []

        // 1. 魔数 + 总长
        do {
            let magicOK = data.count >= 6 && Data(data.prefix(6)) == Data("GEMINI".utf8)
            let sizeOK = data.count == expectedFileSize
            let declared = u32(data, totalSizeFieldOffset) ?? 0
            let fieldOK = declared == UInt32(expectedTotalField)
            let detail: String
            if magicOK && sizeOK && fieldOK {
                detail = "GEMINI · \(data.count) B · 0x0D8=0x\(String(format: "%08X", declared))"
            } else {
                var parts: [String] = []
                if !magicOK { parts.append("文件头不是 GEMINI") }
                if !sizeOK { parts.append("总长 \(data.count) B，要求 \(expectedFileSize) B") }
                if !fieldOK { parts.append("0x0D8=0x\(String(format: "%08X", declared))，要求 0x07A28C00") }
                detail = parts.joined(separator: "；")
            }
            rules.append(.init(id: 1, title: "文件头与总长", detail: detail, passed: magicOK && sizeOK && fieldOK))
        }

        // 2. 包头 MD5
        do {
            if data.count <= 0x400 {
                rules.append(.init(id: 2, title: "包头 MD5", detail: "文件不足 0x400 字节", passed: false))
            } else {
                let declared = asciiHex(data, headerMD5Offset, length: 32)
                let actual = md5Hex(data, range: 0x400..<data.count)
                let ok = declared != nil && declared == actual
                let detail: String
                if let declared, ok {
                    detail = "0x0EA = \(declared.prefix(16))… 与 0x400 起数据一致"
                } else if let declared {
                    detail = "0x0EA = \(declared)，实际 \(actual)"
                } else {
                    detail = "0x0EA 不是 32 位 HEX"
                }
                rules.append(.init(id: 2, title: "包头 MD5", detail: detail, passed: ok))
            }
        }

        // 3. uImage dataCRC
        do {
            if data.count < scriptOffset + 64 {
                rules.append(.init(id: 3, title: "脚本 dataCRC", detail: "脚本头越界", passed: false))
            } else {
                let payloadSize = Int(u32be(data, scriptOffset + 12) ?? 0)
                let payloadStart = scriptOffset + 64
                let payloadEnd = payloadStart + payloadSize
                if payloadSize <= 0 || payloadEnd > data.count {
                    rules.append(.init(id: 3, title: "脚本 dataCRC", detail: "载荷长度 \(payloadSize) 越界", passed: false))
                } else {
                    let expected = u32be(data, scriptOffset + 24) ?? 0
                    let actual = crc32([UInt8](data[payloadStart..<payloadEnd]))
                    let ok = expected == actual
                    rules.append(.init(id: 3, title: "脚本 dataCRC",
                                       detail: ok ? "CRC32 0x\(String(format: "%08X", actual)) · \(payloadSize) B"
                                                  : "头 0x\(String(format: "%08X", expected)) / 实算 0x\(String(format: "%08X", actual))",
                                       passed: ok))
                }
            }
        }

        // 4. uImage headerCRC
        do {
            if data.count < scriptOffset + 64 {
                rules.append(.init(id: 4, title: "脚本 headerCRC", detail: "脚本头越界", passed: false))
            } else {
                var header = [UInt8](data[scriptOffset..<(scriptOffset + 64)])
                let expected = u32be(header, 4) ?? 0
                header[4] = 0; header[5] = 0; header[6] = 0; header[7] = 0
                let actual = crc32(header)
                let ok = expected == actual
                rules.append(.init(id: 4, title: "脚本 headerCRC",
                                   detail: ok ? "CRC32 0x\(String(format: "%08X", actual))"
                                              : "头 0x\(String(format: "%08X", expected)) / 实算 0x\(String(format: "%08X", actual))",
                                   passed: ok))
            }
        }

        // 5. 镜像表 19 条
        do {
            var matched = 0
            var failures: [String] = []
            for index in 0..<metadataCount {
                let record = metadataOffset + index * metadataRecordSize
                guard record + metadataRecordSize <= data.count else {
                    failures.append("#\(index + 1) 记录越界")
                    continue
                }
                let name = trimmedASCII(data, record, length: 16)
                guard let declared = asciiHex(data, record + 32, length: 32) else {
                    failures.append("#\(index + 1) MD5 字段非法")
                    continue
                }
                let offset = Int(u32(data, record + 68) ?? 0)
                let length = Int(u32(data, record + 72) ?? 0)
                let start = 1024 + offset
                // 官方允许 length=0：`opt.` 就是零长度分区，MD5 为空串
                // d41d8cd98f00b204e9800998ecf8427e；不能因为长度 0 就判越界。
                guard start >= 0, start <= data.count, start + length <= data.count else {
                    failures.append("#\(index + 1) \(name) 区间越界")
                    continue
                }
                let actual = md5Hex(data, range: start..<(start + length))
                if actual == declared {
                    matched += 1
                } else {
                    failures.append("#\(index + 1) \(name)")
                }
            }
            let ok = matched == metadataCount
            let detail = ok
                ? "\(matched)/\(metadataCount) 条 MD5 全部命中"
                : "\(matched)/\(metadataCount) 条命中；\(failures.prefix(3).joined(separator: "、"))"
            rules.append(.init(id: 5, title: "镜像表 19 条", detail: detail, passed: ok))
        }

        // 6. 分区块 MD5 出现在脚本载荷
        do {
            let payloadSize = Int(u32be(data, scriptOffset + 12) ?? 0)
            let payloadStart = scriptOffset + 64
            let payloadEnd = payloadStart + payloadSize
            if payloadSize <= 0 || payloadEnd > data.count {
                rules.append(.init(id: 6, title: "分区块 MD5", detail: "脚本载荷不可读", passed: false))
            } else {
                let payloadText = String(decoding: data[payloadStart..<payloadEnd], as: UTF8.self).lowercased()
                var missing: [String] = []
                for partition in partitions {
                    let checkLength = partition.partialLength.map { min($0, partition.length) } ?? partition.length
                    let end = partition.offset + checkLength
                    guard partition.offset >= 0, end <= data.count else {
                        missing.append("\(partition.name)(越界)")
                        continue
                    }
                    var chunk = partition.offset
                    while chunk < end {
                        let chunkEnd = min(chunk + chunkSize, end)
                        let digest = md5Hex(data, range: chunk..<chunkEnd)
                        if !payloadText.contains(digest) { missing.append(partition.name) }
                        chunk = chunkEnd
                    }
                }
                let ok = missing.isEmpty
                rules.append(.init(id: 6, title: "分区块 MD5",
                                   detail: ok ? "16 个分区块 MD5 全部出现在脚本载荷"
                                              : "\(missing.count) 块未命中：\(missing.prefix(4).joined(separator: "、"))",
                                   passed: ok))
            }
        }

        // 7. spapp SquashFS 超级块
        var superblock: SquashFS?
        do {
            if data.count < spappOffset + spappLength {
                rules.append(.init(id: 7, title: "spapp 超级块", detail: "spapp 分区越界", passed: false))
            } else if let inodes = u32(data, spappOffset + 4),
                      let blockSize = u32(data, spappOffset + 0x0C),
                      let compression = u16(data, spappOffset + 0x14),
                      let flags = u16(data, spappOffset + 0x18),
                      let inodeTable = u64(data, spappOffset + 0x40),
                      let directoryTable = u64(data, spappOffset + 0x48) {
                let ok = inodes == UInt32(expectedInodes)
                    && blockSize == UInt32(squashfsBlockSize)
                    && compression == expectedCompression
                    && flags == expectedFlags
                    && inodeTable < directoryTable
                    && directoryTable < UInt64(spappLength)
                let detail = ok
                    ? "inodes=\(inodes) · flags=0x\(String(format: "%X", flags)) · LZO · block=0x\(String(format: "%X", blockSize))"
                    : "inodes=\(inodes)（要求 72）· flags=0x\(String(format: "%X", flags))（要求 0x440）· comp=\(compression) · block=0x\(String(format: "%X", blockSize))"
                superblock = SquashFS(blockSize: Int(blockSize), inodeTable: Int(inodeTable), directoryTable: Int(directoryTable))
                rules.append(.init(id: 7, title: "spapp 超级块", detail: detail, passed: ok))
            } else {
                rules.append(.init(id: 7, title: "spapp 超级块", detail: "超级块字段不可读", passed: false))
            }
        }

        // 8. spapp 软链接 24 条
        do {
            if let superblock {
                let scan = countSymlinks(data: data, squashfs: superblock)
                let ok = scan.symlinks == expectedSymlinks
                rules.append(.init(id: 8, title: "spapp 软链接",
                                   detail: ok
                                       ? "\(scan.symlinks) 条（8 库 × 3）· 扫描 \(scan.inodes) inode"
                                       : "\(scan.symlinks) 条（要求 24）· 扫描 \(scan.inodes) inode\(scan.error.map { " · \($0)" } ?? "")",
                                   passed: ok))
            } else {
                rules.append(.init(id: 8, title: "spapp 软链接", detail: "超级块不可读，无法扫描 inode", passed: false))
            }
        }

        return finish(rules, started)
    }

    private static func finish(_ rules: [FirmwareRuleCheck], _ started: Date) -> FirmwareComplianceResult {
        FirmwareComplianceResult(rules: rules, elapsed: Date().timeIntervalSince(started))
    }

    // MARK: - SquashFS inode 扫描（不依赖 unsquashfs）

    private struct SquashFS {
        let blockSize: Int
        let inodeTable: Int
        let directoryTable: Int
    }

    private struct SymlinkScan {
        let symlinks: Int
        let inodes: Int
        let error: String?
    }

    /// 顺序扫描 inode 表，只数基本/扩展软链接。目录表不参与，因此不会因
    /// 路径遍历的权限/深度问题失败。
    private static func countSymlinks(data: Data, squashfs: SquashFS) -> SymlinkScan {
        guard squashfs.inodeTable >= 0,
              squashfs.directoryTable > squashfs.inodeTable,
              squashfs.directoryTable <= spappLength else {
            return SymlinkScan(symlinks: 0, inodes: 0, error: "inode 表区间非法")
        }
        guard let stream = metadataStream(data: data, start: squashfs.inodeTable, end: squashfs.directoryTable) else {
            return SymlinkScan(symlinks: 0, inodes: 0, error: "元数据块解压失败")
        }

        var position = 0
        var symlinks = 0
        var inodes = 0
        while position + 16 <= stream.count {
            let type = Int(stream[position]) | (Int(stream[position + 1]) << 8)
            if type == 0 { break }

            let body: Int
            switch type {
            case 1: // basic dir
                body = 16
            case 2: // basic file
                let fragment = u32(stream, position + 16 + 4) ?? 0xFFFFFFFF
                let fileSize = Int(u32(stream, position + 16 + 12) ?? 0)
                body = 16 + 4 * blockCount(fileSize: fileSize, fragment: fragment, blockSize: squashfs.blockSize)
            case 3: // basic symlink
                let targetSize = Int(u32(stream, position + 16 + 4) ?? 0)
                body = 8 + targetSize
                symlinks += 1
            case 4, 5: // basic block / char device
                body = 8
            case 6, 7: // basic fifo / socket
                body = 4
            case 8: // extended dir
                body = 24
            case 9: // extended regular file
                let fragment = u32(stream, position + 16 + 28) ?? 0xFFFFFFFF
                let fileSize = Int(u64(stream, position + 16 + 8) ?? 0)
                body = 40 + 4 * blockCount(fileSize: fileSize, fragment: fragment, blockSize: squashfs.blockSize)
            case 10: // extended symlink
                let targetSize = Int(u32(stream, position + 16 + 4) ?? 0)
                body = 8 + targetSize
                symlinks += 1
            case 11, 12: // extended block / char device
                body = 12
            case 13, 14: // extended fifo / socket
                body = 8
            default:
                return SymlinkScan(symlinks: symlinks, inodes: inodes,
                                   error: "inode type \(type) @ \(position)")
            }
            position += 16 + body
            inodes += 1
            if inodes > 4096 { break }
        }
        return SymlinkScan(symlinks: symlinks, inodes: inodes, error: nil)
    }

    private static func blockCount(fileSize: Int, fragment: UInt32, blockSize: Int) -> Int {
        guard blockSize > 0, fileSize > 0 else { return 0 }
        if fragment == 0xFFFFFFFF {
            return (fileSize + blockSize - 1) / blockSize
        }
        return fileSize / blockSize
    }

    /// 把 inode/directory 表之间的 metadata block 顺序解压并拼接。
    /// metadata header: bit15=1 表示未压缩，低 15 位是块长。
    private static func metadataStream(data: Data, start: Int, end: Int) -> [UInt8]? {
        var output: [UInt8] = []
        output.reserveCapacity(16 * 1024)
        var offset = start
        var guardCount = 0
        while offset < end {
            guardCount += 1
            if guardCount > 512 { return nil }
            guard let header = u16(data, spappOffset + offset) else { return nil }
            offset += 2
            let size = Int(header & 0x7FFF)
            guard size > 0, offset + size <= spappLength else { return nil }
            let block = data[(spappOffset + offset)..<(spappOffset + offset + size)]
            if header & 0x8000 != 0 {
                output.append(contentsOf: block)
            } else {
                guard let decompressed = lzoDecompress(block) else { return nil }
                output.append(contentsOf: decompressed)
            }
            offset += size
        }
        return output
    }

    private static func lzoDecompress(_ input: Data) -> Data? {
        var output = [UInt8](repeating: 0, count: 8192)
        var outputLength: UInt32 = 8192
        let status: Int32 = input.withUnsafeBytes { raw in
            guard let source = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return output.withUnsafeMutableBytes { destinationRaw in
                guard let destination = destinationRaw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return ae5_lzo1x_decompress(source, UInt32(input.count), destination, &outputLength)
            }
        }
        guard status == 0, outputLength > 0, outputLength <= 8192 else { return nil }
        return Data(output.prefix(Int(outputLength)))
    }

    // MARK: - 字节工具

    private static func u16(_ data: Data, _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= data.count else { return nil }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func u32(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    /// uImage 头和部分表项是大端；与 `struct.unpack('>I')` 对齐。
    private static func u32be(_ data: Data, _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return (UInt32(data[offset]) << 24)
            | (UInt32(data[offset + 1]) << 16)
            | (UInt32(data[offset + 2]) << 8)
            | UInt32(data[offset + 3])
    }

    private static func u64(_ data: Data, _ offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= data.count else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(data[offset + index]) << UInt64(8 * index)
        }
        return value
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16? {
        guard offset >= 0, offset + 2 <= bytes.count else { return nil }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func u32be(_ bytes: [UInt8], _ offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= bytes.count else { return nil }
        return (UInt32(bytes[offset]) << 24)
            | (UInt32(bytes[offset + 1]) << 16)
            | (UInt32(bytes[offset + 2]) << 8)
            | UInt32(bytes[offset + 3])
    }

    private static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64? {
        guard offset >= 0, offset + 8 <= bytes.count else { return nil }
        var value: UInt64 = 0
        for index in 0..<8 {
            value |= UInt64(bytes[offset + index]) << UInt64(8 * index)
        }
        return value
    }

    private static func asciiHex(_ data: Data, _ offset: Int, length: Int) -> String? {
        guard offset >= 0, offset + length <= data.count else { return nil }
        let raw = String(decoding: data[offset..<(offset + length)], as: UTF8.self).lowercased()
        guard raw.count == length, raw.allSatisfy({ $0.isHexDigit }) else { return nil }
        return raw
    }

    private static func trimmedASCII(_ data: Data, _ offset: Int, length: Int) -> String {
        guard offset >= 0, offset + length <= data.count else { return "?" }
        let characters = CharacterSet(charactersIn: "\0")
            .union(.whitespacesAndNewlines)
        return String(decoding: data[offset..<(offset + length)], as: UTF8.self)
            .trimmingCharacters(in: characters)
    }

    private static func md5Hex(_ data: Data, range: Range<Int>) -> String {
        Insecure.MD5.hash(data: data[range]).map { String(format: "%02x", $0) }.joined()
    }

    private static let crcTable: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) != 0 ? (0xEDB88320 ^ (value >> 1)) : (value >> 1)
        }
        return value
    }

    private static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}
