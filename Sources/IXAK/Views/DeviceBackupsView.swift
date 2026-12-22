import SwiftUI

struct DeviceBackupsView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var state: DeviceBackupScanResult?
    @State private var backups: [DeviceBackup] = []
    @State private var isScanning = false
    @State private var isMoving = false
    /// Only the newest scan's result is applied.
    @State private var scanGeneration = 0
    @State private var showConfirm = false
    @State private var lastResult: BilingualText?

    private var selected: [DeviceBackup] { backups.filter(\.isSelected) }
    private var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.sizeBytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BilingualLabel(
                en: "iPhone and iPad backups that Finder made on this Mac. Backups in iCloud are not shown here and are not touched. Do not delete a backup while Finder is backing up that device.",
                ru: "Резервные копии iPhone и iPad, которые Finder сделал на этом Mac. Копии в iCloud здесь не показываются и не затрагиваются. Не удаляйте копию, пока Finder создаёт копию этого устройства."
            )
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding([.horizontal, .top])

            content

            if let lastResult {
                BilingualLabel(lastResult).padding(.horizontal)
            }

            HStack {
                Button {
                    lastResult = nil
                    scan()
                } label: {
                    BilingualLabel(en: "Rescan", ru: "Обновить")
                }
                .disabled(isScanning || isMoving)
                if isScanning || isMoving { ProgressView().controlSize(.small) }
                Spacer()
                if !backups.isEmpty {
                    BilingualLabel(
                        en: "Selected: \(format(selectedBytes))",
                        ru: "Выбрано: \(format(selectedBytes))"
                    )
                    Button {
                        confirmIfListIsCurrent()
                    } label: {
                        BilingualLabel(en: "Move Selected to Trash", ru: "Переместить выбранное в корзину")
                    }
                    .disabled(selected.isEmpty || isScanning || isMoving)
                }
            }
            .padding()
        }
        // Not on every visit: a rescan walks every backup file and would
        // drop the user's ticks. Rescan is on the button.
        .onAppear { scan() }
        .alert(language == .en ? "Move backups to Trash?" : "Переместить копии в корзину?", isPresented: $showConfirm) {
            Button(language == .en ? "Cancel" : "Отмена", role: .cancel) {}
            Button(language == .en ? "Move" : "Переместить", role: .destructive) { moveSelected() }
        } message: {
            Text(confirmationMessage)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch state {
        case nil:
            Spacer()
        case .noBackups:
            message(BilingualText(
                en: "There are no iPhone or iPad backups on this Mac.",
                ru: "На этом Mac нет резервных копий iPhone или iPad."
            ))
        case .noAccess:
            VStack(alignment: .leading, spacing: 8) {
                BilingualLabel(
                    en: "macOS does not let IXAK read the backup folder. Give IXAK Full Disk Access, then quit and reopen IXAK. After every IXAK update remove it there with the minus button, add it again and reopen IXAK.",
                    ru: "macOS не даёт IXAK прочитать папку с копиями. Дайте IXAK полный доступ к диску, затем закройте и снова откройте IXAK. После каждого обновления IXAK уберите его там кнопкой «минус», добавьте заново и перезапустите IXAK."
                )
                Button {
                    openFullDiskAccessSettings()
                } label: {
                    BilingualLabel(en: "Open Full Disk Access Settings", ru: "Открыть настройки полного доступа")
                }
            }
            .padding()
            Spacer()
        case .linkTargetMissing(let target):
            message(BilingualText(
                en: "The backup folder points to \(target), which is not available now. Connect that disk and press Rescan.",
                ru: "Папка с копиями ведёт в \(target), а это место сейчас недоступно. Подключите этот диск и нажмите «Обновить»."
            ))
        case .failed(let reason):
            message(BilingualText(
                en: "Could not read the backup folder: \(reason)",
                ru: "Не удалось прочитать папку с копиями: \(reason)"
            ))
        case .found:
            List {
                ForEach($backups) { $backup in
                    Toggle(isOn: $backup.isSelected) {
                        row(backup)
                    }
                }
            }
            // A scan in flight replaces the list; ticks made meanwhile would be lost.
            .disabled(isScanning || isMoving)
        }
    }

    private func message(_ text: BilingualText) -> some View {
        VStack {
            BilingualLabel(text)
                .foregroundStyle(.secondary)
                .padding()
            Spacer()
        }
    }

    private func row(_ backup: DeviceBackup) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
                Text(backup.deviceName ?? (language == .en ? "Unnamed backup (may be unfinished)" : "Копия без описания (возможно, незавершённая)"))
                    .font(.headline)
                Text(details(backup))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    if backup.isLatestOfDevice {
                        Label(language == .en ? "Latest backup of this device" : "Последняя копия этого устройства", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.orange)
                    }
                    if backup.isEncrypted == true {
                        Label(language == .en ? "Encrypted" : "Зашифрована", systemImage: "lock")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
            }
            Spacer()
            Text(backup.sizeFormatted).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }

    /// "iPhone 14 Pro · iOS 18.1 · 12 Mar 2026 (40 days ago)"
    private func details(_ backup: DeviceBackup) -> String {
        var parts: [String] = []
        if let model = backup.model { parts.append(model) }
        if let os = backup.osVersion { parts.append("iOS \(os)") }
        if let date = backup.lastBackup {
            parts.append("\(dateText(date)) (\(relativeText(date)))")
        } else {
            parts.append(language == .en ? "date unknown" : "дата неизвестна")
        }
        return parts.joined(separator: " · ")
    }

    private var locale: Locale { Locale(identifier: language == .en ? "en_US" : "ru_RU") }

    private func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private func relativeText(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .full
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    /// "0 KB" rather than the formatter's default "Zero KB".
    private func format(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: bytes)
    }

    /// Names every backup that will go, warns when one is the last copy of
    /// its device, and says the space comes back only after emptying Trash.
    private var confirmationMessage: String {
        let en = language == .en
        var lines = selected.map { backup -> String in
            let name = backup.deviceName ?? (en ? "Unnamed backup" : "Копия без описания")
            let date = backup.lastBackup.map(dateText) ?? (en ? "date unknown" : "дата неизвестна")
            return "- \(name), \(date), \(backup.sizeFormatted)"
        }
        let impact = DeviceBackupScanner.deletionImpact(of: selected, among: backups)
        if !impact.noneLeft.isEmpty {
            let names = impact.noneLeft.joined(separator: ", ")
            lines.append("")
            lines.append(en
                ? "No backup of \(names) will be left on this Mac. Such a device can then be restored only from iCloud, if it backs up there."
                : "На этом Mac не останется ни одной копии: \(names). Восстановить такое устройство можно будет только из iCloud, если оно туда копируется.")
        }
        if !impact.latestGone.isEmpty {
            let names = impact.latestGone.joined(separator: ", ")
            lines.append("")
            lines.append(en
                ? "The newest backup of \(names) goes. The other backups of this device on this Mac are older or undated."
                : "Уходит самая новая копия: \(names). Остальные копии этого устройства на этом Mac старше или без даты.")
        }
        lines.append("")
        lines.append(en
            ? "Make sure Finder is not backing up these devices right now. The space is freed only after you empty the Trash."
            : "Убедитесь, что Finder сейчас не копирует эти устройства. Место освободится только после очистки Корзины.")
        return lines.joined(separator: "\n")
    }

    private func scan() {
        scanGeneration += 1
        let generation = scanGeneration
        isScanning = true
        Task {
            let result = await Task.detached { DeviceBackupScanner.standard.scan() }.value
            await MainActor.run {
                guard generation == scanGeneration else { return }
                state = result
                if case .found(let found) = result {
                    backups = found
                } else {
                    backups = []
                }
                isScanning = false
            }
        }
    }

    /// The warnings in the confirmation are worked out from the list; if a
    /// listed backup was removed elsewhere since the scan, rescan instead.
    private func confirmIfListIsCurrent() {
        if DeviceBackupScanner.allStillPresent(backups) {
            showConfirm = true
        } else {
            lastResult = BilingualText(
                en: "Backups changed since the last scan. The list is updated; select again.",
                ru: "Копии изменились после сканирования. Список обновлён, выберите заново."
            )
            scan()
        }
    }

    private func moveSelected() {
        let toMove = selected
        lastResult = nil
        isMoving = true
        Task {
            let failures = await Task.detached { DeviceBackupScanner.moveToTrash(toMove) }.value
            await MainActor.run {
                let moved = toMove.count - failures.count
                if failures.isEmpty {
                    lastResult = BilingualText(
                        en: "Moved \(moved) backups to Trash. Empty the Trash to free the space.",
                        ru: "В корзину перемещено копий: \(moved). Очистите Корзину, чтобы освободить место."
                    )
                } else {
                    let reason = failures.values.first?.localizedDescription ?? "?"
                    lastResult = BilingualText(
                        en: "Moved \(moved), failed \(failures.count): \(reason)",
                        ru: "Перемещено: \(moved), не удалось: \(failures.count) (\(reason))"
                    )
                }
                isMoving = false
                scan()
            }
        }
    }

    private func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}

#Preview {
    DeviceBackupsView()
}
