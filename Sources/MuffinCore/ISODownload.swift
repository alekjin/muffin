import Foundation

/// Official Windows ISO downloads from Microsoft, ported from Fido (https://github.com/pbatard/Fido, GPLv3),
/// the script behind Rufus' DOWNLOAD button. Product edition IDs change with each release; update them
/// from Fido's $WindowsVersions table.
public enum WindowsDownload {
    public struct Edition: Hashable, Sendable {
        public let name: String
        public let ids: [Int]        // one per CPU family (x64, ARM64), as Microsoft splits them
    }

    public struct Release: Hashable, Sendable {
        public let name: String
        public let page: String      // software-download page, used as Referer
        public let editions: [Edition]
    }

    public static let releases: [Release] = [
        Release(name: "Windows 11 26H2 (Build 26300.9457 - 2026.09)", page: "windows11", editions: [
            Edition(name: "Windows 11 Home/Pro/Edu", ids: [3813, 3816]),
            Edition(name: "Windows 11 Home China", ids: [3814, 3817]),
            Edition(name: "Windows 11 Pro China", ids: [3815, 3818]),
        ]),
        Release(name: "Windows 10 22H2 v1 (Build 19045.2965 - 2023.05)", page: "windows10ISO", editions: [
            Edition(name: "Windows 10 Home/Pro/Edu", ids: [2618]),
            Edition(name: "Windows 10 Home China", ids: [2378]),
        ]),
    ]

    public struct Language: Hashable, Sendable {
        public let name: String                 // "Korean", "English (United States)"
        let skus: [Sku]
    }

    struct Sku: Hashable, Sendable { let id: String; let session: String }

    public struct Link: Hashable, Sendable {
        public let arch: String                 // "x64", "ARM64", "x86"
        public let url: URL
        public var fileName: String { url.deletingPathExtension().lastPathComponent + ".iso" }
    }

    static let profile = "606624d44113"
    static let orgId = "y6jn8c31"
    static let instanceId = "560dc9f3-1aa5-4a2f-b63c-9e18f8d0e175"
    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

