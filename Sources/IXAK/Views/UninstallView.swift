import AppKit
import SwiftUI

private enum UninstallMode: CaseIterable, Identifiable {
    case app
    case orphaned
    var id: Self { self }

    func title(for language: AppLanguage) -> String {
        switch (self, language) {
        case (.app, .en): "By App"
        case (.app, .ru): "По приложению"
        case (.orphaned, .en): "Orphaned Leftovers"
        case (.orphaned, .ru): "Осиротевшие файлы"
        }
    }
}

struct UninstallView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var mode: UninstallMode = .app
    @AppStorage("ixak.uninstall.sortBySize") private var sortBySize = false

    @State private var apps: [InstalledApp] = []
    @State private var selectedApp: InstalledApp?
    @State private var leftovers: [LeftoverItem] = []
    @State private var isScanningLeftovers = false
    @State private var otherCopy: URL?

    @State private var orphaned: [LeftoverItem] = []
    @State private var isScanningOrphaned = false

    @State private var showConfirm = false
    @State private var lastResult: BilingualText?

    var body: some View {
        VStack {
            Picker("", selection: $mode) {
                ForEach(UninstallMode.allCases) { Text($0.title(for: language)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding([.horizontal, .top])

            HStack {
                BilingualLabel(
                    en: "Some leftovers live inside another app's sandboxed container - deleting those needs Full Disk Access for IXAK.",
                    ru: "Часть хвостов лежит в песочнице другого приложения - для их удаления нужен доступ Full Disk Access для IXAK."
                )
                Button {
                    openFullDiskAccessSettings()
                } label: {
                    BilingualLabel(en: "Open Settings", ru: "Открыть настройки")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal)

            if mode == .app {
                appModeBody
            } else {
                orphanedModeBody
            }

            if let lastResult {
                BilingualLabel(lastResult)
                    .multilineTextAlignment(.center)
                    // No fixedSize: it made this text report an enormous
                    // height during window sizing and pushed the whole
                    // section off screen.
                    .frame(maxWidth: .infinity)
                    .padding([.horizontal, .bottom], 8)
            }
        }
        .onAppear { if apps.isEmpty { loadApps() } }
        .alert(language == .en ? "Move to Trash?" : "Переместить в корзину?", isPresented: $showConfirm) {
            Button(language == .en ? "Cancel" : "Отмена", role: .cancel) {}
            Button(language == .en ? "Move" : "Переместить", role: .destructive) { performTrash() }
        } message: {
            Text(confirmationMessage)
        }
    }

    private var appModeBody: some View {
        HSplitView {
            VStack(spacing: 4) {
                Picker("", selection: $sortBySize) {
                    Text(language == .en ? "By Name" : "По имени").tag(false)
                    Text(language == .en ? "By Size" : "По размеру").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 8)
                .padding(.top, 4)

                List(sortedApps) { app in
                    HStack {
                        Text(app.name)
                        Spacer()
                        Text(app.sizeFormatted).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                    .background(selectedApp?.id == app.id ? Color.accentColor.opacity(0.15) : Color.clear)
                    .onTapGesture { selectApp(app) }
                }
            }
            .frame(minWidth: 220)

            Group {
                if let selectedApp {
                    VStack {
                        List {
                            Section {
                                ForEach($leftovers) { $item in
                                    Toggle(isOn: $item.isSelected) {
                                        HStack {
                                            Text(item.url.path).lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Text(item.sizeFormatted).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            } header: {
                                BilingualLabel(en: "Leftovers for \(selectedApp.name)", ru: "Хвосты \(selectedApp.name)")
                            }
                        }
                        if isScanningLeftovers { ProgressView() }
                        if let otherCopy, !isScanningLeftovers {
                            BilingualLabel(
                                en: "Another copy is installed at \(otherCopy.path). They share their data, so only the app itself will be moved.",
                                ru: "Есть ещё одна копия: \(otherCopy.path). Данные у них общие, поэтому в корзину пойдёт только само приложение."
                            )
                            .foregroundStyle(.secondary)
                            .padding()
                        } else if leftovers.isEmpty && !isScanningLeftovers {
                            BilingualLabel(en: "No leftovers found", ru: "Хвосты не найдены")
                                .foregroundStyle(.secondary)
                                .padding()
                        }
                        HStack {
                            Spacer()
                            Button {
                                showConfirm = true
                            } label: {
                                BilingualLabel(en: "Trash App + Selected", ru: "Удалить приложение и выбранное")
                            }
                            .disabled(isScanningLeftovers)
                        }
                        .padding()
                    }
                } else {
                    BilingualLabel(en: "Select an app on the left", ru: "Выберите приложение слева")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 300)
        }
    }

    private var orphanedModeBody: some View {
        VStack {
            BilingualLabel(
                en: "A guess by name: some items may belong to command-line tools or helpers that have no app icon. Check each one before moving it.",
                ru: "Это догадка по имени: часть объектов может принадлежать утилитам командной строки и службам без значка приложения. Проверьте каждый перед перемещением."
            )
            .font(.caption)
            .foregroundStyle(.orange)
            .padding(.horizontal)

            List {
                ForEach($orphaned) { $item in
                    Toggle(isOn: $item.isSelected) {
                        HStack {
                            Text(item.url.path).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(item.sizeFormatted).foregroundStyle(.secondary)
                        }
                    }
                }
            }

            if orphaned.isEmpty && !isScanningOrphaned {
                BilingualLabel(en: "No orphaned leftovers found yet - tap Scan", ru: "Осиротевшие файлы пока не найдены - нажмите «Найти»")
                    .foregroundStyle(.secondary)
                    .padding()
            }

            HStack {
                Button {
                    scanOrphaned()
                } label: {
                    BilingualLabel(en: "Scan for Orphaned Leftovers", ru: "Найти осиротевшие файлы")
                }
                .disabled(isScanningOrphaned)
                if isScanningOrphaned { ProgressView() }
                Spacer()
                Button {
                    showConfirm = true
                } label: {
                    BilingualLabel(en: "Move Selected to Trash", ru: "Переместить выбранное в корзину")
                }
                .disabled(!orphaned.contains { $0.isSelected })
            }
            .padding()
        }
    }

    /// `apps` arrives sorted by name; by size means largest first.
    private var sortedApps: [InstalledApp] {
        sortBySize ? apps.sorted { $0.sizeBytes > $1.sizeBytes } : apps
    }

    /// Failure text. macOS guards ~/Library/Containers separately, and an
    /// ad-hoc signed app loses a granted Full Disk Access with every new
    /// build, so permission errors there get instructions; all other
    /// failures keep the system's reason.
    private func failureText(_ failures: [URL: Error]) -> BilingualText {
        let blocked = failures.filter { UninstallerScanner.isBlockedContainer($0.key, error: $0.value) }
        let others = failures.filter { blocked[$0.key] == nil }
        var en: [String] = []
        var ru: [String] = []
        if !blocked.isEmpty {
            en.append("macOS blocked \(blocked.count) items in Containers. In Full Disk Access remove IXAK with the minus button, add it again and restart IXAK (needed after every update). Or delete them in Finder.")
            ru.append("macOS не дала переместить объектов из Containers: \(blocked.count). В «Полном доступе к диску» уберите IXAK кнопкой «минус», добавьте заново и перезапустите IXAK (после каждого обновления). Или удалите их в Finder.")
        }
        if !others.isEmpty {
            en.append("\(others.count) items failed: \(failureReason(others))")
            ru.append("Не удалось переместить: \(others.count) (\(failureReason(others)))")
        }
        return BilingualText(en: en.joined(separator: " "), ru: ru.joined(separator: " "))
    }

    /// Exactly what the Move button will touch: the count and the paths
    /// (first few, then "and N more").
    private var confirmationMessage: String {
        var paths: [String] = []
        switch mode {
        case .app:
            if let selectedApp { paths.append(selectedApp.url.path) }
            paths += leftovers.filter(\.isSelected).map(\.url.path)
        case .orphaned:
            paths += orphaned.filter(\.isSelected).map(\.url.path)
        }
        let shownLimit = 10
        var lines = paths.prefix(shownLimit).map { "- " + $0 }
        if paths.count > shownLimit {
            let rest = paths.count - shownLimit
            lines.append(language == .en ? "and \(rest) more" : "и ещё \(rest)")
        }
        let header = language == .en
            ? "\(paths.count) items will be moved to Trash (not deleted permanently):"
            : "В корзину будет перемещено объектов: \(paths.count) (не безвозвратно):"
        return ([header] + lines).joined(separator: "\n")
    }

    private func failureReason(_ failures: [URL: Error]) -> String {
        failures.values.first?.localizedDescription ?? "?"
    }

    private func openFullDiskAccessSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    private func loadApps() {
        Task {
            let result = await Task.detached { UninstallerScanner.standard.installedApps() }.value
            await MainActor.run { apps = result }
        }
    }

    private func selectApp(_ app: InstalledApp) {
        selectedApp = app
        leftovers = []
        otherCopy = nil
        isScanningLeftovers = true
        Task {
            let (result, copy) = await Task.detached {
                (UninstallerScanner.standard.leftovers(for: app), UninstallerScanner.standard.otherCopy(of: app))
            }.value
            await MainActor.run {
                // A slower scan of a previously clicked app must not
                // replace the list shown for the app selected now.
                guard selectedApp?.id == app.id else { return }
                leftovers = result
                otherCopy = copy
                isScanningLeftovers = false
            }
        }
    }

    private func scanOrphaned(clearResult: Bool = true) {
        isScanningOrphaned = true
        if clearResult { lastResult = nil }
        Task {
            let result = await Task.detached { UninstallerScanner.standard.orphanedLeftovers() }.value
            await MainActor.run {
                orphaned = result
                isScanningOrphaned = false
            }
        }
    }

    private func performTrash() {
        switch mode {
        case .app:
            guard let app = selectedApp else { return }
            let selectedLeftovers = leftovers.filter(\.isSelected)
            Task {
                do {
                    try await Task.detached { try UninstallerScanner.moveAppToTrash(app) }.value
                } catch {
                    // The app is still there, so its leftovers are still in
                    // use: leave them alone and say why nothing happened.
                    let reason = error.localizedDescription
                    await MainActor.run {
                        lastResult = BilingualText(
                            en: "Could not move \(app.name) to Trash, leftovers left untouched: \(reason)",
                            ru: "Не удалось переместить \(app.name) в корзину, хвосты не тронуты: \(reason)"
                        )
                    }
                    return
                }
                let failures = await Task.detached { UninstallerScanner.moveToTrash(selectedLeftovers) }.value
                await MainActor.run {
                    lastResult = failures.isEmpty
                        ? BilingualText(en: "Removed \(app.name) and \(selectedLeftovers.count) leftovers", ru: "Удалено \(app.name) и хвостов: \(selectedLeftovers.count)")
                        : BilingualText(en: "\(app.name) moved to Trash. \(failureText(failures).en)", ru: "\(app.name) в корзине. \(failureText(failures).ru)")
                    selectedApp = nil
                    leftovers = []
                    loadApps()
                }
            }
        case .orphaned:
            let selected = orphaned.filter(\.isSelected)
            Task {
                let failures = await Task.detached { UninstallerScanner.moveToTrash(selected) }.value
                await MainActor.run {
                    lastResult = failures.isEmpty
                        ? BilingualText(en: "Moved \(selected.count) items to Trash", ru: "Перемещено \(selected.count) объектов в корзину")
                        : failureText(failures)
                    scanOrphaned(clearResult: false)
                }
            }
        }
    }
}

#Preview {
    UninstallView()
}
