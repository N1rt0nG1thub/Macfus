import Foundation

struct PhysicalDisk {
    let identifier: String      // e.g. "disk4"
    let name: String            // media / device name
    let sizeBytes: Int64
    let mediaProtocol: String   // e.g. "USB"
    let removable: Bool

    var devicePath: String { "/dev/\(identifier)" }
    var rdiskPath: String { "/dev/r\(identifier)" }

    var displayTitle: String {
        "\(identifier) — \(name) (\(ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .binary)))"
    }
}

enum DiskService {

    /// Lists whole external (non-internal) disks, like Rufus lists USB drives.
    static func listExternalDisks() -> [PhysicalDisk] {
        let result = Shell.run("/usr/sbin/diskutil", ["list", "-plist"])
        guard result.ok,
              let data = result.stdout.data(using: .utf8),
              let plist = Shell.plist(from: data),
              let wholeDisks = plist["WholeDisks"] as? [String] else {
            Log.shared.log("Не удалось получить список дисков: \(result.stderr)")
            return []
        }

        var disks: [PhysicalDisk] = []
        for id in wholeDisks {
            guard let info = diskInfo(identifier: id) else { continue }
            let internalFlag = info["Internal"] as? Bool ?? true
            guard !internalFlag else { continue }
            // Skip optical/virtual media
            let protocolName = info["Protocol"] as? String ?? ""
            if protocolName.lowercased().contains("virtual") { continue }

            let name = (info["Device / Media Name"] as? String)
                ?? (info["Media Name"] as? String)
                ?? id
            let size = int64(from: info["Disk Size (Bytes)"] ?? info["Total Space"])
            let removable = (info["Removable"] as? String ?? "") == "Yes" || (info["Ejectable"] as? Bool ?? false)

            disks.append(PhysicalDisk(
                identifier: id,
                name: name,
                sizeBytes: size,
                mediaProtocol: protocolName,
                removable: removable
            ))
        }
        return disks.sorted { $0.identifier < $1.identifier }
    }

    /// `diskutil info -plist <identifier>` as a dictionary.
    static func diskInfo(identifier: String) -> [String: Any]? {
        let result = Shell.run("/usr/sbin/diskutil", ["info", "-plist", identifier])
        guard result.ok, let data = result.stdout.data(using: .utf8) else { return nil }
        return Shell.plist(from: data)
    }

    /// Mount point of a volume by name, e.g. /Volumes/MACFU.
    static func mountPoint(ofVolumeNamed name: String) -> String? {
        guard let info = diskInfo(identifier: "/Volumes/\(name)") else { return nil }
        return info["Mount Point"] as? String
    }

    private static func int64(from value: Any?) -> Int64 {
        if let n = value as? Int64 { return n }
        if let n = value as? Int { return Int64(n) }
        if let n = value as? NSNumber { return n.int64Value }
        if let s = value as? String { return Int64(s) ?? 0 }
        return 0
    }
}
