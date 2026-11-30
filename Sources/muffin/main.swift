import Foundation
import MuffinCore

let usage = """
MUFFIN - Mac USB Flash & Format INstaller

Usage:
  muffin list [--all]                      List removable drives (--all: include external HDD/SSD)
  muffin inspect <image>                   Show what MUFFIN detects in an image
  muffin write <image> <diskN> [options]   Make a bootable drive (ERASES diskN)
  muffin unattend [windows options]        Print the generated unattend.xml

Write options:
  --dd                    Raw copy (default for non-Windows images)
  --windows               Format + copy files (default for Windows ISOs)
  --scheme gpt|mbr        Partition scheme for Windows mode (default gpt; mbr adds BIOS boot)
  --label NAME            Volume label
  --yes                   Don't ask for confirmation

Windows options (Rufus "Windows User Experience"):
  --bypass-tpm            Remove requirement for Secure Boot, TPM 2.0 and 4GB+ RAM
  --no-online-account     Remove requirement for an online Microsoft account
  --user NAME             Create a local account with this name
  --no-data-collection    Disable data collection (skip privacy questions)
  --offline-drives        Prevent Windows To Go from accessing internal disks (SanPolicy)
  --disable-bitlocker     Disable automatic BitLocker device encryption
  --qol                   QoL tweaks (no OneDrive/Outlook/Teams/Copilot, classic menu...)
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

    default:
        print(usage)
        exit(1)
    }
} catch {
    fail("\(error)")
}
