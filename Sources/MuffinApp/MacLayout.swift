import MuffinCore
import SwiftUI

/// The default layout: a grouped macOS form read top to bottom
/// (drive → image → Windows options → Start), with advanced settings folded away.
/// Every Rufus feature is still here; only less common ones sit under the disclosure groups.
struct MacLayout: View {
    @ObservedObject var m: Model
    @State private var advancedDrive = false
    @State private var advancedFormat = false
    @State private var dropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                driveSection
                imageSection
                if m.isWindows { windowsSection }
                advancedSection
            }
            .formStyle(.grouped)
            .disabled(m.busy)

            Divider()
            footer.padding(14)
        }
        .frame(width: 520)
        .frame(minHeight: 600)
    }

    // MARK: 1. Drive

    private var driveSection: some View {
        Section(L("IDS_DEVICE_TXT")) {
            if m.disks.isEmpty {
                Label(L("MUFFIN_NO_DRIVE"), systemImage: "externaldrive.badge.questionmark")
                    .foregroundStyle(.secondary)
            } else {
                Picker(selection: $m.diskID) {
                    ForEach(m.disks) { disk in
                        Label(disk.label, systemImage: disk.removable ? "externaldrive" : "externaldrive.fill").tag(Optional(disk.id))
                    }
                } label: {
                    Image(systemName: "externaldrive.fill").foregroundStyle(.tint)
                }
            }
        }
    }

    // MARK: 2. Image

    private var imageSection: some View {
        Section(L("IDS_BOOT_SELECTION_TXT")) {
            Picker("", selection: $m.boot) {
                Text(L("MSG_280")).tag(BootSelection.image)
                Text(L("MSG_279")).tag(BootSelection.nonBootable)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if m.boot == .image {
                HStack(spacing: 12) {
                    Image(systemName: m.image == nil ? "arrow.down.doc" : (m.isWindows ? "macwindow" : "opticaldisc"))
                        .font(.system(size: 26)).foregroundStyle(.tint).frame(width: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.image?.lastPathComponent ?? L("MUFFIN_DROP"))
                            .lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(m.image == nil ? .secondary : .primary)
                        if let desc = m.imageDescription {
                            Text(desc).font(.caption).foregroundStyle(.secondary)
                        } else if m.image != nil {
                            ProgressView().controlSize(.mini)
                        }
                    }
                    Spacer(minLength: 8)
                    Button(L("IDC_SELECT") + "…") { m.pickImage() }
                    Button(L("MSG_040") + "…") { m.showDownload = true }
                        .help(L("MSG_921"))
                }
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 8).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                    .foregroundStyle(dropTargeted ? Color.accentColor : Color.clear).padding(-4))
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { m.handleDrop($0) }
            }
        }
    }

    // MARK: 3. Windows options (Rufus' post-START dialog, shown inline)

    private var windowsSection: some View {
        Section(L("MSG_327")) {
            if !m.hasWimlib {
                Label(L("MUFFIN_WIMLIB"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).textSelection(.enabled)
            }
            ForEach(wueOptions.prefix(2), id: \.key) { wueToggle(m, L($0.key), $0.flag).toggleStyle(.switch) }
            wueToggle(m, L("MSG_333"), .setUser).toggleStyle(.switch)
            if m.wue.contains(.setUser) {
                TextField(L("MSG_333"), text: $m.username).labelsHidden()
            }
            ForEach(wueOptions.dropFirst(2), id: \.key) { wueToggle(m, L($0.key), $0.flag).toggleStyle(.switch) }
            DisclosureGroup(L("MSG_347")) {
                ForEach(wueExpertOptions, id: \.key) { wueToggle(m, L($0.key), $0.flag).toggleStyle(.switch) }
            }
        }
    }

    // MARK: Advanced (Rufus' "advanced drive properties" and "format options")

    private var advancedSection: some View {
        Section {
            DisclosureGroup(L("MSG_121", L("MSG_119")), isExpanded: $advancedDrive) {
                Picker(L("IDS_PARTITION_TYPE_TXT"), selection: $m.scheme) {
                    Text("GPT").tag(WriteOptions.Scheme.gpt)
                    Text("MBR").tag(WriteOptions.Scheme.mbr)
                }
                .disabled(m.isDD)
                .help(L("MSG_163"))
                LabeledContent(L("IDS_TARGET_SYSTEM_TXT"), value: m.targetSystem)
                Toggle(L("IDC_LIST_USB_HDD"), isOn: $m.listUSBHardDrives)
                    .help(L("MSG_170"))
                    .onChange(of: m.listUSBHardDrives) { _ in m.refreshDisks() }
            }
            DisclosureGroup(L("MSG_121", L("MSG_120")), isExpanded: $advancedFormat) {
                if m.isWindows {
                    Picker(L("IDS_FILE_SYSTEM_TXT"), selection: $m.windowsFS) {
                        Text(L("MSG_030", "FAT32")).tag(WindowsFileSystem.fat32)
                        Text("NTFS").tag(WindowsFileSystem.ntfs)
                    }
                } else if m.boot == .nonBootable {
                    Picker(L("IDS_FILE_SYSTEM_TXT"), selection: $m.fileSystem) {
                        Text(L("MSG_030", "FAT32")).tag(Writer.FileSystem.fat32)
                        Text("exFAT").tag(Writer.FileSystem.exfat)
                    }
                }
                if !m.isDD {
                    TextField(L("IDS_LABEL_TXT"), text: $m.label)
                }
            }
        }
    }

    // MARK: Status and actions

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ProgressView(value: m.busy ? m.progress : (m.isReady && m.finishedDisk != nil ? 1 : 0))
                Text(m.busy ? m.elapsedText : "").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Text(m.finishedDisk != nil && !m.busy ? L("MUFFIN_DONE") : m.statusText)
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
            }
            HStack(spacing: 6) {
                Group {
                    iconButton("info.circle", L("MSG_302")) { m.showAbout = true }
                    iconButton("doc.text", L("MSG_303")) { m.showLog = true }
                    iconButton("square.and.arrow.down", L("MSG_304")) { m.pickSaveDrive() }
                        .disabled(m.busy || m.disk == nil)
                    iconButton("number", L("MSG_272")) { m.computeHashes() }
                        .disabled(m.busy || m.image == nil || m.boot != .image)
                    LanguageMenu()
                }
                .buttonStyle(.borderless)
                Text(devicesFound(m.disks.count)).font(.caption).foregroundStyle(.tertiary)
                Spacer()
                if m.finishedDisk != nil && !m.busy {
                    Button { m.eject() } label: { Label(L("MUFFIN_EJECT"), systemImage: "eject") }
                }
                if m.busy {
                    Button(L("MSG_007")) { m.cancel() }.keyboardShortcut(.cancelAction)
                }
                Button(L("IDC_START")) { m.requestStart(askWindowsOptions: false) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!m.canStart)
                    .help(L("MSG_171"))
            }
        }
    }
}
