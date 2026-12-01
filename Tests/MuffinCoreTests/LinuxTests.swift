import CMuffin
import Foundation
@testable import MuffinCore
import XCTest

/// e2fsck from e2fsprogs (Homebrew), when installed: verifies what CExt2 writes. Tests skip that check without it.
let e2fsck = ["/opt/homebrew/opt/e2fsprogs/sbin/e2fsck", "/usr/local/opt/e2fsprogs/sbin/e2fsck"]
    .first { FileManager.default.isExecutableFile(atPath: $0) }

/// Non-bootable file systems, FreeDOS and ISO Image mode, on throwaway disk images.
extension IntegrationTests {
    func partitionInfo(_ disk: String, _ index: Int) throws -> (part: Writer.Part, info: [String: Any]) {
        let part = try Writer.partitions(Disk.info(disk))[index]
        return (part, try diskutilPlist("info", "-plist", part.id))
    }

    func assertCleanExt(_ partID: String, label: String, file: StaticString = #filePath, line: UInt = #line) throws {
        _ = try? diskutil("unmount", partID)
        guard let e2fsck else { return }
        let out = try sh(e2fsck, ["-fn", "/dev/\(partID)"])
        XCTAssertTrue(out.contains("clean") || out.contains("files"), out, file: file, line: line)
        let header = try sh(e2fsck.replacingOccurrences(of: "e2fsck", with: "dumpe2fs"), ["-h", "/dev/\(partID)"])
        XCTAssertTrue(header.contains("Filesystem volume name:   \(label)"), header, file: file, line: line)
    }

    func testFormatExt2Ext3Ext4() throws {
        for (fs, scheme) in [(Writer.FileSystem.ext2, WriteOptions.Scheme.mbr), (.ext3, .gpt), (.ext4, .gpt)] {
            let disk = try makeTargetDisk(mib: 96)
            try Writer.format(disk, fileSystem: fs, label: "Linux \(fs.rawValue) volume", scheme: scheme, allowVirtual: true, log: { _ in })
            let (part, _) = try partitionInfo(disk, 0)
            try assertCleanExt(part.id, label: "Linux \(fs.rawValue) volum")   // 16 bytes max
            if let e2fsck, fs == .ext4 {
                let header = try sh(e2fsck.replacingOccurrences(of: "e2fsck", with: "dumpe2fs"), ["-h", "/dev/\(part.id)"])
                XCTAssertTrue(header.contains("extent") && header.contains("has_journal"), header)
            }
            if scheme == .mbr {
                let h = try FileHandle(forReadingFrom: URL(fileURLWithPath: "/dev/r\(disk)"))
                defer { try? h.close() }
                XCTAssertEqual(try h.read(upToCount: 512)?[0x1C2], 0x83)
            }
        }
    }

    func testFormatUDFAndFATClusterSizes() throws {
        let disk = try makeTargetDisk(mib: 300)
        // FAT32 needs 65525+ clusters: 300 MB allows 4 KB, not 8 KB
        XCTAssertThrowsError(try Writer.format(disk, fileSystem: .fat32, label: "x", scheme: .gpt, clusterSize: 8192,
                                               allowVirtual: true, log: { _ in }))
        try Writer.format(disk, fileSystem: .fat32, label: "clusters", scheme: .gpt, clusterSize: 4096, allowVirtual: true, log: { _ in })
        var (_, info) = try partitionInfo(disk, 0)
        XCTAssertEqual(info["VolumeName"] as? String, "CLUSTERS")
        XCTAssertEqual((info["VolumeAllocationBlockSize"] as? NSNumber)?.intValue, 4096)

        try Writer.format(disk, fileSystem: .exfat, label: "Big", scheme: .mbr, clusterSize: 65536, allowVirtual: true, log: { _ in })
        (_, info) = try partitionInfo(disk, 0)
        XCTAssertEqual(info["FilesystemType"] as? String, "exfat")
        XCTAssertEqual((info["VolumeAllocationBlockSize"] as? NSNumber)?.intValue, 65536)

        try Writer.format(disk, fileSystem: .udf, label: "Optical Style", scheme: .gpt, allowVirtual: true, log: { _ in })
        let part = try Writer.partitions(Disk.info(disk))[0]
        _ = try? diskutil("unmount", part.id)
        let mnt = work.appendingPathComponent("udf")
        try FileManager.default.createDirectory(at: mnt, withIntermediateDirectories: true)
        try sh("/sbin/mount", ["-t", "udf", "/dev/\(part.id)", mnt.path])
        defer { _ = try? sh("/sbin/umount", [mnt.path]) }
        XCTAssertTrue(try sh("/sbin/mount", []).contains("/dev/\(part.id) on /private\(mnt.path) (udf") ||
                      (try sh("/sbin/mount", [])).contains("/dev/\(part.id) on \(mnt.path) (udf"))

        XCTAssertThrowsError(try Writer.format(disk, fileSystem: .fat32, label: "x", scheme: .gpt, clusterSize: 65536,
                                               allowVirtual: true, log: { _ in }))
    }

