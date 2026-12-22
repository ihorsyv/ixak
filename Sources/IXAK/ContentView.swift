import SwiftUI

/// The app's sections, in display order.
enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case summary, thisMac, diagnostics, battery, cleanup, storage, deviceBackups, uninstall, autostart, permissions, maintenance, about
    var id: Self { self }

    func title(for language: AppLanguage) -> String {
        switch (self, language) {
        case (.summary, .en): "Summary"
        case (.summary, .ru): "Сводка"
        case (.thisMac, .en): "This Mac"
        case (.thisMac, .ru): "Этот Mac"
        case (.diagnostics, .en): "Diagnostics"
        case (.diagnostics, .ru): "Диагностика"
        case (.battery, .en): "Battery"
        case (.battery, .ru): "Батарея"
        case (.cleanup, .en): "Cleanup"
        case (.cleanup, .ru): "Чистка"
        case (.storage, .en): "Storage"
        case (.storage, .ru): "Хранилище"
        case (.deviceBackups, .en): "iPhone Backups"
        case (.deviceBackups, .ru): "Копии iPhone"
        case (.uninstall, .en): "Uninstall"
        case (.uninstall, .ru): "Удаление"
        case (.autostart, .en): "Autostart"
        case (.autostart, .ru): "Автозапуск"
        case (.permissions, .en): "Permissions"
        case (.permissions, .ru): "Разрешения"
        case (.maintenance, .en): "Maintenance"
        case (.maintenance, .ru): "Обслуживание"
        case (.about, .en): "About"
        case (.about, .ru): "О программе"
        }
    }

    var systemImage: String {
        switch self {
        case .summary: "checklist"
        case .thisMac: "laptopcomputer"
        case .diagnostics: "waveform.path.ecg"
        case .battery: "battery.100"
        case .cleanup: "trash"
        case .storage: "internaldrive"
        case .deviceBackups: "iphone"
        case .uninstall: "app.badge.checkmark"
        case .autostart: "power"
        case .permissions: "hand.raised"
        case .maintenance: "wrench.and.screwdriver"
        case .about: "info.circle"
        }
    }
}

/// Whether the section a view lives in is the one on screen. Sections are
/// kept alive while hidden (so their state survives switching, as with the
/// old tabs), so `onAppear` fires only once; views that refresh on every
/// visit use `onSectionVisible` instead.
private struct SectionVisibleKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var isSectionVisible: Bool {
        get { self[SectionVisibleKey.self] }
        set { self[SectionVisibleKey.self] = newValue }
    }
}

private struct OnSectionVisible: ViewModifier {
    @Environment(\.isSectionVisible) private var isVisible
    let action: () -> Void

    func body(content: Content) -> some View {
        // task(id:) runs on first appearance and again whenever the
        // section is shown after being hidden.
        content.task(id: isVisible) {
            if isVisible { action() }
        }
    }
}

extension View {
    /// Like onAppear, but also fires each time the user returns to the section.
    func onSectionVisible(perform action: @escaping () -> Void) -> some View {
        modifier(OnSectionVisible(action: action))
    }
}

@MainActor
struct ContentView: View {
    @Environment(\.openWindow) private var openWindow
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @StateObject private var diagnostics = DiagnosticsModel()
    /// Row highlighted in the sidebar (follows clicks and arrow keys at once).
    @State private var highlighted: AppSection = .summary
    /// Section actually shown; follows `highlighted` after a short pause so
    /// arrowing through the list doesn't open and scan every section passed.
    @State private var selection: AppSection = .summary
    /// Sections opened at least once; created lazily so startup doesn't run
    /// every section's scan, then kept alive.
    @State private var opened: Set<AppSection> = [.summary]

    /// Eleven sections don't fit as top tabs once macOS 26 moves tabs into
    /// the toolbar (Liquid Glass, any build made with the macOS 26 SDK) -
    /// they collapse into a ">>" overflow menu. A sidebar fits any number
    /// of sections on every supported macOS version.
    var body: some View {
        NavigationSplitView {
            List(AppSection.allCases, selection: sidebarSelection) { section in
                Label(section.title(for: language), systemImage: section.systemImage)
                    .tag(section)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 200, max: 260)
        } detail: {
            ZStack {
                ForEach(AppSection.allCases.filter(opened.contains)) { section in
                    let isSelected = section == selection
                    content(for: section)
                        .environment(\.isSectionVisible, isSelected)
                        .opacity(isSelected ? 1 : 0)
                        .allowsHitTesting(isSelected)
                        // Keeps Tab / Full Keyboard Access from focusing and
                        // pressing buttons in sections that aren't visible.
                        .disabled(!isSelected)
                        .accessibilityHidden(!isSelected)
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Picker("", selection: $language) {
                    ForEach(AppLanguage.allCases) { Text($0.shortName).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 90)
            }
        }
        .onAppear {
            WindowOpener.shared.action = { openWindow(id: "main") }
        }
        .task(id: highlighted) {
            guard highlighted != selection else { return }
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            opened.insert(highlighted)
            selection = highlighted
        }
    }

    /// List selection is optional (clicking empty space deselects); keep
    /// the current section instead of showing nothing.
    private var sidebarSelection: Binding<AppSection?> {
        Binding(
            get: { highlighted },
            set: { newValue in
                guard let newValue else { return }
                highlighted = newValue
            }
        )
    }

    @ViewBuilder
    private func content(for section: AppSection) -> some View {
        switch section {
        case .summary: SummaryView { highlighted = $0 }
        case .thisMac: ThisMacView()
        case .diagnostics: DiagnosticsView(model: diagnostics)
        case .battery: BatteryView()
        case .cleanup: CleanupView()
        case .storage: StorageView()
        case .deviceBackups: DeviceBackupsView()
        case .permissions: PermissionsView()
        case .uninstall: UninstallView()
        case .autostart: AutostartView()
        case .maintenance: MaintenanceView()
        case .about: AboutView()
        }
    }
}

#Preview {
    ContentView()
}
