import SwiftUI

struct AutostartView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var items: [AutostartItem] = []
    @State private var isScanning = false
    @State private var scanGeneration = 0
    @State private var showConfirm = false
    @State private var lastResult: BilingualText?

    private var selectedItems: [AutostartItem] {
        items.filter(\.isSelected)
    }

    var body: some View {
        VStack {
            BilingualLabel(en: "System-owned items are shown for awareness but can't be removed here.", ru: "Системные элементы показаны для информации, но не могут быть удалены отсюда.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 4)

            List {
                ForEach($items) { $item in
                    Toggle(isOn: $item.isSelected) {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(item.label)
                                Text(item.url.path)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let badge = item.signature.map(SignatureBadge.init) {
                                    BilingualLabel(badge.text)
                                        .font(.caption)
                                        .foregroundStyle(badge.needsAttention ? Color.orange : Color.secondary)
                                }
                            }
                            Spacer()
                            BilingualLabel(item.scope)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!item.isWritable)
                }
            }

            if items.isEmpty && !isScanning {
                BilingualLabel(en: "No LaunchAgents/LaunchDaemons found", ru: "LaunchAgents/LaunchDaemons не найдены")
                    .foregroundStyle(.secondary)
                    .padding()
            }

            if let lastResult {
                BilingualLabel(lastResult).padding(.bottom, 4)
            }

            HStack {
                Button {
                    scan()
                } label: {
                    BilingualLabel(en: "Scan", ru: "Сканировать")
                }
                .disabled(isScanning)
                if isScanning { ProgressView() }
                Spacer()
                Button {
                    showConfirm = true
                } label: {
                    BilingualLabel(en: "Disable & Trash Selected", ru: "Отключить и переместить в корзину")
                }
                .disabled(selectedItems.isEmpty)
            }
            .padding()
        }
        .onSectionVisible { scan() }
        .alert(language == .en ? "Disable and move to Trash?" : "Отключить и переместить в корзину?", isPresented: $showConfirm) {
            Button(language == .en ? "Cancel" : "Отмена", role: .cancel) {}
            Button(language == .en ? "Disable" : "Отключить", role: .destructive) { performRemoval() }
        } message: {
            Text(language == .en ? "Unloads the job and moves its plist to Trash." : "Выгружает задачу и перемещает её plist в корзину.")
        }
    }

    private func scan(clearResult: Bool = true) {
        isScanning = true
        if clearResult { lastResult = nil }
        scanGeneration += 1
        let generation = scanGeneration
        Task {
            let result = await Task.detached { AutostartScanner.scan() }.value
            // Only the newest scan may touch the list; older ones are dropped.
            await MainActor.run {
                guard generation == scanGeneration else { return }
                items = result
                isScanning = false
            }
            guard await MainActor.run(body: { generation == scanGeneration }) else { return }

            let urls = result.map(\.url)
            let signatures = await Task.detached {
                Dictionary(urls.map { ($0, AutostartSignature.check(plistAt: $0)) },
                           uniquingKeysWith: { first, _ in first })
            }.value
            await MainActor.run {
                guard generation == scanGeneration else { return }
                for index in items.indices {
                    items[index].signature = signatures[items[index].url]
                }
            }
        }
    }

    private func performRemoval() {
        let selected = selectedItems
        Task {
            let failures = await Task.detached { AutostartScanner.remove(selected) }.value
            await MainActor.run {
                lastResult = failures.isEmpty
                    ? BilingualText(en: "Removed \(selected.count) items", ru: "Удалено \(selected.count) объектов")
                    : BilingualText(en: "\(failures.count) items failed: \(failureReason(failures))", ru: "Не удалось удалить: \(failures.count) (\(failureReason(failures)))")
                scan(clearResult: false)
            }
        }
    }

    private func failureReason(_ failures: [URL: Error]) -> String {
        failures.values.first?.localizedDescription ?? "?"
    }
}

/// Plain wording for a signature fact. Orange only where something is
/// actually off (no signature, broken signature, missing program); a
/// developer or ad-hoc signature is shown as information, not as a warning.
struct SignatureBadge {
    let text: BilingualText
    let needsAttention: Bool

    init(_ kind: SignatureKind) {
        switch kind {
        case .apple:
            text = BilingualText(en: "Signed by Apple", ru: "Подпись Apple")
            needsAttention = false
        case .developer(let name):
            if let name {
                text = BilingualText(en: "Signed: \(name)", ru: "Подписано: \(name)")
            } else {
                text = BilingualText(en: "Signed by a developer", ru: "Подписано разработчиком")
            }
            needsAttention = false
        case .adHoc:
            text = BilingualText(en: "Signed without a developer certificate", ru: "Подпись без сертификата разработчика")
            needsAttention = false
        case .unsigned:
            text = BilingualText(en: "Not signed", ru: "Нет подписи")
            needsAttention = true
        case .invalid:
            text = BilingualText(en: "Signature does not match the file", ru: "Подпись не совпадает с файлом")
            needsAttention = true
        case .missing:
            text = BilingualText(en: "Program not found at the path in the plist", ru: "Программы нет по пути из plist")
            needsAttention = true
        case .noProgram:
            text = BilingualText(en: "The plist names no program", ru: "В plist не указана программа")
            needsAttention = false
        case .script:
            text = BilingualText(en: "Runs a script or system tool; what it runs is not checked", ru: "Запускает скрипт или системную утилиту, что именно она запускает, не проверяется")
            needsAttention = false
        case .foreignCertificate:
            text = BilingualText(en: "Signed with a certificate not issued by Apple", ru: "Подпись сертификатом не от Apple")
            needsAttention = true
        case .unknown:
            text = BilingualText(en: "Could not check the signature", ru: "Проверить подпись не удалось")
            needsAttention = false
        }
    }
}

#Preview {
    AutostartView()
}
