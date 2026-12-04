import CWim
import Foundation
@testable import MuffinCore
import XCTest

final class UnattendTests: XCTestCase {
    func parse(_ xml: String) throws -> XMLDocument { try XMLDocument(xmlString: xml) }

    func testEveryOptionProducesWellFormedXML() throws {
        let all: [UnattendOptions] = [.bypassSecureBootTPMRAM, .noOnlineAccount, .noDataCollection, .offlineInternalDrives,
                                      .setUser, .disableBitLocker, .forceSMode, .applySkuSiPolicy, .silentInstall, .qolEnhancements]
        for o in all + [UnattendOptions(all)] {
            XCTAssertNoThrow(try parse(Unattend(options: o, username: "me & <you>").xml()), "options \(o.rawValue)")
        }
    }

    func testBypassGoesToWindowsPE() throws {
        let u = Unattend(options: .bypassSecureBootTPMRAM)
        XCTAssertTrue(u.options.needsWinPE)
        let doc = try parse(u.xml())
        let paths = try doc.nodes(forXPath: "//*[local-name()='settings'][@pass='windowsPE']//*[local-name()='Path']").map { $0.stringValue ?? "" }
        XCTAssertEqual(paths, Unattend.bypassNames.map { "reg add HKLM\\SYSTEM\\Setup\\LabConfig /v \($0) /t REG_DWORD /d 1 /f" })
    }

    func testRufusDefaultSelection() throws {
        let xml = Unattend(options: .rufusDefault).xml()
        XCTAssertTrue(xml.contains("BypassNRO"))
        XCTAssertTrue(xml.contains("<SanPolicy>4</SanPolicy>"))
        XCTAssertTrue(xml.contains("processorArchitecture=\"amd64\""))
    }

    func testNoWinPEWithoutWinPEOptions() {
        let u = Unattend(options: [.noOnlineAccount, .setUser], username: "alek")
        XCTAssertFalse(u.options.needsWinPE)
        XCTAssertFalse(u.xml().contains("windowsPE"))
        XCTAssertTrue(u.xml().contains("<Name>alek</Name>"))
    }

    func testQoLAloneStillEmitsFirstLogonCommands() {
        XCTAssertTrue(Unattend(options: .qolEnhancements).xml().contains("HiberbootEnabled"))
    }

    func testUsernameSanitizing() {
        XCTAssertNil(Unattend.sanitizedUsername("  administrator "))
        XCTAssertNil(Unattend.sanitizedUsername("   "))
        XCTAssertNil(Unattend.sanitizedUsername("..."))
        XCTAssertEqual(Unattend.sanitizedUsername(" a/b:c "), "a_b_c")
        XCTAssertEqual(Unattend.sanitizedUsername("user@domain.com."), "user_domain.com")
        XCTAssertEqual(Unattend.sanitizedUsername(String(repeating: "a", count: 30))?.count, 20)
        // Reserved name: user section is skipped and no empty oobeSystem is emitted.
        let guestXML = Unattend(options: .setUser, username: "Guest").xml()
        XCTAssertFalse(guestXML.contains("LocalAccount"))
        XCTAssertFalse(guestXML.contains("oobeSystem"))
    }

    func testSModeDropsNoOnlineAccount() {
        let xml = Unattend(options: [.forceSMode, .noOnlineAccount]).xml()
        XCTAssertTrue(xml.contains("<SkuPolicyRequired>1</SkuPolicyRequired>"))
        XCTAssertFalse(xml.contains("BypassNRO"))
    }

    func testUILanguageIsXMLEscaped() throws {
        var u = Unattend(options: .silentInstall)
        u.uiLanguage = "en-US\"<>&"
        let xml = u.xml()
        XCTAssertTrue(xml.contains("<UILanguage>en-US&quot;&lt;&gt;&amp;</UILanguage>"))
        _ = try parse(xml)
    }

    func testArm64Arch() {
        XCTAssertTrue(Unattend(options: .noOnlineAccount, arch: .arm64).xml().contains("processorArchitecture=\"arm64\""))
    }
}

final class HelperTests: XCTestCase {
    func testFatLabel() {
        XCTAssertEqual(Writer.fatLabel("CCCOMA_X64FRE_EN-US_DV9"), "CCCOMA_X64F")
        XCTAssertEqual(Writer.fatLabel("my usb!"), "MY_USB_")
        XCTAssertEqual(Writer.fatLabel(""), "MUFFIN")
    }

    func testExfatAndNtfsLabels() {
        XCTAssertEqual(Writer.exfatLabel(""), "MUFFIN")
        XCTAssertEqual(Writer.exfatLabel("   "), "MUFFIN")
        XCTAssertEqual(Writer.exfatLabel("123456789012345"), "12345678901")
        XCTAssertEqual(Writer.exfatLabel("a/b:c*d?"), "a_b_c_d_")
        XCTAssertEqual(Writer.ntfsLabel(""), "MUFFIN")
        XCTAssertEqual(Writer.ntfsLabel(String(repeating: "x", count: 40)).count, 32)
    }

