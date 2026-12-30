import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Controls
    private var window: NSWindow!
    private var drivePopup: NSPopUpButton!
    private var refreshButton: NSButton!
    private var infoLabel: NSTextField!
    private var imageField: NSTextField!
    private var chooseImageButton: NSButton!
    private var modePopup: NSPopUpButton!
    private var schemePopup: NSPopUpButton!
    private var fsPopup: NSPopUpButton!
    private var volumeField: NSTextField!
    private var verifyCheckbox: NSButton!
    private var startButton: NSButton!
    private var eraseButton: NSButton!
    private var cancelButton: NSButton!
    private var progressBar: NSProgressIndicator!
    private var statusLabel: NSTextField!
    private var logView: NSTextView!

    // MARK: - State
    private var disks: [PhysicalDisk] = []
    private var imagePath: String?
    private var currentJob: PrivilegedJob?
    private var busy = false

    private var selectedDisk: PhysicalDisk? {
        let idx = drivePopup.indexOfSelectedItem
        guard idx >= 0, idx < disks.count else { return nil }
        return disks[idx]
    }

    // MARK: - App lifecycle
    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.shared.onLine = { [weak self] line in self?.appendLog(line) }
        buildMainWindow()
        refreshDisks()
        Log.shared.log("Macfu запущен. Подключите USB-накопитель и нажмите «Обновить».")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: - UI construction
    private func buildMainWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 620),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Macfu — создание загрузочных USB (аналог Rufus для macOS)"
        window.center()

        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 10
        content.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        content.translatesAutoresizingMaskIntoConstraints = false

        // Drive row
        drivePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        drivePopup.translatesAutoresizingMaskIntoConstraints = false
        drivePopup.widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        refreshButton = NSButton(title: "Обновить", target: self, action: #selector(refreshDisksAction))
        content.addArrangedSubview(row("Устройство:", [drivePopup, refreshButton]))

        infoLabel = makeLabel(" ")
        infoLabel.font = NSFont.systemFont(ofSize: 11)
        infoLabel.textColor = .secondaryLabelColor
        content.addArrangedSubview(infoLabel)

        // Image row
        imageField = NSTextField(labelWithString: "Образ не выбран")
        imageField.lineBreakMode = .byTruncatingMiddle
        imageField.translatesAutoresizingMaskIntoConstraints = false
        imageField.widthAnchor.constraint(greaterThanOrEqualToConstant: 380).isActive = true
        chooseImageButton = NSButton(title: "Выбрать…", target: self, action: #selector(chooseImage))
        content.addArrangedSubview(row("Образ (ISO/IMG):", [imageField, chooseImageButton]))

        // Mode
        modePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        modePopup.addItems(withTitles: [
            "Запись образа (DD) — весь диск, как balenaEtcher",
            "Копирование файлов — загрузочный UEFI-накопитель (как стандартный режим Rufus)"
        ])
        modePopup.target = self
        modePopup.action = #selector(modeChanged)
        content.addArrangedSubview(row("Метод записи:", [modePopup]))

        // Scheme
        schemePopup = NSPopUpButton(frame: .zero, pullsDown: false)
        schemePopup.addItems(withTitles: ["Схема раздела: GPT (GUID)", "Схема раздела: MBR"])
        content.addArrangedSubview(row("Схема раздела:", [schemePopup]))

        // File system
        fsPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        fsPopup.addItems(withTitles: FileSystem.allCases.map(\.title))
        content.addArrangedSubview(row("Файловая система:", [fsPopup]))

        // Volume name
        volumeField = NSTextField(string: "MACFU")
        volumeField.translatesAutoresizingMaskIntoConstraints = false
        volumeField.widthAnchor.constraint(equalToConstant: 200).isActive = true
        content.addArrangedSubview(row("Метка тома:", [volumeField]))

        // Verify
        verifyCheckbox = NSButton(checkboxWithTitle: "Проверить запись после окончания (SHA-256, только для DD)",
                                  target: nil, action: nil)
        content.addArrangedSubview(verifyCheckbox)

        // Buttons
        startButton = NSButton(title: "СТАРТ", target: self, action: #selector(startWrite))
        startButton.bezelStyle = .rounded
        startButton.keyEquivalent = "\r"
        eraseButton = NSButton(title: "Очистить диск", target: self, action: #selector(eraseDisk))
        cancelButton = NSButton(title: "Отмена", target: self, action: #selector(cancelJob))
        cancelButton.isEnabled = false
        let buttons = NSStackView(views: [startButton, eraseButton, cancelButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        content.addArrangedSubview(buttons)

        // Progress
        progressBar = NSProgressIndicator()
        progressBar.style = .bar
        progressBar.minValue = 0
        progressBar.maxValue = 1
        progressBar.translatesAutoresizingMaskIntoConstraints = false
        content.addArrangedSubview(progressBar)
        progressBar.widthAnchor.constraint(equalToConstant: 640).isActive = true

        statusLabel = makeLabel("Готов.")
        content.addArrangedSubview(statusLabel)

        // Log
        logView = NSTextView()
        logView.isEditable = false
        logView.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.documentView = logView
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        content.addArrangedSubview(scroll)

        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
            content.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: window.contentView!.trailingAnchor),
            content.bottomAnchor.constraint(lessThanOrEqualTo: window.contentView!.bottomAnchor),
            scroll.widthAnchor.constraint(equalToConstant: 640)
        ])

        window.contentView?.addSubview(content)
        window.makeKeyAndOrderFront(nil)
        modeChanged()
    }

    private func row(_ label: String, _ views: [NSView]) -> NSView {
        let stack = NSStackView()
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.alignment = .centerY
        let l = makeLabel(label)
        l.widthAnchor.constraint(equalToConstant: 140).isActive = true
        stack.addArrangedSubview(l)
        views.forEach { stack.addArrangedSubview($0) }
        return stack
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let f = NSTextField(labelWithString: text)
        f.translatesAutoresizingMaskIntoConstraints = false
        return f
    }

    // MARK: - Actions
    @objc private func refreshDisksAction() { refreshDisks() }

    private func refreshDisks() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = DiskService.listExternalDisks()
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.disks = found
                self.drivePopup.removeAllItems()
                if found.isEmpty {
                    self.drivePopup.addItem(withTitle: "Внешние накопители не найдены")
                    self.infoLabel.stringValue = "Подключите USB-флешку и нажмите «Обновить»."
                } else {
                    for d in found { self.drivePopup.addItem(withTitle: d.displayTitle) }
                    self.updateInfoLabel()
                }
                Log.shared.log("Найдено внешних дисков: \(found.count)")
            }
        }
    }

    private func updateInfoLabel() {
        guard let d = selectedDisk else { infoLabel.stringValue = " "; return }
        infoLabel.stringValue = "Протокол: \(d.mediaProtocol.isEmpty ? "н/д" : d.mediaProtocol) · "
            + "Съёмный: \(d.removable ? "да" : "нет") · Путь: \(d.devicePath)"
    }

    @objc private func modeChanged() {
        let copy = modePopup.indexOfSelectedItem == WriteMode.copy.rawValue
        schemePopup.isEnabled = copy
        fsPopup.isEnabled = true
        volumeField.isEnabled = copy
        verifyCheckbox.isEnabled = !copy
        if !copy {
            // dd writes to the raw device: file system choice is irrelevant
            fsPopup.isEnabled = false
        }
    }

    @objc private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Выберите образ диска (ISO / IMG)"
        if panel.runModal() == .OK, let url = panel.url {
            imagePath = url.path
            imageField.stringValue = url.lastPathComponent
            imageField.toolTip = url.path
            let size = fileSize(url.path)
            Log.shared.log("Выбран образ: \(url.path) (\(ByteCountFormatter.string(fromByteCount: size, countStyle: .binary)))")
            if url.pathExtension.lowercased() == "dmg" {
                Log.shared.log("ВНИМАНИЕ: сжатые DMG нельзя писать через DD. Используйте ISO/IMG или метод «Копирование файлов».")
            }
        }
    }

    @objc private func startWrite() {
        guard !busy else { return }
        guard let disk = selectedDisk else {
            showAlert("Не выбран накопитель.", style: .warning)
            return
        }
        guard let image = imagePath else {
            showAlert("Не выбран образ ISO/IMG.", style: .warning)
            return
        }
        let total = fileSize(image)
        guard total > 0 else {
            showAlert("Не удалось прочитать размер образа.", style: .warning)
            return
        }
        if modePopup.indexOfSelectedItem == WriteMode.dd.rawValue && disk.sizeBytes < total {
            showAlert("Образ (\(ByteCountFormatter.string(fromByteCount: total, countStyle: .binary))) не помещается "
                      + "на накопитель (\(ByteCountFormatter.string(fromByteCount: disk.sizeBytes, countStyle: .binary))).",
                      style: .warning)
            return
        }

        let modeName = modePopup.indexOfSelectedItem == WriteMode.dd.rawValue ? "DD-запись" : "копирование файлов"
        guard confirmDestructive(
            title: "Уничтожить данные на диске?",
            text: "Диск: \(disk.displayTitle)\nМетод: \(modeName)\nОбраз: \(image)\n\n"
                + "ВСЕ данные на этом диске будут безвозвратно уничтожены. Продолжить?"
        ) else { return }

        setBusy(true)
        let ddMode = modePopup.indexOfSelectedItem == WriteMode.dd.rawValue
        let verify = ddMode && verifyCheckbox.state == .on
        let script: String
        if ddMode {
            script = Writer.ddScript(imagePath: image, disk: disk, totalBytes: total, eject: !verify)
        } else {
            script = Writer.copyScript(
                imagePath: image,
                disk: disk,
                scheme: currentScheme(),
                fileSystem: currentFileSystem(),
                volumeName: volumeField.stringValue.isEmpty ? "MACFU" : volumeField.stringValue
            )
        }
        runJob(script: script, totalBytes: total, ddMode: ddMode, image: image, disk: disk)
    }

    @objc private func eraseDisk() {
        guard !busy else { return }
        guard let disk = selectedDisk else {
            showAlert("Не выбран накопитель.", style: .warning)
            return
        }
        guard confirmDestructive(
            title: "Очистить диск?",
            text: "Диск: \(disk.displayTitle)\n\nВСЕ данные будут безвозвратно удалены. Продолжить?"
        ) else { return }

        setBusy(true)
        let script = Writer.eraseScript(
            disk: disk,
            scheme: currentScheme(),
            fileSystem: currentFileSystem(),
            volumeName: volumeField.stringValue.isEmpty ? "MACFU" : volumeField.stringValue
        )
        runJob(script: script, totalBytes: 0, ddMode: false, image: nil, disk: disk)
    }

    @objc private func cancelJob() {
        currentJob?.cancel()
    }

    // MARK: - Job execution
    private func runJob(script: String, totalBytes: Int64, ddMode: Bool, image: String?, disk: PhysicalDisk) {
        guard let job = PrivilegedJob(script: script) else {
            setBusy(false)
            return
        }
        currentJob = job
        progressBar.doubleValue = 0
        statusLabel.stringValue = "Ожидание ввода пароля администратора…"
        Log.shared.log("Задание запущено. macOS запросит пароль администратора.")

        let verify = ddMode && verifyCheckbox.state == .on

        job.onProgress = { [weak self] progress in
            guard let self = self else { return }
            switch progress {
            case .bytes(let b):
                if totalBytes > 0 {
                    let frac = Double(b) / Double(totalBytes)
                    self.progressBar.isIndeterminate = false
                    self.progressBar.doubleValue = frac
                    self.statusLabel.stringValue = String(
                        format: "Запись: %.1f%% (%@ из %@)",
                        frac * 100,
                        ByteCountFormatter.string(fromByteCount: b, countStyle: .binary),
                        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .binary)
                    )
                }
            case .phase(let text):
                self.progressBar.isIndeterminate = true
                self.progressBar.startAnimation(nil)
                self.statusLabel.stringValue = text
                Log.shared.log(text)
            case .done:
                break
            }
        }

        job.onFinish = { [weak self] success, output in
            guard let self = self else { return }
            self.progressBar.stopAnimation(nil)
            if !success {
                if output.contains("CANCELLED") {
                    self.statusLabel.stringValue = "Отменено пользователем."
                    Log.shared.log("Задание отменено.")
                } else {
                    self.statusLabel.stringValue = "Ошибка."
                    Log.shared.log("ОШИБКА: \(output.suffix(500))")
                    self.showAlert("Задание завершилось с ошибкой:\n\(output.suffix(400))", style: .critical)
                }
                self.setBusy(false)
                return
            }
            if verify, let image = image {
                self.runVerification(image: image, disk: disk, totalBytes: totalBytes)
            } else {
                self.statusLabel.stringValue = "Готово."
                Log.shared.log("Задание выполнено успешно.")
                self.setBusy(false)
            }
        }
        job.start()
    }

    private func runVerification(image: String, disk: PhysicalDisk, totalBytes: Int64) {
        let mb = totalBytes / (1024 * 1024)
        let bytes = mb * 1024 * 1024
        statusLabel.stringValue = "Проверка: вычисление эталонного хеша образа…"
        Log.shared.log("Проверка: вычисление SHA-256 первых \(mb) MiB образа…")

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let res = Shell.runScript("/usr/bin/head -c \(bytes) '\(image)' | /usr/bin/shasum -a 256 | /usr/bin/cut -d' ' -f1")
            let expected = res.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard res.ok, !expected.isEmpty,
                      let job = PrivilegedJob(script: Writer.verifyScript(disk: disk, bytes: bytes)) else {
                    Log.shared.log("Проверка пропущена: не удалось вычислить эталонный хеш.")
                    self.statusLabel.stringValue = "Готово (без проверки)."
                    self.eject(disk)
                    self.setBusy(false)
                    return
                }
                self.currentJob = job
                self.statusLabel.stringValue = "Проверка: чтение данных с устройства…"
                job.onProgress = { [weak self] progress in
                    if case .phase(let text) = progress {
                        self?.statusLabel.stringValue = "Проверка: \(text)"
                    }
                }
                job.onFinish = { [weak self] success, output in
                    guard let self = self else { return }
                    if success, let range = output.range(of: "HASH:") {
                        let actual = String(output[range.upperBound...]
                            .split(separator: "\n").first ?? "").trimmingCharacters(in: .whitespaces)
                        if !actual.isEmpty, actual.lowercased() == expected.lowercased() {
                            self.statusLabel.stringValue = "Проверка пройдена: данные совпадают ✔"
                            Log.shared.log("SHA-256 совпал: \(actual)")
                        } else {
                            self.statusLabel.stringValue = "ПРОВЕРКА НЕ ПРОЙДЕНА!"
                            Log.shared.log("Хеши не совпали! Ожидалось \(expected), получено \(actual)")
                            self.showAlert("Проверка НЕ пройдена: записанные данные отличаются от образа.\n"
                                           + "Попробуйте другой накопитель или кабель.", style: .critical)
                        }
                    } else {
                        self.statusLabel.stringValue = success ? "Готово (проверка не выполнена)." : "Ошибка проверки."
                        Log.shared.log("Проверка не выполнена: \(output.suffix(300))")
                    }
                    self.eject(disk)
                    self.setBusy(false)
                }
                job.start()
            }
        }
    }

    private func eject(_ disk: PhysicalDisk) {
        DispatchQueue.global(qos: .utility).async {
            let res = Shell.run("/usr/sbin/diskutil", ["eject", disk.devicePath])
            DispatchQueue.main.async {
                Log.shared.log(res.ok ? "Диск \(disk.identifier) извлечён." : "Извлечение: \(res.stderr)")
            }
        }
    }

    // MARK: - Helpers
    private func currentScheme() -> PartitionScheme {
        schemePopup.indexOfSelectedItem == 0 ? .guid : .mbr
    }

    private func currentFileSystem() -> FileSystem {
        FileSystem.allCases[fsPopup.indexOfSelectedItem]
    }

    private func fileSize(_ path: String) -> Int64 {
        ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber)?.int64Value ?? 0
    }

    private func setBusy(_ value: Bool) {
        busy = value
        startButton.isEnabled = !value
        eraseButton.isEnabled = !value
        refreshButton.isEnabled = !value
        cancelButton.isEnabled = value
        drivePopup.isEnabled = !value
        chooseImageButton.isEnabled = !value
        modePopup.isEnabled = !value
        if !value {
            currentJob = nil
            progressBar.isIndeterminate = false
            progressBar.doubleValue = 0
            refreshDisks()
        }
    }

    private func appendLog(_ line: String) {
        logView.textStorage?.append(NSAttributedString(string: line + "\n",
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)]))
        logView.scrollToEndOfDocument(nil)
    }

    private func confirmDestructive(title: String, text: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Да, продолжить")
        alert.addButton(withTitle: "Отмена")
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func showAlert(_ text: String, style: NSAlert.Style) {
        let alert = NSAlert()
        alert.messageText = "Macfu"
        alert.informativeText = text
        alert.alertStyle = style
        alert.runModal()
    }
}
