import Foundation

enum WriteMode: Int {
    case dd = 0     // raw write (like Rufus "DD image" / balenaEtcher)
    case copy = 1   // format + copy files (like Rufus standard mode, UEFI boot)
}

enum PartitionScheme: String {
    case guid = "GUID"                      // GPT
    case mbr = "Master Boot Record"         // MBR
}

enum FileSystem: String, CaseIterable {
    case fat32 = "FAT32"
    case exfat = "ExFAT"
    case apfs = "APFS"
    case hfs = "JHFS+"      // Mac OS Extended (Journaled)

    var title: String {
        switch self {
        case .fat32: return "FAT32 (MS-DOS FAT)"
        case .exfat: return "exFAT"
        case .apfs:  return "APFS"
        case .hfs:   return "Mac OS Extended (Journaled)"
        }
    }
}

/// Generates self-contained bash scripts executed with admin privileges.
/// Every script writes its progress into `@PROGRESS_FILE@` (substituted by
/// PrivilegedJob) and honors a `<progress>.cancel` flag between chunks.
enum Writer {

    static let blockSize: Int64 = 4 * 1024 * 1024   // 4 MiB
    static let chunkBlocks: Int64 = 64              // 256 MiB per dd iteration

    /// Raw dd write of an image onto the whole disk.
    /// Set `eject: false` when a verification pass will follow.
    static func ddScript(imagePath: String, disk: PhysicalDisk, totalBytes: Int64, eject: Bool = true) -> String {
        let totalChunks = (totalBytes + blockSize - 1) / blockSize
        let ejectPart = eject
            ? """
              echo "PHASE:Извлечение диска" > "$PF"
              /usr/sbin/diskutil eject "$DISK" >/dev/null 2>&1 || true
              """
            : "true"
        return """
        #!/bin/bash
        set -u
        PF="@PROGRESS_FILE@"
        IMG="\(escaped(imagePath))"
        DISK="\(disk.devicePath)"
        RDISK="\(disk.rdiskPath)"
        TOTAL_CHUNKS=\(totalChunks)
        BS=\(blockSize)
        CHUNK=\(chunkBlocks)
        echo "PHASE:Размонтирование диска" > "$PF"
        /usr/sbin/diskutil unmountDisk "$DISK" >/dev/null 2>&1 || true
        echo "PHASE:Запись образа (dd)" > "$PF"
        i=0
        while [ $i -lt $TOTAL_CHUNKS ]; do
            if [ -f "$PF.cancel" ]; then
                echo "CANCELLED" > "$PF"
                exit 2
            fi
            /bin/dd if="$IMG" of="$RDISK" bs=$BS skip=$i seek=$i count=$CHUNK conv=notrunc 2>/dev/null
            status=$?
            if [ $status -ne 0 ]; then
                echo "ERROR: dd завершился с кодом $status" > "$PF"
                exit $status
            fi
            i=$((i + CHUNK))
            written=$((i * BS))
            if [ $written -gt \(totalBytes) ]; then written=\(totalBytes); fi
            echo "$written" > "$PF"
        done
        /usr/bin/sync
        \(ejectPart)
        echo "DONE" > "$PF"
        """
    }

    /// Verify written data: hash first `bytes` of the device.
    /// Prints `HASH:<sha256>` to stdout; the app receives it in the job output.
    static func verifyScript(disk: PhysicalDisk, bytes: Int64) -> String {
        let mb = bytes / (1024 * 1024)
        return """
        #!/bin/bash
        set -u
        PF="@PROGRESS_FILE@"
        echo "PHASE:Проверка записи (SHA-256)" > "$PF"
        HASH=$(/bin/dd if="\(disk.rdiskPath)" bs=1m count=\(mb) 2>/dev/null | /usr/bin/shasum -a 256 | /usr/bin/cut -d' ' -f1)
        echo "HASH:$HASH"
        echo "DONE" > "$PF"
        """
    }

    /// Rufus-style standard mode: repartition, format, mount image, copy files.
    static func copyScript(imagePath: String, disk: PhysicalDisk, scheme: PartitionScheme,
                           fileSystem: FileSystem, volumeName: String) -> String {
        return """
        #!/bin/bash
        set -u
        PF="@PROGRESS_FILE@"
        IMG="\(escaped(imagePath))"
        DISK="\(disk.devicePath)"
        SCHEME="\(scheme.rawValue)"
        FS="\(fileSystem.rawValue)"
        VOL="\(escaped(volumeName))"
        echo "PHASE:Размонтирование диска" > "$PF"
        /usr/sbin/diskutil unmountDisk "$DISK" >/dev/null 2>&1 || true
        if [ -f "$PF.cancel" ]; then echo "CANCELLED" > "$PF"; exit 2; fi
        echo "PHASE:Разметка и форматирование" > "$PF"
        /usr/sbin/diskutil partitionDisk "$DISK" 1 "$SCHEME" "$FS" "$VOL" 100% >/dev/null 2>&1
        if [ $? -ne 0 ]; then echo "ERROR: diskutil partitionDisk failed" > "$PF"; exit 1; fi
        MP=$(/usr/sbin/diskutil info -plist "/Volumes/$VOL" | /usr/bin/plutil -extract "Mount Point" raw - 2>/dev/null)
        if [ -z "$MP" ]; then echo "ERROR: volume $VOL not mounted" > "$PF"; exit 1; fi
        MNT=$(/usr/bin/mktemp -d /tmp/macfu_mnt.XXXXXX)
        echo "PHASE:Монтирование образа" > "$PF"
        /usr/bin/hdiutil attach "$IMG" -nobrowse -readonly -mountpoint "$MNT" >/dev/null
        if [ $? -ne 0 ]; then echo "ERROR: hdiutil attach failed" > "$PF"; exit 1; fi
        echo "PHASE:Копирование файлов" > "$PF"
        /bin/cp -R "$MNT"/ "$MP"/
        if [ $? -ne 0 ]; then
            /usr/bin/hdiutil detach "$MNT" >/dev/null 2>&1 || true
            echo "ERROR: cp failed" > "$PF"; exit 1
        fi
        /usr/bin/hdiutil detach "$MNT" >/dev/null 2>&1 || true
        /bin/rmdir "$MNT" >/dev/null 2>&1 || true
        echo "PHASE:Извлечение диска" > "$PF"
        /usr/sbin/diskutil eject "$DISK" >/dev/null 2>&1 || true
        echo "DONE" > "$PF"
        """
    }

    /// Erase whole disk with the chosen scheme/file system.
    static func eraseScript(disk: PhysicalDisk, scheme: PartitionScheme,
                            fileSystem: FileSystem, volumeName: String) -> String {
        return """
        #!/bin/bash
        set -u
        PF="@PROGRESS_FILE@"
        echo "PHASE:Очистка диска" > "$PF"
        /usr/sbin/diskutil unmountDisk "\(disk.devicePath)" >/dev/null 2>&1 || true
        /usr/sbin/diskutil eraseDisk "\(fileSystem.rawValue)" "\(escaped(volumeName))" "\(scheme.rawValue)" "\(disk.devicePath)" >/dev/null
        if [ $? -ne 0 ]; then echo "ERROR: diskutil eraseDisk failed" > "$PF"; exit 1; fi
        echo "DONE" > "$PF"
        """
    }

    private static func escaped(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
         .replacingOccurrences(of: "\"", with: "\\\"")
         .replacingOccurrences(of: "$", with: "\\$")
         .replacingOccurrences(of: "`", with: "\\`")
    }
}
