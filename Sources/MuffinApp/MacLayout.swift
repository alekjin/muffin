import MuffinCore
import SwiftUI

/// macOS-style layout: grouped Form, labels on the left, switches, Windows options inline,
/// advanced settings tucked away, Cancel/Start at the trailing edge.
struct MacLayout: View {
    @ObservedObject var m: Model

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Drive") {
                    Picker("Device", selection: $m.diskID) {
                        if m.disks.isEmpty { Text("No USB drive").tag(String?.none) }
                        ForEach(m.disks) { Text($0.label).tag(Optional($0.id)) }
                    }
                    Toggle("Show external hard drives", isOn: $m.listUSBHardDrives)
                        .onChange(of: m.listUSBHardDrives) { _ in m.refreshDisks() }
                }

                Section("Source") {
                    Picker("Action", selection: $m.boot) {
                        Text("Make bootable from image").tag(BootSelection.image)
                        Text("Erase only").tag(BootSelection.nonBootable)
                    }
                    if m.boot == .image {
                        LabeledContent("Image") {
                            HStack {
                                Text(m.image?.lastPathComponent ?? "None").foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle)
                                Menu("Choose…") {
                                    Button("Download Windows from Microsoft…") { m.showDownload = true }
                                } primaryAction: {
                                    m.pickImage()
                                }
                                .fixedSize()
                            }
                        }
                        if let info = m.info {
                            LabeledContent("Detected", value: info.isWindows ? "Windows installer" : "Bootable disk image (written as-is)")
                        }
                    }
                }

                if !m.isDD {
                    Section("Format") {
                        Picker("Partition scheme", selection: $m.scheme) {
                            Text("GPT — UEFI").tag(WriteOptions.Scheme.gpt)
                            Text("MBR — BIOS and UEFI").tag(WriteOptions.Scheme.mbr)
                        }
                        if m.isWindows {
                            Picker("File system", selection: $m.windowsFS) {
                                Text("FAT32 — splits files over 4 GB").tag(WindowsFileSystem.fat32)
                                Text("NTFS — adds a UEFI:NTFS partition").tag(WindowsFileSystem.ntfs)
                            }
                        }
                        if m.boot == .nonBootable {
                            Picker("File system", selection: $m.fileSystem) {
                                Text("FAT32").tag(Writer.FileSystem.fat32)
                                Text("exFAT").tag(Writer.FileSystem.exfat)
                            }
                        }
                        TextField("Name", text: $m.label)
                    }
                }

                if m.isWindows {
                    Section("Windows Setup") {
                        ForEach(wueOptions, id: \.0) { wueToggle(m, $0.0, $0.1).toggleStyle(.switch) }
                        wueToggle(m, "Create a local account", .setUser).toggleStyle(.switch)
                        if m.wue.contains(.setUser) {
                            TextField("Username", text: $m.username)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ProgressView(value: m.busy ? m.progress : (m.status == "READY" && m.progress == 1 ? 1 : 0))
                    Text(m.busy ? "\(Int(m.progress * 100))%" : "").monospacedDigit().frame(width: 40, alignment: .trailing)
                }
                HStack {
                    Text(m.busy ? "\(m.status) · \(m.elapsedText)" : m.status.capitalized)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button { m.showLog = true } label: { Image(systemName: "doc.text") }.help("Log")
                    Button { m.pickSaveDrive() } label: { Image(systemName: "square.and.arrow.down") }
                        .help("Save the drive to an image").disabled(m.busy || m.disk == nil)
                    Button { m.computeHashes() } label: { Image(systemName: "number") }
                        .help("Compute image checksums").disabled(m.busy || m.image == nil)
                    if m.busy {
                        Button("Cancel") { m.cancel() }.keyboardShortcut(.cancelAction)
                    }
                    Button("Start") { m.requestStart(askWindowsOptions: false) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!m.canStart)
                }
            }
            .padding(14)
        }
        .frame(width: 500)
        .frame(minHeight: 560)
    }
}
