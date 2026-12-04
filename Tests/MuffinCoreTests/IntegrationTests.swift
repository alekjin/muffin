import CMuffin
import Compression
import CWim
import Foundation
@testable import MuffinCore
import XCTest

/// End-to-end tests against throwaway disk images attached as /dev/diskN (never real drives).
final class IntegrationTests: XCTestCase {
    var work: URL!
    var attached: [String] = []

    override func setUpWithError() throws {
        work = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-it-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for dev in attached { _ = try? sh("/usr/bin/hdiutil", ["detach", dev, "-force"]) }
        try? FileManager.default.removeItem(at: work)
    }

    // MARK: fixtures

    private func cwimCall(_ body: (UnsafeMutablePointer<CChar>, Int32) -> Int32) throws {
        var err = [CChar](repeating: 0, count: 512)
        let r = err.withUnsafeMutableBufferPointer { body($0.baseAddress!, Int32($0.count)) }
        if r != 0 { throw MuffinError(String(cString: err)) }
    }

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
        let config = p2.appendingPathComponent("Windows/System32/config")
        try fm.createDirectory(at: config, withIntermediateDirectories: true)
        try Hive.addKey(emptyHive(), parent: [], name: "Setup", dwords: []).write(to: config.appendingPathComponent("SYSTEM"))
        var random = Data(count: installMiB * 1024 * 1024)
        random.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        try random.write(to: p2.appendingPathComponent("big.bin"))

