import AppKit
import MuffinCore
import SwiftUI

/// Rufus' DOWNLOAD flow (Fido): Version → Edition → Language → Architecture → Download.
struct DownloadSheet: View {
    @ObservedObject var m: Model
    @State private var releaseIndex = 0
    @State private var editionIndex = 0
    @State private var languages: [WindowsDownload.Language] = []
    @State private var language: WindowsDownload.Language?
    @State private var links: [WindowsDownload.Link] = []
    @State private var link: WindowsDownload.Link?
    @State private var loadingLanguages = false
    @State private var loadingLinks = false
    @State private var error: String?

    private var loading: String? {
        loadingLanguages ? "Fetching languages…" : loadingLinks ? "Fetching download links…" : nil
    }

    private var release: WindowsDownload.Release { WindowsDownload.releases[releaseIndex] }
    private var edition: WindowsDownload.Edition { release.editions[min(editionIndex, release.editions.count - 1)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L("MSG_149")).font(.headline)
            Form {
                Picker(L("MSG_135"), selection: $releaseIndex) {
                    ForEach(WindowsDownload.releases.indices, id: \.self) { Text(WindowsDownload.releases[$0].name).tag($0) }
                }
                Picker(L("MSG_137"), selection: $editionIndex) {
                    ForEach(release.editions.indices, id: \.self) { Text(release.editions[$0].name).tag($0) }
                }
                Picker(L("MSG_138"), selection: $language) {
                    if languages.isEmpty { Text(loading == nil ? "—" : "Loading…").tag(WindowsDownload.Language?.none) }
                    ForEach(languages, id: \.self) { Text($0.name).tag(Optional($0)) }
                }
                .disabled(languages.isEmpty)
                Picker(L("MSG_139"), selection: $link) {
                    if links.isEmpty { Text(loading == nil ? "—" : "Loading…").tag(WindowsDownload.Link?.none) }
                    ForEach(links, id: \.self) { Text($0.arch).tag(Optional($0)) }
                }
                .disabled(links.isEmpty)
            }
            HStack {
                if let loading { ProgressView().controlSize(.small); Text(loading).foregroundStyle(.secondary) }
                if let error {
                    Text(error).foregroundStyle(.red).lineLimit(2)
                    Button(L("MUFFIN_RETRY")) {
                        Task {
                            if languages.isEmpty { await loadLanguages() }
                            else { await loadLinks() }
                        }
                    }
                }
                Spacer()
                if let link {
                    Button(L("MUFFIN_COPY_URL")) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link.url.absoluteString, forType: .string)
                    }
                }
                Button(L("MSG_007"), role: .cancel) { m.showDownload = false }
                Button(L("MSG_040")) { save() }.keyboardShortcut(.defaultAction).disabled(link == nil || m.busy)
            }
            Text(L("MSG_921"))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18)
        .frame(width: 520)
        .task(id: "\(releaseIndex)-\(editionIndex)") { await loadLanguages() }
        .task(id: language) { await loadLinks() }
        .onChange(of: releaseIndex) { _ in editionIndex = 0 }
    }

    private func loadLanguages() async {
        languages = []; language = nil; links = []; link = nil; error = nil
        loadingLanguages = true
        defer { loadingLanguages = false }
        do {
            let list = try await WindowsDownload.languages(edition)
            languages = list
            language = WindowsDownload.preferredLanguage(list) ?? list.first
        } catch is CancellationError {
            return
        } catch let e as URLError where e.code == .cancelled {
            return
        } catch { self.error = "\(error)" }
    }

    private func loadLinks() async {
        links = []; link = nil; error = nil
        guard let language else { return }
        loadingLinks = true
        defer { loadingLinks = false }
        do {
            let list = try await WindowsDownload.links(language, release: release)
            links = list
            // The USB is for a PC, not this Mac: default to x64 like Rufus.
            link = list.first { $0.arch == "x64" } ?? list.first
        } catch is CancellationError {
            return
        } catch let e as URLError where e.code == .cancelled {
            return
        } catch { self.error = "\(error)" }
    }

    private func save() {
        guard let link else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = link.fileName
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        m.showDownload = false
        m.download(link, to: url)
    }
}
