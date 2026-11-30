import AppKit
import MuffinCore
import SwiftUI
import UniformTypeIdentifiers

@main
struct MuffinApp: App {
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
    // Windows User Experience (Rufus' post-START dialog)
    @Published var wue: UnattendOptions = .rufusDefault
    @Published var username = NSUserName()
    // Status
    @Published var status = "READY"
    @Published var progress = 0.0
    @Published var log: [String] = []
    @Published var busy = false
    @Published var started: Date?
    @Published var elapsed: TimeInterval = 0
    @Published var hashes: [(String, String)]?
    private var writer: Writer?
    private let cancelFlag = CancelFlag()
    private var timer: Timer?

    var disk: Disk? { disks.first { $0.id == diskID } }
    var isWindows: Bool { boot == .image && info?.isWindows == true }
    var isDD: Bool { boot == .image && info != nil && !isWindows }
    var targetSystem: String { scheme == .gpt ? "UEFI (non CSM)" : "BIOS (or UEFI-CSM)" }
    var canStart: Bool { !busy && disk != nil && (boot == .nonBootable || info != nil) }

    func refreshDisks() {
        disks = (try? Disk.list(all: listUSBHardDrives)) ?? []
        if disk == nil { diskID = disks.first?.id }
    }

    func append(_ line: String) { log.append(line) }

    func choose(_ url: URL) {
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
    private var setProgress: (Double) -> Void { { p in Task { @MainActor in self.progress = p } } }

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
    }
}

struct ContentView: View {
    @StateObject private var m = Model()
    @State private var showAdvancedDrive = false
    @State private var showAdvancedFormat = false
    @State private var showWUE = false
    @State private var confirmErase = false
    @State private var showLog = false
    @State private var showAbout = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Drive Properties")
            field("Device") {
                HStack(spacing: 6) {
                    Picker("", selection: $m.diskID) {
                        if m.disks.isEmpty { Text("").tag(String?.none) }
                        ForEach(m.disks) { Text($0.label).tag(Optional($0.id)) }
                    }.labelsHidden()
                    iconButton("square.and.arrow.down", "Save the drive to an image") { saveDrive() }
                        .disabled(m.busy || m.disk == nil)
                }
            }
            field("Boot selection") {
                HStack(spacing: 6) {
                    Picker("", selection: $m.boot) {
                        Text(m.image.map { $0.lastPathComponent } ?? "Disk or ISO image (Please select)").tag(BootSelection.image)
                        Text("Non bootable").tag(BootSelection.nonBootable)
                    }.labelsHidden()
                    iconButton("number", "Compute image checksums") { m.computeHashes() }
                        .disabled(m.busy || m.image == nil || m.boot != .image)
                    Button("SELECT") { pickImage() }.disabled(m.busy || m.boot != .image)
                }
            }
            if m.isWindows {
                field("Image option") {
                    Picker("", selection: .constant(0)) {
                        Text("Standard Windows installation").tag(0)
                        Text("Windows To Go (not available on macOS)").tag(1)
                    }.labelsHidden()
                }
            }
            HStack(alignment: .top, spacing: 12) {
                field("Partition scheme") {
                    Picker("", selection: $m.scheme) {
                        Text("GPT").tag(WriteOptions.Scheme.gpt)
                        Text("MBR").tag(WriteOptions.Scheme.mbr)
                    }.labelsHidden().disabled(m.isDD)
                }
                field("Target system") {
                    Picker("", selection: .constant(0)) {
                        Text(m.isDD ? "BIOS or UEFI" : m.targetSystem).tag(0)
                    }.labelsHidden().disabled(true)
                }
            }
            DisclosureGroup("Show advanced drive properties", isExpanded: $showAdvancedDrive) {
                VStack(alignment: .leading) {
                    Toggle("List USB Hard Drives", isOn: $m.listUSBHardDrives)
                        .onChange(of: m.listUSBHardDrives) { _ in m.refreshDisks() }
                }.padding(.top, 4)
            }.font(.callout)

            header("Format Options")
            field("Volume label") {
                TextField("", text: $m.label).disabled(m.isDD)
            }
            HStack(alignment: .top, spacing: 12) {
                field("File system") {
                    Picker("", selection: $m.fileSystem) {
                        Text("FAT32 (Default)").tag(Writer.FileSystem.fat32)
                        if m.boot == .nonBootable { Text("exFAT").tag(Writer.FileSystem.exfat) }
                    }.labelsHidden().disabled(m.boot != .nonBootable)
                }
                field("Cluster size") {
                    Picker("", selection: .constant(0)) { Text("Default").tag(0) }.labelsHidden().disabled(true)
                }
            }
            DisclosureGroup("Show advanced format options", isExpanded: $showAdvancedFormat) {
                VStack(alignment: .leading) {
                    Toggle("Quick format", isOn: .constant(true)).disabled(true)
                    Toggle("Check device for bad blocks (not available on macOS)", isOn: .constant(false)).disabled(true)
                }.padding(.top, 4)
            }.font(.callout)