    func testImageHashesCancellationAndInspectDirectory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-dir-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        XCTAssertThrowsError(try ImageInfo.inspect(dir))

        let file = dir.appendingPathComponent("sample.bin")
        try Data(repeating: 0xAB, count: 4096).write(to: file)
        XCTAssertThrowsError(try imageHashes(file, cancelled: { true })) { error in
            XCTAssertTrue("\(error)".contains("Cancelled"))
        }
    }

    func testPEMachine() throws {
        for (name, machine) in [("setup_x64", UInt16(0x8664)), ("setup_arm64", 0xAA64)] {
            let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "exe", subdirectory: "Resources"))
            XCTAssertEqual(Writer.peMachine(try Data(contentsOf: url)), machine)
        }
        XCTAssertEqual(Writer.peMachine(Data("not a pe file at all, definitely not one, no no no no no no".utf8)), 0)
    }

    func testDiskFiltering() {
        func disk(_ d: [String: Any]) -> Disk {
            Disk(info: ["DeviceIdentifier": "disk9", "Size": 1_000, "MediaName": "X"].merging(d) { $1 })!
        }
        let usb = disk(["Internal": false, "RemovableMedia": true, "BusProtocol": "USB"])
        let hdd = disk(["Internal": false, "RemovableMedia": false, "BusProtocol": "USB"])
        let internalDisk = disk(["Internal": true, "RemovableMedia": false])
        let image = disk(["Internal": false, "VirtualOrPhysical": "Virtual", "BusProtocol": "Disk Image"])
        let apfs = disk(["Internal": false, "VirtualOrPhysical": "Virtual", "BusProtocol": "USB"])
        XCTAssertTrue(usb.isCandidate(all: false, virtual: false))
        XCTAssertFalse(hdd.isCandidate(all: false, virtual: false))
        XCTAssertTrue(hdd.isCandidate(all: true, virtual: false))
        XCTAssertFalse(internalDisk.isCandidate(all: true, virtual: true))
        XCTAssertFalse(image.isCandidate(all: true, virtual: false))
        XCTAssertTrue(image.isCandidate(all: true, virtual: true))
        XCTAssertFalse(apfs.isCandidate(all: true, virtual: true))
    }

    func testValidateTargetRejectsPartitionsAndInternal() {
        XCTAssertThrowsError(try Disk.validateTarget("disk0s1", allowVirtual: false))
        XCTAssertThrowsError(try Disk.validateTarget("disk0", allowVirtual: true)) // internal boot disk
    }

    func testCompressedFormatDetection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-comp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let cases: [(String, [UInt8], CompressedFormat?)] = [
            ("a.img.xz", [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00, 0x01], .xz),
            ("b.img.gz", [0x1F, 0x8B, 0x08, 0x00], .gzip),
            ("c.img.bz2", [0x42, 0x5A, 0x68, 0x39], .bzip2),
            ("d.zip", [0x50, 0x4B, 0x03, 0x04, 0x14], .zip),
            ("e.img", [0x00, 0x00, 0x00, 0x00], nil),
        ]
        for (name, bytes, expected) in cases {
            let url = dir.appendingPathComponent(name)
            try Data(bytes).write(to: url)
            XCTAssertEqual(CompressedFormat.detect(url), expected, name)
        }
    }

    func testCWimRoundTripWithoutExternalBinary() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("muffin-cwim-\(UUID().uuidString)")
        let src = dir.appendingPathComponent("src")
        let out = dir.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let hello = src.appendingPathComponent("hello.txt")
        try Data("hello wim".utf8).write(to: hello)
        let extra = dir.appendingPathComponent("Autounattend.xml")
        try Data("<unattend/>".utf8).write(to: extra)

        let wim = dir.appendingPathComponent("test.wim")
        var err = [CChar](repeating: 0, count: 512)
        XCTAssertEqual(cwim_capture(src.path, wim.path, "Test", 0, 0, &err, Int32(err.count)), 0, String(cString: err))
        XCTAssertEqual(try Wim.imageCount(at: wim), 1)
        XCTAssertEqual(cwim_set_property(wim.path, 1, "WINDOWS/VERSION/BUILD", "26200", &err, Int32(err.count)), 0)
        XCTAssertEqual(try Wim.property(at: wim, index: 1, name: "WINDOWS/VERSION/BUILD"), "26200")
        try Wim.addFile(to: wim, index: 1, source: extra, destInWim: "/Autounattend.xml")
        XCTAssertEqual(cwim_extract_file(wim.path, 1, "/Autounattend.xml", out.path, &err, Int32(err.count)), 0)
        XCTAssertEqual(try String(contentsOf: out.appendingPathComponent("Autounattend.xml"), encoding: .utf8), "<unattend/>")
        XCTAssertEqual(cwim_verify(wim.path, nil, &err, Int32(err.count)), 0)
    }
}

