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
    @State private var loading: String?
    @State private var error: String?

    private var release: WindowsDownload.Release { WindowsDownload.releases[releaseIndex] }
    private var edition: WindowsDownload.Edition { release.editions[min(editionIndex, release.editions.count - 1)] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Download ISO Image").font(.headline)
            Form {
                Picker("Version", selection: $releaseIndex) {
                    ForEach(WindowsDownload.releases.indices, id: \.self) { Text(WindowsDownload.releases[$0].name).tag($0) }
                }
                Picker("Edition", selection: $editionIndex) {
                    ForEach(release.editions.indices, id: \.self) { Text(release.editions[$0].name).tag($0) }
                }
                Picker("Language", selection: $language) {
                    if languages.isEmpty { Text(loading == nil ? "—" : "Loading…").tag(WindowsDownload.Language?.none) }
                    ForEach(languages, id: \.self) { Text($0.name).tag(Optional($0)) }
                }
                .disabled(languages.isEmpty)
                Picker("Architecture", selection: $link) {
                    if links.isEmpty { Text(loading == nil ? "—" : "Loading…").tag(WindowsDownload.Link?.none) }
                    ForEach(links, id: \.self) { Text($0.arch).tag(Optional($0)) }
                }
                .disabled(links.isEmpty)
            }
            HStack {
                if let loading { ProgressView().controlSize(.small); Text(loading).foregroundStyle(.secondary) }
                if let error { Text(error).foregroundStyle(.red).lineLimit(2) }
                Spacer()
                Button("Cancel", role: .cancel) { m.showDownload = false }
                Button("Download") { save() }.keyboardShortcut(.defaultAction).disabled(link == nil || m.busy)
            }
            Text("Official images from Microsoft's servers. Links are valid for 24 hours.")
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
        loading = "Fetching languages…"
        defer { loading = nil }
        do {
            let list = try await WindowsDownload.languages(edition)
            languages = list
            language = WindowsDownload.preferredLanguage(list) ?? list.first
        } catch { self.error = "\(error)" }
    }

    private func loadLinks() async {
        links = []; link = nil
        guard let language else { return }
        loading = "Fetching download links…"
        defer { loading = nil }
        do {
            let list = try await WindowsDownload.links(language, release: release)
            links = list
            // The USB is for a PC, not this Mac: default to x64 like Rufus.
            link = list.first { $0.arch == "x64" } ?? list.first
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
