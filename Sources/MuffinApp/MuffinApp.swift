import AppKit
import MuffinCore
import SwiftUI
import UniformTypeIdentifiers

enum Layout: String, CaseIterable {
    case mac = "Mac"
    case rufus = "Rufus"
}

@main
struct MuffinApp: App {
    @AppStorage("layout") private var layout: Layout = .mac
    @AppStorage(languageKey) private var language = ""

    init() {
        #if DEBUG
        if let idx = CommandLine.arguments.firstIndex(of: "--ui-audit") {
            let outDir = idx + 1 < CommandLine.arguments.count ? CommandLine.arguments[idx + 1] : "/tmp/muffin-ui-snapshots"
            NSApplication.shared.setActivationPolicy(.accessory)
            let code = UIAudit.run(outputDir: outDir)
            exit(code)
        }
        #endif
        // Needed when launched as a bare SwiftPM executable (no .app bundle).
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    var body: some Scene {
        WindowGroup("MUFFIN") {
            ContentView()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .help) {
                Button(L("IDC_ABOUT_LICENSE") + " / Third-Party Notices") {
                    NotificationCenter.default.post(name: .openMuffinLicense, object: nil)
                }
            }
            CommandGroup(after: .toolbar) {
                Picker(L("MUFFIN_LAYOUT"), selection: $layout) {
                    Text("Mac").tag(Layout.mac)
                    Text("Rufus").tag(Layout.rufus)
                }
            }
        }
        Settings {
            Form {
                Picker(L("MUFFIN_LAYOUT"), selection: $layout) {
                    Text("Mac").tag(Layout.mac)
                    Text("Rufus (classic)").tag(Layout.rufus)
                }
                .pickerStyle(.radioGroup)
                Picker(L("MUFFIN_LANGUAGE"), selection: $language) {
                    Text(L("MUFFIN_SYSTEM")).tag("")
                    ForEach(supportedLanguages, id: \.code) { Text($0.name).tag($0.code) }
                }
            }
            .padding(20)
            .frame(width: 360)
            .id(language)
        }
    }
}

extension Notification.Name {
    static let openMuffinLicense = Notification.Name("openMuffinLicense")
}

func noticesText() -> String {
    if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md"),
       let s = try? String(contentsOf: url, encoding: .utf8) {
        return s
    }
    return """
    MUFFIN 1.1.1 — Mac USB Flash & Format INstaller
    License: GNU General Public License v3.0 (GPL-3.0-or-later)

    Third-Party Components:
    • Rufus (https://github.com/pbatard/rufus) by Pete Batard — GPL-3.0-or-later
    • Rufus translations (res/loc/rufus.loc) by the Rufus translators — GPL-3.0-or-later
    • Fido (https://github.com/pbatard/Fido) by Pete Batard — GPL-3.0-or-later
    • UEFI:NTFS (https://github.com/pbatard/uefi-ntfs) by Pete Batard — GPL-2.0-or-later / GPL-3.0-or-later
    • ms-sys (https://ms-sys.sourceforge.net/) by Henrik Carlqvist — GPL-2.0-or-later
    • ntfs-3g / mkntfs (https://github.com/tuxera/ntfs-3g) by Tuxera — LGPL-2.0-or-later / GPL-2.0-or-later
    • wimlib 1.14.5 (https://wimlib.net) by Eric Biggers — GPL-3.0-or-later / LGPL-3.0-or-later
    • Syslinux 4.07–6.04 (https://www.syslinux.org) by H. Peter Anvin et al. — GPL-2.0-or-later
    • GRUB 2.00–2.16 core.img (https://www.gnu.org/software/grub/), as built for Rufus — GPL-3.0-or-later
    • FreeDOS 1.4 kernel, FreeCOM, KEYB, DISPLAY, MODE, CPIDOS (https://www.freedos.org) — GPL-2.0-or-later
    • e2fsprogs libext2fs (https://e2fsprogs.sourceforge.net) by Theodore Ts'o et al. — LGPL-2.0
    """
}

