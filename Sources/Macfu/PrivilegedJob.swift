import Foundation

/// Runs a generated bash script with administrator privileges
/// (`osascript ... with administrator privileges`, i.e. the standard macOS
/// password prompt) and reports progress by polling a progress file the
/// script writes to.
///
/// Progress file protocol (one current line):
///   "<bytes>"        – bytes written so far
///   "PHASE:<text>"   – indeterminate phase status
///   "DONE"           – finished successfully
final class PrivilegedJob {

    enum Progress {
        case bytes(Int64)
        case phase(String)
        case done
    }

    var onProgress: ((Progress) -> Void)?
    var onFinish: ((Bool, String) -> Void)?

    private let scriptURL: URL
    private let progressURL: URL
    private let outputURL: URL
    private var pollTimer: Timer?
    private var finished = false

    init?(script: String) {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        let stamp = ProcessInfo.processInfo.processIdentifier
        let uuid = UUID().uuidString.prefix(8)
        scriptURL = dir.appendingPathComponent("macfu_job_\(stamp)_\(uuid).sh")
        progressURL = dir.appendingPathComponent("macfu_job_\(stamp)_\(uuid).progress")
        outputURL = dir.appendingPathComponent("macfu_job_\(stamp)_\(uuid).out")

        // Progress path is baked into the script as $PF by the Writer.
        do {
            try script.replacingOccurrences(of: "@PROGRESS_FILE@", with: progressURL.path)
                .write(to: scriptURL, atomically: true, encoding: .utf8)
        } catch {
            Log.shared.log("Не удалось создать скрипт задания: \(error.localizedDescription)")
            return nil
        }
        FileManager.default.createFile(atPath: progressURL.path, contents: Data())
    }

    func start() {
        let osa = Process()
        osa.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        let appleScript = "do shell script \"/bin/bash '\(scriptURL.path)' > '\(outputURL.path)' 2>&1\" with administrator privileges"
        osa.arguments = ["-e", appleScript]

        let pipe = Pipe()
        osa.standardOutput = pipe
        osa.standardError = pipe

        osa.terminationHandler = { [weak self] process in
            guard let self = self else { return }
            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let ok = process.terminationStatus == 0
            DispatchQueue.main.async {
                self.finish(success: ok, message: ok ? "" : self.extractError(from: output))
            }
        }

        do {
            try osa.run()
        } catch {
            finish(success: false, message: "osascript: \(error.localizedDescription)")
            return
        }

        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            self?.pollProgress()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func cancel() {
        // The child runs as root; we cannot kill it directly without another
        // privileged call. Touch a cancel flag the script checks between chunks.
        let cancelURL = progressURL.appendingPathExtension("cancel")
        FileManager.default.createFile(atPath: cancelURL.path, contents: Data())
        Log.shared.log("Запрошена отмена — запись остановится после текущего блока…")
    }

    private func pollProgress() {
        guard !finished,
              let content = try? String(contentsOf: progressURL, encoding: .utf8) else { return }
        let line = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return }

        if line.hasSuffix("DONE") {
            onProgress?(.done)
        } else if line.hasPrefix("PHASE:") {
            onProgress?(.phase(String(line.dropFirst(6))))
        } else if let bytes = Int64(line.split(separator: "\n").last ?? "") {
            onProgress?(.bytes(bytes))
        }
    }

    private func finish(success: Bool, message: String) {
        guard !finished else { return }
        finished = true
        pollTimer?.invalidate()
        pollTimer = nil

        let output = (try? String(contentsOf: outputURL, encoding: .utf8)) ?? message
        cleanup()
        onFinish?(success, output)
    }

    private func extractError(from osascriptOutput: String) -> String {
        if osascriptOutput.contains("-128") || osascriptOutput.contains("User canceled") {
            return "Пользователь отменил ввод пароля."
        }
        if let fileOutput = try? String(contentsOf: outputURL, encoding: .utf8), !fileOutput.isEmpty {
            return fileOutput
        }
        return osascriptOutput
    }

    private func cleanup() {
        for url in [scriptURL, progressURL, outputURL, progressURL.appendingPathExtension("cancel")] {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
