import Foundation

struct Item: Identifiable, Hashable {
    let id: String        // PHAsset.localIdentifier
    let bytes: Int64      // полный размер оригинала (в iCloud или на iPhone)
    let localBytes: Int64 // сколько из этого лежит на самом iPhone
    var mainBytes: Int64 = 0 // текущая версия видео без исходника правок, для битрейта
    var shrinkable = false // видео, которое заметно уменьшится при сжатии
    var shared = false     // лежит в общей медиатеке iCloud
}

struct ItemGroup: Identifiable {
    let id: Int
    let items: [Item]
    /// По умолчанию оставляем самый большой файл, остальные предлагаем удалить.
    var keeperID: String? { items.max { $0.bytes < $1.bytes }?.id }
}

enum Category: String, CaseIterable, Identifiable {
    case similar, screenshots, largeVideos, blurry
    var id: String { rawValue }

    var title: String {
        switch self {
        case .similar: "Похожие фото"
        case .screenshots: "Скриншоты"
        case .largeVideos: "Большие видео"
        case .blurry: "Размытые кадры"
        }
    }
    var icon: String {
        switch self {
        case .similar: "square.on.square"
        case .screenshots: "iphone"
        case .largeVideos: "video"
        case .blurry: "camera.metering.unknown"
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
    var blurry: [Item] = []

    func groups(for c: Category) -> [ItemGroup] {
        switch c {
        case .similar: return similar
        case .screenshots: return screenshots.isEmpty ? [] : [ItemGroup(id: 0, items: screenshots)]
        case .largeVideos: return largeVideos.isEmpty ? [] : [ItemGroup(id: 0, items: largeVideos)]
        case .blurry: return blurry.isEmpty ? [] : [ItemGroup(id: 0, items: blurry)]
        }
    }

    /// Кандидаты на удаление: в похожих без «лучшего» кадра каждой группы.
    private func candidates(for c: Category) -> [Item] {
        // В похожих общие файлы не считаем: заранее они не отмечаются (удалились бы у всех).
        groups(for: c).flatMap { g in g.items.filter { !c.isGrouped || ($0.id != g.keeperID && !$0.shared) } }
    }
    func saving(for c: Category) -> Saving {
        candidates(for: c).reduce(into: Saving()) { $0.total += $1.bytes; $0.local += $1.localBytes }
    }
    func count(for c: Category) -> Int { candidates(for: c).count }

    /// Итог по всем категориям: один файл бывает и в похожих, и в размытых, считаем его один раз.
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
        blurry.removeAll { ids.contains($0.id) }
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