    func testFreeDOS() throws {
        let disk = try makeTargetDisk(mib: 64)
        try Writer.format(disk, fileSystem: .fat32, label: "FreeDOS", scheme: .mbr, freeDOS: true, dosKeyboard: "gr",
                          allowVirtual: true, log: { _ in })
        let root = try mountPoint(of: disk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("LOCALE/KEYB.EXE").path))
        let autoexec = try String(contentsOf: root.appendingPathComponent("AUTOEXEC.BAT"), encoding: .utf8)
        XCTAssertTrue(autoexec.contains("keyb gr,,\\locale\\keyboard.sys\r\n"), autoexec)
        XCTAssertTrue(autoexec.contains("codepage select=858"), autoexec)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("KERNEL.SYS").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("COMMAND.COM").path))
        let part = try Writer.partitions(Disk.info(disk))[0]
        try diskutil("unmountDisk", disk)
        let fd = open("/dev/r\(disk)", O_RDONLY)
        defer { close(fd) }
        XCTAssertEqual(mssys_check_freedos_boot(fd, 512, UInt64(part.offset)), 1)
        XCTAssertThrowsError(try Writer.format(disk, fileSystem: .fat32, label: "x", scheme: .gpt, freeDOS: true,
                                               allowVirtual: true, log: { _ in }))
    }

    // MARK: ISO Image mode

    /// A small Linux live ISO: UEFI loader, GRUB config using the ISO label, casper, optional Syslinux/GRUB BIOS files.
    func makeLinuxISO(label: String = "LINUX_LIVE_2026_12", syslinux: String? = nil, grub: String? = nil) throws -> URL {
        let root = work.appendingPathComponent("linux-\(UUID().uuidString)")
        let fm = FileManager.default
        for d in ["EFI/BOOT", "boot/grub", "casper"] {
            try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        func put(_ rel: String, _ text: String) { fm.createFile(atPath: root.appendingPathComponent(rel).path, contents: Data(text.utf8)) }
        put("EFI/BOOT/BOOTX64.EFI", "efi")
        put("casper/vmlinuz", "kernel")
        put("boot/grub/grub.cfg", """
            search --no-floppy --set=root --label \(label)
            menuentry "Try Linux" {
                linux  /casper/vmlinuz  root=live:LABEL=\(label) --- quiet splash
                initrd /casper/initrd
            }
            """)
        if let syslinux {
            try fm.createDirectory(at: root.appendingPathComponent("isolinux"), withIntermediateDirectories: true)
            var bin = Data(count: 256)
            bin.append(Data("ISOLINUX \(syslinux) 2013-07-25 ETCD Copyright (C) 1994-2013 H. Peter Anvin et al\0".utf8))
            bin.append(Data(count: 256))
            try bin.write(to: root.appendingPathComponent("isolinux/isolinux.bin"))
            put("isolinux/isolinux.cfg", "default live\nlabel live\n  kernel /casper/vmlinuz\n  append boot=casper initrd=/casper/initrd quiet\n")
        }
        if let grub {
            try fm.createDirectory(at: root.appendingPathComponent("boot/grub/i386-pc"), withIntermediateDirectories: true)
            var mod = Data(count: 64)
            mod.append(Data("GNU GRUB  version %s\0\(grub)\0\(grub)-1ubuntu1\0".utf8))
            try mod.write(to: root.appendingPathComponent("boot/grub/i386-pc/normal.mod"))
        }
        let iso = work.appendingPathComponent("\(UUID().uuidString).iso")
        try sh("/usr/bin/hdiutil", ["makehybrid", "-iso", "-joliet", "-default-volume-name", label, "-o", iso.path, root.path])
        return iso
    }

    func testInspectLinuxISO() throws {
        let info = try ImageInfo.inspect(try makeLinuxISO(syslinux: "6.04 6.04-pre1", grub: "2.14"))
        XCTAssertFalse(info.isWindows)
        XCTAssertTrue(info.isISO9660)
        XCTAssertTrue(info.supportsISOMode)
        XCTAssertEqual(info.recommendedMode, .iso)        // not hybrid: DD wouldn't boot
        XCTAssertEqual(info.syslinuxVersion, "6.04")
        XCTAssertEqual(info.syslinuxExtra, "/pre1")
        XCTAssertEqual(info.syslinuxDir, "isolinux")
        XCTAssertEqual(info.grubVersion, "2.14")
        XCTAssertEqual(info.persistence, .casper)
        guard case .syslinux(_, _, let version) = try Writer.biosLoader(info) else { return XCTFail("expected Syslinux") }
        XCTAssertEqual(version, "6.04/pre1")
    }

    func testISOModeGPTWithPersistence() throws {
        let iso = try makeLinuxISO()
        let disk = try makeTargetDisk(mib: 200)
        var options = WriteOptions(mode: .iso)
        options.allowVirtual = true
        options.persistenceSize = 96 * 1024 * 1024
        try Writer(image: iso, target: disk, options: options, log: { _ in }).run()

        let parts = try Writer.partitions(Disk.info(disk))
        XCTAssertEqual(parts.count, 2)
        let root = try mountPoint(of: disk)
        XCTAssertEqual(try root.resourceValues(forKeys: [.volumeNameKey]).volumeName, "LINUX_LIVE_")
        XCTAssertEqual(FileManager.default.contents(atPath: root.appendingPathComponent("EFI/BOOT/BOOTX64.EFI").path), Data("efi".utf8))
        let cfg = try String(contentsOf: root.appendingPathComponent("boot/grub/grub.cfg"), encoding: .utf8)
        XCTAssertTrue(cfg.contains("--label LINUX_LIVE_\n"), cfg)
        XCTAssertTrue(cfg.contains("linux  /casper/vmlinuz persistent  root=live:LABEL=LINUX_LIVE_ ---"), cfg)
        XCTAssertFalse(cfg.contains("LINUX_LIVE_2026_12"))
        try assertCleanExt(parts[1].id, label: "casper-rw")
    }

    func testISOModeMBRSyslinux() throws {
        let iso = try makeLinuxISO(syslinux: "4.07")
        let disk = try makeTargetDisk(mib: 64)
        var options = WriteOptions(mode: .iso)
        options.allowVirtual = true
        options.scheme = .mbr
        try Writer(image: iso, target: disk, options: options, log: { _ in }).run()
        let root = try mountPoint(of: disk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("ldlinux.sys").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("isolinux/syslinux.cfg").path))
        try diskutil("unmountDisk", disk)
        let fd = open("/dev/r\(disk)", O_RDONLY)
        defer { close(fd) }
        XCTAssertEqual(muffin_check_syslinux(fd, 512), 1)
        var vbr = [UInt8](repeating: 0, count: 512)
        let part = try Writer.partitions(Disk.info(disk))[0]
        XCTAssertEqual(pread(fd, &vbr, 512, off_t(part.offset)), 512)
        XCTAssertEqual(String(decoding: vbr[3..<11], as: UTF8.self), "SYSLINUX")
    }

    func testISOModeMBRGrubAndVersionMismatch() throws {
        let disk = try makeTargetDisk(mib: 64)
        var options = WriteOptions(mode: .iso)
        options.allowVirtual = true
        options.scheme = .mbr
        try Writer(image: try makeLinuxISO(grub: "2.16"), target: disk, options: options, log: { _ in }).run()
        try diskutil("unmountDisk", disk)
        let fd = open("/dev/r\(disk)", O_RDONLY)
        XCTAssertEqual(muffin_check_grub2(fd, 512), 1)
        close(fd)

        // Other versions come from the bundled Rufus files; unknown ones are refused before erasing.
        try Writer(image: try makeLinuxISO(grub: "2.14"), target: disk, options: options, log: { _ in }).run()
        XCTAssertThrowsError(try Writer(image: try makeLinuxISO(grub: "9.99"), target: disk, options: options, log: { _ in }).run()) {
            XCTAssertTrue("\($0)".contains("GRUB 9.99"), "\($0)")
        }
    }
}

