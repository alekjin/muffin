import CMuffin
import Foundation
@testable import MuffinCore
import XCTest

/// End-to-end tests against throwaway disk images attached as /dev/diskN (never real drives).
final class IntegrationTests: XCTestCase {
    var work: URL!
    var attached: [String] = []

    override func setUpWithError() throws {
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/wimlib-imagex")
            || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/wimlib-imagex"), "needs wimlib")
        work = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for dev in attached { _ = try? sh("/usr/bin/hdiutil", ["detach", dev, "-force"]) }
        try? FileManager.default.removeItem(at: work)
    }

    // MARK: fixtures

    func wimlib(_ args: String...) throws { try sh(try wimlibImagex(), args) }

    /// A Windows-like ISO: bootmgr, EFI loader, 2-image boot.wim, install.wim with random data, setup.exe (x64 PE).
    func makeWindowsISO(installMiB: Int = 24, build: Int = 26100) throws -> URL {
        let root = work.appendingPathComponent("iso")
        let fm = FileManager.default
        for d in ["efi/boot", "sources", "payload1", "payload2", "payload3"] {
            try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        fm.createFile(atPath: root.appendingPathComponent("bootmgr").path, contents: Data("bootmgr".utf8))
        fm.createFile(atPath: root.appendingPathComponent("efi/boot/bootx64.efi").path, contents: Data("efi".utf8))
        fm.createFile(atPath: root.appendingPathComponent("sources/appraiserres.dll").path, contents: Data(repeating: 7, count: 1000))
        let setup = try XCTUnwrap(Bundle.module.url(forResource: "setup_x64", withExtension: "exe", subdirectory: "Resources"))
        try fm.copyItem(at: setup, to: root.appendingPathComponent("setup.exe"))

        let p1 = work.appendingPathComponent("payload1"), p2 = work.appendingPathComponent("payload2")
        try fm.createDirectory(at: p1, withIntermediateDirectories: true)
        try fm.createDirectory(at: p2, withIntermediateDirectories: true)
        fm.createFile(atPath: p1.appendingPathComponent("winpe.txt").path, contents: Data("pe".utf8))
        fm.createFile(atPath: p2.appendingPathComponent("setup.txt").path, contents: Data("setup".utf8))
        var random = Data(count: installMiB * 1024 * 1024)
        random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        try random.write(to: p2.appendingPathComponent("big.bin"))

        let boot = root.appendingPathComponent("sources/boot.wim").path
        try wimlib("capture", p1.path, boot, "Microsoft Windows PE")
        try wimlib("append", p2.path, boot, "Microsoft Windows Setup")
        try wimlib("info", boot, "2", "--image-property", "WINDOWS/LANGUAGES/DEFAULT=ko-KR")
        let install = root.appendingPathComponent("sources/install.wim").path
        try wimlib("capture", p2.path, install, "Windows 11 Pro", "--compress=none")
        try wimlib("info", install, "1", "--image-property", "WINDOWS/VERSION/BUILD=\(build)")

        // Real ISOs hand out read-only files; make the fixture do the same.
        for rel in ["setup.exe", "sources/boot.wim", "sources/appraiserres.dll"] {
            try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: root.appendingPathComponent(rel).path)
        }
        let iso = work.appendingPathComponent("win.iso")
        try sh("/usr/bin/hdiutil", ["makehybrid", "-iso", "-joliet", "-udf", "-default-volume-name", "CCCOMA_X64FRE_EN-US_DV9",
                                    "-o", iso.path, root.path])
        return iso
    }

    /// Blank disk image attached without mounting; returns "diskN".
    func makeTargetDisk(mib: Int) throws -> String {
        let dmg = work.appendingPathComponent("target-\(attached.count).dmg")
        try sh("/usr/bin/hdiutil", ["create", "-size", "\(mib)m", "-layout", "NONE", "-type", "UDIF", dmg.path])
        let out = try sh("/usr/bin/hdiutil", ["attach", "-nomount", "-noverify", dmg.path])
        let dev = try XCTUnwrap(out.split(separator: " ").first.map(String.init))
        attached.append(dev)
        // hdiutil gives the owner read-only device nodes; owner may grant itself write (raw-write steps).
        try sh("/bin/chmod", ["u+w", dev, dev.replacingOccurrences(of: "/dev/disk", with: "/dev/rdisk")])
        return dev.replacingOccurrences(of: "/dev/", with: "")
    }

    func mountPoint(of disk: String) throws -> URL {
        let parts = ((try diskutilPlist("list", "-plist", disk)["AllDisksAndPartitions"] as? [[String: Any]])?.first?["Partitions"] as? [[String: Any]]) ?? []
        let mount = try XCTUnwrap(parts.compactMap { $0["MountPoint"] as? String }.last)
        return URL(fileURLWithPath: mount)
    }

    // MARK: tests

