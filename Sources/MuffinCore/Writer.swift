import CMuffin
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
        switch options.mode {
        case .dd: try writeRaw(disk)
        case .windows: try options.windowsFileSystem == .ntfs ? writeWindowsNTFS(disk) : writeWindows(disk)
        }
        progress(1)
        log("Done.")
    }

    // MARK: DD mode

    func writeRaw(_ disk: Disk) throws {
        let size = try FileManager.default.attributesOfItem(atPath: image.path)[.size] as? Int64 ?? 0
        guard size <= disk.size else { throw MuffinError("Image (\(size) bytes) is larger than the disk (\(disk.size) bytes)") }
        try diskutil("unmountDisk", "force", disk.id)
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
        guard let installImage = info.installImage, let installSrc = mounted.find(installImage) else {
            throw MuffinError("\(image.lastPathComponent) is not a Windows installation image")
        }
        let wimSize = Self.fileSize(installSrc)
        let split = wimSize >= options.splitAbove
        let wimlib = split || options.unattend != nil ? try wimlibImagex() : ""

        log("Formatting \(disk.id) as FAT32 '\(label)' (\(options.scheme.rawValue.uppercased()))...")
        try diskutil("unmountDisk", "force", disk.id)
        try diskutil("eraseDisk", "FAT32", label, options.scheme == .gpt ? "GPT" : "MBR", disk.id)
        let volume = try Self.dataVolume(disk, label: label)
        let dest = URL(fileURLWithPath: volume.mountPoint)
        try checkCancelled()

        // Copy everything (except an oversized install.wim, which gets split).
        let files = try Self.listFiles(mounted.root)
        let total = files.reduce(Int64(0)) { $0 + $1.size }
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
                try splitWim(wimlib, file.url, into: swm) { bytes in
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
            try customize(dest: dest, installSrc: installSrc, wimlib: wimlib, info: info, unattend: unattend)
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
    func customize(dest: URL, installSrc: URL, wimlib: String, info: ImageInfo, unattend base: Unattend) throws {
        var unattend = base
        let fm = FileManager.default
        let sources = dest.appendingPathComponent("sources")
        if info.efiArchs.contains("aa64") && !info.efiArchs.contains("x64") { unattend.arch = .arm64 }
        else if info.efiArchs == ["ia32"] { unattend.arch = .x86 }

        if unattend.options.needsWinPE {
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
            let build = (try? Self.wimField(wimlib, installSrc, index: "1", field: "Build")).flatMap { Int($0) } ?? 0
            let setup = dest.appendingPathComponent("setup.exe")
            if build >= 26000, let data = fm.contents(atPath: setup.path) {
                let machine = Self.peMachine(data)
                let resource = machine == 0x8664 ? "setup_x64" : machine == 0xAA64 ? "setup_arm64" : nil
                if let resource, let wrapper = Self.resource(resource) {
                    try fm.moveItem(at: setup, to: dest.appendingPathComponent("setup.dll"))
                    try fm.copyItem(at: wrapper, to: setup)
                    log("Added setup.exe bypass wrapper (build \(build))")
                }
            }
        }

        if unattend.options.contains(.silentInstall) {
            let bootWim = sources.appendingPathComponent("boot.wim")
            unattend.uiLanguage = (try? Self.wimField(wimlib, bootWim, index: "2", field: "Default Language")) ?? "en-US"
        }

        let xml = unattend.xml()
        if unattend.options.needsWinPE {
            // windowsPE pass: answer file must be at the root of boot.wim's setup image.
            let tmp = fm.temporaryDirectory.appendingPathComponent("muffin-\(UUID().uuidString).xml")
            try xml.write(to: tmp, atomically: true, encoding: .utf8)
            defer { try? fm.removeItem(at: tmp) }
            let bootWim = sources.appendingPathComponent("boot.wim")
            let count = (try? Self.wimField(wimlib, bootWim, index: nil, field: "Image Count")).flatMap { Int($0) } ?? 1
            let index = count >= 2 ? "2" : "1"
            if count < 2 { log("WARNING: boot.wim has no setup image at index 2 - unofficial ISO?") }
            log("Adding Autounattend.xml to boot.wim...")
            try sh(wimlib, ["update", bootWim.path, index, "--command=add '\(tmp.path)' '/Autounattend.xml'"])
            log("Added Autounattend.xml to sources/boot.wim (index \(index))")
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

    /// `wimlib-imagex split`, reporting progress from the size of the .swm parts written so far.
    func splitWim(_ wimlib: String, _ wim: URL, into swm: URL, progress: (Int64) -> Void) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: wimlib)
        process.arguments = ["split", wim.path, swm.path, String(options.splitPartMiB)]
        let err = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = err
        try process.run()
        let dir = swm.deletingLastPathComponent(), stem = swm.deletingPathExtension().lastPathComponent
        while process.isRunning {
            if cancelled { process.terminate(); process.waitUntilExit(); throw MuffinError("Cancelled") }
            let parts = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let written = parts.filter { $0.hasPrefix(stem) && $0.lowercased().hasSuffix(".swm") }
                .reduce(Int64(0)) { $0 + Self.fileSize(dir.appendingPathComponent($1)) }
            progress(written)
            Thread.sleep(forTimeInterval: 0.5)
        }
        guard process.terminationStatus == 0 else {
            throw MuffinError("wimlib-imagex split failed: \(String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))")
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

    /// Read a field from `wimlib-imagex info` (e.g. "Build", "Default Language", "Image Count").
    static func wimField(_ wimlib: String, _ wim: URL, index: String?, field: String) throws -> String? {
        let out = try sh(wimlib, ["info", wim.path] + (index.map { [$0] } ?? []))
        for line in out.split(separator: "\n") {
            let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == field { return parts[1] }
        }
        return nil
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
        case fat32 = "FAT32", exfat = "ExFAT"
        var diskutilName: String { self == .fat32 ? "FAT32" : "ExFAT" }
    }

    public static func format(_ target: String, fileSystem: FileSystem, label: String, scheme: WriteOptions.Scheme,
                              allowVirtual: Bool = false, log: (String) -> Void = { print($0) }) throws {
        let disk = try Disk.validateTarget(target, allowVirtual: allowVirtual)
        let name = fileSystem == .fat32 ? fatLabel(label) : String(label.prefix(15))
        log("Formatting \(disk.label) as \(fileSystem.rawValue) '\(name)' (\(scheme.rawValue.uppercased()))...")
        try diskutil("unmountDisk", "force", disk.id)
        try diskutil("eraseDisk", fileSystem.diskutilName, name, scheme == .gpt ? "GPT" : "MBR", disk.id)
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