final class LinuxHelperTests: XCTestCase {
    func testPatchConfig() {
        let grub = "search --label My ISO\nmenuentry x {\n  linux /casper/vmlinuz quiet\n}\n"
        XCTAssertEqual(Writer.patchConfig(grub, isoLabel: "My ISO", usbLabel: "MY_ISO", persistence: .casper),
                       "search --label MY_ISO\nmenuentry x {\n  linux /casper/vmlinuz persistent quiet\n}\n")
        XCTAssertEqual(Writer.patchConfig("  append boot=live components\n", isoLabel: "A", usbLabel: "A", persistence: .live),
                       "  append boot=live persistence components\n")
        XCTAssertEqual(Writer.patchConfig("linux /vmlinuz inst.stage2=hd:LABEL=Fedora\\x20WS\n", isoLabel: "Fedora WS",
                                          usbLabel: "FEDORA_WS", persistence: nil),
                       "linux /vmlinuz inst.stage2=hd:LABEL=FEDORA_WS\n")
        XCTAssertNil(Writer.patchConfig("menuentry 'My ISO' {}\n", isoLabel: "My ISO", usbLabel: "MY_ISO", persistence: nil))
        XCTAssertNil(Writer.patchConfig("linux /casper/vmlinuz persistent\n", isoLabel: "A", usbLabel: "A", persistence: .casper))
    }

