import Foundation
import Darwin

/// 只持有本次创建的子进程；取消不会影响其他签名器或设备服务。
final class DeviceOperationCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelled = false
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    func cancel() {
        lock.lock(); cancelled = true; let current = process; lock.unlock()
        if let current, current.isRunning { current.terminate() }
    }
    func attach(_ process: Process) {
        lock.lock(); self.process = process; let shouldCancel = cancelled; lock.unlock()
        if shouldCancel && process.isRunning { process.terminate() }
    }
    func detach() { lock.lock(); process = nil; lock.unlock() }
}

enum DeviceCommandRunner {
    struct Result {
        let exitCode: Int32
        let lines: [String]
        let timedOut: Bool
        let cancelled: Bool
        var output: String { lines.joined(separator: "\n") }
        var succeeded: Bool { exitCode == 0 && !timedOut && !cancelled }
    }

    /// 合并并及时排空 stdout/stderr；处理 CLI 用 \r 更新的进度和跨块 UTF-8。
    static func run(path: String, arguments: [String], timeout: TimeInterval? = 15,
                    cancellation: DeviceOperationCancellation? = nil,
                    onOutput: @escaping (String) -> Void = { _ in },
                    onWaiting: @escaping (Int) -> Void = { _ in }) -> Result {
        guard cancellation?.isCancelled != true else {
            return Result(exitCode: -1, lines: [], timedOut: false, cancelled: true)
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let buffer = OutputBuffer(onOutput: onOutput)
        let drain = DispatchGroup()
        do { try process.run() } catch {
            let message = "设备工具启动失败：\(error.localizedDescription)"
            onOutput(message)
            return Result(exitCode: -1, lines: [message], timedOut: false, cancelled: false)
        }
        cancellation?.attach(process)
        try? pipe.fileHandleForWriting.close()
        drain.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            defer { buffer.finish(); drain.leave() }
            while let data = try? pipe.fileHandleForReading.read(upToCount: 8192), !data.isEmpty {
                buffer.append(data)
            }
        }
        let start = Date()
        var nextHint = 20
        var timedOut = false
        var stopTime: Date?
        while process.isRunning {
            let elapsed = Date().timeIntervalSince(start)
            if (timeout.map { elapsed >= $0 } ?? false) || cancellation?.isCancelled == true {
                timedOut = cancellation?.isCancelled != true
                if stopTime == nil { stopTime = Date(); process.terminate() }
            }
            if let stopTime, Date().timeIntervalSince(stopTime) > 2, process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
            if elapsed >= Double(nextHint), stopTime == nil {
                onWaiting(Int(elapsed)); nextHint += 20
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        cancellation?.detach()
        drain.wait()
        try? pipe.fileHandleForReading.close()
        return Result(exitCode: process.terminationStatus, lines: buffer.lines,
                      timedOut: timedOut, cancelled: cancellation?.isCancelled == true)
    }

    private final class OutputBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var received: [String] = []
        private var pending = Data()
        private let onOutput: (String) -> Void
        var lines: [String] { lock.lock(); defer { lock.unlock() }; return received }
        init(onOutput: @escaping (String) -> Void) { self.onOutput = onOutput }
        func append(_ data: Data) {
            pending.append(data)
            while let delimiter = pending.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                emit(Data(pending[..<delimiter]))
                pending.removeSubrange(...delimiter)
            }
        }
        func finish() { if !pending.isEmpty { emit(pending); pending.removeAll() } }
        private func emit(_ data: Data) {
            let line = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { return }
            lock.lock(); received.append(line); lock.unlock()
            onOutput(line)
        }
    }
}
