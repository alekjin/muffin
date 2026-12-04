import Foundation

/// Rufus' CreatePartition() layout for [main partition][UEFI:NTFS], written by hand: diskutil
/// can't put a 1 MB partition at the end of a GPT disk, and always adds its own ESP up front.
enum PartitionTable {
    struct Layout: Equatable {
        var mainOffset: Int64, mainSize: Int64, extraOffset: Int64, extraSize: Int64
    }

    /// Main partition at 1 MiB; the extra one track-aligned at the end (before the backup GPT);
    /// the main size floored to a track, then to the cluster size.
    static func rufusLayout(diskSize: Int64, blockSize: Int, extraSize: Int, gpt: Bool, clusterSize: Int) -> Layout {
        let track = Int64(63 * blockSize)
        let extra = (Int64(extraSize) + track - 1) / track * track
        let last = diskSize - (gpt ? 33 * Int64(blockSize) : 0)
        let extraOffset = (last - extra) / track * track
        let mainOffset: Int64 = 1024 * 1024
        var mainSize = (extraOffset - mainOffset) / track * track
        if clusterSize % blockSize == 0 { mainSize = mainSize / Int64(clusterSize) * Int64(clusterSize) }
        return Layout(mainOffset: mainOffset, mainSize: mainSize, extraOffset: extraOffset, extraSize: extra)
    }

    /// Zero the first and last MiB (old tables, stale file system signatures), then write the table.
    /// MBR: main = NTFS (0x07, active), extra = ESP (0xEF), as Rufus does for UEFI:NTFS.
    /// GPT: both Microsoft basic data; the extra one is "UEFI:NTFS" with no drive letter, because
    /// Windows Setup fails at "Copying Windows files" if it sees two ESPs.
    static func write(_ fd: Int32, layout l: Layout, diskSize: Int64, blockSize: Int, gpt: Bool) throws {
        let bs = Int64(blockSize)
        let mib = 1024 * 1024
        let zeros = [UInt8](repeating: 0, count: mib)
        for offset in [0, diskSize - Int64(mib)] where offset >= 0 {
            guard pwrite(fd, zeros, mib, off_t(offset)) == mib else { throw MuffinError("Could not clear the partition table") }
        }
        let totalLBA = diskSize / bs
        var mbr = [UInt8](repeating: 0, count: blockSize)
        func mbrEntry(_ i: Int, active: Bool, type: UInt8, lba: Int64, count: Int64) {
            let e = 0x1BE + 16 * i
            mbr[e] = active ? 0x80 : 0
            mbr.replaceSubrange(e + 1..<e + 4, with: chs(lba))
            mbr[e + 4] = type
            mbr.replaceSubrange(e + 5..<e + 8, with: chs(lba + count - 1))
            put32(&mbr, e + 8, UInt32(clamping: lba))
            put32(&mbr, e + 12, UInt32(clamping: count))
        }
        if gpt {
            mbrEntry(0, active: false, type: 0xEE, lba: 1, count: totalLBA - 1)   // protective MBR
        } else {
            put32(&mbr, 0x1B8, arc4random())   // disk signature
            mbrEntry(0, active: true, type: 0x07, lba: l.mainOffset / bs, count: l.mainSize / bs)
            mbrEntry(1, active: false, type: 0xEF, lba: l.extraOffset / bs, count: l.extraSize / bs)
        }
        mbr[510] = 0x55
        mbr[511] = 0xAA
        guard pwrite(fd, mbr, blockSize, 0) == blockSize else { throw MuffinError("Could not write the MBR") }
        guard gpt else { return }

        let basicData = guid("EBD0A0A2-B9E5-4433-87C0-68B6B72699C7")
        var entries = [UInt8](repeating: 0, count: 128 * 128)
        let parts: [(Int64, Int64, UInt64, String)] = [
            (l.mainOffset, l.mainSize, 0, "Main Data Partition"),
            (l.extraOffset, l.extraSize, 0x8000_0000_0000_0000, "UEFI:NTFS"),   // GPT_BASIC_DATA_ATTRIBUTE_NO_DRIVE_LETTER
        ]
        for (i, (offset, size, attributes, name)) in parts.enumerated() {
            let e = 128 * i
            entries.replaceSubrange(e..<e + 16, with: basicData)
            entries.replaceSubrange(e + 16..<e + 32, with: guid(UUID().uuidString))
            put64(&entries, e + 32, UInt64(offset / bs))
            put64(&entries, e + 40, UInt64((offset + size) / bs - 1))
            put64(&entries, e + 48, attributes)
            for (k, unit) in name.utf16.enumerated() { put16(&entries, e + 56 + 2 * k, unit) }
        }
        let entryLBAs = Int64(entries.count) / bs
        let lastLBA = totalLBA - 1
        let diskGUID = guid(UUID().uuidString)
        func header(at lba: Int64, backup: Int64, entriesAt: Int64) -> [UInt8] {
            var h = [UInt8](repeating: 0, count: blockSize)
            h.replaceSubrange(0..<8, with: Array("EFI PART".utf8))
            put32(&h, 8, 0x0001_0000)
            put32(&h, 12, 92)
            put64(&h, 24, UInt64(lba))
            put64(&h, 32, UInt64(backup))
            put64(&h, 40, UInt64(2 + entryLBAs))                 // first usable
            put64(&h, 48, UInt64(lastLBA - entryLBAs - 1))       // last usable
            h.replaceSubrange(56..<72, with: diskGUID)
            put64(&h, 72, UInt64(entriesAt))
            put32(&h, 80, 128)
            put32(&h, 84, 128)
            put32(&h, 88, crc32(entries))
            put32(&h, 16, crc32(h[0..<92]))
            return h
        }
        let writes: [(Int64, [UInt8])] = [
            (2, entries), (1, header(at: 1, backup: lastLBA, entriesAt: 2)),
            (lastLBA - entryLBAs, entries), (lastLBA, header(at: lastLBA, backup: 1, entriesAt: lastLBA - entryLBAs)),
        ]
        for (lba, bytes) in writes {
            guard pwrite(fd, bytes, bytes.count, off_t(lba * bs)) == bytes.count else { throw MuffinError("Could not write the GPT") }
        }
    }

    /// CHS for an MBR entry (255 heads, 63 sectors), capped at 1023/254/63 like Windows does.
    static func chs(_ lba: Int64) -> [UInt8] {
        let c = lba / (255 * 63)
        guard c <= 1023 else { return [0xFE, 0xFF, 0xFF] }
        let h = (lba / 63) % 255, s = lba % 63 + 1
        return [UInt8(h), UInt8(s) | UInt8((c >> 2) & 0xC0), UInt8(c & 0xFF)]
    }

    /// Mixed-endian on-disk GUID (first three fields little-endian).
    static func guid(_ s: String) -> [UInt8] {
        let u = UUID(uuidString: s)!.uuid
        let b = [u.0, u.1, u.2, u.3, u.4, u.5, u.6, u.7, u.8, u.9, u.10, u.11, u.12, u.13, u.14, u.15]
        return [b[3], b[2], b[1], b[0], b[5], b[4], b[7], b[6]] + b[8...]
    }

    static func crc32<C: Collection>(_ bytes: C) -> UInt32 where C.Element == UInt8 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            c ^= UInt32(byte)
            for _ in 0..<8 { c = c & 1 != 0 ? (c >> 1) ^ 0xEDB8_8320 : c >> 1 }
        }
        return ~c
    }
}
