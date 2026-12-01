import Foundation

public struct Disk: Identifiable, Hashable, Sendable {
    public let id: String          // "disk7"
    public let name: String        // "SanDisk 3.2Gen1"
    public let size: Int64
    public let bus: String         // "USB", "Disk Image", ...
    public let removable: Bool
    public let isInternal: Bool
    public let virtual: Bool
    public let blockSize: Int

    public init(id: String, name: String, size: Int64, bus: String = "USB",
                removable: Bool = true, isInternal: Bool = false, virtual: Bool = false, blockSize: Int = 512) {
        self.id = id
        self.name = name
        self.size = size
        self.bus = bus
        self.removable = removable
        self.isInternal = isInternal
        self.virtual = virtual
        self.blockSize = blockSize
    }

    public var devicePath: String { "/dev/\(id)" }
    public var rawPath: String { "/dev/r\(id)" }
    public var label: String {
        "\(name) [\(ByteCountFormatter.string(fromByteCount: size, countStyle: .decimal))] (\(id), \(bus))"
    }

    /// Build from `diskutil info -plist` output.
    init?(info d: [String: Any]) {
        guard let id = d["DeviceIdentifier"] as? String, let size = (d["Size"] as? NSNumber)?.int64Value else { return nil }
        self.id = id
        self.name = (d["MediaName"] as? String) ?? (d["IORegistryEntryName"] as? String) ?? id
        self.size = size
        self.bus = (d["BusProtocol"] as? String) ?? "?"
        self.removable = (d["RemovableMedia"] as? Bool) ?? (d["Removable"] as? Bool) ?? false
        self.isInternal = (d["Internal"] as? Bool) ?? true
        self.virtual = (d["VirtualOrPhysical"] as? String) == "Virtual"
        self.blockSize = (d["DeviceBlockSize"] as? Int) ?? 512
    }

    public static func info(_ id: String) throws -> Disk {
        guard let disk = Disk(info: try diskutilPlist("info", "-plist", id)) else { throw MuffinError("Cannot read disk \(id)") }
        return disk
    }

    public static func eject(_ id: String) throws {
        try diskutil("eject", id)
    }

    /// Like Rufus, only removable USB media by default; `all` adds external HDDs/SSDs,
    /// `virtual` adds disk images (used by the tests). Internal disks are never listed.
    public static func list(all: Bool = false, virtual: Bool = false) throws -> [Disk] {
        let ids = (try diskutilPlist("list", "-plist")["WholeDisks"] as? [String]) ?? []
        return ids.compactMap { try? info($0) }.filter { $0.isCandidate(all: all, virtual: virtual) }
    }

    func isCandidate(all: Bool, virtual allowVirtual: Bool) -> Bool {
        if isInternal { return false }
        if virtual { return allowVirtual && bus == "Disk Image" }
        return all || removable
    }

    /// Re-read the disk and refuse anything that is not a safe target.
    public static func validateTarget(_ id: String, allowVirtual: Bool) throws -> Disk {
        let base = id.replacingOccurrences(of: "/dev/", with: "").replacingOccurrences(of: "rdisk", with: "disk")
        guard base.range(of: #"^disk\d+$"#, options: .regularExpression) != nil else {
            throw MuffinError("'\(id)' is not a whole disk (expected e.g. disk4)")
        }
        let disk = try info(base)
        guard disk.isCandidate(all: true, virtual: allowVirtual) else {
            throw MuffinError("Refusing to write to \(disk.label): internal or virtual disk")
        }
        return disk
    }
}
