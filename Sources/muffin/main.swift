import Foundation
import MuffinCore

let usage = """
MUFFIN - Mac USB Flash & Format INstaller

Usage:
  muffin list [--all]                      List removable drives (--all: include external HDD/SSD)
  muffin inspect <image>                   Show what MUFFIN detects in an image
  muffin write <image> <diskN> [options]   Make a bootable drive (ERASES diskN)
  muffin format <diskN> [options]          Format a drive, non-bootable or FreeDOS (ERASES diskN)
  muffin check <diskN> [options]           Check a drive for bad blocks (ERASES diskN)
  muffin save <diskN> <output.img>         Save a drive to a raw disk image
  muffin hash <image>                      Compute MD5, SHA-1, SHA-256 and SHA-512 checksums
  muffin unattend [windows options]        Print the generated unattend.xml
  muffin download [download options]       Download an official Windows ISO from Microsoft

Write options:
  --dd                    DD Image mode: raw copy (default for hybrid ISOs, disk and compressed images)
  --iso                   ISO Image mode for Linux & co: FAT32 + the ISO's files (UEFI; with mbr also
                          BIOS via the ISO's Syslinux/GRUB when MUFFIN has that version)
  --windows               Format + copy files (default for Windows ISOs)
  --persistence SIZE      ISO Image mode: add a Linux persistent partition, e.g. 4G (Ubuntu, Debian Live)
  --scheme gpt|mbr        Partition scheme for Windows/ISO mode (default gpt; mbr adds BIOS boot)
  --fs fat32|ntfs         File system for Windows mode (default fat32: splits install.wim;
                          ntfs: no split, adds a UEFI:NTFS partition like Rufus)
  --cluster-size N        NTFS cluster size in bytes (4096, 8192, 16384, 32768, 65536)
  --full-format           Zero-fill the drive before formatting (disables quick format)
  --bad-blocks 1|2|4      Check drive for bad blocks before writing (1, 2 or 4 passes)
  --label NAME            Volume label
  --yes                   Don't ask for confirmation

Format options:
  --fs NAME               fat32 (default), exfat, ntfs, udf, ext2, ext3 or ext4
  --scheme gpt|mbr        Partition scheme (default gpt)
  --cluster-size N        Cluster/block size in bytes (fat32 4096..32768, exfat/ntfs 4096..65536,
                          ext 1024..4096)
  --freedos               Make the drive boot FreeDOS (FAT32, MBR)
  --keyboard CODE         FreeDOS keyboard, e.g. gr, fr, uk (default: this Mac's keyboard layout)
  --full-format           Zero-fill the drive before formatting
  --bad-blocks 1|2|4      Check drive for bad blocks before formatting (1, 2 or 4 passes)
  --label NAME            Volume label (default MUFFIN)
  --yes                   Don't ask for confirmation

Check options:
  --passes 1|2|4          Number of bad-block write/verify passes (default 1)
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
func positiveInt(_ raw: String?, flag name: String, defaultValue: Int) -> Int {
    guard let raw else { return defaultValue }
    guard let n = Int(raw), n >= 1 else { fail("\(name) must be a positive integer") }
    return n
}
func parsePasses(_ raw: String?, flag name: String, defaultValue: Int) -> Int {
    guard let raw else { return defaultValue }
    guard let n = Int(raw), [1, 2, 4].contains(n) else { fail("\(name) must be 1, 2 or 4") }
    return n
}
func parseClusterSize(_ raw: String?) -> Int {
    guard let raw else { return 0 }
    guard let n = Int(raw), n >= 512, (n & (n - 1)) == 0, n <= 65536 else {
        fail("--cluster-size must be a power of 2 between 512 and 65536")
    }
    return n
}
/// "4G", "512M", "1.5G" or plain bytes.
func parseSize(_ raw: String) -> Int64 {
    let units: [Character: Double] = ["K": 1024, "M": 1_048_576, "G": 1_073_741_824, "T": 1_099_511_627_776]
    var text = raw.uppercased()
    if text.hasSuffix("B") && text.count > 1 && units[text.dropLast().last!] != nil { text.removeLast() }
    let unit = text.last.flatMap { units[$0] } ?? 1
    guard let n = Double(unit == 1 ? text : String(text.dropLast())), n > 0 else { fail("invalid size '\(raw)'") }
    return Int64(n * unit)
}
func rejectUnknownFlags() {
    if let bad = args.first(where: { $0.hasPrefix("-") }) {
        fail("unknown option '\(bad)'")
    }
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
    if o.contains(.forceSMode) && o.contains(.noOnlineAccount) {
        fail("--s-mode is incompatible with --no-online-account")
    }
    let user = value("--user")
    if let user {
        guard Unattend.sanitizedUsername(user) != nil else { fail("'\(user)' cannot be used as a local account name") }
        o.insert(.setUser)
    }
    let edition = positiveInt(value("--edition"), flag: "--edition", defaultValue: 1)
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

final class ProgressPrinter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPct = -1
    private var onProgressLine = false

    func log(_ line: String) {
        lock.lock()
        if onProgressLine {
            fputs("\r\u{1B}[K", stdout)
            onProgressLine = false
        }
        print(line)
        fflush(stdout)
        lock.unlock()
    }

    func update(_ fraction: Double) {
        let pct = max(0, min(100, Int(fraction * 100)))
        lock.lock()
        if pct != lastPct {
            lastPct = pct
            fputs("\r\(pct)%", stdout)
            onProgressLine = pct < 100
            if pct == 100 { fputs("\n", stdout) }
            fflush(stdout)
        }
        lock.unlock()
    }

    func finish() {
        lock.lock()
        if onProgressLine {
            fputs("\n", stdout)
            onProgressLine = false
            fflush(stdout)
        }
        lock.unlock()
    }
}

final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

func installSIGINT(_ onCancel: @escaping @Sendable () -> Void) -> DispatchSourceSignal {
    signal(SIGINT, SIG_IGN)
    let src = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
    src.setEventHandler(handler: onCancel)
    src.resume()
    return src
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
    case "-h", "--help", "help":
        print(usage)
        exit(0)

    case "list":
        let all = flag("--all"), virtual = flag("--virtual")
        rejectUnknownFlags()
        guard args.isEmpty else { fail("usage: muffin list [--all]") }
        let disks = try Disk.list(all: all, virtual: virtual)
        if disks.isEmpty { print("No removable drives found. Try --all.") }
        for d in disks { print(d.label) }

    case "inspect":
        rejectUnknownFlags()
        guard args.count == 1 else { fail("usage: muffin inspect <image>") }
        let info = try ImageInfo.inspect(URL(fileURLWithPath: args[0]))
        print(info.summary)
        print("Recommended mode: \(info.recommendedMode.rawValue)")

    case "unattend":
        let u = parseUnattend()
        rejectUnknownFlags()
        guard args.isEmpty else { fail("usage: muffin unattend [windows options]") }
        guard let u else { fail("no Windows options given") }
        print(u.xml(), terminator: "")

    case "write":
        let dd = flag("--dd"), windows = flag("--windows"), isoMode = flag("--iso")
        let yes = flag("--yes"), virtual = flag("--allow-virtual")
        let fullFormat = flag("--full-format")
        if [dd, windows, isoMode].filter({ $0 }).count > 1 { fail("use only one of --dd, --iso and --windows") }
        let persistence = value("--persistence").map(parseSize) ?? 0
        let scheme = value("--scheme")
        let fs = value("--fs")
        let label = value("--label")
        let clusterSize = parseClusterSize(value("--cluster-size"))
        let badBlocks = value("--bad-blocks").map { parsePasses(Optional($0), flag: "--bad-blocks", defaultValue: 0) } ?? 0
        let unattend = parseUnattend()
        rejectUnknownFlags()
        guard args.count == 2 else { fail("usage: muffin write <image> <diskN> [options]") }
        let image = URL(fileURLWithPath: args[0])
        let info = try ImageInfo.inspect(image)
        print(info.summary)
        var options = WriteOptions(mode: dd ? .dd : windows ? .windows : isoMode ? .iso : info.recommendedMode)
        options.persistenceSize = persistence
        if let scheme {
            guard let s = WriteOptions.Scheme(rawValue: scheme.lowercased()) else { fail("--scheme must be gpt or mbr") }
            options.scheme = s
        }
        options.label = label
        if let fs {
            guard let f = WindowsFileSystem(rawValue: fs.uppercased()) else { fail("--fs must be fat32 or ntfs") }
            options.windowsFileSystem = f
        }
        options.clusterSize = clusterSize
        options.quickFormat = !fullFormat
        options.badBlocksPasses = badBlocks
        options.unattend = unattend
        options.allowVirtual = virtual
        if options.mode == .windows && !info.isWindows { fail("not a Windows image; use --dd") }
        if options.mode == .iso && !info.supportsISOMode { fail("this image can't be written in ISO Image mode; use --dd") }
        if persistence > 0 && options.mode != .iso { fail("--persistence needs ISO Image mode (--iso)") }
        if unattend != nil && options.mode != .windows { fail("Windows options need Windows mode") }
        let disk = try Disk.validateTarget(args[1], allowVirtual: virtual)
        if !yes { confirm(disk) }
        let printer = ProgressPrinter()
        let writer = Writer(image: image, target: disk.id, options: options,
                            log: { printer.log($0) }, progress: { printer.update($0) })
        let sig = installSIGINT { writer.cancel() }
        defer { sig.cancel(); printer.finish() }
        try writer.run()

    case "format":
        let yes = flag("--yes"), virtual = flag("--allow-virtual"), fullFormat = flag("--full-format")
        let freeDOS = flag("--freedos")
        let dosKeyboard = value("--keyboard")?.lowercased()
        let fsRaw = value("--fs") ?? "fat32"
        let schemeRaw = value("--scheme") ?? (freeDOS ? "mbr" : "gpt")
        let label = value("--label") ?? "MUFFIN"
        let clusterSize = parseClusterSize(value("--cluster-size"))
        let badBlocks = value("--bad-blocks").map { parsePasses(Optional($0), flag: "--bad-blocks", defaultValue: 0) } ?? 0
        rejectUnknownFlags()
        guard args.count == 1 else { fail("usage: muffin format <diskN> [--fs NAME] [--scheme gpt|mbr] [--label NAME] [--freedos] [--yes]") }
        guard let fs = Writer.FileSystem.allCases.first(where: { $0.rawValue.lowercased() == fsRaw.lowercased() }) else {
            fail("--fs must be fat32, exfat, ntfs, udf, ext2, ext3 or ext4")
        }
        guard let scheme = WriteOptions.Scheme(rawValue: schemeRaw.lowercased()) else { fail("--scheme must be gpt or mbr") }
        if clusterSize != 0 && !fs.clusterSizes.contains(clusterSize) {
            fail("--cluster-size for \(fs.rawValue) must be one of \(fs.clusterSizes.dropFirst().map(String.init).joined(separator: ", "))")
        }
        if freeDOS && (fs != .fat32 || scheme != .mbr) { fail("--freedos needs --fs fat32 and --scheme mbr") }
        if dosKeyboard != nil && !freeDOS { fail("--keyboard needs --freedos") }
        let disk = try Disk.validateTarget(args[0], allowVirtual: virtual)
        if !yes { confirm(disk) }
        let printer = ProgressPrinter()
        let cancelled = CancelFlag()
        let sig = installSIGINT { cancelled.value = true }
        defer { sig.cancel(); printer.finish() }
        try Writer.format(disk.id, fileSystem: fs, label: label, scheme: scheme,
                          clusterSize: clusterSize, quickFormat: !fullFormat, badBlocksPasses: badBlocks, freeDOS: freeDOS, dosKeyboard: dosKeyboard,
                          allowVirtual: virtual, cancelled: { cancelled.value },
                          log: { printer.log($0) }, progress: { printer.update($0) })

    case "check":
        let yes = flag("--yes"), virtual = flag("--allow-virtual")
        let passes = parsePasses(value("--passes"), flag: "--passes", defaultValue: 1)
        rejectUnknownFlags()
        guard args.count == 1 else { fail("usage: muffin check <diskN> [--passes 1|2|4] [--yes]") }
        let disk = try Disk.validateTarget(args[0], allowVirtual: virtual)
        if !yes { confirm(disk) }
        let printer = ProgressPrinter()
        let cancelled = CancelFlag()
        let sig = installSIGINT { cancelled.value = true }
        defer { sig.cancel(); printer.finish() }
        let bad = try DiskCheck.checkBadBlocks(disk.id, passes: passes, allowVirtual: virtual,
                                               cancelled: { cancelled.value },
                                               log: { printer.log($0) }, progress: { printer.update($0) })
        if bad > 0 { fail("\(bad) bad sector(s) found on \(disk.id)") }

    case "save":
        let virtual = flag("--allow-virtual")
        rejectUnknownFlags()
        guard args.count == 2 else { fail("usage: muffin save <diskN> <output.img>") }
        let disk = try Disk.validateTarget(args[0], allowVirtual: virtual)
        let outURL = URL(fileURLWithPath: args[1])
        let printer = ProgressPrinter()
        let cancelled = CancelFlag()
        let sig = installSIGINT { cancelled.value = true }
        defer { sig.cancel(); printer.finish() }
        try Writer.saveImage(disk.id, to: outURL, allowVirtual: virtual,
                             cancelled: { cancelled.value }, log: { printer.log($0) }, progress: { printer.update($0) })

    case "hash":
        rejectUnknownFlags()
        guard args.count == 1 else { fail("usage: muffin hash <image>") }
        let url = URL(fileURLWithPath: args[0])
        let printer = ProgressPrinter()
        let cancelled = CancelFlag()
        let sig = installSIGINT { cancelled.value = true }
        let hashes = try imageHashes(url, cancelled: { cancelled.value }, progress: { printer.update($0) })
        sig.cancel()
        printer.finish()
        for (name, value) in hashes {
            print("\(name): \(value)")
        }

    case "download":
        let list = flag("--list"), printURL = flag("--print-url")
        let releaseIndex = positiveInt(value("--release"), flag: "--release", defaultValue: 1) - 1
        let editionIndex = positiveInt(value("--edition"), flag: "--edition", defaultValue: 1) - 1
        let lang = value("--lang"), arch = (value("--arch") ?? "x64").lowercased()
        let out = URL(fileURLWithPath: value("--out") ?? (NSHomeDirectory() + "/Downloads"))
        rejectUnknownFlags()
        guard args.isEmpty else { fail("usage: muffin download [download options]") }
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
            if let lang {
                language = languages.first { $0.name.caseInsensitiveCompare(lang) == .orderedSame }
                    ?? languages.first { $0.name.localizedCaseInsensitiveContains(lang) }
            } else {
                language = WindowsDownload.preferredLanguage(languages) ?? languages.first
            }
            guard let language else { fail("language '\(lang ?? "")' not offered; see --list") }
            let links = try await WindowsDownload.links(language, release: release)
            if printURL { for l in links { print("\(l.arch): \(l.url.absoluteString)") }; return }
            guard let link = links.first(where: { $0.arch.lowercased() == arch }) else {
                fail("no \(arch) ISO; available: \(links.map(\.arch).joined(separator: ", "))")
            }
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            print("Downloading \(link.fileName) (\(language.name), \(link.arch)) to \(out.path)...")
            let printer = ProgressPrinter()
            let iso = try await WindowsDownload.download(link, to: out.appendingPathComponent(link.fileName)) { p in
                printer.update(p)
            }
            printer.finish()
            print("Saved \(iso.path)")
        }

    default:
        print(usage)
        exit(1)
    }
} catch {
    fail("\(error)")
}
