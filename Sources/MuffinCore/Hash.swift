import CryptoKit
import Foundation

/// Rufus' "#" button: MD5, SHA-1, SHA-256 and SHA-512 of an image, in one pass.
public func imageHashes(_ url: URL, cancelled: () -> Bool = { false }, progress: (Double) -> Void = { _ in }) throws -> [(String, String)] {
    let size = ((try FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
    let h = try FileHandle(forReadingFrom: url)
    defer { try? h.close() }
    var md5 = Insecure.MD5(), sha1 = Insecure.SHA1(), sha256 = SHA256(), sha512 = SHA512()
    var done: Int64 = 0
    while let data = try h.read(upToCount: 8 * 1024 * 1024), !data.isEmpty {
        if cancelled() { throw MuffinError("Cancelled") }
        md5.update(data: data); sha1.update(data: data); sha256.update(data: data); sha512.update(data: data)
        done += Int64(data.count)
        progress(Double(done) / Double(max(size, 1)))
    }
    func hex<D: Digest>(_ d: D) -> String { d.map { String(format: "%02x", $0) }.joined() }
    return [("MD5", hex(md5.finalize())), ("SHA1", hex(sha1.finalize())),
            ("SHA256", hex(sha256.finalize())), ("SHA512", hex(sha512.finalize()))]
}
