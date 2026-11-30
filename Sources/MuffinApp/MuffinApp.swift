import AppKit
import MuffinCore
import SwiftUI
import UniformTypeIdentifiers

enum Layout: String, CaseIterable {
    case rufus = "Rufus"
    case mac = "Mac"
}

@main
struct MuffinApp: App {
    @AppStorage("layout") private var layout: Layout = .rufus

    init() {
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
                Button("Licenses & Third-Party Notices") {
                    // Shipped in Contents/Resources by scripts/bundle.sh
                    if let url = Bundle.main.url(forResource: "THIRD_PARTY_NOTICES", withExtension: "md") {
                        NSWorkspace.shared.open(url)
                    } else if let url = URL(string: "https://github.com/pbatard/rufus") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
            CommandGroup(after: .toolbar) {
                Picker("Layout", selection: $layout) {
                    ForEach(Layout.allCases, id: \.self) { Text("\($0.rawValue) Layout").tag($0) }
                }
            }
        }
        Settings {
            Form {
                Picker("Layout", selection: $layout) {
                    Text("Rufus (classic)").tag(Layout.rufus)
                    Text("Mac").tag(Layout.mac)
                }
                .pickerStyle(.radioGroup)
            }
            .padding(20)
            .frame(width: 320)
        }
    }
}

enum BootSelection: Hashable { case image, nonBootable }

/// Cancel flag readable from background work.
final class CancelFlag: @unchecked Sendable { var value = false }

@MainActor
final class Model: ObservableObject {
    // Drive properties
    @Published var disks: [Disk] = []
    @Published var diskID: String?
    @Published var listUSBHardDrives = false
    @Published var boot: BootSelection = .image
    @Published var image: URL?
    @Published var info: ImageInfo?
    @Published var scheme: WriteOptions.Scheme = .gpt
    // Format options
    @Published var label = ""
    @Published var fileSystem: Writer.FileSystem = .fat32
    @Published var windowsFS: WindowsFileSystem = .fat32
    // Windows User Experience
    @Published var wue: UnattendOptions = .rufusDefault
    @Published var username = NSUserName()
    // Status
    @Published var status = "READY"
    @Published var progress = 0.0
    @Published var log: [String] = []
    @Published var busy = false
    @Published var started: Date?
    @Published var elapsed: TimeInterval = 0
    // Dialogs (shared by both layouts)
    @Published var hashes: [(String, String)]?
    @Published var showWUE = false
    @Published var confirmErase = false
    @Published var showLog = false
    @Published var showAbout = false
    @Published var showDownload = false

    private var writer: Writer?
    private var downloadTask: Task<Void, Never>?
    private let cancelFlag = CancelFlag()
    private var timer: Timer?

