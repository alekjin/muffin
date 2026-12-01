import Foundation

/// An ISO attached read-only with hdiutil. Detached on `detach()` or deinit.
public final class MountedImage {
    public let root: URL
    private let device: String
    private let mountRoot: URL?
    private var attached = true

    public init(_ image: URL) throws {
        // Already attached (e.g. double-clicked in Finder): reuse it and leave it attached.
        if let existing = Self.existingMount(of: image) {
            root = existing
            device = ""
            mountRoot = nil
            attached = false
            return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        mountRoot = dir
        do {
            (device, root) = try Self.attach(image, mountRoot: dir)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    private static func attach(_ image: URL, mountRoot dir: URL) throws -> (device: String, root: URL) {
        do {
            let result = try plist("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noverify", "-noautoopen",
                                                        "-plist", "-mountroot", dir.path, image.path])
            let entities = (result["system-entities"] as? [[String: Any]]) ?? []
            guard let device = entities.first.flatMap({ $0["dev-entry"] as? String }) else {
                throw MuffinError("hdiutil did not attach \(image.lastPathComponent)")
            }
            guard let mount = entities.compactMap({ $0["mount-point"] as? String }).first else {
                _ = try? sh("/usr/bin/hdiutil", ["detach", device, "-force"])
                throw MuffinError("\(image.lastPathComponent) has no mountable file system (not an ISO?)")
            }
            return (device, URL(fileURLWithPath: mount))
        } catch {
            // Hybrid ISOs with a GPT or MBR (Ubuntu, Fedora, ...) attach as a partitioned disk that macOS
            // doesn't mount: mount the ISO 9660 file system of the whole device ourselves.
            guard ImageInfo.hasISO9660(image) else { throw error }
            let result = try plist("/usr/bin/hdiutil", ["attach", "-readonly", "-nomount", "-noverify", "-noautoopen", "-plist", image.path])
            let entities = (result["system-entities"] as? [[String: Any]]) ?? []
            guard let device = entities.compactMap({ $0["dev-entry"] as? String }).min(by: { $0.count < $1.count }) else { throw error }
            let mount = dir.appendingPathComponent("iso")
            do {
                try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
                try sh("/sbin/mount_cd9660", ["-o", "rdonly", device, mount.path])
            } catch {
                _ = try? sh("/usr/bin/hdiutil", ["detach", device, "-force"])
                throw error
            }
            return (device, mount)
        }
    }

    static func existingMount(of image: URL) -> URL? {
        guard let info = try? plist("/usr/bin/hdiutil", ["info", "-plist"]) else { return nil }
        let wanted = image.resolvingSymlinksInPath().path
        for img in (info["images"] as? [[String: Any]]) ?? [] {
            guard let path = img["image-path"] as? String,
                  URL(fileURLWithPath: path).resolvingSymlinksInPath().path == wanted else { continue }
            let mounts = ((img["system-entities"] as? [[String: Any]]) ?? []).compactMap { $0["mount-point"] as? String }
            if let m = mounts.first { return URL(fileURLWithPath: m) }
        }
        return nil
    }

    public func detach() {
        guard attached else { return }
        attached = false
        if let mountRoot, root.path.hasPrefix(mountRoot.path) { _ = try? sh("/sbin/umount", ["-f", root.path]) }
        _ = try? sh("/usr/bin/hdiutil", ["detach", device, "-force"])
        if let mountRoot { try? FileManager.default.removeItem(at: mountRoot) }
    }

    deinit { detach() }

    /// Case-insensitive lookup of a relative path ("sources/install.wim").
    public func find(_ relative: String) -> URL? {
        var url = root
        for part in relative.split(separator: "/") {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: url.path),
                  let match = items.first(where: { $0.caseInsensitiveCompare(String(part)) == .orderedSame }) else { return nil }
            url.appendPathComponent(match)
        }
        return url
    }
}

public enum WriteMode: String, Sendable, CaseIterable {
    case windows   // format FAT32/NTFS + copy files (Rufus "ISO mode" for Windows)
    case iso       // format FAT32 + copy files + Linux boot fixes (Rufus "ISO Image mode")
    case dd        // raw sector copy (Rufus "DD Image mode")
}

/// Linux live media that can keep changes on a separate ext3 partition.
public enum Persistence: String, Sendable {
    case casper    // Ubuntu and derivatives: partition "casper-rw", kernel option "persistent"
    case live      // Debian Live: partition "persistence" + persistence.conf, kernel option "persistence"

