import Compression
import Foundation

/// Detection and streaming decompression for compressed DD disk images (`.xz`, `.gz`, `.bz2`, `.zip`),
/// using only macOS system frameworks and built-in utilities (zero Homebrew).
public enum CompressedFormat: String, Sendable, CaseIterable {
    case xz = "XZ"
    case gzip = "GZIP"
    case bzip2 = "BZIP2"
    case zip = "ZIP"

    public static func detect(_ url: URL) -> CompressedFormat? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let d = try? h.read(upToCount: 6), d.count >= 2 else { return nil }
        if d.count >= 6 && d.prefix(6).elementsEqual([0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) { return .xz }
        if d.prefix(2).elementsEqual([0x1F, 0x8B]) { return .gzip }
        if d.count >= 3 && d.prefix(3).elementsEqual([0x42, 0x5A, 0x68]) { return .bzip2 }
        if d.count >= 4 && d.prefix(4).elementsEqual([0x50, 0x4B, 0x03, 0x04]) { return .zip }
        return nil
    }
}

enum CompressedImageStream {
    /// Stream decompressed image bytes to `fd` (raw disk device), returning total bytes written.
    static func write(format: CompressedFormat, from url: URL, to fd: Int32, disk: Disk,
                      cancelled: () -> Bool, progress: (Double) -> Void) throws -> Int64 {
        switch format {
        case .xz:
            return try writeXZ(from: url, to: fd, disk: disk, cancelled: cancelled, progress: progress)
        case .gzip:
            return try writeProcess("/usr/bin/gunzip", ["-c", url.path], sourceURL: url,
                                    to: fd, disk: disk, cancelled: cancelled, progress: progress)
        case .bzip2:
            return try writeProcess("/usr/bin/bunzip2", ["-c", url.path], sourceURL: url,
                                    to: fd, disk: disk, cancelled: cancelled, progress: progress)
        case .zip:
            let entry = try pickZipEntry(url)
            return try writeProcess("/usr/bin/unzip", ["-p", url.path, entry], sourceURL: url,
                                    to: fd, disk: disk, cancelled: cancelled, progress: progress)
        }
    }

    private static func pickZipEntry(_ url: URL) throws -> String {
        let out = try sh("/usr/bin/unzip", ["-Z1", url.path])
        let entries = out.split(separator: "\n").map(String.init).filter { !$0.isEmpty && !$0.hasSuffix("/") }
        guard !entries.isEmpty else { throw MuffinError("ZIP archive \(url.lastPathComponent) contains no files") }
        let imageExts = Set(["img", "iso", "raw", "bin", "dmg"])
        if let preferred = entries.first(where: { imageExts.contains(($0 as NSString).pathExtension.lowercased()) }) {
            return preferred
        }
        return entries[0]
    }

    private static func writeSectorChunk(_ buffer: inout [UInt8], to fd: Int32, offset: inout Int64, disk: Disk) throws {
        guard !buffer.isEmpty else { return }
        let rem = buffer.count % disk.blockSize
        if rem != 0 {
            buffer.append(contentsOf: repeatElement(UInt8(0), count: disk.blockSize - rem))
        }
        guard offset + Int64(buffer.count) <= disk.size else {
            throw MuffinError("Decompressed image exceeds \(disk.label) (\(disk.size) bytes)")
        }
        let written = buffer.withUnsafeBytes { pwrite(fd, $0.baseAddress, buffer.count, off_t(offset)) }
        guard written == buffer.count else {
            throw MuffinError("Write error at offset \(offset): \(String(cString: strerror(errno)))")
        }
        offset += Int64(written)
        buffer.removeAll(keepingCapacity: true)
    }