func openNotices(fallbackShowLicense: (() -> Void)? = nil) {
    // Shipped in Contents/Resources by scripts/bundle.sh
    if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
        NSWorkspace.shared.open(url)
    } else {
        fallbackShowLicense?()
    }
}

enum BootSelection: Hashable { case image, nonBootable, freeDOS }

/// What the status bar says: a Rufus message (MSG_xxx) plus an optional argument;
/// a nil argument means "show the percentage".
struct Phase: Equatable {
    var key: String
    var arg: String? = nil
    static let ready = Phase(key: "MSG_210")
    static let cancelled = Phase(key: "MSG_211")
    static let failed = Phase(key: "MSG_212")
}

/// Cancel flag readable from background work.
final class CancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var _value = false
    var value: Bool {
        get { lock.lock(); defer { lock.unlock() }; return _value }
        set { lock.lock(); _value = newValue; lock.unlock() }
    }
}

@MainActor
final class Model: ObservableObject {
    // Drive properties
    @Published var disks: [Disk] = []
    @Published var diskID: String?
    @Published var listUSBHardDrives = false
    @Published var boot: BootSelection = .image {
        didSet {
            guard boot == .freeDOS else { return }
            (scheme, fileSystem, clusterSize) = (.mbr, .fat32, 0)
            if label.isEmpty { label = "FREEDOS" }
        }
    }
    @Published var image: URL?
    @Published var info: ImageInfo?
    @Published var scheme: WriteOptions.Scheme = .gpt
    /// Linux & co: ISO Image mode (FAT32 copy) instead of DD Image mode
    @Published var isoMode = false
    /// ISO Image mode: persistent partition size in bytes (0 = none)
    @Published var persistence: Double = 0
    // Format options
    @Published var label = ""
    @Published var fileSystem: Writer.FileSystem = .fat32 {
        didSet { if !clusterChoices.contains(clusterSize) { clusterSize = 0 } }
    }
    @Published var windowsFS: WindowsFileSystem = .fat32
    @Published var clusterSize = 0
    @Published var quickFormat = true
    @Published var badBlocks = false
    @Published var badBlocksPasses = 1
    // Windows User Experience
    @Published var wue: UnattendOptions = .rufusDefault
    @Published var username = NSUserName()
    // Status
    @Published var phase: Phase = .ready
    @Published var progress = 0.0
    @Published var log: [String] = []
    @Published var busy = false
    @Published var finishedDisk: String?      // drive just written: offer Eject
    @Published var started: Date?
    @Published var elapsed: TimeInterval = 0
    // Dialogs (shared by both layouts)
    @Published var hashes: [(String, String)]?
    @Published var showWUE = false
    @Published var confirmErase = false
    @Published var showLog = false
    @Published var showAbout = false
    @Published var showDownload = false
    @Published var showLicense = false
    @Published var errorMessage: String?

    private var writer: Writer?
    private var downloadTask: Task<Void, Never>?
    private let cancelFlag = CancelFlag()
    private var timer: Timer?
    private var diskWatcher: Timer?
    private var refreshingDisks = false
    private var lastAutoLabel = ""

    deinit {
        diskWatcher?.invalidate()
        timer?.invalidate()
    }

    /// Cluster sizes the selected file system takes (0 = default); just [0] when there's no choice.
    var clusterChoices: [Int] {
        if isWindows { return windowsFS == .ntfs ? Writer.FileSystem.ntfs.clusterSizes : [0] }
        return boot == .nonBootable ? fileSystem.clusterSizes : [0]
    }

