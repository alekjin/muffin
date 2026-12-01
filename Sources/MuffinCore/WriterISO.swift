import CMuffin
import Foundation

/// Rufus' "ISO Image mode" for Linux and other non-Windows ISOs: FAT32 + the ISO's files, with the
/// boot configuration patched for the new volume label, optional persistence (ext3 partition) and,
/// for MBR, the BIOS boot loader the ISO uses (Syslinux or GRUB 2), as Rufus installs them.
/// UEFI boot needs nothing extra: firmware starts /EFI/BOOT/BOOT*.EFI from the FAT32 volume.
extension Writer {
    /// BIOS boot loaders, picked like Rufus picks them: the ISO's GRUB modules or Syslinux .c32 files only
    /// work with the same version of core.img / ldlinux.sys. MUFFIN bundles every version Rufus downloads
    /// (Resources/bootloaders, from Rufus' files server) instead of downloading them.
    enum BIOSLoader: Equatable {
        case syslinux(sys: Data, bss: Data, version: String)
        case grub(core: Data, version: String)
    }

    static var bootloaders: URL? { resource("uefi-ntfs", "img")?.deletingLastPathComponent().appendingPathComponent("bootloaders") }

    /// `dir/file` in the bundled boot loaders, following the server's symbolic links (aliases.txt).
    static func bootloaderFile(_ dir: String, _ file: String) -> Data? {
        guard let root = bootloaders else { return nil }
        var name = dir
        if let aliases = try? String(contentsOf: root.appendingPathComponent("aliases.txt"), encoding: .utf8),
           let target = aliases.split(separator: "\n").map({ $0.split(separator: " ") }).first(where: { $0.first.map(String.init) == dir })?.last {
            name = String(target)
        }
        return FileManager.default.contents(atPath: root.appendingPathComponent(name).appendingPathComponent(file).path)
    }

    /// Rufus' sanitize_label(), for GRUB lookups.
    static func sanitizeLabel(_ s: String) -> String {
        var out = String(s.lowercased().map { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "." ? $0 : "-" })
        while out.contains("--") { out = out.replacingOccurrences(of: "--", with: "-") }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        for r in ["-i386", "-i686", "-amd64", "-x86-64", ".x86-64", "-x64", "-armhf", "-arm64", "-aarch64", "-32-bit", "-64-bit",
                  "-32bit", "-64bit", "-intel", "-cd", "-dvd", "-standard", "-live", "-install", "-server", "-net", "-desktop",
                  "-lts", "-studio", "-baseos", "-kde", "-xfce", "-lxde", "-gnome", "-mate", "-unstable", "-debug", "-release",
                  "-final", "-stream", "-cinnamon", "-cinn", "-leap", "-tumbleweed", "-budgie", "-ws", "-iot", "-ostree", ".iso"] {
            if let range = out.range(of: r) { out.removeSubrange(range) }
        }
        return out
    }

    /// Rufus' GRUB lookup name: version, "-nonstandard" (/boot/grub2), "-gdie", and the ISO label for 2.06.
    static func grubLookup(_ info: ImageInfo) -> String? {
        guard var v = info.grubVersion else { return nil }
        let is206 = v == "2.06"
        if info.grubNonstandard { v += "-nonstandard" }
        if info.grubDebugIsEnabled { v += "-gdie" }
        if is206, let label = ImageInfo.iso9660Label(info.url) ?? info.volumeLabel { v += "-" + label }
        return sanitizeLabel(v)
    }

    static func biosLoader(_ info: ImageInfo) throws -> BIOSLoader? {
        let advice = "Choose GPT (UEFI) or DD Image mode instead."
        if let v = info.syslinuxVersion {
            // Syslinux 4 and older: Rufus uses its own 4.07. 5+: the exact version, else the plain one.
            let dirs = (Int(v.split(separator: ".").first ?? "") ?? 0) < 5
                ? ["syslinux-4.07"] : ["syslinux-\(v)\(info.syslinuxExtra)", "syslinux-\(v)"]
            for dir in dirs {
                if let sys = bootloaderFile(dir, "ldlinux.sys"), let bss = bootloaderFile(dir, "ldlinux.bss") {
                    return .syslinux(sys: sys, bss: bss, version: String(dir.dropFirst(9)))
                }
            }
            throw MuffinError("BIOS boot of this image needs Syslinux \(v)\(info.syslinuxExtra), which MUFFIN doesn't have. \(advice)")
        }
        if let wanted = grubLookup(info) {
            // Like Rufus: cut the version at '-' or '.' from the end until a core.img exists ("2.12-1ubuntu7" -> "2.12").
            var candidate = wanted
            while !candidate.isEmpty {
                if let core = bootloaderFile("grub-\(candidate)", "core.img") { return .grub(core: core, version: candidate) }
                guard let cut = candidate.lastIndex(where: { $0 == "-" || $0 == "." }) else { break }
                candidate = String(candidate[..<cut])
            }
            throw MuffinError("BIOS boot of this image needs GRUB \(info.grubVersion ?? wanted), which MUFFIN doesn't have. \(advice)")
        }
        return nil   // no BIOS loader on the ISO: the drive boots UEFI only
    }

