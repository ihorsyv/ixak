import Foundation

struct Item: Identifiable, Hashable {
    let id: String        // PHAsset.localIdentifier
    let bytes: Int64      // полный размер оригинала (в iCloud или на iPhone)
    let localBytes: Int64 // сколько из этого лежит на самом iPhone
    var shared = false     // лежит в общей медиатеке iCloud
    var sizeKnown = true   // iOS сообщила размер всех частей файла
    var localKnown = false // iOS сообщила, какие части файла лежат на iPhone (по всем его частям)
    /// Сколько освободится на iPhone. Если iOS не сообщила, что где лежит, берём полный размер.
    var freed: Int64 { localKnown ? localBytes : bytes }
    /// Файл точно только в iCloud: значок облака и «в iCloud» только когда это известно.
    var cloudOnly: Bool { localKnown && bytes > 0 && localBytes == 0 }
}

struct ItemGroup: Identifiable {
    let id: Int
    let items: [Item]
}

enum Category: String, CaseIterable, Identifiable {
    case duplicates, similar, screenshots, documents, screenRecordings, largeVideos
    var id: String { rawValue }

    var title: String {
        switch self {
        case .duplicates: "Дубликаты"
        case .similar: "Похожие серии"
        case .screenshots: "Скриншоты"
        case .screenRecordings: "Записи экрана"
        case .documents: "Документы и чеки"
        case .largeVideos: "Большие видео"
        }
    }
    var icon: String {
        switch self {
        case .duplicates: "doc.on.doc"
        case .similar: "square.on.square"
        case .screenshots: "iphone"
        case .screenRecordings: "record.circle"
        case .documents: "doc.text.viewfinder"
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
    var documents: [Item] = []   // снимки бумаг, чеков, записок; по виду кадра, бывают ошибки
    var screenRecordings: [Item] = []   // любого размера, в «Больших видео» не повторяются
    var largeVideos: [Item] = []
    var unknownSizeVideos = 0
    var unknownSizeRecordings = 0   // в категории есть, но в сумму не вошли: размер ещё неизвестен   // iOS ещё не сообщила размер, проверить не смогли
    /// Можно ли делить размер на «на iPhone» и «в iCloud». Если iOS не сообщает, показываем только полный.
    var localKnown = false
    /// iOS сообщила, что лежит на iPhone, хотя бы для части файлов. Тогда показываем верхнюю границу «до X»:
    /// у файлов без ответа считаем полный размер (Item.freed).
    var localPartlyKnown = false

    /// Подпись размера для экрана: крупно сколько освободится на iPhone (если известно), мелко полный размер.
    func sizeLabel(_ s: Saving) -> (main: String, detail: String?) {
        if localKnown { return (formatBytes(s.local), "всего \(formatBytes(s.total))") }
        // Если верхняя граница совпала с полным размером, второе число ничего не добавляет.
        if localPartlyKnown && s.local < s.total { return ("до \(formatBytes(s.local))", "всего \(formatBytes(s.total))") }
        return (formatBytes(s.total), nil)
    }

    func groups(for c: Category) -> [ItemGroup] {
        switch c {
        case .duplicates: return duplicates
        case .similar: return similar
        case .screenshots: return screenshots.isEmpty ? [] : [ItemGroup(id: 0, items: screenshots)]
        case .documents: return documents.isEmpty ? [] : [ItemGroup(id: 0, items: documents)]
        case .screenRecordings: return screenRecordings.isEmpty ? [] : [ItemGroup(id: 0, items: screenRecordings)]
        case .largeVideos: return largeVideos.isEmpty ? [] : [ItemGroup(id: 0, items: largeVideos)]
        }
    }

    /// Кандидаты на удаление, верхняя граница.
    private func candidates(for c: Category) -> [Item] {
        // Документы находит классификатор, среди них бывают нужные бумаги: в «можно освободить» их не считаем.
        if c == .documents { return [] }
        // Группы: как кнопка «Отметить все, кроме первого» (только личные файлы).
        return groups(for: c).flatMap { g in c.isGrouped ? Array(g.items.dropFirst().filter { !$0.shared }) : g.items }
    }
    func saving(for c: Category) -> Saving {
        candidates(for: c).reduce(into: Saving()) { $0.total += $1.bytes; $0.local += $1.freed }
    }
    func count(for c: Category) -> Int { candidates(for: c).count }
    /// Общие файлы, которые кнопка «Отметить все, кроме первого» не трогает, в число кандидатов не входят.
    func sharedExtra(for c: Category) -> Int {
        guard c.isGrouped else { return 0 }
        return groups(for: c).reduce(0) { $0 + $1.items.dropFirst().filter(\.shared).count }
    }

    /// Итог по всем категориям. Файл считаем один раз, даже если он попал в две категории.
    func totalSaving() -> Saving {
        var seen = Set<String>()
        return Category.allCases.flatMap { candidates(for: $0) }.reduce(into: Saving()) { s, item in
            guard seen.insert(item.id).inserted else { return }
            s.total += item.bytes; s.local += item.freed
        }
    }

    var allIDs: Set<String> {
        Set(screenshots.map(\.id) + documents.map(\.id) + screenRecordings.map(\.id) + largeVideos.map(\.id)
            + duplicates.flatMap { $0.items.map(\.id) } + similar.flatMap { $0.items.map(\.id) })
    }

    /// Убирает удалённые или заменённые файлы без повторного полного сканирования.
    mutating func remove(ids: Set<String>) {
        screenshots.removeAll { ids.contains($0.id) }
        screenRecordings.removeAll { ids.contains($0.id) }
        documents.removeAll { ids.contains($0.id) }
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
