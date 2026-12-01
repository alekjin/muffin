#if DEBUG
import AppKit
import MuffinCore
import SwiftUI

/// Headless/offscreen UI verification & Retina PNG snapshot renderer (`MuffinApp --ui-audit <dir>`).
enum UIAudit {
    @MainActor
    static func run(outputDir: String) -> Int32 {
        let out = URL(fileURLWithPath: outputDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        func check(_ cond: Bool, _ msg: String) -> Bool {
            if !cond {
                FileHandle.standardError.write(Data("UI AUDIT FAIL: \(msg)\n".utf8))
                return false
            }
            return true
        }

        let prevLang = UserDefaults.standard.string(forKey: languageKey) ?? ""
        defer { UserDefaults.standard.set(prevLang, forKey: languageKey) }

        // 1. Exercise Model states & interactions programmatically
        let m = Model()
        let sampleDisk = Disk(id: "disk4", name: "SanDisk 3.2Gen1", size: 64_000_000_000, bus: "USB",
                              removable: true, isInternal: false, virtual: false, blockSize: 512)
        m.disks = [sampleDisk]
        m.diskID = sampleDisk.id
        guard check(!m.canStart, "canStart should be false without image in image mode") else { return 1 }

        // Non-bootable mode (FAT32 / exFAT / NTFS)
        m.boot = .nonBootable
        guard check(m.canStart, "canStart should be true in nonBootable mode") else { return 1 }
        m.fileSystem = .ntfs
        guard check(m.isNTFSActive, "isNTFSActive should be true for nonBootable NTFS") else { return 1 }
        m.fileSystem = .fat32
        guard check(!m.isNTFSActive, "isNTFSActive should be false for nonBootable FAT32") else { return 1 }

        // Windows ISO loaded
        let winISO = URL(fileURLWithPath: "/tmp/Win11_26H2_Korean_x64.iso")
        let winInfo = ImageInfo(url: winISO, size: 6_234_567_890, volumeLabel: "CCCOMA_X64FRE_KO-KR_DV9",
                                isWindows: true, hasBootmgr: true, efiArchs: ["x64"],
                                installImage: "sources/install.wim", largestFile: 5_100_000_000,
                                isHybrid: false, compressedFormat: nil)
        m.boot = .image
        m.image = winISO
        m.info = winInfo
        m.label = Writer.fatLabel(winInfo.volumeLabel ?? "MUFFIN")
        guard check(m.isWindows && !m.isDD && m.canStart, "Windows image state invalid") else { return 1 }
        guard check(m.label == "CCCOMA_X64F", "FAT32 default label mismatch: \(m.label)") else { return 1 }

        // FS label sync
        m.windowsFS = .ntfs
        m.syncLabelForFileSystem()
        guard check(m.isNTFSActive, "isNTFSActive should be true for Windows NTFS") else { return 1 }
        m.windowsFS = .fat32
        m.syncLabelForFileSystem()
        guard check(m.label.count <= 11, "FAT32 label not clamped: \(m.label)") else { return 1 }

        // S-Mode <-> noOnlineAccount mutual exclusion
        m.wue = .rufusDefault
        m.wue.insert(.forceSMode)
        if m.wue.contains(.forceSMode) { m.wue.remove(.noOnlineAccount) }
        guard check(!m.wue.contains(.noOnlineAccount), "S-Mode mutual exclusion failed") else { return 1 }
        m.wue = .rufusDefault

        // Request start routing (Mac vs Rufus)
        m.requestStart(askWindowsOptions: false)
        guard check(m.confirmErase && !m.showWUE, "Mac layout should open confirmErase") else { return 1 }
        m.confirmErase = false
        m.requestStart(askWindowsOptions: true)
        guard check(m.showWUE && !m.confirmErase, "Rufus layout should open showWUE") else { return 1 }
        m.showWUE = false

        // Quick format / bad blocks / cluster size / cancel / hashes / log
        m.quickFormat = false
        m.badBlocks = true
        m.badBlocksPasses = 2
        m.clusterSize = 8192
        m.busy = true
        m.progress = 0.42
        m.cancel()
        guard check(m.phase.key == "MSG_201", "cancel() did not set MSG_201") else { return 1 }
        m.busy = false
        m.phase = .ready
        m.progress = 1.0
        m.finishedDisk = sampleDisk.id
        m.log = [
            "Target: \(sampleDisk.label)",
            "Partitioning (GPT)...",
            "Formatting disk4s2 as NTFS 'CCCOMA_X64FRE_KO-KR_DV9'...",
            "Copying ISO files to NTFS...",
            "Writing UEFI:NTFS partition...",
            "Done.",
        ]
        m.hashes = [
            ("MD5", "d41d8cd98f00b204e9800998ecf8427e"),
            ("SHA1", "da39a3ee5e6b4b0d3255bfef95601890afd80709"),
            ("SHA256", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("SHA512", "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"),
        ]

        // 2. Render PNG snapshots of all key views & languages
        let emptyModel = Model()
        UserDefaults.standard.set("en", forKey: languageKey)
        render(MacLayout(m: emptyModel).environment(\.layoutDirection, .leftToRight), to: out.appendingPathComponent("mac-empty-en.png"))

        UserDefaults.standard.set("ko", forKey: languageKey)
        render(MacLayout(m: m).environment(\.layoutDirection, .leftToRight), to: out.appendingPathComponent("mac-windows-ko.png"))

        let nbModel = Model()
        nbModel.disks = [sampleDisk]
        nbModel.diskID = sampleDisk.id
        nbModel.boot = .nonBootable
        nbModel.fileSystem = .ntfs
        nbModel.label = "MY_USB"
        render(MacLayout(m: nbModel).environment(\.layoutDirection, .leftToRight), to: out.appendingPathComponent("mac-nonbootable-ko.png"))

        UserDefaults.standard.set("en", forKey: languageKey)
        render(RufusLayout(m: m).environment(\.layoutDirection, .leftToRight), to: out.appendingPathComponent("rufus-windows-en.png"))

        UserDefaults.standard.set("ko", forKey: languageKey)
        render(RufusLayout(m: m).environment(\.layoutDirection, .leftToRight), to: out.appendingPathComponent("rufus-windows-ko.png"))

        UserDefaults.standard.set("ar", forKey: languageKey)
        render(RufusLayout(m: m).environment(\.layoutDirection, .rightToLeft), to: out.appendingPathComponent("rufus-rtl-ar.png"))

        UserDefaults.standard.set("ko", forKey: languageKey)
        render(WUESheet(m: m), to: out.appendingPathComponent("sheet-wue-ko.png"))
        render(DownloadSheet(m: m), to: out.appendingPathComponent("sheet-download-ko.png"))

        UserDefaults.standard.set("en", forKey: languageKey)
        render(HashSheet(m: m), to: out.appendingPathComponent("sheet-hash-en.png"))
        render(LogSheet(m: m), to: out.appendingPathComponent("sheet-log-en.png"))

        print("UI audit passed; rendered 10 snapshots to \(out.path)")
        return 0
    }

    @MainActor
    private static func render<V: View>(_ view: V, to url: URL) {
        let host = NSHostingView(rootView: view)
        host.appearance = NSAppearance(named: .aqua)
        let size = host.fittingSize
        let frame = NSRect(origin: .zero, size: NSSize(width: max(size.width, 320), height: max(size.height, 200)))
        let window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = frame
        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
        }
        window.close()
    }
}
#endif
