import CMuffin
import CNTFS
import Foundation

public struct WriteOptions: Sendable {
    public enum Scheme: String, Sendable, CaseIterable {
        case gpt   // UEFI
        case mbr   // BIOS + UEFI (Rufus "MBR / BIOS or UEFI")
    }

    public var mode: WriteMode
    public var scheme: Scheme = .gpt
    public var label: String? = nil         // default: from the ISO
    public var unattend: Unattend? = nil    // Windows customization
    public var allowVirtual = false         // allow disk images as target (tests)
    /// install.wim at or above this size is split into .swm parts of `splitPartMiB`.
    public var splitAbove: Int64 = fat32MaxFile
    public var splitPartMiB = 4000
    /// Windows mode file system: FAT32 (+ split install.wim) or NTFS (+ UEFI:NTFS), as in Rufus.
    public var windowsFileSystem: WindowsFileSystem = .fat32
    /// NTFS cluster size in bytes (0 = default).
    public var clusterSize: Int = 0
    /// Quick format (when false, zero-fills the drive before formatting).
    public var quickFormat: Bool = true
    /// Number of bad-block check passes before writing (0 = skip, 1, 2, or 4).
    public var badBlocksPasses: Int = 0

    public init(mode: WriteMode) { self.mode = mode }
}

public enum WindowsFileSystem: String, Sendable, CaseIterable {
    case fat32 = "FAT32", ntfs = "NTFS"
}

public final class Writer: @unchecked Sendable {
    let image: URL
    let target: String
    let options: WriteOptions
    let log: (String) -> Void
    let progress: (Double) -> Void
    var cancelled = false {
        didSet { cancelFlagC.pointee = cancelled ? 1 : 0 }
    }
    /// Same flag for C code (ntfs-3g copy loop).
    let cancelFlagC: UnsafeMutablePointer<Int32> = {
        let p = UnsafeMutablePointer<Int32>.allocate(capacity: 1)
        p.initialize(to: 0)
        return p
    }()
    deinit { cancelFlagC.deallocate() }

    public init(image: URL, target: String, options: WriteOptions,
                log: @escaping (String) -> Void = { print($0) }, progress: @escaping (Double) -> Void = { _ in }) {
        self.image = image
        self.target = target
        self.options = options
        self.log = log
        self.progress = progress
    }

    public func cancel() { cancelled = true }

    func checkCancelled() throws {
        if cancelled { throw MuffinError("Cancelled") }
    }

    public func run() throws {
        let disk = try Disk.validateTarget(target, allowVirtual: options.allowVirtual)
        log("Target: \(disk.label)")
        if options.badBlocksPasses > 0 {
            let bad = try DiskCheck.checkBadBlocks(disk.id, passes: options.badBlocksPasses,
                                                   allowVirtual: options.allowVirtual,
                                                   cancelled: { self.cancelled }, log: log, progress: progress)
            guard bad == 0 else {
                throw MuffinError("Bad blocks check failed: \(bad) bad sector(s) found on \(disk.id)")
            }
        }
        if !options.quickFormat {
            try DiskCheck.zeroDevice(disk, cancelled: { self.cancelled }, log: log, progress: progress)
        }
        switch options.mode {
        case .dd: try writeRaw(disk)
        case .windows: try options.windowsFileSystem == .ntfs ? writeWindowsNTFS(disk) : writeWindows(disk)
        }
        progress(1)
        log("Done.")
    }

    // MARK: DD mode

