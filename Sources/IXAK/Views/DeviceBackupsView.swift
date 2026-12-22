import SwiftUI

struct DeviceBackupsView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var state: DeviceBackupScanResult?
    @State private var backups: [DeviceBackup] = []
    @State private var isScanning = false
    @State private var showConfirm = false
    @State private var lastResult: BilingualText?

    private var selected: [DeviceBackup] { backups.filter(\.isSelected) }
    private var selectedBytes: Int64 { selected.reduce(0) { $0 + $1.sizeBytes } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BilingualLabel(
                en: "iPhone and iPad backups that Finder made on this Mac. Backups in iCloud are not shown here and are not touched.",
                ru: "Резервные копии iPhone и iPad, которые Finder сделал на этом Mac. Копии в iCloud здесь не показываются и не затрагиваются."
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
                .disabled(isScanning)
                if isScanning { ProgressView().controlSize(.small) }
                Spacer()
                if !backups.isEmpty {
                    BilingualLabel(
                        en: "Selected: \(format(selectedBytes))",
                        ru: "Выбрано: \(format(selectedBytes))"
                    )
                    Button {
                        showConfirm = true
                    } label: {
                        BilingualLabel(en: "Move Selected to Trash", ru: "Переместить выбранное в корзину")
                    }
                    .disabled(selected.isEmpty || isScanning)
                }
            }
            .padding()
        }
        .onSectionVisible { scan() }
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
                    en: "macOS does not let IXAK read the backup folder. Give IXAK Full Disk Access, then press Rescan. After every IXAK update remove it there with the minus button and add it again.",
                    ru: "macOS не даёт IXAK прочитать папку с копиями. Дайте IXAK полный доступ к диску и нажмите «Обновить». После каждого обновления IXAK уберите его там кнопкой «минус» и добавьте заново."
                )
                Button {
                    openFullDiskAccessSettings()
                } label: {
                    BilingualLabel(en: "Open Full Disk Access Settings", ru: "Открыть настройки полного доступа")
                }
            }
            .padding()
            Spacer()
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
        let lastCopies = selected.filter(\.isLatestOfDevice)
        if !lastCopies.isEmpty {
            lines.append("")
            if selected.count == 1 {
                lines.append(en
                    ? "This is the latest backup of this device on this Mac. Without it, the device can only be restored from an older copy or from iCloud."
                    : "Это последняя копия этого устройства на этом Mac. Без неё устройство можно будет восстановить только из более старой копии или из iCloud.")
            } else {
                lines.append(en
                    ? "Among them is the latest backup of a device on this Mac. Without it, that device can only be restored from an older copy or from iCloud."
                    : "Среди них последняя копия устройства на этом Mac. Без неё это устройство можно будет восстановить только из более старой копии или из iCloud.")
            }
        }
        lines.append("")
        lines.append(en
            ? "The space is freed only after you empty the Trash."
            : "Место освободится только после очистки Корзины.")
        return lines.joined(separator: "\n")
    }

    private func scan() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let result = await Task.detached { DeviceBackupScanner.standard.scan() }.value
            await MainActor.run {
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

    private func moveSelected() {
        let toMove = selected
        lastResult = nil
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