    func writeISO(_ disk: Disk) throws {
        let mounted = try MountedImage(image)
        defer { mounted.detach() }
        let info = ImageInfo.inspect(image, mounted: mounted)
        guard info.supportsISOMode else {
            throw MuffinError("\(image.lastPathComponent) can't be written in ISO Image mode. Use DD Image mode.")
        }
        // Boot configs refer to the ISO 9660 volume ID (Rufus' img_report.label), not the Joliet name.
        let isoLabel = ImageInfo.iso9660Label(image) ?? info.volumeLabel ?? "MUFFIN"
        let label = Self.fatLabel(options.label ?? isoLabel)

        // Everything that can fail is checked before the disk is touched.
        let files = try Self.listFiles(mounted.root)
        let total = files.reduce(Int64(0)) { $0 + $1.size }
        if let big = files.first(where: { $0.size >= fat32MaxFile }) {
            throw MuffinError("\(big.relative) is 4 GB or larger and can't be stored on FAT32. Use DD Image mode.")
        }
        var persistence: Persistence? = nil
        if options.persistenceSize > 0 {
            guard let kind = info.persistence else { throw MuffinError("\(image.lastPathComponent) doesn't support persistence") }
            guard options.persistenceSize >= 64 * 1024 * 1024 else { throw MuffinError("The persistent partition must be at least 64 MB") }
            persistence = kind
        }
        let reserve: Int64 = (options.scheme == .gpt && disk.size >= 1024 * 1024 * 1024 ? 220 : 16) * 1024 * 1024
        guard total + options.persistenceSize <= disk.size - reserve else {
            throw MuffinError("Image contents (\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)))"
                              + (persistence != nil ? " and the persistent partition" : "") + " are too large for \(disk.label)")
        }
        let bios = options.scheme == .mbr ? try Self.biosLoader(info) : nil

        // 1. Partitions: FAT32 for the files, then the persistent one (formatted as ext3 at the end).
        let scheme = options.scheme == .gpt ? "GPT" : "MBR"
        log("Formatting \(disk.id) as FAT32 '\(label)' (\(scheme))...")
        try diskutil("unmountDisk", "force", disk.id)
        // MBR: diskutil may start the first partition at sector 1 or 63, which leaves no room for
        // GRUB's core.img; leading free space moves it to ~1 MB like Rufus' layout.
        func partition(persistentBytes: Int64) throws {
            var layout = options.scheme == .mbr ? ["Free Space", "gap", "1M"] : []
            layout += ["MS-DOS FAT32", label, "R"]
            if persistence != nil { layout += ["MS-DOS FAT32", "PERSIST", "\(persistentBytes / 512 * 512)B"] }
            try sh("/usr/sbin/diskutil", ["partitionDisk", disk.id, "\(layout.count / 3)", scheme] + layout)
        }
        try partition(persistentBytes: options.persistenceSize)
        // On larger GPT disks diskutil takes the EFI partition it adds out of the last partition: ask for that much more.
        if persistence != nil, let got = try Self.partitions(disk).last?.size, got < options.persistenceSize * 95 / 100 {
            try diskutil("unmountDisk", "force", disk.id)
            try partition(persistentBytes: 2 * options.persistenceSize - got)
        }
        let volume = try Self.dataVolume(disk, label: label)
        let dest = URL(fileURLWithPath: volume.mountPoint)
        try checkCancelled()

        // 2. Copy the ISO.
        var done: Int64 = 0
        log("Copying \(files.count) files (\(ByteCountFormatter.string(fromByteCount: total, countStyle: .file)))...")
        for file in files {
            try checkCancelled()
            let to = dest.appendingPathComponent(file.relative)
            if file.isDirectory {
                try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
                continue
            }
            try copyFile(file.url, to) { bytes in self.progress(0.95 * Double(done + bytes) / Double(max(total, 1))) }
            done += file.size
        }

        // 3. Boot configuration: new label, persistence; Syslinux reads syslinux.cfg, not isolinux.cfg.
        try Self.patchConfigs(in: dest, isoLabel: isoLabel, usbLabel: label, persistence: persistence, log: log)
        if case .syslinux = bios, let dir = info.syslinuxDir {
            let cfgDir = dir.isEmpty ? dest : dest.appendingPathComponent(dir)
            let iso = cfgDir.appendingPathComponent("isolinux.cfg"), sys = cfgDir.appendingPathComponent("syslinux.cfg")
            if FileManager.default.fileExists(atPath: iso.path) && !FileManager.default.fileExists(atPath: sys.path) {
                try FileManager.default.copyItem(at: iso, to: sys)
                log("Created \(dir.isEmpty ? "" : dir + "/")syslinux.cfg")
            }
        }
        if case .syslinux(let sys, _, _) = bios {
            var adv = [UInt8](repeating: 0, count: 1024)
            muffin_syslinux_adv(&adv)
            try (sys + Data(adv)).write(to: dest.appendingPathComponent("ldlinux.sys"))
        }
        sync()
        try diskutil("unmountDisk", "force", disk.id)

        // 4. Persistent partition.
        let blockSize = max(disk.blockSize, 512)
        if let persistence {
            let parts = try Self.partitions(disk)
            guard let part = parts.last, part.id != volume.id else { throw MuffinError("Persistent partition not found on \(disk.id)") }
            log("Formatting \(part.id) as ext3 '\(persistence.label)' (persistence)...")
            try Self.formatPartition(disk, part, fileSystem: .ext3, label: persistence.label, clusterSize: 0,
                                     persistenceConf: persistence == .live, log: log)
        }

        // 5. BIOS boot code (MBR only).
        let fd = try openDevice(disk.rawPath)
        var fdOpen = true
        defer { if fdOpen { close(fd) } }
        if options.scheme == .mbr && persistence != nil {
            try Self.setMBRPartitionType(fd, blockSize: blockSize, index: 1, type: 0x83)
        }
        switch bios {
        case .syslinux(let sys, let bss, let version):
            log("Installing Syslinux \(version)...")
            let r = sys.withUnsafeBytes { sysp in
                bss.withUnsafeBytes { bssp in
                    muffin_syslinux_install(fd, UInt32(blockSize), UInt64(volume.offset),
                                            sysp.bindMemory(to: UInt8.self).baseAddress, UInt32(sys.count),
                                            bssp.bindMemory(to: UInt8.self).baseAddress, UInt32(bss.count),
                                            "/" + (info.syslinuxDir ?? ""))
                }
            }
            guard r == 0 else { throw MuffinError("Could not install Syslinux (error \(r))") }
        case .grub(let core, let version):
            log("Writing BIOS boot code (GRUB \(version))...")
            let r = core.withUnsafeBytes {
                muffin_write_grub2(fd, UInt32(blockSize), UInt64(volume.offset), $0.bindMemory(to: UInt8.self).baseAddress, UInt32(core.count))
            }
            guard r == 0 else { throw MuffinError("Could not write GRUB boot code (error \(r))") }
        case nil:
            break
        }
        fsync(fd)
        close(fd)
        fdOpen = false
        _ = try? diskutil("mountDisk", disk.id)
        log("Eject the drive before unplugging it.")
    }