    var disk: Disk? { disks.first { $0.id == diskID } }
    var isWindows: Bool { boot == .image && info?.isWindows == true }
    var isDD: Bool { boot == .image && info != nil && !isWindows }
    var targetSystem: String { scheme == .gpt ? "UEFI (non CSM)" : "BIOS (or UEFI-CSM)" }
    var canStart: Bool { !busy && disk != nil && (boot == .nonBootable || info != nil) }
    var statusText: String { busy ? "\(status) \(Int(progress * 100))%" : status }
    var elapsedText: String { Duration.seconds(Int(elapsed)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))) }

    func refreshDisks() {
        disks = (try? Disk.list(all: listUSBHardDrives)) ?? []
        if disk == nil { diskID = disks.first?.id }
    }

    func append(_ line: String) { log.append(line) }

    func choose(_ url: URL) {
        boot = .image
        image = url
        status = "Analyzing image..."
        background({ try ImageInfo.inspect(url) }) { result in
            switch result {
            case .success(let info):
                self.info = info
                self.label = Writer.fatLabel(info.volumeLabel ?? "MUFFIN")
                self.scheme = .gpt
                self.status = "READY"
                self.append("Image: \(info.summary)")
            case .failure(let error):
                self.info = nil
                self.status = "READY"
                self.append("ERROR: \(error)")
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

    private func begin(_ what: String) {
        busy = true
        cancelFlag.value = false
        progress = 0
        status = what
        started = Date()
        elapsed = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in if let s = self.started { self.elapsed = Date().timeIntervalSince(s) } }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        busy = false
        writer = nil
        downloadTask = nil
        timer?.invalidate()
        switch result {
        case .success: status = "READY"; progress = 1
        case .failure(let error):
            status = cancelFlag.value ? "Cancelled" : "Failed"
            append("ERROR: \(error)")
        }
        refreshDisks()
    }

    /// Log lines also drive the status text while busy, like Rufus' "Copying ISO files..." etc.
    private var logLine: (String) -> Void {
        { line in
            Task { @MainActor in
                self.append(line)
                if self.busy, !line.hasPrefix("Target:"), !line.hasPrefix("WARNING") {
                    let short = line.components(separatedBy: " (").first ?? line
                    self.status = String(short.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).prefix(40))
                }
            }
        }
    }
    private var setProgress: @Sendable (Double) -> Void { { p in Task { @MainActor in self.progress = p } } }

    /// START: Windows images get the Windows User Experience dialog first (Rufus flow),
    /// unless the layout already shows those options inline.
    func requestStart(askWindowsOptions: Bool) {
        if isWindows && askWindowsOptions { showWUE = true } else { confirmErase = true }
    }

    func start() {
        guard let disk else { return }
        let target = disk.id
        if boot == .nonBootable {
            let (fs, label, scheme, log) = (fileSystem, self.label, self.scheme, logLine)
            begin("Formatting...")
            background({ try Writer.format(target, fileSystem: fs, label: label, scheme: scheme, log: log) }, done: finish)
            return
        }
        guard let image else { return }
        var options = WriteOptions(mode: isWindows ? .windows : .dd)
        options.scheme = scheme
        options.label = label.isEmpty ? nil : label
        options.windowsFileSystem = windowsFS
        if isWindows {
            var o = wue
            if o.contains(.setUser) && Unattend.sanitizedUsername(username) == nil { o.remove(.setUser) }
            options.unattend = o.isEmpty ? nil : Unattend(options: o, username: username)
        }
        let writer = Writer(image: image, target: target, options: options, log: logLine, progress: setProgress)
        self.writer = writer
        begin(isWindows ? "Copying ISO files..." : "Writing image (DD)...")
        background({ try writer.run() }, done: finish)
    }

    func download(_ link: WindowsDownload.Link, to url: URL) {
        let progress = setProgress
        begin("Downloading ISO")
        append("Downloading \(link.url.lastPathComponent.components(separatedBy: "?").first ?? "") to \(url.path)")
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
        begin("Saving drive image...")
        background({
            try Writer.saveImage(target, to: url, cancelled: { flag.value }, log: log, progress: progress)
        }, done: finish)
    }

    func computeHashes() {
        guard let image else { return }
        let progress = setProgress
        begin("Computing image checksums...")
        background({ try imageHashes(image, progress: progress) }) { result in
            if case .success(let h) = result { self.hashes = h }
            self.finish(result.map { _ in () })
        }
    }

    func cancel() {
        cancelFlag.value = true
        writer?.cancel()
        downloadTask?.cancel()
    }

    // MARK: Panels

    func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.diskImage, UTType(filenameExtension: "iso"), UTType(filenameExtension: "img")].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let url = panel.url { choose(url) }
    }

    func pickSaveDrive() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(disk?.name ?? "drive").img"
        if panel.runModal() == .OK, let url = panel.url { saveDrive(to: url) }
    }

    func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "muffin.log"
        if panel.runModal() == .OK, let url = panel.url {
            try? log.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// Picks the layout and hosts the dialogs both layouts share.
struct ContentView: View {
    @StateObject private var m = Model()
    @AppStorage("layout") private var layout: Layout = .rufus

    var body: some View {
        Group {
            switch layout {
            case .rufus: RufusLayout(m: m)
            case .mac: MacLayout(m: m)
            }
        }
        .onAppear { m.refreshDisks() }
        .sheet(isPresented: $m.showWUE) { WUESheet(m: m) }
        .sheet(isPresented: $m.showLog) { LogSheet(m: m) }
        .sheet(isPresented: $m.showDownload) { DownloadSheet(m: m) }
        .sheet(isPresented: Binding(get: { m.hashes != nil }, set: { if !$0 { m.hashes = nil } })) { HashSheet(m: m) }
        .alert("MUFFIN", isPresented: $m.confirmErase) {
            Button("OK", role: .destructive) { m.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("WARNING: ALL DATA ON DEVICE '\(m.disk?.label ?? "")' WILL BE DESTROYED.\nTo continue with this operation, click OK. To quit click CANCEL.")
        }
        .alert("MUFFIN 0.2.0", isPresented: $m.showAbout) {
            Button("OK") {}
        } message: {
            Text("Mac USB Flash & Format INstaller\n\nInspired by and reusing code from Rufus, Fido and UEFI:NTFS by Pete Batard (GPLv3), ms-sys by Henrik Carlqvist (GPLv2+) and ntfs-3g by Tuxera (LGPLv2+/GPLv2+). Uses wimlib by Eric Biggers.\n\nLicensed under the GNU GPL v3. See Help › Licenses & Third-Party Notices.")
        }
    }
}

/// Windows User Experience toggle bound to one option flag.
@MainActor
func wueToggle(_ m: Model, _ title: String, _ flag: UnattendOptions) -> some View {
    Toggle(title, isOn: Binding(
        get: { m.wue.contains(flag) },
        set: { if $0 { m.wue.insert(flag) } else { m.wue.remove(flag) } }))
}

let wueOptions: [(String, UnattendOptions)] = [
    ("Remove requirement for 4GB+ RAM, Secure Boot and TPM 2.0", .bypassSecureBootTPMRAM),
    ("Remove requirement for an online Microsoft account", .noOnlineAccount),
    ("Disable data collection (Skip privacy questions)", .noDataCollection),
    ("Prevent Windows To Go from accessing internal disks", .offlineInternalDrives),
    ("Disable BitLocker automatic device encryption", .disableBitLocker),
    ("Remove unwanted apps and enable QoL improvements", .qolEnhancements),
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
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 24)
        .animation(.linear(duration: 0.2), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status")
        .accessibilityValue(text)
    }
}