    var disk: Disk? { disks.first { $0.id == diskID } }
    var isWindows: Bool { boot == .image && info?.isWindows == true }
    var canUseISOMode: Bool { boot == .image && info?.supportsISOMode == true }
    var isISOMode: Bool { canUseISOMode && isoMode }
    var isDD: Bool { boot == .image && info != nil && !isWindows && !isISOMode }
    var targetSystem: String {
        if isDD { return L("MSG_033") }
        if boot == .freeDOS { return L("MSG_031") }
        return scheme == .gpt ? L("MSG_032") : isISOMode ? L("MSG_033") : L("MSG_031")
    }
    var canStart: Bool { !busy && disk != nil && (boot != .image || info != nil) }
    /// Largest persistent partition that leaves room for the ISO's files.
    var maxPersistence: Double {
        guard let disk, let info else { return 0 }
        return Double(max(0, disk.size - info.size - 512 * 1024 * 1024))
    }
    var persistenceText: String {
        persistence < 1 ? L("MSG_124") : ByteCountFormatter.string(fromByteCount: Int64(persistence), countStyle: .file)
    }
    var isReady: Bool { phase == .ready }
    var elapsedText: String { Duration.seconds(Int(elapsed)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))) }

    var statusText: String {
        let pct = "\(Int(progress * 100))%"
        let text = L(phase.key, phase.arg ?? pct)
        let hasPlaceholder = L(phase.key).contains("%@")
        return busy && (phase.arg != nil || !hasPlaceholder) ? "\(text) \(pct)" : text
    }

    /// Image summary in the UI language.
    var imageDescription: String? {
        guard let info else { return nil }
        let kind: String
        if info.isWindows { kind = "Windows" }
        else if let compressed = info.compressedFormat { kind = "\(L("MSG_095")) (\(compressed.rawValue))" }
        else { kind = info.isHybrid ? "ISOHybrid" : info.isISO9660 ? "ISO" : L("MSG_095") }
        return L("MSG_274", kind) + " · " + ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file)
    }

    func refreshDisks() {
        guard !refreshingDisks else { return }
        refreshingDisks = true
        let all = listUSBHardDrives
        Task.detached {
            let list = (try? Disk.list(all: all)) ?? []
            await MainActor.run {
                self.refreshingDisks = false
                if list != self.disks { self.disks = list }
                if self.disk == nil { self.diskID = self.disks.first?.id }
            }
        }
    }

    /// Plugging a stick in shows up without pressing anything.
    func watchDisks() {
        refreshDisks()
        diskWatcher?.invalidate()
        diskWatcher = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            Task { @MainActor in if !self.busy { self.refreshDisks() } }
        }
    }

    func append(_ line: String) { log.append(line) }

    private func defaultLabel(for info: ImageInfo) -> String {
        let raw = info.volumeLabel ?? "MUFFIN"
        return (info.isWindows && windowsFS == .ntfs) ? Writer.ntfsLabel(raw) : Writer.fatLabel(raw)
    }

    func syncLabelForFileSystem() {
        guard let info, info.isWindows else { return }
        let target = defaultLabel(for: info)
        if label.isEmpty || label == lastAutoLabel {
            label = target
        } else if windowsFS == .fat32 {
            label = Writer.fatLabel(label)
        }
        lastAutoLabel = target
    }

    func choose(_ url: URL) {
        boot = .image
        image = url
        info = nil
        finishedDisk = nil
        background({ try ImageInfo.inspect(url) }) { result in
            guard self.image == url else { return }
            switch result {
            case .success(let info):
                self.info = info
                let auto = self.defaultLabel(for: info)
                self.label = auto
                self.lastAutoLabel = auto
                self.scheme = .gpt
                self.isoMode = info.recommendedMode == .iso
                self.persistence = 0
                self.append("Image: \(info.summary)")
            case .failure(let error):
                self.info = nil
                self.append("ERROR: \(error)")
                self.errorMessage = error.localizedDescription
            }
        }
    }

    /// Run blocking work off the main thread, then come back.
    private func background<T>(_ work: @escaping @Sendable () throws -> T, done: @escaping (Result<T, Error>) -> Void) {
        Task.detached {
            let result = Result { try work() }
            await MainActor.run { done(result) }
        }
    }

    private func begin(_ phase: Phase) {
        busy = true
        cancelFlag.value = false
        finishedDisk = nil
        progress = 0
        self.phase = phase
        started = Date()
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in if let s = self.started { self.elapsed = Date().timeIntervalSince(s) } }
        }
    }

    private func finish(_ result: Result<Void, Error>, wroteDisk: String? = nil) {
        busy = false
        writer = nil
        downloadTask = nil
        timer?.invalidate()
        switch result {
        case .success:
            phase = .ready
            progress = 1
            finishedDisk = wroteDisk
        case .failure(let error):
            let wasCancelled = cancelFlag.value || (error is CancellationError) || ((error as? URLError)?.code == .cancelled)
            phase = wasCancelled ? .cancelled : .failed
            append("ERROR: \(error)")
            if !wasCancelled {
                errorMessage = error.localizedDescription
            }
        }
        refreshDisks()
    }

    /// Writer log lines (English) mapped to Rufus' localized status messages.
    static func phase(for line: String) -> Phase? {
        func has(_ s: String) -> Bool { line.contains(s) }
        if line.hasPrefix("Checking bad blocks") { return Phase(key: "MUFFIN_BAD_BLOCKS_CHECKING") }
        if line.hasPrefix("Zeroing") { return Phase(key: "MUFFIN_ZEROING") }
        if line.hasPrefix("Formatting"), let fs = line.components(separatedBy: " as ").dropFirst().first?.split(separator: " ").first {
            return Phase(key: "MSG_222", arg: fs == "ExFAT" ? "exFAT" : String(fs))
        }
        if line.hasPrefix("Installing Syslinux") { return Phase(key: "MSG_234", arg: String(line.dropFirst(20).prefix(4))) }
        if line.hasPrefix("Partitioning") { return Phase(key: "MSG_238", arg: has("(MBR)") ? "MBR" : "GPT") }
        if line.hasPrefix("Copying") { return Phase(key: "MSG_231") }
        if line.hasPrefix("Splitting") { return Phase(key: "MUFFIN_SPLIT") }
        if line.hasPrefix("Writing BIOS boot code") { return Phase(key: "MSG_228") }
        if line.hasPrefix("Writing UEFI:NTFS") { return Phase(key: "MUFFIN_UEFI_NTFS") }
        if line.hasPrefix("Writing") { return Phase(key: "MSG_261") }
        if line.hasPrefix("Requesting administrator") { return Phase(key: "MUFFIN_ADMIN") }
        if line.hasPrefix("Saving") { return Phase(key: "MSG_304") }
        if ["Preparing Windows", "Created empty", "Added setup", "Adding Autounattend", "Added Autounattend", "Created sources"]
            .contains(where: line.hasPrefix) { return Phase(key: "MSG_326") }
        return nil
    }

    private var logLine: (String) -> Void {
        { line in
            Task { @MainActor in
                self.append(line)
                if self.busy, let p = Model.phase(for: line) { self.phase = p }
            }
        }
    }
    private var setProgress: @Sendable (Double) -> Void { { p in Task { @MainActor in self.progress = p } } }

    /// START: the Rufus layout asks for Windows options in a dialog first; the Mac layout shows them inline.
    func requestStart(askWindowsOptions: Bool) {
        if isWindows && askWindowsOptions { showWUE = true } else { confirmErase = true }
    }

    func start() {
        guard let disk else { return }
        let target = disk.id
        let passes = badBlocks ? badBlocksPasses : 0
        if boot != .image {
            let freeDOS = boot == .freeDOS
            let (fs, label, scheme, cluster, quick, log, progress, flag) = (
                freeDOS ? .fat32 : fileSystem, self.label, freeDOS ? .mbr : self.scheme,
                clusterChoices.contains(clusterSize) ? clusterSize : 0, quickFormat, logLine, setProgress, cancelFlag
            )
            let initial = passes > 0
                ? Phase(key: "MUFFIN_BAD_BLOCKS_CHECKING")
                : !quick ? Phase(key: "MUFFIN_ZEROING")
                : Phase(key: "MSG_222", arg: fs.rawValue)
            begin(initial)
            background({
                try Writer.format(target, fileSystem: fs, label: label, scheme: scheme,
                                  clusterSize: cluster, quickFormat: quick, badBlocksPasses: passes, freeDOS: freeDOS,
                                  cancelled: { flag.value }, log: log, progress: progress)
            }) {
                self.finish($0, wroteDisk: target)
            }
            return
        }
        guard let image else { return }
        var options = WriteOptions(mode: isWindows ? .windows : isISOMode ? .iso : .dd)
        options.persistenceSize = isISOMode && info?.persistence != nil ? Int64(persistence) : 0
        options.scheme = scheme
        options.label = label.isEmpty ? nil : label
        options.windowsFileSystem = windowsFS
        options.clusterSize = clusterChoices.contains(clusterSize) ? clusterSize : 0
        options.quickFormat = quickFormat
        options.badBlocksPasses = passes
        if isWindows {
            var o = wue
            if o.contains(.setUser) && Unattend.sanitizedUsername(username) == nil { o.remove(.setUser) }
            options.unattend = o.isEmpty ? nil : Unattend(options: o, username: username)
        }
        let writer = Writer(image: image, target: target, options: options, log: logLine, progress: setProgress)
        self.writer = writer
        let initial = passes > 0
            ? Phase(key: "MUFFIN_BAD_BLOCKS_CHECKING")
            : !quickFormat ? Phase(key: "MUFFIN_ZEROING")
            : Phase(key: isWindows ? "MSG_231" : "MSG_261")
        begin(initial)
        background({ try writer.run() }) { self.finish($0, wroteDisk: target) }
    }

    func download(_ link: WindowsDownload.Link, to url: URL) {
        let progress = setProgress
        begin(Phase(key: "MSG_241"))
        append("Downloading \(link.fileName) to \(url.path)")
        downloadTask = Task {
            do {
                let iso = try await WindowsDownload.download(link, to: url, progress: progress)
                finish(.success(()))
                append("Saved \(iso.path)")
                choose(iso)
            } catch {
                finish(.failure(error))
            }
        }
    }

    func saveDrive(to url: URL) {
        guard let disk else { return }
        let target = disk.id
        let (log, progress, flag) = (logLine, setProgress, cancelFlag)
        begin(Phase(key: "MSG_304"))
        background({
            try Writer.saveImage(target, to: url, cancelled: { flag.value }, log: log, progress: progress)
        }) { self.finish($0) }
    }

    func computeHashes() {
        guard let image else { return }
        let (progress, flag) = (setProgress, cancelFlag)
        begin(Phase(key: "MSG_271"))
        background({ try imageHashes(image, cancelled: { flag.value }, progress: progress) }) { result in
            if case .success(let h) = result { self.hashes = h }
            self.finish(result.map { _ in () })
        }
    }

    func eject() {
        guard let id = finishedDisk else { return }
        background({ try Disk.eject(id) }) { result in
            switch result {
            case .success:
                self.append("Ejected \(id).")
                self.finishedDisk = nil
            case .failure(let error):
                self.append("ERROR: \(error)")
                self.errorMessage = error.localizedDescription
            }
            self.refreshDisks()
        }
    }

    func cancel() {
        cancelFlag.value = true
        if busy { phase = Phase(key: "MSG_201") }
        writer?.cancel()
        downloadTask?.cancel()
    }

    // MARK: Panels

    func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [
            .diskImage, .gzip, .bz2, .zip,
            UTType(filenameExtension: "iso"),
            UTType(filenameExtension: "img"),
            UTType(filenameExtension: "xz"),
        ].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let url = panel.url { choose(url) }
    }

    func pickSaveDrive() {
        let panel = NSSavePanel()
        let rawName = (disk?.name ?? "drive").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        panel.nameFieldStringValue = "\(rawName).img"
        if panel.runModal() == .OK, let url = panel.url { saveDrive(to: url) }
    }

    func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "muffin.log"
        if panel.runModal() == .OK, let url = panel.url {
            try? log.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// Drag and drop an image onto the window.
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !busy, let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            if let url { Task { @MainActor in self.choose(url) } }
        }
        return true
    }
}