            header("Status")
            StatusBar(text: m.busy ? "\(m.status) \(Int(m.progress * 100))%" : m.status,
                      fraction: m.busy ? m.progress : (m.status == "READY" ? 1 : 0))

            HStack(spacing: 6) {
                iconButton("info.circle", "About") { showAbout = true }
                iconButton("doc.text", "Log") { showLog = true }
                Spacer()
                Button("START") {
                    if m.isWindows { showWUE = true } else { confirmErase = true }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!m.canStart)
                Button(m.busy ? "CANCEL" : "CLOSE") {
                    if m.busy { m.cancel() } else { NSApplication.shared.terminate(nil) }
                }
            }
            HStack {
                Text("\(m.disks.count) device\(m.disks.count == 1 ? "" : "s") found")
                Spacer()
                Text(Duration.seconds(Int(m.elapsed)).formatted(.time(pattern: .hourMinuteSecond(padHourToLength: 2))))
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 440)
        .onAppear { m.refreshDisks() }
        .sheet(isPresented: $showWUE) { wueSheet }
        .sheet(isPresented: $showLog) { logSheet }
        .sheet(isPresented: Binding(get: { m.hashes != nil }, set: { if !$0 { m.hashes = nil } })) { hashSheet }
        .alert("MUFFIN", isPresented: $confirmErase) {
            Button("OK", role: .destructive) { m.start() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("WARNING: ALL DATA ON DEVICE '\(m.disk?.label ?? "")' WILL BE DESTROYED.\nTo continue with this operation, click OK. To quit click CANCEL.")
        }
        .alert("MUFFIN 0.1.0", isPresented: $showAbout) {
            Button("OK") {}
        } message: {
            Text("Mac USB Flash & Format INstaller\n\nInspired by and reusing code from Rufus by Pete Batard (GPLv3).\nms-sys by Henrik Carlqvist. wimlib by Eric Biggers.\n\nLicensed under the GNU GPL v3.")
        }
    }

    // MARK: Sheets

    private var wueSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Windows User Experience").font(.headline)
            Text("Customize Windows installation?").foregroundStyle(.secondary)
            option("Remove requirement for 4GB+ RAM, Secure Boot and TPM 2.0", .bypassSecureBootTPMRAM)
            option("Remove requirement for an online Microsoft account", .noOnlineAccount)
            HStack {
                option("Create a local account with username:", .setUser)
                TextField("", text: $m.username).frame(width: 110).disabled(!m.wue.contains(.setUser))
            }
            option("Disable data collection (Skip privacy questions)", .noDataCollection)
            option("Prevent Windows To Go from accessing internal disks", .offlineInternalDrives)
            option("Disable BitLocker automatic device encryption", .disableBitLocker)
            option("Remove unwanted apps and enable QoL improvements", .qolEnhancements)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { showWUE = false }
                Button("OK") { showWUE = false; confirmErase = true }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 460)
    }

    private var logSheet: some View {
        VStack(alignment: .leading) {
            Text("Log").font(.headline)
            ScrollView {
                Text(m.log.joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(height: 300).background(Color(nsColor: .textBackgroundColor))
            HStack {
                Button("Clear") { m.log.removeAll() }
                Button("Save") { saveLog() }
                Spacer()
                Button("Close") { showLog = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 600)
    }

    private var hashSheet: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Checksums").font(.headline)
            ForEach(m.hashes ?? [], id: \.0) { name, value in
                HStack(alignment: .top) {
                    Text(name).frame(width: 60, alignment: .leading)
                    Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            HStack { Spacer(); Button("OK") { m.hashes = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(18).frame(width: 640)
    }

    // MARK: Helpers

    private func header(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3.weight(.semibold))
            Divider()
        }.padding(.top, 4)
    }

    private func field<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.callout)
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }.help(help).accessibilityLabel(help)
    }

    private func option(_ title: String, _ flag: UnattendOptions) -> some View {
        Toggle(title, isOn: Binding(
            get: { m.wue.contains(flag) },
            set: { if $0 { m.wue.insert(flag) } else { m.wue.remove(flag) } }))
    }

    private func pickImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.diskImage, UTType(filenameExtension: "iso"), UTType(filenameExtension: "img")].compactMap { $0 }
        panel.allowsOtherFileTypes = true
        if panel.runModal() == .OK, let url = panel.url { m.boot = .image; m.choose(url) }
    }

    private func saveDrive() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(m.disk?.name ?? "drive").img"
        if panel.runModal() == .OK, let url = panel.url { m.saveDrive(to: url) }
    }

    private func saveLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "muffin.log"
        if panel.runModal() == .OK, let url = panel.url {
            try? m.log.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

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
