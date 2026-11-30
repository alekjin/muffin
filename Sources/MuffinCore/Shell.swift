import Foundation

public struct MuffinError: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public init(_ description: String) { self.description = description }
    public var errorDescription: String? { description }
}

/// Run a command, return stdout. Throws with stderr on non-zero exit.
@discardableResult
func sh(_ executable: String, _ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    let out = Pipe(), err = Pipe()
    process.standardOutput = out
    process.standardError = err
    try process.run()
    // Drain stderr concurrently so a chatty tool can't fill the pipe and deadlock us.
    var errData = Data()
    let group = DispatchGroup()
    group.enter()
    DispatchQueue.global().async {
        errData = err.fileHandleForReading.readDataToEndOfFile()
        group.leave()
    }
    let outData = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    group.wait()
    let stdout = String(decoding: outData, as: UTF8.self)
    guard process.terminationStatus == 0 else {
        let stderr = String(decoding: errData, as: UTF8.self)
        let name = (executable as NSString).lastPathComponent
        throw MuffinError("\(name) \(arguments.joined(separator: " ")) failed (\(process.terminationStatus)): \(stderr.isEmpty ? stdout : stderr)")
    }
    return stdout
}

func plist(_ executable: String, _ arguments: [String]) throws -> [String: Any] {
    let text = try sh(executable, arguments)
    guard let obj = try PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [String: Any] else {
        throw MuffinError("Unexpected plist output from \(executable)")
    }
    return obj
}

@discardableResult
func diskutil(_ args: String...) throws -> String { try sh("/usr/sbin/diskutil", args) }
func diskutilPlist(_ args: String...) throws -> [String: Any] { try plist("/usr/sbin/diskutil", args) }

/// Locate wimlib-imagex (Homebrew: `brew install wimlib`).
func wimlibImagex() throws -> String {
    let candidates = ["/opt/homebrew/bin/wimlib-imagex", "/usr/local/bin/wimlib-imagex"]
    if let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) { return path }
    throw MuffinError("wimlib-imagex not found. Install it with: brew install wimlib")
}
