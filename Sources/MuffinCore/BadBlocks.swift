import Foundation

/// Rufus' "Check device for bad blocks" (1, 2, or 4 passes with 0x55, 0xAA, 0xFF, 0x00)
/// and full zero-fill format helper.
public enum DiskCheck {
    public static let patterns: [UInt8] = [0x55, 0xAA, 0xFF, 0x00]

    /// Write and verify `passes` (1...4) patterns across the entire drive; returns number of mismatched sectors.
    public static func checkBadBlocks(_ target: String, passes: Int, allowVirtual: Bool = false,
                                      cancelled: () -> Bool = { false },
                                      log: (String) -> Void = { print($0) },
                                      progress: (Double) -> Void = { _ in }) throws -> Int {
        let count = max(1, min(passes, patterns.count))
        let disk = try Disk.validateTarget(target, allowVirtual: allowVirtual)
        try diskutil("unmountDisk", "force", disk.id)
        let fd = try Writer.openDevice(disk.rawPath, flags: O_RDWR, log: log)
        defer { close(fd) }

        let blockSize = max(disk.blockSize, 512)
        let chunkSize = 4 * 1024 * 1024
        var badSectors = 0
        let usableSize = (disk.size / Int64(blockSize)) * Int64(blockSize)
        guard usableSize > 0 else { throw MuffinError("Disk \(disk.id) has zero usable sectors") }

        var writeBuf = [UInt8](repeating: 0, count: chunkSize)
        var readBuf = [UInt8](repeating: 0, count: chunkSize)
        let totalWork = Double(usableSize) * Double(count * 2)
        var workDone: Double = 0

        for (passIdx, pattern) in patterns.prefix(count).enumerated() {
            log("Checking bad blocks (pass \(passIdx + 1)/\(count), pattern 0x\(String(format: "%02X", pattern)))...")
            _ = writeBuf.withUnsafeMutableBytes { memset($0.baseAddress!, Int32(pattern), chunkSize) }

            var offset: Int64 = 0
            while offset < usableSize {
                if cancelled() { throw MuffinError("Cancelled") }
                let len = Int(min(Int64(chunkSize), usableSize - offset))
                let n = writeBuf.withUnsafeBytes { pwrite(fd, $0.baseAddress, len, off_t(offset)) }
                guard n == len else {
                    throw MuffinError("Bad blocks write error at offset \(offset): \(String(cString: strerror(errno)))")
                }
                offset += Int64(len)
                workDone += Double(len)
                progress(workDone / totalWork)
            }
            fsync(fd)

            offset = 0
            while offset < usableSize {
                if cancelled() { throw MuffinError("Cancelled") }
                let len = Int(min(Int64(chunkSize), usableSize - offset))
                let n = readBuf.withUnsafeMutableBytes { pread(fd, $0.baseAddress, len, off_t(offset)) }
                guard n == len else {
                    badSectors += max(1, len / blockSize)
                    offset += Int64(len)
                    workDone += Double(len)
                    progress(workDone / totalWork)
                    continue
                }
                var sectorOffset = 0
                while sectorOffset < len {
                    let end = min(sectorOffset + blockSize, len)
                    if readBuf[sectorOffset..<end].contains(where: { $0 != pattern }) {
                        badSectors += 1
                    }
                    sectorOffset += blockSize
                }
                offset += Int64(len)
                workDone += Double(len)
                progress(workDone / totalWork)
            }
        }
        log("Bad blocks check complete: \(badSectors) bad sector(s) found.")
        return badSectors
    }

    /// Zero-fill the entire raw disk (Rufus "Quick format" unchecked).
    public static func zeroDevice(_ disk: Disk, cancelled: () -> Bool = { false },
                                  log: (String) -> Void = { print($0) },
                                  progress: (Double) -> Void = { _ in }) throws {
        try diskutil("unmountDisk", "force", disk.id)
        let fd = try Writer.openDevice(disk.rawPath, flags: O_RDWR, log: log)
        defer { close(fd) }

        let blockSize = max(disk.blockSize, 512)
        let chunkSize = 4 * 1024 * 1024
        let usableSize = (disk.size / Int64(blockSize)) * Int64(blockSize)
        let zeros = [UInt8](repeating: 0, count: chunkSize)
        log("Zeroing \(disk.id) (full format)...")

        var offset: Int64 = 0
        while offset < usableSize {
            if cancelled() { throw MuffinError("Cancelled") }
            let len = Int(min(Int64(chunkSize), usableSize - offset))
            let n = zeros.withUnsafeBytes { pwrite(fd, $0.baseAddress, len, off_t(offset)) }
            guard n == len else {
                throw MuffinError("Zero-fill error at offset \(offset): \(String(cString: strerror(errno)))")
            }
            offset += Int64(len)
            progress(Double(offset) / Double(max(usableSize, 1)))
        }
        fsync(fd)
    }
}
