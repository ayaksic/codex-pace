import Darwin
import Foundation

/// Plain logs can grow. Zstandard archives must be replayed from their first
/// frame whenever the compressed file changes. No expanded files are retained.
enum SessionLog {
    static func accepts(_ url: URL) -> Bool {
        url.pathExtension == "jsonl" || url.lastPathComponent.hasSuffix(".jsonl.zst")
    }

    static var decoder: URL? {
        ["/opt/homebrew/bin/zstd", "/usr/local/bin/zstd", "/usr/bin/zstd"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    static func read(_ url: URL, offset: Int64, size: Int64,
                     consume: (Data) throws -> Void) throws -> Int64 {
        let compressed = url.pathExtension == "zst"
        let stream: UnsafeMutablePointer<FILE>
        let process: Process?
        if compressed {
            guard let decoder else { throw CocoaError(.fileReadUnsupportedScheme) }
            let task = Process()
            let pipe = Pipe()
            task.executableURL = decoder
            task.arguments = ["-qdc", "--", url.path]
            task.standardInput = FileHandle.nullDevice
            task.standardOutput = pipe
            task.standardError = FileHandle.nullDevice
            task.environment = [:]
            try task.run()
            let fd = dup(pipe.fileHandleForReading.fileDescriptor)
            pipe.fileHandleForReading.closeFile()
            guard fd >= 0, let file = fdopen(fd, "r") else {
                if fd >= 0 { close(fd) }
                task.waitUntilExit()
                throw CocoaError(.fileReadUnknown)
            }
            stream = file
            process = task
        } else {
            guard let file = fopen(url.path, "r") else { throw CocoaError(.fileReadUnknown) }
            stream = file
            process = nil
        }
        var buffer: UnsafeMutablePointer<CChar>?
        var capacity = 0
        defer {
            free(buffer)
            fclose(stream)
            process?.waitUntilExit()
        }
        if !compressed && fseeko(stream, offset, SEEK_SET) != 0 { throw CocoaError(.fileReadUnknown) }
        var position = compressed ? 0 : offset
        while compressed || position < size {
            try Task.checkCancellation()
            let length = getline(&buffer, &capacity, stream)
            if length < 0 && compressed && feof(stream) != 0 { break }
            guard length > 0, let buffer else { throw CocoaError(.fileReadUnknown) }
            guard buffer[length - 1] == 10 else {
                if compressed { throw CocoaError(.fileReadCorruptFile) }
                break
            }
            position += Int64(length)
            try consume(Data(bytesNoCopy: buffer, count: length, deallocator: .none))
        }
        if let process {
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
            return size
        }
        return position
    }
}