    func writeRaw(_ disk: Disk) throws {
        try diskutil("unmountDisk", "force", disk.id)
        if let compressed = CompressedFormat.detect(image) {
            let fd = try openDevice(disk.rawPath)
            defer { close(fd) }
            log("Writing \(image.lastPathComponent) (\(compressed.rawValue)) to \(disk.rawPath) (DD mode)...")
            let written = try CompressedImageStream.write(format: compressed, from: image, to: fd, disk: disk,
                                                          cancelled: { self.cancelled }, progress: progress)
            fsync(fd)
            log("Wrote \(written) bytes.")
            return
        }

        let size = try FileManager.default.attributesOfItem(atPath: image.path)[.size] as? Int64 ?? 0
        guard size <= disk.size else { throw MuffinError("Image (\(size) bytes) is larger than the disk (\(disk.size) bytes)") }
        let fd = try openDevice(disk.rawPath)
        defer { close(fd) }
        let input = try FileHandle(forReadingFrom: image)
        defer { try? input.close() }

        log("Writing \(image.lastPathComponent) to \(disk.rawPath) (DD mode)...")
        let chunk = 4 * 1024 * 1024
        var written: Int64 = 0
        while true {
            try checkCancelled()
            guard var data = try input.read(upToCount: chunk), !data.isEmpty else { break }
            // Raw devices need whole sectors.
            let rem = data.count % disk.blockSize
            if rem != 0 { data.append(Data(count: disk.blockSize - rem)) }
            let n = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, data.count, off_t(written)) }
            guard n == data.count else { throw MuffinError("Write error at offset \(written): \(String(cString: strerror(errno)))") }
            written += Int64(n)
            progress(Double(written) / Double(max(size, 1)))
        }
        fsync(fd)
        log("Wrote \(written) bytes.")
    }

    // MARK: Windows mode

    func writeWindows(_ disk: Disk) throws {
        let mounted = try MountedImage(image)
        defer { mounted.detach() }
        let info = ImageInfo.inspect(image, mounted: mounted)
        let label = Self.fatLabel(options.label ?? info.volumeLabel ?? "MUFFIN")
        guard info.isWindows, let installImage = info.installImage, let installSrc = mounted.find(installImage) else {
            throw MuffinError("\(image.lastPathComponent) is not a Windows installation image")
        }
        let wimSize = Self.fileSize(installSrc)
        let split = wimSize >= options.splitAbove

        let files = try Self.listFiles(mounted.root)
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        let reserve: Int64 = (options.scheme == .gpt && disk.size >= 1024 * 1024 * 1024) ? 220 * 1024 * 1024 : 16 * 1024 * 1024
        guard total <= disk.size - reserve else {
            throw MuffinError("Image contents (\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))) are too large for \(disk.label)")
        }
        if split && installSrc.pathExtension.lowercased() == "esd" {
            throw MuffinError("\(installImage) is a solid-compressed ESD ≥ 4 GB and cannot be split for FAT32. Switch File system to NTFS.")
        }
        for file in files where !file.isDirectory {
            if split && file.relative.caseInsensitiveCompare(installImage) == .orderedSame { continue }
            if file.size >= fat32MaxFile {
                throw MuffinError("\(file.relative) is ≥ 4 GB and cannot fit on FAT32. Switch File system to NTFS.")
            }
        }

        log("Formatting \(disk.id) as FAT32 '\(label)' (\(options.scheme.rawValue.uppercased()))...")
        try diskutil("unmountDisk", "force", disk.id)
        try diskutil("eraseDisk", "FAT32", label, options.scheme == .gpt ? "GPT" : "MBR", disk.id)
        let volume = try Self.dataVolume(disk, label: label)
        let dest = URL(fileURLWithPath: volume.mountPoint)
        try checkCancelled()

        // Copy everything (except an oversized install.wim, which gets split).
        var done: Int64 = 0
        log("Copying \(files.count) files (\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)))...")
        for file in files {
            try checkCancelled()
            let to = dest.appendingPathComponent(file.relative)
            if file.isDirectory {
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                continue
            }
            if split && file.relative.caseInsensitiveCompare(installImage) == .orderedSame {
                log("Splitting \(installImage) (\(ByteCountFormatter.string(fromByteCount: wimSize, countStyle: .file))) for FAT32...")
                let swm = to.deletingPathExtension().appendingPathExtension("swm")
                let partBytes = UInt64(options.splitPartMiB) * 1024 * 1024
                try Wim.split(file.url, into: swm, partSizeBytes: partBytes, cancelFlag: cancelFlagC) { bytes in
                    self.progress(0.95 * Double(done + min(bytes, file.size)) / Double(max(total, 1)))
                }
            } else {
                try copyFile(file.url, to) { bytes in
                    self.progress(0.95 * Double(done + bytes) / Double(max(total, 1)))
                }
            }
            done += file.size
            progress(0.95 * Double(done) / Double(max(total, 1)))
        }

        if let unattend = options.unattend {
            try customize(dest: dest, installSrc: installSrc, info: info, unattend: unattend)
        }

        if options.scheme == .mbr {
            log("Writing BIOS boot code (Windows 7 MBR + FAT32 bootmgr PBR)...")
            sync()
            try diskutil("unmountDisk", disk.id)
            let fd = try openDevice(disk.rawPath)
            let r = mssys_write_bios_boot(fd, UInt32(disk.blockSize), UInt64(volume.offset))
            fsync(fd)
            close(fd)
            guard r == 0 else { throw MuffinError("Could not write boot records (ms-sys error \(r))") }
            _ = try? diskutil("mountDisk", disk.id)
        }
        sync()
        log("Eject the drive before unplugging it.")
    }

    /// Rufus' ApplyWindowsCustomization(), minus the bits that need a Windows host.
    func customize(dest: URL, installSrc: URL, info: ImageInfo, unattend base: Unattend) throws {
        var unattend = base
        let fm = FileManager.default
        let sources = dest.appendingPathComponent("sources")
        if info.efiArchs.contains("aa64") && !info.efiArchs.contains("x64") { unattend.arch = .arm64 }
        else if info.efiArchs == ["ia32"] { unattend.arch = .x86 }

        if unattend.options.contains(.bypassSecureBootTPMRAM) {
            // Allow in-place upgrades without TPM/SB: empty appraiserres.dll placeholder.
            let appraiser = sources.appendingPathComponent("appraiserres.dll")
            if fm.fileExists(atPath: appraiser.path) {
                let backup = sources.appendingPathComponent("appraiserres.bak")
                try? fm.removeItem(at: backup)
                try fm.moveItem(at: appraiser, to: backup)
                fm.createFile(atPath: appraiser.path, contents: Data())
                log("Created empty sources/appraiserres.dll placeholder")
            }
            // Windows 11 24H2+: setup.exe wrapper that sets the bypass keys before running setup.dll.
            let build = (try? Wim.property(at: installSrc, index: 1, name: "WINDOWS/VERSION/BUILD")).flatMap { Int($0) } ?? 0
            let setup = dest.appendingPathComponent("setup.exe")
            if build >= 26000, let data = fm.contents(atPath: setup.path) {
                let machine = Self.peMachine(data)
                let resource = machine == 0x8664 ? "setup_x64" : machine == 0xAA64 ? "setup_arm64" : nil
                if let resource, let wrapper = Self.resource(resource) {
                    let setupDll = dest.appendingPathComponent("setup.dll")
                    try? fm.removeItem(at: setupDll)
                    try fm.moveItem(at: setup, to: setupDll)
                    try fm.copyItem(at: wrapper, to: setup)
                    log("Added setup.exe bypass wrapper (build \(build))")
                }
            }
        }

        let bootWim = sources.appendingPathComponent("boot.wim")
        let bootIndex: Int
        if unattend.options.needsWinPE {
            let count = (try? Wim.imageCount(at: bootWim)) ?? 1
            bootIndex = count >= 2 ? 2 : 1
            if count < 2 { log("WARNING: boot.wim has no setup image at index 2 - unofficial ISO?") }
        } else {
            bootIndex = 2
        }

        if unattend.options.contains(.silentInstall) {
            unattend.uiLanguage = (try? Wim.property(at: bootWim, index: bootIndex, name: "WINDOWS/LANGUAGES/DEFAULT")) ?? "en-US"
        }

        let xml = unattend.xml()
        if unattend.options.needsWinPE {
            // windowsPE pass: answer file must be at the root of boot.wim's setup image.
            let tmp = fm.temporaryDirectory.appendingPathComponent("muffin-\(UUID().uuidString).xml")
            try xml.write(to: tmp, atomically: true, encoding: .utf8)
            defer { try? fm.removeItem(at: tmp) }
            log("Adding Autounattend.xml to boot.wim...")
            try Wim.addFile(to: bootWim, index: bootIndex, source: tmp, destInWim: "/Autounattend.xml")
            log("Added Autounattend.xml to sources/boot.wim (index \(bootIndex))")
        } else {
            // Without a windowsPE pass, Setup only picks it up from $OEM$ (Rufus #1981).
            let panther = sources.appendingPathComponent("$OEM$/$$/Panther")
            try fm.createDirectory(at: panther, withIntermediateDirectories: true)
            try xml.write(to: panther.appendingPathComponent("unattend.xml"), atomically: false, encoding: .utf8)
            log("Created sources/$OEM$/$$/Panther/unattend.xml")
        }
    }

    // MARK: Helpers

    struct Entry { let url: URL; let relative: String; let size: Int64; let isDirectory: Bool }

    static func listFiles(_ root: URL) throws -> [Entry] {
        let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys) else { return [] }
        let base = root.standardizedFileURL.path
        return e.compactMap { item in
            guard let url = item as? URL, let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
            let rel = String(url.standardizedFileURL.path.dropFirst(base.count + 1))
            return Entry(url: url, relative: rel, size: Int64(v.fileSize ?? 0), isDirectory: v.isDirectory ?? false)
        }
    }

    func copyFile(_ from: URL, _ to: URL, progress: (Int64) -> Void) throws {
        FileManager.default.createFile(atPath: to.path, contents: nil)
        let input = try FileHandle(forReadingFrom: from)
        let output = try FileHandle(forWritingTo: to)
        defer { try? input.close(); try? output.close() }
        var copied: Int64 = 0
        while let data = try input.read(upToCount: 8 * 1024 * 1024), !data.isEmpty {
            try checkCancelled()
            try output.write(contentsOf: data)
            copied += Int64(data.count)
            progress(copied)
        }
    }

    static func fileSize(_ url: URL) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
    }

    /// FAT volume labels: up to 11 chars, upper case, no special characters.
    public static func fatLabel(_ s: String) -> String {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        let cleaned = String(s.uppercased().map { allowed.contains($0) ? $0 : "_" }.prefix(11))
        return cleaned.isEmpty ? "MUFFIN" : cleaned
    }

    /// ExFAT volume labels: up to 11 UTF-16 chars, no control chars or `/ \ : * ? " < > |`, non-empty for diskutil.
    public static func exfatLabel(_ s: String) -> String {
        let forbidden = Set("/\\:*?\"<>|")
        let cleaned = String(s.map { c in
            (c.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) || forbidden.contains(c)) ? "_" : c
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleaned.prefix(11)).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? "MUFFIN" : prefix
    }

    /// NTFS volume labels: up to 32 chars, no control chars, non-empty.
    public static func ntfsLabel(_ s: String) -> String {
        let cleaned = String(s.filter { !$0.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = String(cleaned.prefix(32)).trimmingCharacters(in: .whitespacesAndNewlines)
        return prefix.isEmpty ? "MUFFIN" : prefix
    }

    struct Volume { let id: String; let mountPoint: String; let offset: Int64 }

    static func dataVolume(_ disk: Disk, label: String) throws -> Volume {
        let list = try diskutilPlist("list", "-plist", disk.id)
        let parts = ((list["AllDisksAndPartitions"] as? [[String: Any]])?.first?["Partitions"] as? [[String: Any]]) ?? []
        guard let part = parts.last(where: { ($0["VolumeName"] as? String) == label }) ?? parts.last,
              let id = part["DeviceIdentifier"] as? String else { throw MuffinError("No partition found on \(disk.id) after formatting") }
        var info = try diskutilPlist("info", "-plist", id)
        if info["MountPoint"] as? String == nil || (info["MountPoint"] as? String)?.isEmpty == true {
            try diskutil("mount", id)
            info = try diskutilPlist("info", "-plist", id)
        }
        guard let mount = info["MountPoint"] as? String, !mount.isEmpty else { throw MuffinError("Could not mount \(id)") }
        let offset = (info["PartitionMapPartitionOffset"] as? NSNumber)?.int64Value ?? 0
        return Volume(id: id, mountPoint: mount, offset: offset)
    }

    /// Embedded resource; inside MUFFIN.app the SwiftPM bundle lives in Contents/Resources.
    static func resource(_ name: String, _ ext: String = "exe") -> URL? {
        let inApp = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Muffin_MuffinCore.bundle")) }
        return (inApp ?? Bundle.module).url(forResource: name, withExtension: ext, subdirectory: "Resources")
    }

    /// PE/COFF machine type (0x8664 = x64, 0xAA64 = ARM64), 0 if not a PE file.
    static func peMachine(_ data: Data) -> UInt16 {
        guard data.count > 0x40, data[0] == 0x4D, data[1] == 0x5A else { return 0 }
        let pe = Int(data[0x3C]) | Int(data[0x3D]) << 8 | Int(data[0x3E]) << 16 | Int(data[0x3F]) << 24
        guard pe + 6 <= data.count, data[pe] == 0x50, data[pe + 1] == 0x45 else { return 0 }
        return UInt16(data[pe + 4]) | UInt16(data[pe + 5]) << 8
    }

    func openDevice(_ path: String, flags: Int32 = O_RDWR) throws -> Int32 {
        try Self.openDevice(path, flags: flags, log: log)
    }

    /// Open a device; if we lack permission, ask via the macOS admin prompt.
    static func openDevice(_ path: String, flags: Int32, log: (String) -> Void) throws -> Int32 {
        var fd = open(path, flags)
        if fd < 0 && (errno == EACCES || errno == EPERM) {
            log("Requesting administrator access to \(path)...")
            fd = muffin_authopen(path, flags)
        }
        guard fd >= 0 else { throw MuffinError("Cannot open \(path) (permission denied or cancelled)") }
        return fd
    }

    // MARK: Non bootable format / save drive (Rufus "Non bootable" and the save-to-image button)

    public enum FileSystem: String, CaseIterable, Sendable {
        case fat32 = "FAT32", exfat = "ExFAT", ntfs = "NTFS"
        var diskutilName: String {
            switch self {
            case .fat32: return "FAT32"
            case .exfat: return "ExFAT"
            case .ntfs: return "FAT32"
            }
        }
    }

    public static func format(_ target: String, fileSystem: FileSystem, label: String, scheme: WriteOptions.Scheme,
                              clusterSize: Int = 0, quickFormat: Bool = true, badBlocksPasses: Int = 0,
                              allowVirtual: Bool = false, cancelled: () -> Bool = { false },
                              log: (String) -> Void = { print($0) }, progress: (Double) -> Void = { _ in }) throws {
        let disk = try Disk.validateTarget(target, allowVirtual: allowVirtual)
        if badBlocksPasses > 0 {
            let bad = try DiskCheck.checkBadBlocks(disk.id, passes: badBlocksPasses, allowVirtual: allowVirtual,
                                                   cancelled: cancelled, log: log, progress: progress)
            guard bad == 0 else {
                throw MuffinError("Bad blocks check failed: \(bad) bad sector(s) found on \(disk.id)")
            }
        }
        if !quickFormat {
            try DiskCheck.zeroDevice(disk, cancelled: cancelled, log: log, progress: progress)
        }
        let name: String
        switch fileSystem {
        case .fat32: name = fatLabel(label)
        case .exfat: name = exfatLabel(label)
        case .ntfs:  name = ntfsLabel(label)
        }
        log("Formatting \(disk.label) as \(fileSystem.rawValue) '\(name)' (\(scheme.rawValue.uppercased()))...")
        try diskutil("unmountDisk", "force", disk.id)
        let schemeName = scheme == .gpt ? "GPT" : "MBR"
        if fileSystem == .ntfs {
            let placeholder = disk.size < 64 * 1024 * 1024 ? "ExFAT" : "FAT32"
            try diskutil("eraseDisk", placeholder, "MUFFIN", schemeName, disk.id)
            let parts = try partitions(disk)
            let targetPart = (scheme == .gpt ? parts.first(where: { $0.content != "EFI" }) : parts.first) ?? parts.last
            guard let main = targetPart else {
                throw MuffinError("No data partition found on \(disk.id) after partitioning")
            }
            try diskutil("unmountDisk", "force", disk.id)
            let fd = try openDevice(disk.rawPath, flags: O_RDWR, log: log)
            defer { close(fd) }
            let blockSize = max(disk.blockSize, 512)
            guard cntfs_mkntfs(fd, UInt64(main.offset), UInt64(main.size), UInt32(blockSize),
                               UInt32(max(clusterSize, 0)), name, UInt64(main.offset / Int64(blockSize))) == 0 else {
                throw MuffinError("mkntfs failed")
            }
            if scheme == .mbr {
                try setMBRPartitionType(fd, blockSize: blockSize, index: 0, type: 0x07)
            }
            fsync(fd)
            _ = try? diskutil("mountDisk", disk.id)
        } else {
            try diskutil("eraseDisk", fileSystem.diskutilName, name, schemeName, disk.id)
        }
        progress(1)
        log("Done.")
    }

    /// Copy the whole drive to a raw image file.
    public static func saveImage(_ target: String, to url: URL, allowVirtual: Bool = false, cancelled: () -> Bool = { false },
                                 log: (String) -> Void = { print($0) }, progress: (Double) -> Void = { _ in }) throws {
        let disk = try Disk.validateTarget(target, allowVirtual: allowVirtual)
        try diskutil("unmountDisk", disk.id)
        defer { _ = try? diskutil("mountDisk", disk.id) }
        let fd = try openDevice(disk.rawPath, flags: O_RDONLY, log: log)
        defer { close(fd) }
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let out = try FileHandle(forWritingTo: url)
        defer { try? out.close() }
        log("Saving \(disk.label) to \(url.lastPathComponent)...")
        var buffer = [UInt8](repeating: 0, count: 4 * 1024 * 1024)
        var done: Int64 = 0
        while done < disk.size {
            if cancelled() { throw MuffinError("Cancelled") }
            let want = Int(min(Int64(buffer.count), disk.size - done))
            let n = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, want, off_t(done)) }
            guard n > 0 else { throw MuffinError("Read error at offset \(done)") }
            try out.write(contentsOf: Data(buffer[0..<n]))
            done += Int64(n)
            progress(Double(done) / Double(disk.size))
        }
        log("Saved \(done) bytes.")
    }
}
