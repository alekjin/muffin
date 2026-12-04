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
        let label = Self.ntfsLabel(options.label ?? info.volumeLabel ?? "MUFFIN")
        let mbr = options.scheme == .mbr

        let isoFiles = try Self.listFiles(mounted.root)
        let isoTotal = isoFiles.reduce(Int64(0)) { $0 + $1.size }
        let blockSize = max(disk.blockSize, 512)
        let layout = PartitionTable.rufusLayout(diskSize: disk.size, blockSize: blockSize, extraSize: uefiImage.count,
                                                gpt: !mbr, clusterSize: options.clusterSize > 0 ? options.clusterSize : 4096)
        guard layout.mainSize > 0, isoTotal <= layout.mainSize - 64 * 1024 * 1024 else {   // NTFS metadata, $LogFile
            throw MuffinError("Image contents (\(ByteCountFormatter.string(fromByteCount: isoTotal, countStyle: .file))) are too large for \(disk.label)")
        }
        try diskutil("unmountDisk", "force", disk.id)
        try checkCancelled()

        // 2. Stage the files Windows customization changes (NTFS can't be mounted read/write on macOS).
        let fm = FileManager.default
        var staging: URL? = nil
        var shadowedBytes: Int64 = 0
        if let unattend = options.unattend {
            let dir = fm.temporaryDirectory.appendingPathComponent("muffin-stage-\(UUID().uuidString)")
            try fm.createDirectory(at: dir.appendingPathComponent("sources"), withIntermediateDirectories: true)
            staging = dir
            log("Preparing Windows customization...")
            var stageRels: [String] = []
            if unattend.options.contains(.bypassSecureBootTPMRAM) {
                stageRels += ["setup.exe", "sources/appraiserres.dll"]
            }
            if unattend.options.needsWinPE {
                stageRels.append("sources/boot.wim")
            }
            for rel in stageRels {
                if let src = mounted.find(rel) {
                    let dst = dir.appendingPathComponent(rel)
                    try fm.copyItem(at: src, to: dst)
                    try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: dst.path)   // ISO files are read-only
                    shadowedBytes += Self.fileSize(src)
                }
            }
            try customize(dest: dir, installSrc: installSrc, info: info, unattend: unattend)
        }
        defer { if let staging { try? fm.removeItem(at: staging) } }

        // 3. One authorized descriptor for the whole disk; partitions are addressed by offset.
        // Closed before mountDisk so macOS re-reads the new partition table.
        do {
            let fd = try openDevice(disk.rawPath)
            defer { close(fd) }
            log("Partitioning \(disk.id) for NTFS + UEFI:NTFS (\(options.scheme.rawValue.uppercased()))...")
            try PartitionTable.write(fd, layout: layout, diskSize: disk.size, blockSize: blockSize, gpt: !mbr)
            log("Formatting NTFS '\(label)'...")
            guard cntfs_mkntfs(fd, UInt64(layout.mainOffset), UInt64(layout.mainSize), UInt32(blockSize),
                               UInt32(max(options.clusterSize, 0)), label, UInt64(layout.mainOffset / Int64(blockSize))) == 0 else {
                throw MuffinError("mkntfs failed")
            }

            // 4. Copy: staged (modified) files first, then the ISO; existing files are kept.
            let stagedSize = staging.map { Self.treeSize($0) } ?? 0
            let total = stagedSize + max(0, isoTotal - shadowedBytes)
            let report = ProgressBox { [progress] bytes in progress(0.97 * Double(bytes) / Double(max(total, 1))) }
            var base: Int64 = 0
            var copyPasses: [(URL, String)] = []
            if let staging { copyPasses.append((staging, "customized files")) }
            copyPasses.append((mounted.root, "ISO files"))
            for (root, what) in copyPasses {
                log("Copying \(what) to NTFS...")
                report.base = base
                let r = withExtendedLifetime(report) {
                    cntfs_copy_tree(fd, UInt64(layout.mainOffset), root.path, { user, bytes in
                        Unmanaged<ProgressBox>.fromOpaque(user!).takeUnretainedValue().update(bytes)
                    }, Unmanaged.passUnretained(report).toOpaque(), cancelFlagC)
                }
                if r == -ECANCELED { throw MuffinError("Cancelled") }
                guard r == 0 else { throw MuffinError("Copy to NTFS failed: \(String(cString: strerror(-r)))") }
                base += Self.treeSize(root)
            }

            // 5. UEFI:NTFS partition, then BIOS boot code for MBR.
            log("Writing UEFI:NTFS partition...")
            let n = uefiImage.withUnsafeBytes { pwrite(fd, $0.baseAddress, uefiImage.count, off_t(layout.extraOffset)) }
            guard n == uefiImage.count else { throw MuffinError("Could not write UEFI:NTFS partition") }
            if mbr {
                log("Writing BIOS boot code (Windows 7 MBR + NTFS boot record)...")
                guard mssys_write_ntfs_bios_boot(fd, UInt32(blockSize), UInt64(layout.mainOffset)) == 0 else {
                    throw MuffinError("Could not write NTFS boot records")
                }
            }
            fsync(fd)
        }
        _ = try? diskutil("mountDisk", disk.id)
        log("Done. macOS shows the NTFS volume read-only; Windows Setup reads it normally.")
    }

    struct Part: CustomStringConvertible {
        let id: String, content: String, volumeName: String?, offset: Int64, size: Int64
        var description: String { "\(id)(\(content))@\(offset)+\(size)" }
    }

    static func partitions(_ disk: Disk) throws -> [Part] {
        let list = try diskutilPlist("list", "-plist", disk.id)
        let parts = ((list["AllDisksAndPartitions"] as? [[String: Any]])?.first?["Partitions"] as? [[String: Any]]) ?? []
        return try parts.compactMap { $0["DeviceIdentifier"] as? String }.map { id in
            let info = try diskutilPlist("info", "-plist", id)
            return Part(id: id,
                        content: (info["Content"] as? String) ?? "",
                        volumeName: info["VolumeName"] as? String,
                        offset: (info["PartitionMapPartitionOffset"] as? NSNumber)?.int64Value ?? 0,
                        size: (info["Size"] as? NSNumber)?.int64Value ?? 0)
        }.sorted { $0.offset < $1.offset }
    }

    static func setMBRPartitionType(_ fd: Int32, blockSize: Int, index: Int, type: UInt8) throws {
        let count = max(blockSize, 512)
        var sector = [UInt8](repeating: 0, count: count)
        guard pread(fd, &sector, count, 0) == count, sector[510] == 0x55, sector[511] == 0xAA else {
            throw MuffinError("Could not read the MBR")
        }
        sector[0x1BE + 16 * index + 4] = type
        guard pwrite(fd, sector, count, 0) == count else { throw MuffinError("Could not update the MBR") }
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
