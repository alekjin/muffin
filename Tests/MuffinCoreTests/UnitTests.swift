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
        XCTAssertEqual(Unattend.sanitizedUsername(" a/b:c "), "a_b_c")
        // Reserved name: user section is skipped, not emitted.
        XCTAssertFalse(Unattend(options: .setUser, username: "Guest").xml().contains("LocalAccount"))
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
        let langs = ["English (United States)", "Korean", "Japanese"].map { WindowsDownload.Language(name: $0, skus: []) }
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
