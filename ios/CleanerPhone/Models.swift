import Foundation

struct Item: Identifiable, Hashable {
    let id: String        // PHAsset.localIdentifier
    let bytes: Int64      // полный размер оригинала (в iCloud или на iPhone)
    let localBytes: Int64 // сколько из этого лежит на самом iPhone
    var shared = false     // лежит в общей медиатеке iCloud
    var sizeKnown = true   // iOS сообщила размер всех частей файла
    var localKnown = false // iOS сообщила, какие части файла лежат на iPhone
}

struct ItemGroup: Identifiable {
    let id: Int
    let items: [Item]
}

enum Category: String, CaseIterable, Identifiable {
    case similar, screenshots, largeVideos
    var id: String { rawValue }

    var title: String {
        switch self {
        case .similar: "Похожие фото"
        case .screenshots: "Скриншоты"
        case .largeVideos: "Большие видео"
        }
    }
    var icon: String {
        switch self {
        case .similar: "square.on.square"
        case .screenshots: "iphone"
        case .largeVideos: "video"
        }
    }
    var isGrouped: Bool { self == .similar }
}

struct Saving {
    var total: Int64 = 0
    var local: Int64 = 0
}

struct ScanResult {
    var similar: [ItemGroup] = []
    var screenshots: [Item] = []
    var largeVideos: [Item] = []
    var unknownSizeVideos = 0   // iOS ещё не сообщила размер, проверить не смогли
    /// Можно ли делить размер на «на iPhone» и «в iCloud». Если iOS не сообщает, показываем только полный.
    var localKnown = false

    func groups(for c: Category) -> [ItemGroup] {
        switch c {
        case .similar: return similar
        case .screenshots: return screenshots.isEmpty ? [] : [ItemGroup(id: 0, items: screenshots)]
        case .largeVideos: return largeVideos.isEmpty ? [] : [ItemGroup(id: 0, items: largeVideos)]
        }
    }

    /// Кандидаты на удаление: в похожих без «лучшего» кадра каждой группы.
    private func candidates(for c: Category) -> [Item] {
        // Похожие: как кнопка «Отметить все, кроме первого». Это верхняя граница.
        groups(for: c).flatMap { g in c.isGrouped ? Array(g.items.dropFirst()) : g.items }
    }
    func saving(for c: Category) -> Saving {
        candidates(for: c).reduce(into: Saving()) { $0.total += $1.bytes; $0.local += $1.localBytes }
    }
    func count(for c: Category) -> Int { candidates(for: c).count }

    /// Итог по всем категориям. Пересечений сейчас нет, но файл считаем один раз на случай новых категорий.
    func totalSaving() -> Saving {
        var seen = Set<String>()
        return Category.allCases.flatMap { candidates(for: $0) }.reduce(into: Saving()) { s, item in
            guard seen.insert(item.id).inserted else { return }
            s.total += item.bytes; s.local += item.localBytes
        }
    }

    /// Убирает удалённые или заменённые файлы без повторного полного сканирования.
    mutating func remove(ids: Set<String>) {
        screenshots.removeAll { ids.contains($0.id) }
        largeVideos.removeAll { ids.contains($0.id) }
        similar = similar.compactMap { g in
            let left = g.items.filter { !ids.contains($0.id) }
            return left.count >= 2 ? ItemGroup(id: g.id, items: left) : nil
        }
    }
}

private let byteFormatter: ByteCountFormatter = {
    let f = ByteCountFormatter()
    f.countStyle = .file
    f.allowsNonnumericFormatting = false   // «0 КБ» вместо «Zero KB»
    return f
}()

func formatBytes(_ b: Int64) -> String { byteFormatter.string(fromByteCount: b) }