    /// Rufus' fix_config(), for every .cfg/.conf file of the copied ISO.
    static func patchConfigs(in root: URL, isoLabel: String, usbLabel: String, persistence: Persistence?, log: (String) -> Void) throws {
        guard isoLabel != usbLabel || persistence != nil else { return }
        for file in try listFiles(root) where !file.isDirectory && file.size < 1024 * 1024 {
            let ext = file.url.pathExtension.lowercased()
            guard ext == "cfg" || ext == "conf", let data = FileManager.default.contents(atPath: file.url.path),
                  let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1),
                  let patched = patchConfig(text, isoLabel: isoLabel, usbLabel: usbLabel, persistence: persistence) else { continue }
            try patched.write(to: file.url, atomically: false, encoding: .utf8)
            log("Patched \(file.relative)")
        }
    }

    /// One config file. Returns nil when nothing changed.
    static func patchConfig(_ text: String, isoLabel: String, usbLabel: String, persistence: Persistence?) -> String? {
        // Rufus' cfg_token[] lines for labels; "kernel" also for persistence in Syslinux configs.
        let labelTokens: Set<String> = ["options", "append", "linux", "linuxefi", "$linux", "search", "for"]
        let kernelTokens: Set<String> = ["append", "linux", "linuxefi", "kernel"]
        let isoLabels = [isoLabel, isoLabel.replacingOccurrences(of: " ", with: "\\x20")]
        var changed = false
        let lines = text.components(separatedBy: "\n").map { line -> String in
            let token = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).first.map { $0.lowercased() } ?? ""
            var out = line
            if labelTokens.contains(token) && isoLabel != usbLabel {
                for l in isoLabels where out.contains(l) { out = out.replacingOccurrences(of: l, with: usbLabel) }
            }
            if let persistence, kernelTokens.contains(token) {
                let rules: [(String, String)] = persistence == .casper
                    ? [("file=/cdrom/preseed", "persistent file=/cdrom/preseed"), ("boot=casper", "boot=casper persistent"),
                       ("/casper/vmlinuz", "/casper/vmlinuz persistent")]
                    : [("boot=live", "boot=live persistence")]
                let keyword = persistence == .casper ? "persistent" : "persistence"
                let words = out.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if !words.contains(where: { $0 == keyword }),
                   let rule = rules.first(where: { r in words.contains(where: { $0.hasPrefix(r.0) || $0 == r.0 }) }),
                   let range = out.range(of: rule.0) {
                    out.replaceSubrange(range, with: rule.1)
                }
            }
            if out != line { changed = true }
            return out
        }
        return changed ? lines.joined(separator: "\n") : nil
    }
}