final class DownloadTests: XCTestCase {
    func testMicrosoftErrorsAreReported() {
        XCTAssertNoThrow(try WindowsDownload.checkErrors(["Skus": []]))
        XCTAssertThrowsError(try WindowsDownload.checkErrors(["Errors": [["Type": 9, "Value": "x"]]])) {
            XCTAssertTrue("\($0)".contains("715-123130"))
        }
        XCTAssertThrowsError(try WindowsDownload.checkErrors(["Errors": [["Type": 1, "Value": "Sentinel marked this request as rejected."]]])) {
            XCTAssertTrue("\($0)".contains("715-123130"))
        }
    }

    func testPreferredLanguageFallsBackToAnOfferedOne() {
        let langs = ["English (United States)", "Korean", "Japanese", "Chinese (Simplified)", "Chinese (Traditional)"]
            .map { WindowsDownload.Language(name: $0, skus: []) }
        let preferred = WindowsDownload.preferredLanguage(langs)
        XCTAssertTrue(preferred == nil || langs.contains(preferred!))
    }

    func testEveryReleaseHasEditions() {
        for r in WindowsDownload.releases {
            XCTAssertFalse(r.editions.isEmpty)
            XCTAssertTrue(r.editions.allSatisfy { !$0.ids.isEmpty })
        }
    }
}

/// Translations come from Rufus; a missing key or a mismatched format specifier
/// would show a raw ID or crash String(format:), so check every language.
final class LocalizationTests: XCTestCase {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func strings(_ lproj: String) throws -> [String: String] {
        let url = root.appendingPathComponent("Sources/MuffinApp/Resources/\(lproj).lproj/Localizable.strings")
        return try XCTUnwrap(NSDictionary(contentsOf: url) as? [String: String], lproj)
    }

    func specifiers(_ s: String) -> [String] {
        s.replacingOccurrences(of: "%%", with: "").matches(of: #/%(\d+\$)?[@dfsu]/#).map { String($0.output.0) }.sorted()
    }

    func testEveryLanguageHasEveryKeyWithMatchingSpecifiers() throws {
        let dirs = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Sources/MuffinApp/Resources").path)
            .filter { $0.hasSuffix(".lproj") }.map { String($0.dropLast(6)) }
        XCTAssertEqual(dirs.count, 38)
        let en = try strings("en")
        for lang in dirs {
            let t = try strings(lang)
            XCTAssertEqual(Set(t.keys), Set(en.keys), lang)
            for (key, value) in en {
                // Dropping an argument is fine (some Rufus translations do); adding or changing one would crash.
                var allowed = specifiers(value)
                for spec in specifiers(t[key] ?? "") {
                    guard let i = allowed.firstIndex(of: spec) else { XCTFail("\(lang) \(key): unexpected \(spec)"); break }
                    allowed.remove(at: i)
                }
            }
        }
    }

    func testCodeOnlyUsesKnownKeys() throws {
        let en = try strings("en")
        let dir = root.appendingPathComponent("Sources/MuffinApp")
        for file in try FileManager.default.contentsOfDirectory(atPath: dir.path) where file.hasSuffix(".swift") {
            let code = try String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8)
            for m in code.matches(of: #/L\("([A-Z_0-9]+)"/#) {
                XCTAssertNotNil(en[String(m.output.1)], "\(file): \(m.output.1)")
            }
            for m in code.matches(of: #/key: "([A-Z_0-9]+)"/#) {
                XCTAssertNotNil(en[String(m.output.1)], "\(file): \(m.output.1)")
            }
        }
    }
}

final class PartitionTableTests: XCTestCase {
    /// Numbers from a 123 GB SanDisk written by Rufus (NTFS + UEFI:NTFS, GPT).
    func testRufusLayoutMatchesRufus() {
        let l = PartitionTable.rufusLayout(diskSize: 123_048_296_448, blockSize: 512, extraSize: 1_048_576, gpt: true, clusterSize: 4096)
        XCTAssertEqual(l, .init(mainOffset: 1_048_576, mainSize: 123_046_121_472, extraOffset: 123_047_188_992, extraSize: 1_064_448))
    }

    func testCRC32AndGUID() {
        XCTAssertEqual(PartitionTable.crc32(Array("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual(PartitionTable.guid("EBD0A0A2-B9E5-4433-87C0-68B6B72699C7"),
                       [0xA2, 0xA0, 0xD0, 0xEB, 0xE5, 0xB9, 0x33, 0x44, 0x87, 0xC0, 0x68, 0xB6, 0xB7, 0x26, 0x99, 0xC7])
    }
}
