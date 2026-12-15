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
    case duplicates, similar, screenshots, largeVideos
    var id: String { rawValue }

    var title: String {
        switch self {
        case .duplicates: "Дубликаты"
        case .similar: "Похожие серии"
        case .screenshots: "Скриншоты"
        case .largeVideos: "Большие видео"
        }
    }
    var icon: String {
        switch self {
        case .duplicates: "doc.on.doc"
        case .similar: "square.on.square"
        case .screenshots: "iphone"
        case .largeVideos: "video"
        }
    }
    var isGrouped: Bool { self == .duplicates || self == .similar }
}

struct Saving {
    var total: Int64 = 0
    var local: Int64 = 0
}

struct ScanResult {
    var duplicates: [ItemGroup] = []   // практически одинаковые кадры, в любое время
    var similar: [ItemGroup] = []      // серии: похожие кадры в пределах 5 минут
    var screenshots: [Item] = []
    var largeVideos: [Item] = []
    var unknownSizeVideos = 0   // iOS ещё не сообщила размер, проверить не смогли
    /// Можно ли делить размер на «на iPhone» и «в iCloud». Если iOS не сообщает, показываем только полный.
    var localKnown = false

    func groups(for c: Category) -> [ItemGroup] {
        switch c {
        case .duplicates: return duplicates
        case .similar: return similar
        case .screenshots: return screenshots.isEmpty ? [] : [ItemGroup(id: 0, items: screenshots)]
        case .largeVideos: return largeVideos.isEmpty ? [] : [ItemGroup(id: 0, items: largeVideos)]
        }
    }

    /// Кандидаты на удаление, верхняя граница.
    private func candidates(for c: Category) -> [Item] {
        // Группы: как кнопка «Отметить все, кроме первого».
        groups(for: c).flatMap { g in c.isGrouped ? Array(g.items.dropFirst()) : g.items }
    }
    func saving(for c: Category) -> Saving {
        candidates(for: c).reduce(into: Saving()) { $0.total += $1.bytes; $0.local += $1.localBytes }
    }
    func count(for c: Category) -> Int { candidates(for: c).count }

    /// Итог по всем категориям. Файл считаем один раз, даже если он попал в две категории.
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
        duplicates = Self.removing(ids, from: duplicates)
        similar = Self.removing(ids, from: similar)
    }

    /// Группа без удалённых файлов; если остался один кадр, группа больше не нужна.
    static func removing(_ ids: Set<String>, from groups: [ItemGroup]) -> [ItemGroup] {
        groups.compactMap { g in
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
