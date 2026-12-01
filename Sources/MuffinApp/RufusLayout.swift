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
            VStack(alignment: .leading, spacing: 8) {
                header(L("IDS_DRIVE_PROPERTIES_TXT"))
                field(L("IDS_DEVICE_TXT")) {
                    HStack(spacing: 6) {
                        Picker("", selection: $m.diskID) {
                            if m.disks.isEmpty { Text("").tag(String?.none) }
                            ForEach(m.disks) { Text($0.label).tag(Optional($0.id)) }
                        }.labelsHidden()
                        iconButton("square.and.arrow.down", L("MSG_304")) { m.pickSaveDrive() }
                            .disabled(m.disk == nil)
                    }
                }
                field(L("IDS_BOOT_SELECTION_TXT")) {
                    HStack(spacing: 6) {
                        Picker("", selection: $m.boot) {
                            Text(m.image.map { $0.lastPathComponent } ?? L("MSG_281", L("MSG_280"))).tag(BootSelection.image)
                            Text(L("MSG_279")).tag(BootSelection.nonBootable)
                        }.labelsHidden()
                        iconButton("number", L("MSG_272")) { m.computeHashes() }
                            .disabled(m.image == nil || m.boot != .image)
                        // Rufus' SELECT button with its DOWNLOAD drop-down
                        Menu {
                            Button(L("MSG_040").uppercased()) { m.showDownload = true }
                        } label: {
                            Text(L("IDC_SELECT").uppercased())
                        } primaryAction: {
                            m.pickImage()
                        }
                        .fixedSize()
                    }
                }
                if m.isWindows {
                    field(L("IDS_IMAGE_OPTION_TXT")) {
                        Picker("", selection: .constant(0)) {
                            Text(L("MSG_117")).tag(0)
                            Text(L("MSG_118") + " (macOS: —)").tag(1)
                        }.labelsHidden().disabled(true)
                    }
                }
                HStack(alignment: .top, spacing: 12) {
                    field(L("IDS_PARTITION_TYPE_TXT")) {
                        Picker("", selection: $m.scheme) {
                            Text("GPT").tag(WriteOptions.Scheme.gpt)
                            Text("MBR").tag(WriteOptions.Scheme.mbr)
                        }.labelsHidden().disabled(m.isDD)
                    }
                    field(L("IDS_TARGET_SYSTEM_TXT")) {
                        Picker("", selection: .constant(0)) {
                            Text(m.targetSystem).tag(0)
                        }.labelsHidden().disabled(true)
                    }
                }
                DisclosureGroup(L(showAdvancedDrive ? "MSG_122" : "MSG_121", L("MSG_119")), isExpanded: $showAdvancedDrive) {
                    VStack(alignment: .leading) {
                        Toggle(L("IDC_LIST_USB_HDD"), isOn: $m.listUSBHardDrives)
                            .onChange(of: m.listUSBHardDrives) { _ in m.refreshDisks() }
                    }.padding(.top, 4)
                }.font(.callout)

                header(L("IDS_FORMAT_OPTIONS_TXT"))
                field(L("IDS_LABEL_TXT")) {
                    TextField("", text: $m.label).disabled(m.isDD)
                        .onChange(of: m.windowsFS) { _ in m.syncLabelForFileSystem() }
                }
                HStack(alignment: .top, spacing: 12) {
                    field(L("IDS_FILE_SYSTEM_TXT")) {
                        if m.isWindows {
                            Picker("", selection: $m.windowsFS) {
                                Text(L("MSG_030", "FAT32")).tag(WindowsFileSystem.fat32)
                                Text("NTFS").tag(WindowsFileSystem.ntfs)
                            }.labelsHidden()
                        } else {
                            Picker("", selection: $m.fileSystem) {
                                Text(L("MSG_030", "FAT32")).tag(Writer.FileSystem.fat32)
                                if m.boot == .nonBootable {
                                    Text("exFAT").tag(Writer.FileSystem.exfat)
                                    Text("NTFS").tag(Writer.FileSystem.ntfs)
                                }
                            }.labelsHidden().disabled(m.boot != .nonBootable)
                        }
                    }
                    field(L("IDS_CLUSTER_SIZE_TXT")) {
                        Picker("", selection: Binding(
                            get: { m.isNTFSActive ? m.clusterSize : 0 },
                            set: { m.clusterSize = $0 }
                        )) {
                            ForEach(Model.clusterSizes, id: \.self) { size in
                                Text(size == 0 ? L("MSG_030", "Auto") : "\(size / 1024) KB").tag(size)
                            }
                        }.labelsHidden().disabled(!m.isNTFSActive)
                    }
                }
                DisclosureGroup(L(showAdvancedFormat ? "MSG_122" : "MSG_121", L("MSG_120")), isExpanded: $showAdvancedFormat) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(L("IDC_QUICK_FORMAT"), isOn: $m.quickFormat)
                        HStack {
                            Toggle(L("IDC_BAD_BLOCKS"), isOn: $m.badBlocks)
                            if m.badBlocks {
                                Picker("", selection: $m.badBlocksPasses) {
                                    ForEach([1, 2, 4], id: \.self) { n in
                                        Text(L("MUFFIN_PASSES", n)).tag(n)
                                    }
                                }.labelsHidden().fixedSize()
                            }
                        }
                    }.padding(.top, 4)
                }.font(.callout)
            }
            .disabled(m.busy)

            header(L("IDS_STATUS_TXT"))
            StatusBar(text: m.statusText, fraction: m.busy ? m.progress : (m.isReady ? 1 : 0))

            HStack(spacing: 6) {
                iconButton("info.circle", L("MSG_302")) { m.showAbout = true }
                iconButton("doc.text", L("MSG_303")) { m.showLog = true }
                LanguageMenu()
                Spacer()
                if m.finishedDisk != nil && !m.busy {
                    Button { m.eject() } label: { Label(L("MUFFIN_EJECT"), systemImage: "eject") }
                }
                Button(L("IDC_START").uppercased()) { m.requestStart(askWindowsOptions: true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!m.canStart)
                Button((m.busy ? L("MSG_007") : L("MSG_006")).uppercased()) {
                    if m.busy { m.cancel() } else { NSApplication.shared.terminate(nil) }
                }
            }
            HStack {
                Text(devicesFound(m.disks.count))
                Spacer()
                Text(m.elapsedText)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 460)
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
            Text(L("MSG_327")).font(.headline)
            Text(L("MSG_328")).foregroundStyle(.secondary)
            ForEach(wueOptions.prefix(2), id: \.key) {
                wueToggle(m, L($0.key), $0.flag).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                wueToggle(m, L("MSG_333"), .setUser)
                TextField("", text: $m.username).frame(width: 110).disabled(!m.wue.contains(.setUser))
                if m.wue.contains(.setUser) && Unattend.sanitizedUsername(m.username) == nil {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            ForEach(wueOptions.dropFirst(2), id: \.key) {
                wueToggle(m, L($0.key), $0.flag).fixedSize(horizontal: false, vertical: true)
            }
            DisclosureGroup(L("MSG_347")) {
                VStack(alignment: .leading) {
                    ForEach(wueExpertOptions, id: \.key) {
                        wueToggle(m, L($0.key), $0.flag).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                Spacer()
                Button(L("MSG_007"), role: .cancel) { m.showWUE = false }
                Button(L("IDOK")) { m.showWUE = false; m.confirmErase = true }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18).frame(width: 500)
    }
}

struct LogSheet: View {
    @ObservedObject var m: Model
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("IDD_LOG")).font(.headline)
            ScrollView {
                Text(m.log.joined(separator: "\n")).font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .textSelection(.enabled)
            }
            .frame(height: 300).background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
            HStack {
                Button(L("IDC_LOG_CLEAR")) { m.log.removeAll() }
                Button(L("IDC_LOG_SAVE")) { m.saveLog() }
                Button(copied ? L("MUFFIN_COPIED") : L("MUFFIN_COPY")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(m.log.joined(separator: "\n"), forType: .string)
                    copied = true
                }
                Spacer()
                Button(L("MSG_006")) { m.showLog = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(14).frame(width: 600)
    }
}

struct HashSheet: View {
    @ObservedObject var m: Model
    @State private var copiedAlg: String?
    @State private var expectedHash = ""

    private var comparisonMatch: String? {
        let trimmed = expectedHash.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return nil }
        return (m.hashes ?? []).first { $0.1.lowercased() == trimmed }?.0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("MSG_314")).font(.headline)
            ForEach(m.hashes ?? [], id: \.0) { name, value in
                HStack(alignment: .center, spacing: 8) {
                    Text(name).font(.callout.weight(.medium)).frame(width: 62, alignment: .leading)
                    Text(value).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                        copiedAlg = name
                    } label: {
                        Image(systemName: copiedAlg == name ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .help(L("MUFFIN_COPY"))
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                TextField(L("MUFFIN_VERIFY_HASH"), text: $expectedHash)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.caption, design: .monospaced))
                if !expectedHash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let alg = comparisonMatch {
                        Label(L("MUFFIN_HASH_MATCH", alg), systemImage: "checkmark.circle.fill")
                            .font(.callout.weight(.medium)).foregroundStyle(.green)
                    } else {
                        Label(L("MUFFIN_HASH_MISMATCH"), systemImage: "xmark.circle.fill")
                            .font(.callout.weight(.medium)).foregroundStyle(.red)
                    }
                }
            }
            HStack { Spacer(); Button(L("IDOK")) { m.hashes = nil }.keyboardShortcut(.defaultAction) }
        }
        .padding(18).frame(width: 680)
    }
}

struct LicenseSheet: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("IDC_ABOUT_LICENSE")).font(.headline)
            ScrollView {
                Text(noticesText())
                    .font(.system(.caption, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .textSelection(.enabled)
            }
            .frame(height: 320)
            .background(Color(nsColor: .textBackgroundColor))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color(nsColor: .separatorColor)))
            HStack {
                Spacer()
                Button(L("MSG_006")) { m.showLicense = false }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16).frame(width: 620)
    }
}
