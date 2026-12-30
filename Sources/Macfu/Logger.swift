import Foundation

final class Log {
    static let shared = Log()

    var onLine: ((String) -> Void)?

    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private init() {}

    func log(_ message: String) {
        let line = "[\(formatter.string(from: Date()))] \(message)"
        FileHandle.standardOutput.write((line + "\n").data(using: .utf8) ?? Data())
        DispatchQueue.main.async { [weak self] in
            self?.onLine?(line)
        }
    }
}
