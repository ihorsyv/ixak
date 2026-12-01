import SwiftUI

struct CleanupView: View {
    @AppStorage("ixak.language") private var language: AppLanguage = .ru
    @State private var categories: [CleanupCategory] = []
    @State private var isScanning = false
    @State private var showConfirm = false
    @State private var lastResult: BilingualText?

    private var totalSelectedBytes: Int64 {
        categories.reduce(0) { $0 + $1.totalSelectedBytes }
    }

    var body: some View {
        VStack {
            List {
                ForEach($categories) { $category in
                    Section {
                        ForEach($category.items) { $item in
                            Toggle(isOn: $item.isSelected) {
                                HStack {
                                    Text(item.url.lastPathComponent)
                                    Spacer()
                                    Text(item.sizeFormatted).foregroundStyle(.secondary)
                                }
                            }
                        }
                    } header: {
                        BilingualLabel(category.name)
                    }
                }
            }

            if categories.isEmpty && !isScanning {
                BilingualLabel(en: "No items found in safe locations", ru: "В безопасных категориях ничего не найдено")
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
                BilingualLabel(
                    en: "Selected: \(ByteCountFormatter.string(fromByteCount: totalSelectedBytes, countStyle: .file))",
                    ru: "Выбрано: \(ByteCountFormatter.string(fromByteCount: totalSelectedBytes, countStyle: .file))"
                )
                Button {
                    showConfirm = true
                } label: {
                    BilingualLabel(en: "Move Selected to Trash", ru: "Переместить выбранное в корзину")
                }
                .disabled(totalSelectedBytes == 0)
            }
            .padding()
        }
        .onSectionVisible { scan() }
        .alert(language == .en ? "Move to Trash?" : "Переместить в корзину?", isPresented: $showConfirm) {
            Button(language == .en ? "Cancel" : "Отмена", role: .cancel) {}
            Button(language == .en ? "Move" : "Переместить", role: .destructive) { performCleanup() }
        } message: {
            Text(language == .en ? "Items go to Trash, not permanent deletion." : "Файлы перемещаются в корзину, не удаляются безвозвратно.")
        }
    }

    private func scan(clearResult: Bool = true) {
        isScanning = true
        if clearResult { lastResult = nil }
        Task {
            let result = await Task.detached { CleanupScanner.scan() }.value
            await MainActor.run {
                categories = result
                isScanning = false
            }
        }
    }

    private func performCleanup() {
        let selected = categories.flatMap { $0.items.filter(\.isSelected) }
        Task {
            let failures = await Task.detached { CleanupScanner.moveToTrash(selected) }.value
            await MainActor.run {
                lastResult = failures.isEmpty
                    ? BilingualText(en: "Moved \(selected.count) items to Trash", ru: "Перемещено \(selected.count) объектов в корзину")
                    : BilingualText(en: "\(failures.count) items failed: \(failureReason(failures))", ru: "Не удалось переместить: \(failures.count) (\(failureReason(failures)))")
                scan(clearResult: false)
            }
        }
    }

    private func failureReason(_ failures: [URL: Error]) -> String {
        failures.values.first?.localizedDescription ?? "?"
    }
}

#Preview {
    CleanupView()
}
