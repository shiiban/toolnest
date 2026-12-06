import Foundation

enum ProcessRunner {
    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        var succeeded: Bool { status == 0 }
        /// The last few lines of stderr, for error messages.
        var errorSummary: String {
            let lines = stderr.split(whereSeparator: \.isNewline).suffix(4).joined(separator: "\n")
            return lines.isEmpty ? "The command failed (exit code \(status))." : lines
        }
    }

    /// Runs a command, streaming stdout/stderr lines to the callbacks. Cancelling the calling task terminates the process.
    @discardableResult
    static func run(_ executable: URL,
                    _ arguments: [String],
                    currentDirectory: URL? = nil,
                    environment: [String: String]? = nil,
                    stdin: String? = nil,
                    onStdout: (@Sendable (String) -> Void)? = nil,
                    onStderr: (@Sendable (String) -> Void)? = nil) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (Dependencies.searchPaths + [env["PATH"] ?? ""]).joined(separator: ":")
        if let environment { env.merge(environment) { $1 } }
        process.environment = env

        let outPipe = Pipe(), errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        let inPipe = stdin == nil ? nil : Pipe()
        if let inPipe { process.standardInput = inPipe } else { process.standardInput = FileHandle.nullDevice }

        let outBuffer = LineBuffer(callback: onStdout)
        let errBuffer = LineBuffer(callback: onStderr)
        outPipe.fileHandleForReading.readabilityHandler = { h in outBuffer.append(h.availableData) }
        errPipe.fileHandleForReading.readabilityHandler = { h in errBuffer.append(h.availableData) }

        let cancelled = Locked(false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Output, Error>) in
                process.terminationHandler = { p in
                    outPipe.fileHandleForReading.readabilityHandler = nil
                    errPipe.fileHandleForReading.readabilityHandler = nil
                    outBuffer.append(outPipe.fileHandleForReading.readDataToEndOfFile())
                    errBuffer.append(errPipe.fileHandleForReading.readDataToEndOfFile())
                    outBuffer.flush(); errBuffer.flush()
                    if cancelled.current {
                        cont.resume(throwing: CancellationError())
                    } else {
                        cont.resume(returning: Output(status: p.terminationStatus, stdout: outBuffer.text, stderr: errBuffer.text))
                    }
                }
                do {
                    try process.run()
                    if let inPipe, let stdin {
                        inPipe.fileHandleForWriting.write(Data(stdin.utf8))
                        try? inPipe.fileHandleForWriting.close()
                    }
                } catch {
                    process.terminationHandler = nil
                    cont.resume(throwing: ToolError("Couldn't start \(executable.lastPathComponent): \(error.localizedDescription)"))
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
            if process.isRunning { process.terminate() }
        }
    }

    /// Runs and throws with stderr if the command fails.
    @discardableResult
    static func check(_ executable: URL, _ arguments: [String], currentDirectory: URL? = nil,
                      onStdout: (@Sendable (String) -> Void)? = nil,
                      onStderr: (@Sendable (String) -> Void)? = nil) async throws -> Output {
        let out = try await run(executable, arguments, currentDirectory: currentDirectory, onStdout: onStdout, onStderr: onStderr)
        guard out.succeeded else { throw ToolError(out.errorSummary) }
        return out
    }

    static func tool(_ path: String) -> URL { URL(fileURLWithPath: path) }
}

private final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var all = Data()
    private let callback: (@Sendable (String) -> Void)?

    init(callback: (@Sendable (String) -> Void)?) { self.callback = callback }

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.lock()
        all.append(data)
        pending.append(data)
        var lines: [String] = []
        while let idx = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = String(decoding: pending[pending.startIndex..<idx], as: UTF8.self)
            pending.removeSubrange(pending.startIndex...idx)
            if !line.isEmpty { lines.append(line) }
        }
        lock.unlock()
        if let callback { lines.forEach(callback) }
    }

    func flush() {
        lock.lock()
        let line = String(decoding: pending, as: UTF8.self)
        pending.removeAll()
        lock.unlock()
        if !line.isEmpty { callback?(line) }
    }

    var text: String {
        lock.lock(); defer { lock.unlock() }
        return String(decoding: all, as: UTF8.self)
    }
}