        let boot = root.appendingPathComponent("sources/boot.wim").path
        try cwimCall { cwim_capture(p1.path, boot, "Microsoft Windows PE", 0, 0, $0, $1) }
        try cwimCall { cwim_capture(p2.path, boot, "Microsoft Windows Setup", 0, 1, $0, $1) }
        try cwimCall { cwim_set_property(boot, 2, "WINDOWS/LANGUAGES/DEFAULT", "ko-KR", $0, $1) }
        let install = root.appendingPathComponent("sources/install.wim").path
        try cwimCall { cwim_capture(p2.path, install, "Windows 11 Pro", 1, 0, $0, $1) }
        try cwimCall { cwim_set_property(install, 1, "WINDOWS/VERSION/BUILD", "\(build)", $0, $1) }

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
        return try attachRawTarget(dmg)
    }

    /// Sparse blank disk image for large-capacity partitioning tests without allocating multi-GB blocks.
    func makeSparseTargetDisk(size: String) throws -> String {
        let dmg = work.appendingPathComponent("target-\(attached.count).sparseimage")
        try sh("/usr/bin/hdiutil", ["create", "-size", size, "-layout", "NONE", "-type", "SPARSE", dmg.path])
        return try attachRawTarget(dmg)
    }

    private func attachRawTarget(_ dmg: URL) throws -> String {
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

    func assertLabConfig(in bootWim: URL, file: StaticString = #filePath, line: UInt = #line) throws {
        let out = work.appendingPathComponent("hive-\(UUID().uuidString)")
        try cwimCall { cwim_extract_file(bootWim.path, 2, "/Windows/System32/config/SYSTEM", out.path, $0, $1) }
        let r = try HiveReader(Data(contentsOf: out.appendingPathComponent("SYSTEM")))
        let lab = try XCTUnwrap(r.key(["Setup", "LabConfig"]), file: file, line: line)
        for n in Unattend.bypassNames { XCTAssertEqual(r.dword(lab, n), 1, n, file: file, line: line) }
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
        try cwimCall { cwim_verify(vol.appendingPathComponent("sources/install.swm").path, "\(vol.path)/sources/install*.swm", $0, $1) }

        // appraiserres.dll placeholder + setup.exe wrapper (build >= 26000)
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.dll")), 0)
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.bak")), 1000)
        XCTAssertTrue(fm.fileExists(atPath: vol.appendingPathComponent("setup.dll").path))

        // Autounattend.xml injected at the root of boot.wim index 2, with the language from boot.wim
        let out = work.appendingPathComponent("extract")
        try cwimCall { cwim_extract_file(vol.appendingPathComponent("sources/boot.wim").path, 2, "/Autounattend.xml", out.path, $0, $1) }
        let xml = try String(contentsOf: out.appendingPathComponent("Autounattend.xml"), encoding: .utf8)
        XCTAssertFalse(xml.contains("BypassTPMCheck"), "bypass keys go in the SYSTEM hive")
        XCTAssertTrue(xml.contains("<settings pass=\"windowsPE\">"), "silent install still needs windowsPE")
        try assertLabConfig(in: vol.appendingPathComponent("sources/boot.wim"))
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

    func testWindowsNTFS(scheme: WriteOptions.Scheme, diskSize: String? = nil) throws {
        let iso = try makeWindowsISO(installMiB: 8)
        let disk = try diskSize.map { try makeSparseTargetDisk(size: $0) } ?? makeTargetDisk(mib: 200)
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
        // Rufus' layout: NTFS at 1 MiB, UEFI:NTFS (1 MiB image in 33 tracks) at the end, no ESP.
        let ntfsPart = parts[0], uefiPart = parts[1]
        let size = try Disk.info(disk).size
        XCTAssertEqual(ntfsPart.offset, 1024 * 1024)
        XCTAssertEqual(uefiPart.size, 1_064_448)
        XCTAssertEqual(uefiPart.offset, (size - (scheme == .gpt ? 33 * 512 : 0) - 1_064_448) / 32256 * 32256)
        XCTAssertEqual(ntfsPart.size % 4096, 0)
        if scheme == .gpt {
            XCTAssertEqual(parts.map(\.content), ["Microsoft Basic Data", "Microsoft Basic Data"])
        }
        // macOS mounts NTFS read-only: enough to check what Windows Setup will see.
        _ = try? diskutil("mount", "readOnly", ntfsPart.id)
        var info = try diskutilPlist("info", "-plist", ntfsPart.id)
        for _ in 0..<20 where (info["MountPoint"] as? String ?? "").isEmpty {   // NTFS mounts asynchronously
            Thread.sleep(forTimeInterval: 0.5)
            info = try diskutilPlist("info", "-plist", ntfsPart.id)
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
        try cwimCall { cwim_verify(vol.appendingPathComponent("sources/install.wim").path, nil, $0, $1) }
        // Like Rufus: LabConfig in boot.wim's SYSTEM hive, windowsPE pass disabled, answer file in $OEM$.
        try assertLabConfig(in: vol.appendingPathComponent("sources/boot.wim"))
        let xml = try String(contentsOf: vol.appendingPathComponent("sources/$OEM$/$$/Panther/unattend.xml"), encoding: .utf8)
        XCTAssertTrue(xml.contains("<settings pass=\"disabled\">"))
        XCTAssertFalse(xml.contains("<settings pass=\"windowsPE\">"))
        XCTAssertTrue(xml.contains("BypassNRO"))
        XCTAssertFalse(xml.replacingOccurrences(of: "\r\n", with: "").contains("\n"), "CRLF, like Rufus")

        // UEFI:NTFS partition holds Rufus' image. On GPT it is basic data, so macOS mounts it and
        // writes .fseventsd (as with a Rufus drive): compare the boot sector, then the files.
        let img = try Data(contentsOf: try XCTUnwrap(Writer.resource("uefi-ntfs", "img")))
        let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk)"))
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(uefiPart.offset))
        if scheme == .mbr {
            XCTAssertEqual(try h.read(upToCount: img.count), img)
        } else {
            XCTAssertEqual(try h.read(upToCount: 512), img.prefix(512))
            let uefiMount = try XCTUnwrap(try diskutilPlist("info", "-plist", uefiPart.id)["MountPoint"] as? String)
            XCTAssertTrue(fm.fileExists(atPath: uefiMount + "/EFI/Boot/bootx64.efi"))
            XCTAssertTrue(fm.fileExists(atPath: uefiMount + "/EFI/Rufus/ntfs_x64.efi"))
        }

        if scheme == .mbr {
            let fd = open("/dev/r\(disk)", O_RDONLY)
            defer { close(fd) }
            XCTAssertEqual(mssys_check_ntfs_bios_boot(fd, 512, UInt64(ntfsPart.offset)), 1)
            var mbr = [UInt8](repeating: 0, count: 512)
            XCTAssertEqual(pread(fd, &mbr, 512, 0), 512)
            XCTAssertEqual(mbr[0x1C2], 0x07)
            XCTAssertEqual(mbr[0x1D2], 0xEF)
        }
    }

    func testWindowsNTFSGPT() throws { try testWindowsNTFS(scheme: .gpt) }
    func testWindowsNTFSGPTLargeDisk() throws { try testWindowsNTFS(scheme: .gpt, diskSize: "8g") }
    func testWindowsNTFSMBR() throws { try testWindowsNTFS(scheme: .mbr) }

    func testFormatExFATWithEmptyAndLongLabel() throws {
        let disk = try makeTargetDisk(mib: 32)
        try Writer.format(disk, fileSystem: .exfat, label: "", scheme: .gpt, allowVirtual: true, log: { _ in })
        try Writer.format(disk, fileSystem: .exfat, label: "123456789012345", scheme: .mbr, allowVirtual: true, log: { _ in })
        let vol = try mountPoint(of: disk)
        XCTAssertEqual(try diskutilPlist("info", "-plist", vol.path)["VolumeName"] as? String, "12345678901")
    }

    func testSilentOnlyDoesNotInstallBypassWrapper() throws {
        let iso = try makeWindowsISO(installMiB: 2)
        let disk = try makeTargetDisk(mib: 200)
        var options = WriteOptions(mode: .windows)
        options.allowVirtual = true
        options.unattend = Unattend(options: [.silentInstall])
        try Writer(image: iso, target: disk, options: options, log: { _ in }).run()
        let vol = try mountPoint(of: disk)
        XCTAssertFalse(FileManager.default.fileExists(atPath: vol.appendingPathComponent("setup.dll").path))
        XCTAssertEqual(Writer.fileSize(vol.appendingPathComponent("sources/appraiserres.dll")), 1000)
    }

    func testWindowsRefusesOversizedISO() throws {
        let iso = try makeWindowsISO(installMiB: 16)
        let disk = try makeTargetDisk(mib: 8)
        var options = WriteOptions(mode: .windows)
        options.allowVirtual = true
        XCTAssertThrowsError(try Writer(image: iso, target: disk, options: options, log: { _ in }).run())
    }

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

    func testDDWritesCompressedXZAndGZipImages() throws {
        var payload = Data(count: 2 * 1024 * 1024 + 512)
        payload.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        payload[510] = 0x55; payload[511] = 0xAA

        // 1. XZ via Apple Compression
        var dst = [UInt8](repeating: 0, count: payload.count + 4096)
        let xzCount = payload.withUnsafeBytes {
            compression_encode_buffer(&dst, dst.count, $0.bindMemory(to: UInt8.self).baseAddress!,
                                      payload.count, nil, COMPRESSION_LZMA)
        }
        XCTAssertGreaterThan(xzCount, 0)
        let xzURL = work.appendingPathComponent("disk.img.xz")
        try Data(dst.prefix(xzCount)).write(to: xzURL)
        let xzInfo = try ImageInfo.inspect(xzURL)
        XCTAssertEqual(xzInfo.compressedFormat, .xz)
        XCTAssertEqual(xzInfo.recommendedMode, .dd)

        let disk1 = try makeTargetDisk(mib: 8)
        var opt = WriteOptions(mode: .dd)
        opt.allowVirtual = true
        try Writer(image: xzURL, target: disk1, options: opt, log: { _ in }).run()
        let h1 = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk1)"))
        defer { try? h1.close() }
        XCTAssertEqual(try h1.read(upToCount: payload.count), payload)

        // 2. GZIP via /usr/bin/gzip
        let rawURL = work.appendingPathComponent("raw.img")
        try payload.write(to: rawURL)
        try sh("/usr/bin/gzip", ["-k", rawURL.path])
        let gzURL = work.appendingPathComponent("raw.img.gz")
        XCTAssertEqual(try ImageInfo.inspect(gzURL).compressedFormat, .gzip)

        let disk2 = try makeTargetDisk(mib: 8)
        try Writer(image: gzURL, target: disk2, options: opt, log: { _ in }).run()
        let h2 = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk2)"))
        defer { try? h2.close() }
        XCTAssertEqual(try h2.read(upToCount: payload.count), payload)
    }

    func testBadBlocksCheckAndNonBootableNTFSWithClusterSize() throws {
        let disk = try makeTargetDisk(mib: 32)
        var lastP = -1.0
        let bad = try DiskCheck.checkBadBlocks(disk, passes: 1, allowVirtual: true, log: { _ in }, progress: { p in
            XCTAssertGreaterThanOrEqual(p, lastP)
            lastP = p
        })
        XCTAssertEqual(bad, 0)

        try Writer.format(disk, fileSystem: .ntfs, label: "NTFS_TEST", scheme: .mbr,
                          clusterSize: 8192, quickFormat: false, badBlocksPasses: 0,
                          allowVirtual: true, log: { _ in })
        let parts = try Writer.partitions(Disk.info(disk))
        XCTAssertEqual(parts.count, 1)
        _ = try? diskutil("mount", "readOnly", parts[0].id)
        var info = try diskutilPlist("info", "-plist", parts[0].id)
        for _ in 0..<20 where (info["MountPoint"] as? String ?? "").isEmpty {
            Thread.sleep(forTimeInterval: 0.5)
            info = try diskutilPlist("info", "-plist", parts[0].id)
        }
        XCTAssertEqual(info["FilesystemType"] as? String, "ntfs")
        XCTAssertEqual(info["VolumeName"] as? String, "NTFS_TEST")
    }
}
