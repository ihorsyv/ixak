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
                            Text("Сканирование \(Int(p * 100))%")
                            ProgressView(value: p)
                        }
                    case .done:
                        ForEach(Category.allCases) { c in
                            NavigationLink(value: c) { row(c) }
                        }
                        Button("Сканировать заново") { Task { await lib.scan() } }
                    }
                } footer: {
                    if case .done = lib.state {
                        Text((PhotoScanner.localKnown ? "Справа крупно: сколько освободится на iPhone. Мелко: полный размер вместе с копиями в iCloud. " : "") + "Файлы общей медиатеки в похожих не учитываются. С включёнными Фото iCloud удаление стирает файл и из iCloud, и с других устройств.")
                    }
                }
            }
            .navigationTitle("Фото и видео")
            .navigationDestination(for: Category.self) { CategoryView(category: $0) }
    }

    private func row(_ c: Category) -> some View {
        let s = lib.result.saving(for: c)
        return HStack {
            Image(systemName: c.icon).frame(width: 28)
            VStack(alignment: .leading) {
                Text(c.title)
                Text("\(lib.result.count(for: c)) шт.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                if PhotoScanner.localKnown {
                    Text(formatBytes(s.local))
                    Text("всего \(formatBytes(s.total))").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(formatBytes(s.total))
                }
            }
        }
    }
}