    private static func writeXZ(from url: URL, to fd: Int32, disk: Disk,
                                cancelled: () -> Bool, progress: (Double) -> Void) throws -> Int64 {
        let fileSize = max((try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0, 1)
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }

        let chunkSize = 4 * 1024 * 1024
        var outAccum: [UInt8] = []
        outAccum.reserveCapacity(chunkSize + disk.blockSize)
        var outScratch = [UInt8](repeating: 0, count: 1024 * 1024)

        var stream = compression_stream(dst_ptr: UnsafeMutablePointer<UInt8>(bitPattern: 1)!,
                                        dst_size: 0, src_ptr: UnsafePointer<UInt8>(bitPattern: 1)!,
                                        src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
            throw MuffinError("Failed to initialize XZ decoder")
        }
        defer { compression_stream_destroy(&stream) }

        var written: Int64 = 0
        var compressedDone: Int64 = 0
        while true {
            if cancelled() { throw MuffinError("Cancelled") }
            guard let inData = try input.read(upToCount: 1024 * 1024), !inData.isEmpty else {
                // Flush EOF
                var status = COMPRESSION_STATUS_OK
                repeat {
                    status = outScratch.withUnsafeMutableBytes { dstBuf in
                        stream.dst_ptr = dstBuf.bindMemory(to: UInt8.self).baseAddress!
                        stream.dst_size = dstBuf.count
                        stream.src_ptr = UnsafePointer<UInt8>(bitPattern: 1)!
                        stream.src_size = 0
                        return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                    }
                    let produced = outScratch.count - stream.dst_size
                    if produced > 0 {
                        outAccum.append(contentsOf: outScratch[0..<produced])
                        if outAccum.count >= chunkSize {
                            let remainder = outAccum.count % disk.blockSize
                            let flushCount = outAccum.count - remainder
                            if flushCount > 0 {
                                var slice = Array(outAccum[0..<flushCount])
                                try writeSectorChunk(&slice, to: fd, offset: &written, disk: disk)
                                outAccum.removeFirst(flushCount)
                            }
                        }
                    }
                    if status == COMPRESSION_STATUS_ERROR {
                        throw MuffinError("XZ decompression failed")
                    }
                } while status == COMPRESSION_STATUS_OK && (outScratch.count - stream.dst_size) > 0
                break
            }

            try inData.withUnsafeBytes { rawIn in
                let base = rawIn.bindMemory(to: UInt8.self).baseAddress!
                var srcOffset = 0
                while srcOffset < inData.count {
                    if cancelled() { throw MuffinError("Cancelled") }
                    var produced = 0
                    let status: compression_status = outScratch.withUnsafeMutableBytes { dstBuf in
                        stream.src_ptr = base.advanced(by: srcOffset)
                        stream.src_size = inData.count - srcOffset
                        stream.dst_ptr = dstBuf.bindMemory(to: UInt8.self).baseAddress!
                        stream.dst_size = dstBuf.count
                        let st = compression_stream_process(&stream, 0)
                        produced = dstBuf.count - stream.dst_size
                        return st
                    }
                    let consumed = (inData.count - srcOffset) - stream.src_size
                    srcOffset += consumed
                    if produced > 0 {
                        outAccum.append(contentsOf: outScratch[0..<produced])
                        if outAccum.count >= chunkSize {
                            let remainder = outAccum.count % disk.blockSize
                            let flushCount = outAccum.count - remainder
                            if flushCount > 0 {
                                var slice = Array(outAccum[0..<flushCount])
                                try writeSectorChunk(&slice, to: fd, offset: &written, disk: disk)
                                outAccum.removeFirst(flushCount)
                            }
                        }
                    }
                    if status == COMPRESSION_STATUS_ERROR {
                        throw MuffinError("XZ decompression failed (corrupt archive)")
                    }
                    if status == COMPRESSION_STATUS_END && srcOffset < inData.count {
                        // Concatenated XZ stream: re-initialize decoder for the next member.
                        compression_stream_destroy(&stream)
                        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_LZMA) == COMPRESSION_STATUS_OK else {
                            throw MuffinError("Failed to reinitialize XZ decoder")
                        }
                    }
                }
            }
            compressedDone += Int64(inData.count)
            progress(min(0.99, Double(compressedDone) / Double(fileSize)))
        }

        if !outAccum.isEmpty {
            try writeSectorChunk(&outAccum, to: fd, offset: &written, disk: disk)
        }
        return written
    }

    private static func writeProcess(_ executable: String, _ arguments: [String], sourceURL: URL,
                                     to fd: Int32, disk: Disk, cancelled: () -> Bool, progress: (Double) -> Void) throws -> Int64 {
        let compressedSize = max((try? FileManager.default.attributesOfItem(atPath: sourceURL.path)[.size] as? Int64) ?? 0, 1)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()

        var errData = Data()
        let errGroup = DispatchGroup()
        errGroup.enter()
        DispatchQueue.global().async {
            errData = err.fileHandleForReading.readDataToEndOfFile()
            errGroup.leave()
        }

        let chunkSize = 4 * 1024 * 1024
        var accum: [UInt8] = []
        accum.reserveCapacity(chunkSize + disk.blockSize)
        var written: Int64 = 0
        let outHandle = out.fileHandleForReading

        do {
            while true {
                if cancelled() {
                    process.terminate()
                    process.waitUntilExit()
                    throw MuffinError("Cancelled")
                }
                let data = outHandle.availableData
                if data.isEmpty { break }
                accum.append(contentsOf: data)
                if accum.count >= chunkSize {
                    let remainder = accum.count % disk.blockSize
                    let flushCount = accum.count - remainder
                    if flushCount > 0 {
                        var slice = Array(accum[0..<flushCount])
                        try writeSectorChunk(&slice, to: fd, offset: &written, disk: disk)
                        accum.removeFirst(flushCount)
                        let estTotal = max(compressedSize * 2, written + Int64(chunkSize))
                        progress(min(0.99, Double(written) / Double(estTotal)))
                    }
                }
            }
            if !accum.isEmpty {
                try writeSectorChunk(&accum, to: fd, offset: &written, disk: disk)
            }
        } catch {
            if process.isRunning { process.terminate() }
            process.waitUntilExit()
            errGroup.wait()
            throw error
        }

        process.waitUntilExit()
        errGroup.wait()
        guard process.terminationStatus == 0 else {
            let msg = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw MuffinError("\((executable as NSString).lastPathComponent) failed: \(msg)")
        }
        return written
    }
}
