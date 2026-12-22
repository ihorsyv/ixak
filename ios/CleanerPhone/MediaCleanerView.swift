import SwiftUI

/// Инструмент «Фото и видео»: сканирование и категории.
struct MediaCleanerView: View {
    @Environment(Library.self) private var lib

    var body: some View {
            List {
                Section {
                    switch lib.state {
                    case .idle:
                        Button("Сканировать фото и видео") { Task { await lib.scan() } }
                    case .denied:
                        Text("Нет доступа к фото. Разрешите его в Настройках iPhone.")
                        Button("Открыть настройки") {
                            if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                        }
                        Button("Сканировать снова") { Task { await lib.scan() } }
                    case .scanning(let p):
                        VStack(alignment: .leading) {
                            Text("Сканирование \(Int(p * 100))%. Экран не погаснет, пока идёт скан.")
                            ProgressView(value: p)
                        }
                    case .done:
                        if !PhotoScanner.sharedKnown {
                            Text("Эта версия iOS не сообщает, какие файлы в общей медиатеке. Удаление может убрать их у всех участников, смотрите внимательно.")
                                .font(.footnote)
                        }
                        if lib.limited {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Доступ только к выбранным фото: просканирована не вся медиатека.")
                                    .font(.footnote)
                                Button("Дать полный доступ в Настройках") {
                                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                                }
                                .font(.footnote)
                            }
                        }
                        ForEach(Category.allCases) { c in
                            NavigationLink(value: c) { row(c) }
                        }
                        if lib.result.unknownSizeVideos > 0 {
                            Text("Видео с ещё неизвестным размером не проверены: \(lib.result.unknownSizeVideos). Повторите сканирование позже.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        if lib.result.unknownSizeRecordings > 0 {
                            Text("Записи экрана с ещё неизвестным размером в сумму не вошли: \(lib.result.unknownSizeRecordings).")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Button("Сканировать заново") { Task { await lib.scan() } }
                    }
                } footer: {
                    if case .done = lib.state {
                        Text((lib.result.localKnown ? "Справа крупно: сколько освободится на iPhone. Мелко: полный размер вместе с копиями в iCloud. "
                              : lib.result.localPartlyKnown ? "Справа крупно: сколько освободится на iPhone, не больше этого. iOS сообщила, что лежит на iPhone, не про все файлы, такие посчитаны полным размером. Мелко: полный размер вместе с копиями в iCloud. " : "")
                             + (PhotoScanner.sharedKnown ? "Значок с двумя людьми в категориях: файл в общей медиатеке, его удаление уберёт его у всех участников. " : "")
                             + "С включёнными Фото iCloud удаление стирает файл и из iCloud, и с других устройств. "
                             + CategoryView.recentlyDeletedNote)
                    }
                }
            }
            .navigationTitle("Фото и видео")
            .navigationDestination(for: Category.self) { CategoryView(category: $0) }
    }

    private func rowCount(_ c: Category) -> String {
        let n = lib.result.count(for: c)
        switch c {
        case .duplicates: return "\(n) личных копий"
        case .similar: return "\(n) личных кадров"
        case .documents:
            let n = lib.result.documents.count
            return n == 0 ? "не найдено" : "\(n) найдено, проверьте каждый"
        default: return "\(n) шт."
        }
    }

    private func row(_ c: Category) -> some View {
        let s = lib.result.saving(for: c)
        return HStack {
            Image(systemName: c.icon).frame(width: 28)
            VStack(alignment: .leading) {
                Text(c.title)
                let extra = lib.result.sharedExtra(for: c)
                Text(rowCount(c))
                    .font(.caption).foregroundStyle(.secondary)
                if extra > 0 {
                    // Общие файлы удалятся у всех участников, поэтому «Все, кроме первого» их не отмечает.
                    Text("ещё \(extra) в общей медиатеке, внутри группы кнопка «…и общие»")
                        .font(.caption2).foregroundStyle(.orange)
                }
            }
            Spacer()
            // У документов размера справа нет: это не кандидаты на удаление, а список для просмотра.
            if c != .documents {
                VStack(alignment: .trailing) {
                    let label = lib.result.sizeLabel(s)
                    Text(label.main)
                    if let d = label.detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }
}
