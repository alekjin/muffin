import Foundation
import MuffinCore

let usage = """
MUFFIN - Mac USB Flash & Format INstaller

Usage:
  muffin list [--all]                      List removable drives (--all: include external HDD/SSD)
  muffin inspect <image>                   Show what MUFFIN detects in an image
  muffin write <image> <diskN> [options]   Make a bootable drive (ERASES diskN)
  muffin unattend [windows options]        Print the generated unattend.xml
  muffin download [download options]       Download an official Windows ISO from Microsoft

Write options:
  --dd                    Raw copy (default for non-Windows images)
  --windows               Format + copy files (default for Windows ISOs)
  --scheme gpt|mbr        Partition scheme for Windows mode (default gpt; mbr adds BIOS boot)
  --fs fat32|ntfs         File system for Windows mode (default fat32: splits install.wim;
                          ntfs: no split, adds a UEFI:NTFS partition like Rufus)
  --label NAME            Volume label
  --yes                   Don't ask for confirmation

Download options (like Rufus' DOWNLOAD button / Fido):
  --release N             1 = Windows 11 26H2 (default), 2 = Windows 10 22H2
  --edition N             Edition number from --list (default 1)
  --lang NAME             Language, e.g. "Korean" (default: this Mac's language)
  --arch x64|arm64        Architecture (default: x64)
  --out DIR               Where to save the ISO (default: ~/Downloads)
  --list                  List releases, editions and languages, then exit
  --print-url             Print the download links (valid 24h) instead of downloading

Windows options (Rufus "Windows User Experience"):
  --bypass-tpm            Remove requirement for Secure Boot, TPM 2.0 and 4GB+ RAM
  --no-online-account     Remove requirement for an online Microsoft account
  --user NAME             Create a local account with this name
  --no-data-collection    Disable data collection (skip privacy questions)
  --offline-drives        Prevent Windows To Go from accessing internal disks (SanPolicy)
  --disable-bitlocker     Disable automatic BitLocker device encryption
  --qol                   QoL tweaks (no OneDrive/Outlook/Teams/Copilot, classic menu...)
  --s-mode                Restrict Windows to S-Mode (not with --no-online-account)
  --skusipolicy           Apply SkuSiPolicy.p7b on installation (KB5042562)
  --silent                Fully automated install (WIPES the first internal disk!)
  --edition N             install.wim index for --silent (default 1)
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    exit(1)
}

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    guard let i = args.firstIndex(of: name) else { return false }
    args.remove(at: i)
    return true
}
func value(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name) else { return nil }
    guard i + 1 < args.count else { fail("\(name) needs a value") }
    let v = args[i + 1]
    args.removeSubrange(i...i + 1)
    return v
}

func parseUnattend() -> Unattend? {
    var o: UnattendOptions = []
    if flag("--bypass-tpm") { o.insert(.bypassSecureBootTPMRAM) }
    if flag("--no-online-account") { o.insert(.noOnlineAccount) }
    if flag("--no-data-collection") { o.insert(.noDataCollection) }
    if flag("--offline-drives") { o.insert(.offlineInternalDrives) }
    if flag("--disable-bitlocker") { o.insert(.disableBitLocker) }
    if flag("--qol") { o.insert(.qolEnhancements) }
    if flag("--s-mode") { o.insert(.forceSMode) }
    if flag("--skusipolicy") { o.insert(.applySkuSiPolicy) }
    if flag("--silent") { o.formUnion([.silentInstall, .noDataCollection]) }
    let user = value("--user")
    if let user {
        guard Unattend.sanitizedUsername(user) != nil else { fail("'\(user)' cannot be used as a local account name") }
        o.insert(.setUser)
    }
    let edition = value("--edition").flatMap(Int.init) ?? 1
    guard !o.isEmpty else { return nil }
    var u = Unattend(options: o, username: user ?? "")
    u.editionIndex = edition
    return u
}

func confirm(_ disk: Disk) {
    print("ALL DATA ON \(disk.label) WILL BE DESTROYED.")
    print("Type the disk identifier (\(disk.id)) to continue: ", terminator: "")
    guard readLine()?.trimmingCharacters(in: .whitespaces) == disk.id else { fail("aborted") }
}

/// Run async work from this synchronous CLI.
func runAsync(_ body: @escaping @Sendable () async throws -> Void) throws {
    nonisolated(unsafe) var failure: Error?
    let done = DispatchSemaphore(value: 0)
    Task {
        do { try await body() } catch { failure = error }
        done.signal()
    }
    done.wait()
    if let failure { throw failure }
}

guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()

do {
    switch command {
    case "list":
        let disks = try Disk.list(all: flag("--all"), virtual: flag("--virtual"))
        if disks.isEmpty { print("No removable drives found. Try --all.") }
        for d in disks { print(d.label) }

    case "inspect":
        guard let path = args.first else { fail("missing image path") }
        let info = try ImageInfo.inspect(URL(fileURLWithPath: path))
        print(info.summary)
        print("Recommended mode: \(info.recommendedMode.rawValue)")

    case "unattend":
        guard let u = parseUnattend() else { fail("no Windows options given") }
        print(u.xml(), terminator: "")

    case "write":
        let dd = flag("--dd"), windows = flag("--windows"), yes = flag("--yes"), virtual = flag("--allow-virtual")
        let scheme = value("--scheme")
        let fs = value("--fs")
        let label = value("--label")
        let unattend = parseUnattend()
        guard args.count == 2 else { fail("usage: muffin write <image> <diskN> [options]") }
        let image = URL(fileURLWithPath: args[0])
        let info = try ImageInfo.inspect(image)
        print(info.summary)
        var options = WriteOptions(mode: dd ? .dd : windows ? .windows : info.recommendedMode)
        if let scheme {
            guard let s = WriteOptions.Scheme(rawValue: scheme.lowercased()) else { fail("--scheme must be gpt or mbr") }
            options.scheme = s
        }
        options.label = label
        if let fs {
            guard let f = WindowsFileSystem(rawValue: fs.uppercased()) else { fail("--fs must be fat32 or ntfs") }
            options.windowsFileSystem = f
        }
        options.unattend = unattend
        options.allowVirtual = virtual
        if options.mode == .windows && !info.isWindows { fail("not a Windows image; use --dd") }
        if unattend != nil && options.mode != .windows { fail("Windows options need Windows mode") }
        let disk = try Disk.validateTarget(args[1], allowVirtual: virtual)
        if !yes { confirm(disk) }
        var last = -1
        let writer = Writer(image: image, target: disk.id, options: options, log: { print($0) }, progress: { p in
            let pct = Int(p * 100)
            if pct != last { last = pct; print("\r\(pct)%", terminator: pct == 100 ? "\n" : ""); fflush(stdout) }
        })
        try writer.run()

    case "download":
        let list = flag("--list"), printURL = flag("--print-url")
        let releaseIndex = (value("--release").flatMap(Int.init) ?? 1) - 1
        let editionIndex = (value("--edition").flatMap(Int.init) ?? 1) - 1
        let lang = value("--lang"), arch = (value("--arch") ?? "x64").lowercased()
        let out = URL(fileURLWithPath: value("--out") ?? (NSHomeDirectory() + "/Downloads"))
        let releases = WindowsDownload.releases
        guard releases.indices.contains(releaseIndex) else { fail("--release must be 1...\(releases.count)") }
        let release = releases[releaseIndex]
        guard release.editions.indices.contains(editionIndex) else { fail("--edition must be 1...\(release.editions.count)") }
        let edition = release.editions[editionIndex]
        try runAsync {
            if list {
                for (i, r) in releases.enumerated() {
                    print("\(i + 1). \(r.name)")
                    for (j, e) in r.editions.enumerated() { print("   \(j + 1). \(e.name)") }
                }
            }
            print("Fetching languages for \(edition.name)...")
            let languages = try await WindowsDownload.languages(edition)
            if list { print("Languages: " + languages.map(\.name).joined(separator: ", ")); return }
            let language: WindowsDownload.Language?
            if let lang { language = languages.first { $0.name.caseInsensitiveCompare(lang) == .orderedSame } ?? languages.first { $0.name.localizedCaseInsensitiveContains(lang) } }
            else { language = WindowsDownload.preferredLanguage(languages) }
            guard let language else { fail("language '\(lang ?? "")' not offered; see --list") }
            let links = try await WindowsDownload.links(language, release: release)
            if printURL { for l in links { print("\(l.arch): \(l.url.absoluteString)") }; return }
            guard let link = links.first(where: { $0.arch.lowercased() == arch }) else {
                fail("no \(arch) ISO; available: \(links.map(\.arch).joined(separator: ", "))")
            }
            print("Downloading \(link.fileName) (\(language.name), \(link.arch)) to \(out.path)...")
            nonisolated(unsafe) var last = -1
            let iso = try await WindowsDownload.download(link, to: out.appendingPathComponent(link.fileName)) { p in
                let pct = Int(p * 100)
                if pct != last { last = pct; print("\r\(pct)%", terminator: ""); fflush(stdout) }
            }
            print("\nSaved \(iso.path)")
        }

    default:
        print(usage)
        exit(1)
    }
} catch {
    fail("\(error)")
}
