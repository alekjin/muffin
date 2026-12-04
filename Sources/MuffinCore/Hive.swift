import Foundation

/// Minimal offline editor for Windows registry hive files (regf): adds one key holding DWORD
/// values, which is what Rufus does to boot.wim's SYSTEM hive for HKLM\SYSTEM\Setup\LabConfig
/// (through RegLoadKey on Windows; macOS has no registry API). The new cells go in one
/// appended hive bin; the parent's old subkey list is left allocated but unreferenced.
enum Hive {
    static func addKey(_ hive: Data, parent path: [String], name: String, dwords: [(String, UInt32)]) throws -> Data {
        var b = [UInt8](hive)
        func fail(_ why: String) -> MuffinError { MuffinError("Registry hive: \(why)") }
        guard b.count >= 4096, b[0..<4] == [0x72, 0x65, 0x67, 0x66] else { throw fail("not a regf file") }   // "regf"
        guard u32(b, 4) == u32(b, 8) else { throw fail("dirty hive (pending log)") }
        let binsSize = Int(u32(b, 40))
        guard binsSize % 4096 == 0, 4096 + binsSize <= b.count else { throw fail("bad hive bins size") }
        b.removeSubrange((4096 + binsSize)...)

        // Cell offsets are relative to the first hive bin; cell data starts after the 4-byte size.
        func data(_ cell: UInt32) throws -> Int {
            let p = 4096 + Int(cell) + 4
            guard cell != 0xFFFF_FFFF, p + 4 <= b.count else { throw fail("bad cell offset \(cell)") }
            return p
        }
        func keyName(_ nk: Int) -> String {
            let n = Int(u16(b, nk + 72))
            let raw = Data(b[nk + 76 ..< min(nk + 76 + n, b.count)])
            return String(data: raw, encoding: u16(b, nk + 2) & 0x20 != 0 ? .isoLatin1 : .utf16LittleEndian) ?? ""
        }
        func subkeys(_ list: UInt32) throws -> [UInt32] {
            let p = try data(list)
            let count = Int(u16(b, p + 2))
            switch (b[p], b[p + 1]) {
            case (0x6C, 0x66), (0x6C, 0x68): return (0..<count).map { u32(b, p + 4 + 8 * $0) }   // lf, lh
            case (0x6C, 0x69): return (0..<count).map { u32(b, p + 4 + 4 * $0) }                 // li
            case (0x72, 0x69): return try (0..<count).flatMap { try subkeys(u32(b, p + 4 + 4 * $0)) }  // ri
            default: throw fail("unknown subkey list")
            }
        }
        func child(_ nkCell: UInt32, _ n: String) throws -> UInt32? {
            let nk = try data(nkCell)
            guard u32(b, nk + 20) > 0 else { return nil }
            return try subkeys(u32(b, nk + 28)).first { try keyName(data($0)).caseInsensitiveCompare(n) == .orderedSame }
        }

        var parentCell = u32(b, 36)
        for component in path {
            guard let next = try child(parentCell, component) else { throw fail("no key \(component)") }
            parentCell = next
        }
        guard try child(parentCell, name) == nil else { throw fail("\(name) already exists") }
        let parent = try data(parentCell)
        let oldCount = Int(u32(b, parent + 20))
        let oldList = u32(b, parent + 28)
        // Keep the parent's list kind; big lists ("ri") are not needed for LabConfig.
        var listSig: [UInt8] = [0x6C, 0x68]   // lh
        if oldCount > 0 {
            let p = try data(oldList)
            listSig = [b[p], b[p + 1]]
            guard listSig == [0x6C, 0x68] || listSig == [0x6C, 0x66] else { throw fail("unsupported subkey list") }
        }
        let sk = u32(b, parent + 44)
        let skData = try data(sk)
        guard b[skData] == 0x73, b[skData + 1] == 0x6B else { throw fail("bad security cell") }   // "sk"

        // New hive bin: nk, value list, vk cells, new subkey list.
        let binStart = binsSize
        var bin = [UInt8](repeating: 0, count: 32)
        func alloc(_ size: Int) -> (cell: UInt32, at: Int) {
            let total = (size + 4 + 7) & ~7
            let at = bin.count
            bin += [UInt8](repeating: 0, count: total)
            put32(&bin, at, UInt32(bitPattern: Int32(-total)))
            return (UInt32(binStart + at), at + 4)
        }
        let now = filetime()
        let nameBytes = Array(name.utf8)
        let nk = alloc(76 + nameBytes.count)
        let valueList = alloc(4 * dwords.count)
        put16(&bin, nk.at, 0x6B6E)           // "nk"
        put16(&bin, nk.at + 2, 0x20)         // KEY_COMP_NAME (ASCII name)
        put64(&bin, nk.at + 4, now)
        put32(&bin, nk.at + 12, 2)           // access bits, as Windows writes them
        put32(&bin, nk.at + 16, parentCell)
        put32(&bin, nk.at + 28, 0xFFFF_FFFF) // no subkeys
        put32(&bin, nk.at + 32, 0xFFFF_FFFF)
        put32(&bin, nk.at + 36, UInt32(dwords.count))
        put32(&bin, nk.at + 40, valueList.cell)
        put32(&bin, nk.at + 44, sk)
        put32(&bin, nk.at + 48, 0xFFFF_FFFF) // no class name
        put32(&bin, nk.at + 60, UInt32(2 * (dwords.map { $0.0.utf8.count }.max() ?? 0)))  // UTF-16 bytes
        put32(&bin, nk.at + 64, dwords.isEmpty ? 0 : 4)
        put16(&bin, nk.at + 72, UInt16(nameBytes.count))
        bin.replaceSubrange(nk.at + 76 ..< nk.at + 76 + nameBytes.count, with: nameBytes)
        for (i, (valueName, value)) in dwords.enumerated() {
            let vName = Array(valueName.utf8)
            let vk = alloc(20 + vName.count)
            put16(&bin, vk.at, 0x6B76)                // "vk"
            put16(&bin, vk.at + 2, UInt16(vName.count))
            put32(&bin, vk.at + 4, 0x8000_0004)       // 4 bytes, stored inline
            put32(&bin, vk.at + 8, value)
            put32(&bin, vk.at + 12, 4)                // REG_DWORD
            put16(&bin, vk.at + 16, 1)                // VALUE_COMP_NAME (ASCII name)
            bin.replaceSubrange(vk.at + 20 ..< vk.at + 20 + vName.count, with: vName)
            put32(&bin, valueList.at + 4 * i, vk.cell)
        }
        // Subkey lists are sorted by upper-cased name; insert the new key in place.
        var entries: [(cell: UInt32, hash: UInt32)] = []
        if oldCount > 0 {
            let p = try data(oldList)
            entries = (0..<oldCount).map { (u32(b, p + 4 + 8 * $0), u32(b, p + 8 + 8 * $0)) }
        }
        let hash: UInt32 = listSig == [0x6C, 0x68]
            ? name.uppercased().unicodeScalars.reduce(0) { $0 &* 37 &+ $1.value }
            : nameBytes.prefix(4).enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * $1.offset) }
        let pos = try entries.firstIndex { try keyName(data($0.cell)).uppercased() > name.uppercased() } ?? entries.count
        entries.insert((nk.cell, hash), at: pos)
        let list = alloc(4 + 8 * entries.count)
        bin[list.at] = listSig[0]
        bin[list.at + 1] = listSig[1]
        put16(&bin, list.at + 2, UInt16(entries.count))
        for (i, e) in entries.enumerated() {
            put32(&bin, list.at + 4 + 8 * i, e.cell)
            put32(&bin, list.at + 8 + 8 * i, e.hash)
        }
        // Pad the bin to 4 KiB with one free cell, then write the bin header.
        let binSize = (bin.count + 4095) & ~4095
        if binSize > bin.count {
            let free = binSize - bin.count
            bin += [UInt8](repeating: 0, count: free)
            put32(&bin, binSize - free, UInt32(free))
        }
        bin.replaceSubrange(0..<4, with: [0x68, 0x62, 0x69, 0x6E])   // "hbin"
        put32(&bin, 4, UInt32(binStart))
        put32(&bin, 8, UInt32(binSize))
        put64(&bin, 20, now)
        b += bin

        // Parent key: one more subkey, new list, longest subkey name (low 16 bits, UTF-16 bytes).
        put32(&b, parent + 20, UInt32(oldCount + 1))
        put32(&b, parent + 28, list.cell)
        let maxName = u32(b, parent + 52)
        put32(&b, parent + 52, (maxName & 0xFFFF_0000) | max(maxName & 0xFFFF, UInt32(2 * nameBytes.count)))
        put32(&b, skData + 12, u32(b, skData + 12) + 1)   // security descriptor reference count

        // Base block: sizes, sequence numbers (kept equal = clean hive), timestamp, checksum.
        put32(&b, 40, UInt32(binsSize + binSize))
        put32(&b, 4, u32(b, 4) &+ 1)
        put32(&b, 8, u32(b, 8) &+ 1)
        put64(&b, 12, now)
        var sum: UInt32 = 0
        for i in 0..<127 { sum ^= u32(b, 4 * i) }
        put32(&b, 508, sum == 0xFFFF_FFFF ? 0xFFFF_FFFE : sum == 0 ? 1 : sum)
        return Data(b)
    }

    static func filetime() -> UInt64 { UInt64((Date().timeIntervalSince1970 + 11_644_473_600) * 10_000_000) }
}

func u16(_ b: [UInt8], _ i: Int) -> UInt16 { UInt16(b[i]) | UInt16(b[i + 1]) << 8 }
func u32(_ b: [UInt8], _ i: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(b[i + $1]) << (8 * $1) } }
func put16(_ b: inout [UInt8], _ i: Int, _ v: UInt16) { for k in 0..<2 { b[i + k] = UInt8(truncatingIfNeeded: v >> (8 * k)) } }
func put32(_ b: inout [UInt8], _ i: Int, _ v: UInt32) { for k in 0..<4 { b[i + k] = UInt8(truncatingIfNeeded: v >> (8 * k)) } }
func put64(_ b: inout [UInt8], _ i: Int, _ v: UInt64) { for k in 0..<8 { b[i + k] = UInt8(truncatingIfNeeded: v >> (8 * k)) } }
