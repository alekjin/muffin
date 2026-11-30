import MuffinCore
import SwiftUI

/// Classic layout mirroring Rufus' main window: labels above controls, sections with rules,
/// START → Windows User Experience dialog → erase warning.
struct RufusLayout: View {
    @ObservedObject var m: Model
    @State private var showAdvancedDrive = false
    @State private var showAdvancedFormat = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header("Drive Properties")
            field("Device") {
                HStack(spacing: 6) {
                    Picker("", selection: $m.diskID) {
                        if m.disks.isEmpty { Text("").tag(String?.none) }
                        ForEach(m.disks) { Text($0.label).tag(Optional($0.id)) }
                    }.labelsHidden()
                    iconButton("square.and.arrow.down", "Save the drive to an image") { m.pickSaveDrive() }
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
                    // Rufus' SELECT button with its DOWNLOAD drop-down
                    Menu {
                        Button("DOWNLOAD") { m.showDownload = true }
                    } label: {
                        Text("SELECT")
                    } primaryAction: {
                        m.pickImage()
                    }
                    .fixedSize()
                    .disabled(m.busy)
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
                    .onChange(of: m.windowsFS) { _ in m.label = m.windowsFS == .ntfs ? (m.info?.volumeLabel ?? m.label) : Writer.fatLabel(m.label) }
            }
            HStack(alignment: .top, spacing: 12) {
                field("File system") {
                    if m.isWindows {
                        Picker("", selection: $m.windowsFS) {
                            Text("FAT32 (Default)").tag(WindowsFileSystem.fat32)
                            Text("NTFS").tag(WindowsFileSystem.ntfs)
                        }.labelsHidden()
                    } else {
                        Picker("", selection: $m.fileSystem) {
                            Text("FAT32 (Default)").tag(Writer.FileSystem.fat32)
                            if m.boot == .nonBootable { Text("exFAT").tag(Writer.FileSystem.exfat) }
                        }.labelsHidden().disabled(m.boot != .nonBootable)
                    }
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
            StatusBar(text: m.statusText, fraction: m.busy ? m.progress : (m.status == "READY" ? 1 : 0))

            HStack(spacing: 6) {
                iconButton("info.circle", "About") { m.showAbout = true }
                iconButton("doc.text", "Log") { m.showLog = true }
                Spacer()
                Button("START") { m.requestStart(askWindowsOptions: true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!m.canStart)
                Button(m.busy ? "CANCEL" : "CLOSE") {
                    if m.busy { m.cancel() } else { NSApplication.shared.terminate(nil) }
                }
            }
            HStack {
                Text("\(m.disks.count) device\(m.disks.count == 1 ? "" : "s") found")
                Spacer()
                Text(m.elapsedText)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 440)
    }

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
}

func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { Image(systemName: symbol) }.help(help).accessibilityLabel(help)
}

// MARK: Dialogs shared by both layouts

struct WUESheet: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Windows User Experience").font(.headline)
            Text("Customize Windows installation?").foregroundStyle(.secondary)
            ForEach(wueOptions.prefix(2), id: \.0) { wueToggle(m, $0.0, $0.1) }
            HStack {
                wueToggle(m, "Create a local account with username:", .setUser)
                TextField("", text: $m.username).frame(width: 110).disabled(!m.wue.contains(.setUser))
            }
            ForEach(wueOptions.dropFirst(2), id: \.0) { wueToggle(m, $0.0, $0.1) }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { m.showWUE = false }
                Button("OK") { m.showWUE = false; m.confirmErase = true }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 460)
    }
}

struct LogSheet: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(alignment: .leading) {
            Text("Log").font(.headline)
            ScrollView {
                Text(m.log.joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
            }
            .frame(height: 300).background(Color(nsColor: .textBackgroundColor))
            HStack {
                Button("Clear") { m.log.removeAll() }
                Button("Save") { m.saveLog() }
                Spacer()
                Button("Close") { m.showLog = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 600)
    }
}

struct HashSheet: View {
    @ObservedObject var m: Model

    var body: some View {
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
}
