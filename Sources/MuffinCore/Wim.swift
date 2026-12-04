import CWim
import Foundation

/// In-process wrapper around vendored `libwim` (`CWim`).
/// Eliminates any external `wimlib-imagex` / Homebrew runtime dependency.
public enum Wim {
    private static func callError(_ err: [CChar], fallback: String) -> MuffinError {
        let msg = String(cString: err)
        return MuffinError(msg.isEmpty ? fallback : msg)
    }

    public static func imageCount(at wim: URL) throws -> Int {
        var err = [CChar](repeating: 0, count: 512)
        let n = cwim_image_count(wim.path, &err, Int32(err.count))
        guard n >= 0 else { throw callError(err, fallback: "wimlib failed reading image count") }
        return Int(n)
    }

    public static func property(at wim: URL, index: Int, name: String) throws -> String? {
        var out = [CChar](repeating: 0, count: 512)
        var err = [CChar](repeating: 0, count: 512)
        let r = cwim_get_property(wim.path, Int32(index), name, &out, Int32(out.count), &err, Int32(err.count))
        guard r >= 0 else { throw callError(err, fallback: "wimlib failed reading \(name)") }
        return r == 1 ? String(cString: out) : nil
    }

    public static func split(_ wim: URL, into swm: URL, partSizeBytes: UInt64,
                             cancelFlag: UnsafeMutablePointer<Int32>,
                             progress: @escaping (Int64) -> Void) throws {
        final class SplitBox {
            let report: (Int64) -> Void
            init(_ report: @escaping (Int64) -> Void) { self.report = report }
        }
        let box = SplitBox(progress)
        var err = [CChar](repeating: 0, count: 512)
        let r = withExtendedLifetime(box) {
            cwim_split(wim.path, swm.path, partSizeBytes, { user, completed, _ in
                Unmanaged<SplitBox>.fromOpaque(user!).takeUnretainedValue().report(Int64(completed))
            }, Unmanaged.passUnretained(box).toOpaque(), cancelFlag, &err, Int32(err.count))
        }
        if r == -ECANCELED { throw MuffinError("Cancelled") }
        guard r == 0 else { throw callError(err, fallback: "wimlib split failed") }
    }

    public static func extractFile(from wim: URL, index: Int, path: String, to dir: URL) throws {
        var err = [CChar](repeating: 0, count: 512)
        let r = cwim_extract_file(wim.path, Int32(index), path, dir.path, &err, Int32(err.count))
        guard r == 0 else { throw callError(err, fallback: "wimlib extract failed") }
    }

    public static func addFile(to wim: URL, index: Int, source: URL, destInWim: String) throws {
        var err = [CChar](repeating: 0, count: 512)
        let r = cwim_add_file(wim.path, Int32(index), source.path, destInWim, &err, Int32(err.count))
        guard r == 0 else { throw callError(err, fallback: "wimlib update failed") }
    }
}