    func testInspectWindowsISO() throws {
        let info = try ImageInfo.inspect(try makeWindowsISO())
        XCTAssertTrue(info.isWindows)
        XCTAssertTrue(info.hasBootmgr)
        XCTAssertEqual(info.efiArchs, ["x64"])
        XCTAssertEqual(info.installImage?.lowercased(), "sources/install.wim")
        XCTAssertEqual(info.recommendedMode, .windows)
    }

    func testReusesAnISOTheUserAlreadyMounted() throws {
        let iso = try makeWindowsISO(installMiB: 1)
        let out = try sh("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noverify", iso.path])
        let dev = try XCTUnwrap(out.split(separator: "\n").first?.split(separator: "\t").first.map { String($0).trimmingCharacters(in: .whitespaces) })
        attached.append(dev)
        XCTAssertTrue(try ImageInfo.inspect(iso).isWindows)
        XCTAssertTrue(try sh("/usr/bin/hdiutil", ["info"]).contains(dev), "the user's mount must stay attached")
    }

    func testWindowsGPTWithSplitAndCustomization() throws {
        let iso = try makeWindowsISO()
        let disk = try makeTargetDisk(mib: 200)
        var options = WriteOptions(mode: .windows)
        options.allowVirtual = true
        options.splitAbove = 1024 * 1024      // force the >4GB code path on a small file
        options.splitPartMiB = 10
        options.unattend = Unattend(options: [.bypassSecureBootTPMRAM, .noOnlineAccount, .setUser, .silentInstall], username: "muffin")
        var values: [Double] = []
        try Writer(image: iso, target: disk, options: options, log: { _ in }, progress: { values.append($0) }).run()
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(values, values.sorted(), "progress must never go backwards")
        XCTAssertGreaterThan(Set(values.map { Int($0 * 100) }).count, 3, "progress should move in steps")

        let vol = try mountPoint(of: disk)
        let fm = FileManager.default
        // Mount path may get a " 1" suffix if another volume has the same name; check the label itself.
        XCTAssertEqual(try diskutilPlist("info", "-plist", vol.path)["VolumeName"] as? String, "CCCOMA_X64F")
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("efi/boot/bootx64.efi").path))
        XCTAssertFalse(fm.fileExists(atPath: vol.appendingPathComponent("sources/install.wim").path))
        let swms = try fm.contentsOfDirectory(atPath: vol.appendingPathComponent("sources").path).filter { $0.hasSuffix(".swm") }
        XCTAssertGreaterThanOrEqual(swms.count, 2, "\(swms)")
        // Split parts must still form a valid WIM.
        try wimlib("verify", vol.appendingPathComponent("sources/install.swm").path, "--ref=\(vol.path)/sources/install*.swm")

        // appraiserres.dll placeholder + setup.exe wrapper (build >= 26000)
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.dll")), 0)
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.bak")), 1000)
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("setup.dll").path))

        // Autounattend.xml injected at the root of boot.wim index 2, with the language from boot.wim
        let out = work.appendingPathComponent("extract")
        try wimlib("extract", vol.appendingPathComponent("sources/boot.wim").path, "2", "/Autounattend.xml", "--dest-dir=\(out.path)")
        let xml = try String(contentsOf: out.appendingPathComponent("Autounattend.xml"), encoding: .utf8)
        XCTAssertTrue(xml.contains("BypassTPMCheck"))
        XCTAssertTrue(xml.contains("<Name>muffin</Name>"))
        XCTAssertTrue(xml.contains("<UILanguage>ko-KR</UILanguage>"))
        _ = try XMLDocument(xmlString: xml)

        let scheme = try diskutilPlist("info", "-plist", disk)["Content"] as? String
        XCTAssertEqual(scheme, "GUID_partition_scheme")
    }

    func testWindowsMBRWritesBiosBootCode() throws {
        let iso = try makeWindowsISO(installMiB: 2)
        let disk = try makeTargetDisk(mib: 200)
        var options = WriteOptions(mode: .windows)
        options.allowVirtual = true
        options.scheme = .mbr
        options.unattend = Unattend(options: [.noOnlineAccount])   // no windowsPE pass -> $OEM$
        try Writer(image: iso, target: disk, options: options, log: { _ in }).run()

        let vol = try mountPoint(of: disk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: vol.appendingPathComponent("sources/install.wim").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vol.appendingPathComponent("sources/$OEM$/$$/Panther/unattend.xml").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: vol.appendingPathComponent("setup.dll").path))

        let partition = try XCTUnwrap(((try diskutilPlist("list", "-plist", disk)["AllDisksAndPartitions"] as? [[String: Any]])?
            .first?["Partitions"] as? [[String: Any]])?.first?["DeviceIdentifier"] as? String)
        let offset = try XCTUnwrap(try diskutilPlist("info", "-plist", partition)["PartitionMapPartitionOffset"] as? Int)
        let fd = open("/dev/r\(disk)", O_RDONLY)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { close(fd) }
        XCTAssertEqual(mssys_check_bios_boot(fd, 512, UInt64(offset)), 1)
    }

    func testWindowsNTFS(scheme: WriteOptions.Scheme) throws {
        let iso = try makeWindowsISO(installMiB: 8)
        let disk = try makeTargetDisk(mib: 200)
        var options = WriteOptions(mode: .windows)
        options.allowVirtual = true
        options.scheme = scheme
        options.windowsFileSystem = .ntfs
        options.unattend = Unattend(options: [.bypassSecureBootTPMRAM, .noOnlineAccount])
        var values: [Double] = []
        try Writer(image: iso, target: disk, options: options, log: { _ in }, progress: { values.append($0) }).run()
        XCTAssertEqual(values.last, 1)
        XCTAssertEqual(values, values.sorted())

        let parts = try Writer.partitions(Disk.info(disk))
        XCTAssertEqual(parts.count, 2)
        // macOS mounts NTFS read-only: enough to check what Windows Setup will see.
        _ = try? diskutil("mount", "readOnly", parts[0].id)
        var info = try diskutilPlist("info", "-plist", parts[0].id)
        for _ in 0..<20 where (info["MountPoint"] as? String ?? "").isEmpty {   // NTFS mounts asynchronously
            Thread.sleep(forTimeInterval: 0.5)
            info = try diskutilPlist("info", "-plist", parts[0].id)
        }
        XCTAssertEqual(info["FilesystemType"] as? String, "ntfs")
        let mount = try XCTUnwrap(info["MountPoint"] as? String)
        XCTAssertFalse(mount.isEmpty, "NTFS volume did not mount")
        let vol = URL(fileURLWithPath: mount)
        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("sources/install.wim").path), "no split on NTFS")
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("efi/boot/bootx64.efi").path))
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.dll")), 0)
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("setup.dll").path))
        try wimlib("verify", vol.appendingPathComponent("sources/install.wim").path)
        let out = work.appendingPathComponent("extract-\(scheme.rawValue)")
        try wimlib("extract", vol.appendingPathComponent("sources/boot.wim").path, "2", "/Autounattend.xml", "--dest-dir=\(out.path)")
        XCTAssertTrue(try String(contentsOf: out.appendingPathComponent("Autounattend.xml"), encoding: .utf8).contains("BypassTPMCheck"))

        // UEFI:NTFS partition holds Rufus' image byte for byte.
        let img = try Data(contentsOf: try XCTUnwrap(Writer.resource("uefi-ntfs", "img")))
        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk)"))
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(parts[1].offset))
        XCTAssertEqual(try h.read(upToCount: img.count), img)

        if scheme == .mbr {
            let fd = open("/dev/r\(disk)", O_RDONLY)
            defer { close(fd) }
            XCTAssertEqual(mssys_check_ntfs_bios_boot(fd, 512, UInt64(parts[0].offset)), 1)
            var mbr = [UInt8](repeating: 0, count: 512)
            XCTAssertEqual(pread(fd, &mbr, 512, 0), 512)
            XCTAssertEqual(mbr[0x1C2], 0x07)
            XCTAssertEqual(mbr[0x1D2], 0xEF)
        }
    }

    func testWindowsNTFSGPT() throws { try testWindowsNTFS(scheme: .gpt) }
    func testWindowsNTFSMBR() throws { try testWindowsNTFS(scheme: .mbr) }

    func testDDWritesExactBytes() throws {
        let img = work.appendingPathComponent("linux.img")
        var data = Data(count: 3 * 1024 * 1024 + 100)   // not sector aligned on purpose
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        data[510] = 0x55; data[511] = 0xAA
        try data.write(to: img)
        XCTAssertEqual(try ImageInfo.inspect(img).recommendedMode, .dd)

        let disk = try makeTargetDisk(mib: 16)
        var options = WriteOptions(mode: .dd)
        options.allowVirtual = true
        try Writer(image: img, target: disk, options: options, log: { _ in }).run()

        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk)"))
        defer { try? h.close() }
        let back = try XCTUnwrap(h.read(upToCount: 4 * 1024 * 1024))
        XCTAssertEqual(back.prefix(data.count), data)
    }

    func testRefusesImageLargerThanDisk() throws {
        let img = work.appendingPathComponent("big.img")
        FileManager.default.createFile(atPath: img.path, contents: nil)
        let h = try FileHandle(forWritingTo: img)
        try h.truncate(atOffset: 20 * 1024 * 1024)
        try h.close()
        let disk = try makeTargetDisk(mib: 8)
        var options = WriteOptions(mode: .dd)
        options.allowVirtual = true
        XCTAssertThrowsError(try Writer(image: img, target: disk, options: options, log: { _ in }).run())
    }

    func testRefusesVirtualTargetByDefault() throws {
        let disk = try makeTargetDisk(mib: 8)
        XCTAssertThrowsError(try Disk.validateTarget(disk, allowVirtual: false))
        XCTAssertNoThrow(try Disk.validateTarget(disk, allowVirtual: true))
    }
}