/// Picks the layout and hosts the dialogs both layouts share.
struct ContentView: View {
    @StateObject private var m = Model()
    @AppStorage("layout") private var layout: Layout = .mac
    @AppStorage(languageKey) private var language = ""

    var body: some View {
        Group {
            switch layout {
            case .mac: MacLayout(m: m)
            case .rufus: RufusLayout(m: m)
            }
        }
        .id(language)    // re-render every string when the language changes
        .environment(\.layoutDirection, layoutDirection(for: language))
        .onAppear { m.watchDisks() }
        .onDrop(of: [.fileURL], isTargeted: nil) { m.handleDrop($0) }
        .sheet(isPresented: $m.showWUE) { WUESheet(m: m) }
        .sheet(isPresented: $m.showLog) { LogSheet(m: m) }
        .sheet(isPresented: $m.showDownload) { DownloadSheet(m: m) }
        .sheet(isPresented: $m.showLicense) { LicenseSheet(m: m) }
        .sheet(isPresented: Binding(get: { m.hashes != nil }, set: { if !$0 { m.hashes = nil } })) { HashSheet(m: m) }
        .onReceive(NotificationCenter.default.publisher(for: .openMuffinLicense)) { _ in
            openNotices(fallbackShowLicense: { m.showLicense = true })
        }
        .alert("MUFFIN", isPresented: $m.confirmErase) {
            Button(L("IDOK"), role: .destructive) { m.start() }
            Button(L("MSG_007"), role: .cancel) {}
        } message: {
            Text(L("MSG_003", m.disk?.label ?? ""))
        }
        .alert(L("MSG_042"), isPresented: Binding(get: { m.errorMessage != nil }, set: { if !$0 { m.errorMessage = nil } })) {
            Button(L("IDOK"), role: .cancel) {}
        } message: {
            Text(m.errorMessage ?? "")
        }
        .alert(L("IDD_ABOUTBOX"), isPresented: $m.showAbout) {
            Button(L("IDC_ABOUT_LICENSE")) { openNotices(fallbackShowLicense: { m.showLicense = true }) }
            Button(L("IDOK"), role: .cancel) {}
        } message: {
            Text("MUFFIN 1.1.1 · Mac USB Flash & Format INstaller\n\nBased on Rufus, Fido and UEFI:NTFS by Pete Batard (GPLv3), ms-sys by Henrik Carlqvist (GPLv2+), ntfs-3g by Tuxera (LGPLv2+/GPLv2+), wimlib 1.14.5 by Eric Biggers (GPLv3+/LGPLv3+), Syslinux (GPLv2+), GRUB (GPLv3+), FreeDOS (GPLv2+) and e2fsprogs (LGPLv2). Translations from the Rufus project.\n\nGNU GPL v3")
        }
    }
}

