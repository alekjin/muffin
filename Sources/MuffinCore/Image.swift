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
        let result: [String: Any]
        do {
            result = try plist("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noverify", "-noautoopen",
                                                    "-plist", "-mountroot", dir.path, image.path])
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        let entities = (result["system-entities"] as? [[String: Any]]) ?? []
        guard let device = entities.first.flatMap({ $0["dev-entry"] as? String }) else {
            try? FileManager.default.removeItem(at: dir)
            throw MuffinError("hdiutil did not attach \(image.lastPathComponent)")
        }
        self.device = device
        guard let mount = entities.compactMap({ $0["mount-point"] as? String }).first else {
            _ = try? sh("/usr/bin/hdiutil", ["detach", device, "-force"])
            try? FileManager.default.removeItem(at: dir)
            throw MuffinError("\(image.lastPathComponent) has no mountable file system (not an ISO?)")
        }
        root = URL(fileURLWithPath: mount)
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
    case windows   // format FAT32 + copy files (Rufus "ISO mode" for Windows)
    case dd        // raw sector copy (Rufus "DD mode")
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

    public var recommendedMode: WriteMode { isWindows ? .windows : .dd }
    public var needsWimSplit: Bool { largestFile >= fat32MaxFile }

    public var summary: String {
        var s = "\(url.lastPathComponent): \(ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal))"
        if let compressedFormat { s += ", \(compressedFormat.rawValue)-compressed image" }
        if let volumeLabel { s += ", label '\(volumeLabel)'" }
        s += isWindows ? ", Windows installer" : (isHybrid ? ", bootable hybrid image" : ", generic image")
        if !efiArchs.isEmpty { s += ", UEFI (\(efiArchs.joined(separator: ", ")))" }
        if hasBootmgr { s += ", BIOS (bootmgr)" }
        if needsWimSplit { s += ", >4GB file (FAT32 splits it, NTFS doesn't need to)" }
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
        let label = (try? mounted.root.resourceValues(forKeys: [.volumeNameKey]).volumeName) ?? mounted.root.lastPathComponent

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
        if let e = FileManager.default.enumerator(at: mounted.root, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e {
                largest = max(largest, Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0))
            }
        }
        return ImageInfo(url: url, size: size, volumeLabel: label,
                         isWindows: install != nil && (bootmgr || !efiArchs.isEmpty), hasBootmgr: bootmgr,
                         efiArchs: efiArchs, installImage: install.map { mounted.find($0)!.path.replacingOccurrences(of: mounted.root.path + "/", with: "") },
                         largestFile: largest, isHybrid: isHybrid, compressedFormat: nil)
    }

    /// Volume ID from the ISO9660 primary volume descriptor (sector 16), for images hdiutil can't mount
    /// (GPT hybrids like Ubuntu's).
    static func iso9660Label(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: 0x8000)) != nil, let d = try? h.read(upToCount: 72), d.count == 72,
              d[0] == 1, d[1...5].elementsEqual("CD001".utf8) else { return nil }
        let label = String(decoding: d[40..<72], as: UTF8.self).trimmingCharacters(in: .whitespaces)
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
