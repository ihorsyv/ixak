import SwiftUI

struct PermissionsView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var result: PermissionScan?
    @State private var isScanning = false
    @State private var generation = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            BilingualLabel(
                en: "Apps that currently have full access to the camera, the microphone or screen recording. \"Changed\" is when the permission was last changed in System Settings, not when the app last used it. To take a permission away, use the button next to its heading.",
                ru: "Приложения, у которых сейчас полный доступ к камере, микрофону или записи экрана. Ограниченный доступ и отказы не показаны. «Изменено» - когда разрешение меняли в Системных настройках, а не когда приложение им пользовалось. Чтобы отозвать разрешение, нажмите кнопку у заголовка."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding([.horizontal, .top])

            content

            HStack {
                Button {
                    scan()
                } label: {
                    BilingualLabel(en: "Rescan", ru: "Обновить")
                }
                .disabled(isScanning)
                if isScanning { ProgressView() }
                Spacer()
            }
            .padding()
        }
        .onSectionVisible { scan() }
    }

    @ViewBuilder
    private var content: some View {
        switch result {
        case nil:
            Spacer()
        case .noAccess(let detail):
            VStack(alignment: .leading, spacing: 8) {
                BilingualLabel(
                    en: "macOS keeps this list in protected files that IXAK cannot read. Give IXAK Full Disk Access, then quit and reopen IXAK. After every IXAK update remove it there with the minus button, add it again and reopen IXAK.",
                    ru: "macOS хранит этот список в защищённых файлах, которые IXAK не может прочитать. Дайте IXAK полный доступ к диску, затем закройте и снова откройте IXAK. После каждого обновления IXAK уберите его там кнопкой «минус», добавьте заново и перезапустите IXAK."
                )
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Button {
                    open("Privacy_AllFiles")
                } label: {
                    BilingualLabel(en: "Open Full Disk Access Settings", ru: "Открыть настройки полного доступа")
                }
            }
            .padding()
            Spacer()
        case .failed(let message):
            BilingualLabel(
                en: "Could not read the permission list (\(message)). Nothing is shown rather than a guess.",
                ru: "Не удалось прочитать список разрешений (\(message)). Лучше ничего не показывать, чем гадать."
            )
            .padding()
            Spacer()
        case .found(let entries):
            List {
                ForEach(PermissionService.allCases) { service in
                    let rows = entries.filter { $0.grant.service == service }
                    Section {
                        if rows.isEmpty {
                            BilingualLabel(en: "No app with full access", ru: "Нет приложений с полным доступом")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(rows) { entry in row(entry) }
                    } header: {
                        HStack {
                            BilingualLabel(service.title).font(.headline)
                            Text("\(rows.count)").foregroundStyle(.secondary)
                            Spacer()
                            Button {
                                open(service.settingsAnchor)
                            } label: {
                                BilingualLabel(en: "Open in Settings", ru: "Открыть в настройках")
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
            }
        }
    }

    private func row(_ entry: PermissionListEntry) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(entry.name)
                if entry.name != entry.grant.client {
                    Text(entry.grant.client)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                if !entry.isInstalled {
                    BilingualLabel(en: "App not found on this Mac", ru: "Приложение не найдено на этом Mac")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            HStack(spacing: 4) {
                Text(language == .en ? "Changed" : "Изменено")
                Text(entry.grant.changed, format: .dateTime.day().month().year())
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private func scan() {
        isScanning = true
        generation += 1
        let mine = generation
        Task {
            let scanned = await Task.detached { PermissionScanner.scan() }.value
            await MainActor.run {
                guard mine == generation else { return }
                result = scanned
                isScanning = false
            }
        }
    }

    private func open(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}

#Preview {
    PermissionsView()
}