/// Windows User Experience toggle bound to one option flag.
@MainActor
func wueToggle(_ m: Model, _ title: String, _ flag: UnattendOptions) -> some View {
    Toggle(title, isOn: Binding(
        get: { m.wue.contains(flag) },
        set: { on in
            if on {
                m.wue.insert(flag)
                if flag == .forceSMode { m.wue.remove(.noOnlineAccount) }
                else if flag == .noOnlineAccount { m.wue.remove(.forceSMode) }
            } else {
                m.wue.remove(flag)
            }
        }))
}

/// Cluster size for the selected file system (Rufus' "Cluster size"); disabled when there's no choice.
@MainActor
func clusterSizePicker(_ m: Model, title: String = L("IDS_CLUSTER_SIZE_TXT")) -> some View {
    Picker(title, selection: Binding(
        get: { m.clusterChoices.contains(m.clusterSize) ? m.clusterSize : 0 },
        set: { m.clusterSize = $0 }
    )) {
        ForEach(m.clusterChoices, id: \.self) { size in
            Text(size == 0 ? L("MSG_030", "Auto") : "\(size / 1024) KB").tag(size)
        }
    }
    .disabled(m.clusterChoices.count < 2)
}

/// Non bootable file systems, as in Rufus' list (FreeDOS is FAT32 only).
@MainActor
func fileSystemPicker(_ m: Model, title: String = L("IDS_FILE_SYSTEM_TXT")) -> some View {
    Picker(title, selection: Binding(get: { m.fileSystem }, set: { m.fileSystem = $0 })) {
        ForEach(Writer.FileSystem.allCases, id: \.self) { fs in
            Text(fs == .fat32 ? L("MSG_030", "FAT32") : fs == .exfat ? "exFAT" : fs.rawValue).tag(fs)
        }
    }
    .disabled(m.boot == .freeDOS)
}

