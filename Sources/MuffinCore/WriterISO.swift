import CMuffin
import Foundation

/// Rufus' "ISO Image mode" for Linux and other non-Windows ISOs: FAT32 + the ISO's files, with the
/// boot configuration patched for the new volume label, optional persistence (ext3 partition) and,
/// for MBR, the BIOS boot loader the ISO uses (Syslinux or GRUB 2), as Rufus installs them.
/// UEFI boot needs nothing extra: firmware starts /EFI/BOOT/BOOT*.EFI from the FAT32 volume.
extension Writer {
    /// BIOS boot loaders MUFFIN ships (Rufus' embedded ones). Syslinux 5+ and GRUB need an exact
    /// version match with the ISO's modules; Rufus downloads other versions, MUFFIN doesn't.
    static let embeddedSyslinuxV6 = (version: "6.04", extra: "/pre1")
    static let embeddedGrub = "2.16"

    enum BIOSLoader: Equatable { case syslinux(v4: Bool), grub }

    static func biosLoader(_ info: ImageInfo) throws -> BIOSLoader? {
        let advice = "Choose GPT (UEFI) or DD Image mode instead."
        if let v = info.syslinuxVersion {
            if (Int(v.split(separator: ".").first ?? "") ?? 0) < 5 { return .syslinux(v4: true) }
            if v == embeddedSyslinuxV6.version && info.syslinuxExtra == embeddedSyslinuxV6.extra { return .syslinux(v4: false) }
            throw MuffinError("BIOS boot of this image needs Syslinux \(v)\(info.syslinuxExtra); MUFFIN includes 4.07 and "
                              + "\(embeddedSyslinuxV6.version)\(embeddedSyslinuxV6.extra). \(advice)")
        }
        if let g = info.grubVersion {
            if g == embeddedGrub { return .grub }
            throw MuffinError("BIOS boot of this image needs GRUB \(g); MUFFIN includes GRUB \(embeddedGrub). \(advice)")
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
        var ldlinux: (sys: Data, bss: Data)? = nil
        if case .syslinux(let v4) = bios {
            guard let sys = Self.resource(v4 ? "ldlinux_v4" : "ldlinux_v6", "sys").flatMap({ FileManager.default.contents(atPath: $0.path) }),
                  let bss = Self.resource(v4 ? "ldlinux_v4" : "ldlinux_v6", "bss").flatMap({ FileManager.default.contents(atPath: $0.path) }) else {
                throw MuffinError("Syslinux resources missing")
            }
            var adv = [UInt8](repeating: 0, count: 1024)
            muffin_syslinux_adv(&adv)
            try (sys + Data(adv)).write(to: dest.appendingPathComponent("ldlinux.sys"))
            ldlinux = (sys, bss)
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
        case .syslinux(let v4):
            log("Installing Syslinux \(v4 ? "4.07" : "6.04")...")
            let r = ldlinux!.sys.withUnsafeBytes { sys in
                ldlinux!.bss.withUnsafeBytes { bss in
                    muffin_syslinux_install(fd, UInt32(blockSize), UInt64(volume.offset),
                                            sys.bindMemory(to: UInt8.self).baseAddress, UInt32(sys.count),
                                            bss.bindMemory(to: UInt8.self).baseAddress, UInt32(bss.count),
                                            "/" + (info.syslinuxDir ?? ""))
                }
            }
            guard r == 0 else { throw MuffinError("Could not install Syslinux (error \(r))") }
        case .grub:
            log("Writing BIOS boot code (GRUB \(Self.embeddedGrub))...")
            guard let core = Self.resource("grub2-core", "img").flatMap({ FileManager.default.contents(atPath: $0.path) }) else {
                throw MuffinError("GRUB core.img resource missing")
            }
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