    public var label: String { self == .casper ? "casper-rw" : "persistence" }
}

public struct ImageInfo: Sendable {
    public let url: URL
    public let size: Int64
    public let volumeLabel: String?
    public let isWindows: Bool
    public let hasBootmgr: Bool
    /// EFI loaders found in /efi/boot, e.g. ["x64", "aa64"]
    public let efiArchs: [String]
    /// "sources/install.wim" or "sources/install.esd"
    public let installImage: String?
    public let largestFile: Int64
    public let isHybrid: Bool      // has an MBR boot signature (isohybrid / disk image)
    public let compressedFormat: CompressedFormat?
    /// ISO 9660 file system (needed for ISO Image mode)
    public var isISO9660 = false
    /// Syslinux/Isolinux used for BIOS boot: version ("6.04", "4.07") plus the extra version
    /// Rufus compares (e.g. "/pre1"), and the directory holding its config ("isolinux").
    public var syslinuxVersion: String? = nil
    public var syslinuxExtra = ""
    public var syslinuxDir: String? = nil
    /// GRUB 2 for BIOS (from boot/grub/i386-pc/normal.mod), e.g. "2.14"
    public var grubVersion: String? = nil
    /// GRUB under /boot/grub2 (openSUSE, Fedora) and Red Hat's grub_debug_is_enabled patch: Rufus' "-nonstandard", "-gdie"
    public var grubNonstandard = false
    public var grubDebugIsEnabled = false
    public var persistence: Persistence? = nil

    public init(url: URL, size: Int64, volumeLabel: String?, isWindows: Bool, hasBootmgr: Bool,
                efiArchs: [String], installImage: String?, largestFile: Int64, isHybrid: Bool,
                compressedFormat: CompressedFormat?) {
        self.url = url
        self.size = size
        self.volumeLabel = volumeLabel
        self.isWindows = isWindows
        self.hasBootmgr = hasBootmgr
        self.efiArchs = efiArchs
        self.installImage = installImage
        self.largestFile = largestFile
        self.isHybrid = isHybrid
        self.compressedFormat = compressedFormat
    }

    /// Rufus offers ISO Image mode for ISOs it knows how to boot from a FAT32 copy.
    public var supportsISOMode: Bool {
        isISO9660 && !isWindows && (!efiArchs.isEmpty || syslinuxVersion != nil || grubVersion != nil)
    }
    /// Hybrid images boot as they are, so DD is the safe default; ISO mode stays one click away.
    public var recommendedMode: WriteMode { isWindows ? .windows : (supportsISOMode && !isHybrid) ? .iso : .dd }
    public var needsWimSplit: Bool { largestFile >= fat32MaxFile }

    public var summary: String {
        var s = "\(url.lastPathComponent): \(ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal))"
        if let compressedFormat { s += ", \(compressedFormat.rawValue)-compressed image" }
        if let volumeLabel { s += ", label '\(volumeLabel)'" }
        s += isWindows ? ", Windows installer" : (isHybrid ? ", bootable hybrid image" : ", generic image")
        if !efiArchs.isEmpty { s += ", UEFI (\(efiArchs.joined(separator: ", ")))" }
        if hasBootmgr { s += ", BIOS (bootmgr)" }
        if let syslinuxVersion { s += ", Syslinux \(syslinuxVersion)\(syslinuxExtra)" }
        if let grubVersion { s += ", GRUB \(grubVersion)" }
        if let persistence { s += ", persistence (\(persistence.rawValue))" }
        if needsWimSplit { s += isWindows ? ", >4GB file (FAT32 splits it, NTFS doesn't need to)" : ", >4GB file" }
        return s
    }