/// ISO Image mode vs DD Image mode for hybrid Linux ISOs (Rufus asks in a dialog; MUFFIN keeps it on screen).
@MainActor
func imageModePicker(_ m: Model, title: String = L("IDS_IMAGE_OPTION_TXT")) -> some View {
    let recommendISO = m.info?.recommendedMode == .iso
    return Picker(title, selection: Binding(get: { m.isoMode }, set: { m.isoMode = $0 })) {
        Text(L(recommendISO ? "MSG_276" : "MSG_277", L("MSG_036"))).tag(true)
        Text(L(recommendISO ? "MSG_277" : "MSG_276", L("MSG_095"))).tag(false)
    }
}

/// Persistent partition size for Ubuntu / Debian Live (Rufus' slider, 0 = no persistence).
@MainActor
func persistenceSlider(_ m: Model) -> some View {
    HStack(spacing: 8) {
        Slider(value: Binding(get: { m.persistence },
                              set: { m.persistence = ($0 / (256 * 1024 * 1024)).rounded() * 256 * 1024 * 1024 }),
               in: 0...max(m.maxPersistence, 1))
            .disabled(m.maxPersistence < 256 * 1024 * 1024)
        Text(m.persistenceText).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
    }
    .help(L("MSG_125"))
}

/// Windows options in Rufus' order, with Rufus' (translated) wording. Local account is handled separately.
let wueOptions: [(key: String, flag: UnattendOptions)] = [
    ("MSG_329", .bypassSecureBootTPMRAM),
    ("MSG_330", .noOnlineAccount),
    ("MSG_331", .noDataCollection),
    ("MSG_332", .offlineInternalDrives),
    ("MSG_335", .disableBitLocker),
    ("MSG_324", .qolEnhancements),
]

/// Rufus' expert-only Windows options.
let wueExpertOptions: [(key: String, flag: UnattendOptions)] = [
    ("MSG_346", .forceSMode),          // incompatible with the online account bypass (Rufus says so in the label)
    ("MSG_323", .applySkuSiPolicy),
]

/// Rufus-style status bar: the status text sits inside the bar, the fill shows progress.
struct StatusBar: View {
    let text: String
    let fraction: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 4).fill(Color(nsColor: .controlBackgroundColor))
                RoundedRectangle(cornerRadius: 4).fill(Color.green.opacity(0.75))
                    .frame(width: geo.size.width * min(max(fraction, 0), 1))
                RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor))
                Text(text).font(.callout.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 6)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.2), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("IDS_STATUS_TXT"))
        .accessibilityValue(text)
    }
}