    func testBundledBootloaders() throws {
        // Every bundled ldlinux.sys is the version its folder says (what the lookup relies on).
        let root = try XCTUnwrap(Writer.bootloaders)
        let dirs = try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix("syslinux-") }
        for dir in dirs {
            for sub in [""] + ((try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(dir).path)) ?? []) {
                let rel = sub.isEmpty ? dir : "\(dir)/\(sub)"
                guard let sys = Writer.bootloaderFile(rel, "ldlinux.sys") else { continue }
                let v = try XCTUnwrap(ImageInfo.syslinuxVersion(in: sys), rel)
                XCTAssertEqual(v.version, String(dir.dropFirst(9)), rel)
                XCTAssertNotNil(Writer.bootloaderFile(rel, "ldlinux.bss"), rel)
            }
        }
        XCTAssertGreaterThan(dirs.count, 8)

        func grub(_ version: String, nonstandard: Bool = false, gdie: Bool = false, label: String? = nil) -> String? {
            var info = ImageInfo(url: URL(fileURLWithPath: "/nonexistent.iso"), size: 0, volumeLabel: label, isWindows: false,
                                 hasBootmgr: false, efiArchs: [], installImage: nil, largestFile: 0, isHybrid: false, compressedFormat: nil)
            info.grubVersion = version
            info.grubNonstandard = nonstandard
            info.grubDebugIsEnabled = gdie
            guard case .grub(let core, let v) = try? Writer.biosLoader(info) else { return nil }
            XCTAssertGreaterThan(core.count, 30_000)
            return v
        }
        XCTAssertEqual(grub("2.14"), "2.14")
        XCTAssertEqual(grub("2.16"), "2.16")
        XCTAssertEqual(grub("2.12-1ubuntu7"), "2.12")
        XCTAssertEqual(grub("2.06", nonstandard: true, gdie: true, label: "Fedora-WS-Live-38-1-6"), "2.06-nonstandard-gdie-fedora-38")
        XCTAssertEqual(grub("2.02~beta3"), "2.02-beta3")
        XCTAssertNil(grub("9.99"))
        XCTAssertEqual(Writer.sanitizeLabel("Fedora-WS-Live-38-1-6"), "fedora-38-1-6")
        XCTAssertEqual(ImageInfo.grubVersion(in: Data("xxGRUB  version %s\0\02.12\0".utf8)), "2.12")
    }

    func testDOSLocale() {
        XCTAssertEqual(DOSLocale.files(keyboard: "us").map(\.0), ["AUTOEXEC.BAT"])
        let ru = DOSLocale.files(keyboard: "ru")
        XCTAssertEqual(ru.map(\.0), ["CONFIG.SYS", "AUTOEXEC.BAT"])
        let autoexec = String(decoding: ru[1].1, as: UTF8.self)
        XCTAssertTrue(autoexec.contains("prepare=((866) \\locale\\ega3.cpx)") && autoexec.contains("keyb ru,,\\locale\\keybrd2.sys"), autoexec)
        XCTAssertEqual(String(decoding: DOSLocale.files(keyboard: "xx")[0].1, as: UTF8.self).contains("US-English"), true)
        for kb in Set(DOSLocale.macLayouts.values) {
            XCTAssertTrue(DOSLocale.drivers.contains { $0.keyboards.contains(kb) }, "\(kb) not in a FreeDOS keyboard file")
        }
    }

    func testExtLabel() {
        XCTAssertEqual(Writer.extLabel("A very long ext label"), "A very long ext")
        XCTAssertEqual(Writer.extLabel("가나다라마바"), "가나다라마")   // 15 of 16 UTF-8 bytes
        XCTAssertEqual(Writer.extLabel(""), "MUFFIN")
    }
}