    public static func inspect(_ url: URL) throws -> ImageInfo {
        let resolved = url.resolvingSymlinksInPath()
        let attrs = try FileManager.default.attributesOfItem(atPath: resolved.path)
        guard (attrs[.type] as? FileAttributeType) == .typeRegular else {
            throw MuffinError("\(url.lastPathComponent) is not a regular file")
        }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        if let compressed = CompressedFormat.detect(resolved) {
            return ImageInfo(url: url, size: size, volumeLabel: nil, isWindows: false, hasBootmgr: false, efiArchs: [],
                             installImage: nil, largestFile: 0, isHybrid: false, compressedFormat: compressed)
        }
        let isHybrid = hasMBRSignature(resolved)

        guard let mounted = try? MountedImage(resolved) else {
            // Raw disk images (.img, Raspberry Pi, ...) don't mount as ISO: DD only.
            return ImageInfo(url: url, size: size, volumeLabel: iso9660Label(resolved), isWindows: false, hasBootmgr: false, efiArchs: [],
                             installImage: nil, largestFile: 0, isHybrid: isHybrid, compressedFormat: nil)
        }
        defer { mounted.detach() }
        return inspect(resolved, mounted: mounted)
    }

    static func inspect(_ url: URL, mounted: MountedImage) -> ImageInfo {
        let size = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        let isHybrid = hasMBRSignature(url)
        let pvdLabel = iso9660Label(url)
        let mountedName = (try? mounted.root.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? mounted.root.lastPathComponent
        // Our own cd9660 mount of a hybrid is named after its folder: the PVD has the real label.
        let label = mounted.root.lastPathComponent == "iso" ? (pvdLabel ?? mountedName) : mountedName

        // Same markers as Rufus' check_iso_props(): install image + bootmgr / EFI loader.
        let install = ["sources/install.wim", "sources/install.esd", "sources/install.swm"].first { mounted.find($0) != nil }
        let bootmgr = mounted.find("bootmgr") != nil
        let efiDir = mounted.find("efi/boot")
        let efiArchs = ((try? FileManager.default.contentsOfDirectory(atPath: efiDir?.path ?? "")) ?? [])
            .compactMap { name -> String? in
                let n = name.lowercased()
                guard n.hasPrefix("boot"), n.hasSuffix(".efi") else { return nil }
                return String(n.dropFirst(4).dropLast(4))
            }.sorted()
        var largest: Int64 = 0
        if let e = FileManager.default.enumerator(at: mounted.root, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey]) {
            for case let f as URL in e {
                guard let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]), v.isSymbolicLink != true else { continue }
                largest = max(largest, Int64(v.fileSize ?? 0))
            }
        }
        var info = ImageInfo(url: url, size: size, volumeLabel: label,
                             isWindows: install != nil && (bootmgr || !efiArchs.isEmpty), hasBootmgr: bootmgr,
                             efiArchs: efiArchs, installImage: install.map { mounted.find($0)!.path.replacingOccurrences(of: mounted.root.path + "/", with: "") },
                             largestFile: largest, isHybrid: isHybrid, compressedFormat: nil)
        info.isISO9660 = hasISO9660(url)
        guard !info.isWindows else { return info }