    static func get(_ url: String, referer: String? = nil) async throws -> Data {
        var request = URLRequest(url: URL(string: url)!)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let referer { request.setValue(referer, forHTTPHeaderField: "Referer") }
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            throw MuffinError("Microsoft download server returned HTTP \(http.statusCode)")
        }
        return data
    }

    /// Microsoft only answers sessions that went through its bot "protection" first.
    static func newSession() async throws -> String {
        let session = UUID().uuidString.lowercased()
        _ = try await get("https://vlscppe.microsoft.com/tags?org_id=\(orgId)&session_id=\(session)")
        let js = String(decoding: try await get("https://ov-df.microsoft.com/mdt.js?instanceId=\(instanceId)&PageId=si&session_id=\(session)"), as: UTF8.self)
        guard let w = js.firstMatch(of: #/[?&]w=([A-F0-9]+)/#)?.1, let rticks = js.firstMatch(of: #/rticks="\+?(\d+)/#)?.1 else {
            throw MuffinError("Could not complete Microsoft's download handshake")
        }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        _ = try await get("https://ov-df.microsoft.com/?session_id=\(session)&CustomerId=\(instanceId)&PageId=si&w=\(w)&mdt=\(now)&rticks=\(rticks)")
        return session
    }

    /// Languages offered for an edition, merged across its x64/ARM64 product IDs.
    public static func languages(_ edition: Edition) async throws -> [Language] {
        var byName: [String: [Sku]] = [:]
        var order: [String] = []
        for id in edition.ids {
            let session = try await newSession()
            let data = try await get("https://www.microsoft.com/software-download-connector/api/getskuinformationbyproductedition"
                + "?profile=\(profile)&productEditionId=\(id)&SKU=undefined&friendlyFileName=undefined&Locale=en-US&sessionID=\(session)")
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            try checkErrors(json)
            for sku in (json?["Skus"] as? [[String: Any]]) ?? [] {
                guard let skuId = sku["Id"] as? String else { continue }
                let name = (sku["LocalizedLanguage"] as? String) ?? (sku["Language"] as? String) ?? skuId
                if byName[name] == nil { order.append(name) }
                byName[name, default: []].append(Sku(id: skuId, session: session))
            }
        }
        guard !order.isEmpty else { throw MuffinError("Microsoft returned no languages for \(edition.name)") }
        return order.sorted().map { Language(name: $0, skus: byName[$0]!) }
    }

    /// ISO links (one per architecture) for a language. Links expire after 24 hours.
    public static func links(_ language: Language, release: Release) async throws -> [Link] {
        var links: [Link] = []
        for sku in language.skus {
            let data = try await get("https://www.microsoft.com/software-download-connector/api/GetProductDownloadLinksBySku"
                + "?profile=\(profile)&productEditionId=undefined&SKU=\(sku.id)&friendlyFileName=undefined&Locale=en-US&sessionID=\(sku.session)",
                referer: "https://www.microsoft.com/software-download/\(release.page)")
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            try checkErrors(json)
            for option in (json?["ProductDownloadOptions"] as? [[String: Any]]) ?? [] {
                guard let uri = option["Uri"] as? String, let url = URL(string: uri) else { continue }
                let rawType = (option["DownloadType"] as? Int) ?? 1
                let arch = ["x86", "x64", "ARM64"][max(0, min(rawType, 2))]
                links.append(Link(arch: arch, url: url))
            }
        }
        guard !links.isEmpty else { throw MuffinError("Microsoft returned no download links") }
        return links
    }

    static func checkErrors(_ json: [String: Any]?) throws {
        guard let errors = json?["Errors"] as? [[String: Any]], let first = errors.first else { return }
        let value = first["Value"] as? String ?? ""
        if (first["Type"] as? Int) == 9 || value.contains("Sentinel") {
            // Fido's "715-123130": Microsoft is rate limiting / banning this network.
            throw MuffinError("Microsoft is temporarily refusing downloads from this network (715-123130). Try again later or from another network.")
        }
        throw MuffinError("Microsoft: \(value.isEmpty ? "unknown error" : value)")
    }

    /// Default language for this Mac (e.g. "Korean" for ko-KR), if offered.
    public static func preferredLanguage(_ languages: [Language]) -> Language? {
        let english = Locale(identifier: "en_US")
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        let region = Locale.current.region?.identifier
        let name = english.localizedString(forLanguageCode: code) ?? "English"
        if code == "en" { return languages.first { $0.name == (region == "GB" ? "English International" : "English (United States)") } }
        if code == "zh" {
            let needle = Locale.current.language.script?.identifier == "Hant" ? "Traditional" : "Simplified"
            return languages.first { $0.name.localizedCaseInsensitiveContains("Chinese") && $0.name.localizedCaseInsensitiveContains(needle) }
        }
        if code == "pt" {
            return region == "BR"
                ? languages.first { $0.name.localizedCaseInsensitiveContains("Brazil") }
                : languages.first { $0.name.localizedCaseInsensitiveContains("Portuguese") && !$0.name.localizedCaseInsensitiveContains("Brazil") }
        }
        if code == "es" && region == "MX" {
            if let mx = languages.first(where: { $0.name.localizedCaseInsensitiveContains("Mexico") }) { return mx }
        }
        if code == "fr" && region == "CA" {
            if let ca = languages.first(where: { $0.name.localizedCaseInsensitiveContains("Canadian") }) { return ca }
        }
        return languages.first { $0.name == name } ?? languages.first { $0.name.hasPrefix(name) }
    }

    /// Download to `destination` with progress (0...1). Cancel by cancelling the calling Task.
    public static func download(_ link: Link, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        var request = URLRequest(url: link.url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let delegate = DownloadDelegate(destination: destination, progress: progress)
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: request)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                delegate.start(task: task, continuation: continuation)
            }
        } onCancel: {
            task.cancel()
        }
    }

    final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let destination: URL
        let progress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var pendingResult: Result<URL, Error>?
        private var finished = false
        private var moveError: Error?

        init(destination: URL, progress: @escaping @Sendable (Double) -> Void) {
            self.destination = destination
            self.progress = progress
        }

        func start(task: URLSessionDownloadTask, continuation: CheckedContinuation<URL, Error>) {
            lock.lock()
            if let pendingResult {
                self.pendingResult = nil
                finished = true
                lock.unlock()
                continuation.resume(with: pendingResult)
                return
            }
            if Task.isCancelled {
                finished = true
                lock.unlock()
                task.cancel()
                continuation.resume(throwing: CancellationError())
                return
            }
            self.continuation = continuation
            lock.unlock()
            task.resume()
        }

        private func complete(with result: Result<URL, Error>) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            if let continuation {
                self.continuation = nil
                finished = true
                lock.unlock()
                continuation.resume(with: result)
            } else {
                pendingResult = result
                lock.unlock()
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
            if totalBytesExpectedToWrite > 0 { progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)) }
        }

        // The temporary file is deleted when this returns, so move it now.
        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode >= 400 {
                moveError = MuffinError("Download failed: HTTP \(http.statusCode)")
                return
            }
            do {
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: location, to: destination)
            } catch { moveError = error }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error = error ?? moveError {
                complete(with: .failure(error))
            } else {
                complete(with: .success(destination))
            }
        }
    }
}
