import CMuffin
import CNTFS
import Foundation

/// Windows mode on NTFS, like Rufus: no install.wim split, files over 4 GB are fine.
/// Layout: [NTFS main partition][UEFI:NTFS partition]. UEFI firmware boots the small FAT
/// UEFI:NTFS partition (from Rufus' res/uefi), whose NTFS driver then starts Windows Setup
/// from the main partition. MBR adds BIOS boot: Windows 7 MBR + ms-sys NTFS boot record.
extension Writer {
    func writeWindowsNTFS(_ disk: Disk) throws {
        let mounted = try MountedImage(image)
        defer { mounted.detach() }
        let info = ImageInfo.inspect(image, mounted: mounted)
        guard info.isWindows, let installImage = info.installImage, let installSrc = mounted.find(installImage) else {
            throw MuffinError("\(image.lastPathComponent) is not a Windows installation image")
        }
        guard let uefiNTFS = Self.resource("uefi-ntfs", "img"), let uefiImage = FileManager.default.contents(atPath: uefiNTFS.path) else {
            throw MuffinError("uefi-ntfs.img resource missing")
        }
        let label = String((options.label ?? info.volumeLabel ?? "MUFFIN").prefix(32))
        let wimlib = options.unattend != nil ? try wimlibImagex() : ""
        let mbr = options.scheme == .mbr

        // 1. Partitions. The main one gets a placeholder FAT32 that mkntfs replaces.
        log("Partitioning \(disk.id) for NTFS + UEFI:NTFS (\(options.scheme.rawValue.uppercased()))...")
        try diskutil("unmountDisk", "force", disk.id)
        try diskutil("partitionDisk", disk.id, "2", mbr ? "MBR" : "GPT",
                     "MS-DOS FAT32", "MUFFIN", "R", "MS-DOS FAT16", "UEFI_NTFS", "8M")
        let parts = try Self.partitions(disk)
        guard parts.count == 2, parts[1].size >= Int64(uefiImage.count) else {
            throw MuffinError("Unexpected partition layout on \(disk.id): \(parts)")
        }
        try diskutil("unmountDisk", "force", disk.id)
        try checkCancelled()

        // 2. Stage the files Windows customization changes (NTFS can't be mounted read/write on macOS).
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("muffin-stage-\(UUID().uuidString)")
        try fm.createDirectory(at: staging.appendingPathComponent("sources"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }
        if let unattend = options.unattend {
            log("Preparing Windows customization...")
            for rel in ["setup.exe", "sources/appraiserres.dll"] + (unattend.options.needsWinPE ? ["sources/boot.wim"] : []) {
                if let src = mounted.find(rel) {
                    let dst = staging.appendingPathComponent(rel)
                    try fm.copyItem(at: src, to: dst)
                    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst.path)   // ISO files are read-only
                }
            }
            try customize(dest: staging, installSrc: installSrc, wimlib: wimlib, info: info, unattend: unattend)
        }

        // 3. One authorized descriptor for the whole disk; partitions are addressed by offset.
        let fd = try openDevice(disk.rawPath)
        defer { close(fd) }
        let main = parts[0], uefi = parts[1]
        log("Formatting \(main.id) as NTFS '\(label)'...")
        guard cntfs_mkntfs(fd, UInt64(main.offset), UInt64(main.size), label, UInt64(main.offset / 512)) == 0 else {
            throw MuffinError("mkntfs failed")
        }

        // 4. Copy: staged (modified) files first, then the ISO; existing files are kept.
        let total = Self.treeSize(staging) + Self.treeSize(mounted.root)
        let report = ProgressBox { [progress] bytes in progress(0.97 * Double(bytes) / Double(max(total, 1))) }
        var base: Int64 = 0
        for (root, what) in [(staging, "customized files"), (mounted.root, "ISO files")] {
            log("Copying \(what) to NTFS...")
            report.base = base
            let r = withExtendedLifetime(report) {
                cntfs_copy_tree(fd, UInt64(main.offset), root.path, { user, bytes in
                    Unmanaged<ProgressBox>.fromOpaque(user!).takeUnretainedValue().update(bytes)
                }, Unmanaged.passUnretained(report).toOpaque(), cancelFlagC)
            }
            if r == -ECANCELED { throw MuffinError("Cancelled") }
            guard r == 0 else { throw MuffinError("Copy to NTFS failed: \(String(cString: strerror(-r)))") }
            base += Self.treeSize(root)
        }

        // 5. UEFI:NTFS partition, then BIOS boot code for MBR.
        log("Writing UEFI:NTFS partition...")
        let n = uefiImage.withUnsafeBytes { pwrite(fd, $0.baseAddress, uefiImage.count, off_t(uefi.offset)) }
        guard n == uefiImage.count else { throw MuffinError("Could not write UEFI:NTFS partition") }
        if mbr {
            log("Writing BIOS boot code (Windows 7 MBR + NTFS boot record)...")
            guard mssys_write_ntfs_bios_boot(fd, UInt32(disk.blockSize), UInt64(main.offset)) == 0 else {
                throw MuffinError("Could not write NTFS boot records")
            }
            try Self.setMBRPartitionType(fd, index: 1, type: 0xEF)   // UEFI:NTFS as an ESP, like Rufus
        }
        fsync(fd)
        _ = try? diskutil("mountDisk", disk.id)
        log("Done. macOS shows the NTFS volume read-only; Windows Setup reads it normally.")
    }

    struct Part: CustomStringConvertible {
        let id: String, offset: Int64, size: Int64
        var description: String { "\(id)@\(offset)+\(size)" }
    }

    static func partitions(_ disk: Disk) throws -> [Part] {
        let list = try diskutilPlist("list", "-plist", disk.id)
        let parts = ((list["AllDisksAndPartitions"] as? [[String: Any]])?.first?["Partitions"] as? [[String: Any]]) ?? []
        return try parts.compactMap { $0["DeviceIdentifier"] as? String }.map { id in
            let info = try diskutilPlist("info", "-plist", id)
            return Part(id: id, offset: (info["PartitionMapPartitionOffset"] as? NSNumber)?.int64Value ?? 0,
                        size: (info["Size"] as? NSNumber)?.int64Value ?? 0)
        }.sorted { $0.offset < $1.offset }
    }

    static func setMBRPartitionType(_ fd: Int32, index: Int, type: UInt8) throws {
        var sector = [UInt8](repeating: 0, count: 512)
        guard pread(fd, &sector, 512, 0) == 512, sector[510] == 0x55, sector[511] == 0xAA else {
            throw MuffinError("Could not read the MBR")
        }
        sector[0x1BE + 16 * index + 4] = type
        guard pwrite(fd, sector, 512, 0) == 512 else { throw MuffinError("Could not update the MBR") }
    }

    static func treeSize(_ root: URL) -> Int64 {
        (try? listFiles(root))?.reduce(0) { $0 + $1.size } ?? 0
    }
}

/// Carries the Swift progress closure through ntfs-3g's C callback.
final class ProgressBox {
    let report: (Int64) -> Void
    var base: Int64 = 0
    init(_ report: @escaping (Int64) -> Void) { self.report = report }
    func update(_ bytes: UInt64) { report(base + Int64(bytes)) }
}