        // Syslinux: config + isolinux.bin/syslinux.bin in the usual places (Rufus' syslinux_cfg[] dirs).
        for dir in ["isolinux", "syslinux", "boot/isolinux", "boot/syslinux", ""] {
            let prefix = dir.isEmpty ? "" : dir + "/"
            guard ["isolinux.cfg", "syslinux.cfg"].contains(where: { mounted.find(prefix + $0) != nil }) else { continue }
            for bin in ["isolinux.bin", "syslinux.bin", "ldlinux.sys", "ldlinux.c32"] {
                if let file = mounted.find(prefix + bin), let data = FileManager.default.contents(atPath: file.path),
                   let v = syslinuxVersion(in: data) {
                    info.syslinuxVersion = v.version
                    info.syslinuxExtra = v.extra
                    info.syslinuxDir = dir
                    break
                }
            }
            if info.syslinuxDir != nil { break }
        }
        for (i, dir) in ["boot/grub/i386-pc", "boot/grub2/i386-pc"].enumerated() {
            guard let normal = mounted.find(dir + "/normal.mod"), let data = FileManager.default.contents(atPath: normal.path) else { continue }
            info.grubVersion = grubVersion(in: data)
            info.grubNonstandard = i > 0
            info.grubDebugIsEnabled = data.range(of: Data("grub_debug_is_enabled".utf8)) != nil
            break
        }
        if mounted.find("casper") != nil { info.persistence = .casper }
        else if mounted.find("live") != nil { info.persistence = .live }
        return info
    }

    /// Rufus' GetSyslinuxVersion(): "ISOLINUX 6.04 6.04-pre1 ..." -> ("6.04", "/pre1").
    static func syslinuxVersion(in data: Data) -> (version: String, extra: String)? {
        let bytes = [UInt8](data)
        let needle = Array("LINUX ".utf8)
        guard bytes.count > 128 else { return nil }
        var i = 64
        while i + needle.count < bytes.count - 64 {
            defer { i += 1 }
            guard bytes[i..<i + needle.count].elementsEqual(needle) else { continue }
            let pre = String(decoding: bytes[i - 3..<i], as: UTF8.self)
            guard pre == "ISO" || pre == "SYS" else { continue }
            var end = i + needle.count
            while end < bytes.count, bytes[end] != 0, bytes[end] != 0x0A, bytes[end] != 0x0D { end += 1 }
            let words = String(decoding: bytes[(i + needle.count)..<end], as: UTF8.self).split(separator: " ").map(String.init)
            guard let first = words.first, first.range(of: #"^\d+\.\d+$"#, options: .regularExpression) != nil else { continue }
            var extra = words.count > 1 ? words[1] : ""
            if extra.hasPrefix(first + "-") { extra = String(extra.dropFirst(first.count + 1)) }
            else if extra.hasPrefix(first) { extra = String(extra.dropFirst(first.count)) }
            extra = String(extra.map { "<>:|*?\\/".contains($0) ? "_" : $0 }).trimmingCharacters(in: CharacterSet(charactersIn: " *"))
            return (first, extra.isEmpty ? "" : "/" + extra)
        }
        return nil
    }

    /// Rufus' GetGrubVersion(): the C string right after "GRUB  version %s".
    static func grubVersion(in data: Data) -> String? {
        for marker in ["GRUB  version %s", "GRUB version %s"] {
            guard let r = data.range(of: Data(marker.utf8)) else { continue }
            var start = r.upperBound + 1                       // skip the format string's NUL
            if start < data.count, data[start] == 0 { start += 1 }
            guard let end = data[start...].firstIndex(of: 0), end > start else { continue }
            let v = String(decoding: data[start..<end], as: UTF8.self)
            return v.first?.isNumber == true ? v : nil
        }
        return nil
    }

    static func hasISO9660(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: 0x8000)) != nil, let d = try? h.read(upToCount: 6), d.count == 6 else { return false }
        return d[0] == 1 && d[1...5].elementsEqual("CD001".utf8)
    }

    /// Volume ID from the ISO9660 primary volume descriptor (sector 16), for images hdiutil can't mount
    /// (GPT hybrids like Ubuntu's).
    static func iso9660Label(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: 0x8000)) != nil, let d = try? h.read(upToCount: 72), d.count == 72,
              d[0] == 1, d[1...5].elementsEqual("CD001".utf8) else { return nil }
        let label = String(decoding: d[40..<72], as: UTF8.self).trimmingCharacters(in: .whitespaces.union(.controlCharacters))
        return label.isEmpty ? nil : label
    }

    static func hasMBRSignature(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 512), d.count == 512 else { return false }
        return d[510] == 0x55 && d[511] == 0xAA
    }
}

/// FAT32 cannot hold files of 4 GiB or more.
public let fat32MaxFile: Int64 = 4 * 1024 * 1024 * 1024
