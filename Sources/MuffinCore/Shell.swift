import Foundation

public struct MuffinError: Error, CustomStringConvertible, LocalizedError {
    public let description: String
    public init(_ description: String) { self.description = description }
    public var errorDescription: String? { description }
}

/// Run a command, return stdout. Throws with stderr on non-zero exit.
/// `stdin`: a descriptor the tool reads as /dev/fd/0 (e.g. a device opened with admin rights).
@discardableResult
func sh(_ executable: String, _ arguments: [String], stdin: Int32? = nil) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    if let stdin { process.standardInput = FileHandle(fileDescriptor: stdin, closeOnDealloc: false) }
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
