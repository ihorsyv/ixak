import Photos
import Vision
import UIKit

enum PhotoScanner {
    static let largeVideoBytes: Int64 = 100 * 1024 * 1024
    static let similarDistance: Float = 0.35      // меньше = строже
    static let similarWindow: TimeInterval = 300  // сравниваем снимки в пределах 5 минут

    /// Синхронный, тяжёлый: запускать вне главного потока.
    static func scan(progress: @escaping (Double) -> Void) -> ScanResult {
        var result = ScanResult()
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let photos = PHAsset.fetchAssets(with: .image, options: opts)
        let videos = PHAsset.fetchAssets(with: .video, options: opts)
        let total = max(photos.count + videos.count, 1)

        var hashed: [(hash: UInt64, asset: PHAsset)] = []   // дубликаты ищутся по всей медиатеке, не только рядом по времени
        var cluster: [PHAsset] = []
        var anchor: VNFeaturePrintObservation?
        var lastDate: Date?
        var nextGroupID = 1

        func flush() {
            if cluster.count >= 2 {
                let items = cluster.map(makeItem)
                result.similar.append(ItemGroup(id: nextGroupID, items: items))
                nextGroupID += 1
            }
            cluster = []; anchor = nil
        }

        for i in 0..<photos.count {
            autoreleasepool {
                let asset = photos.object(at: i)
                if i % 10 == 0 { progress(Double(i) / Double(total)) }

                if asset.mediaSubtypes.contains(.photoScreenshot) {
                    result.screenshots.append(makeItem(asset))
                    return
                }
                // Пропущенное фото разрывает серию: кадры по обе стороны не склеиваем.
                guard let cg = thumbnail(asset, side: 256) else { flush(); return }
                if let h = dHash(cg) { hashed.append((h, asset)) }

                guard let print = featurePrint(cg) else { flush(); return }
                // Без даты съёмки окно в 5 минут не проверить, такие фото в группы не берём.
                guard let date = asset.creationDate else { flush(); return }
                if let a = anchor, let last = lastDate,
                   date.timeIntervalSince(last) < similarWindow {
                    var d: Float = 1
                    try? a.computeDistance(&d, to: print)
                    if d < similarDistance {
                        cluster.append(asset); lastDate = date
                        return
                    }
                }
                flush()
                cluster = [asset]; anchor = print; lastDate = date
            }
        }
        flush()

        // Дубликаты. Одинаковый грубый хэш только кандидат: каждое совпадение подтверждается
        // сравнением по Vision и по пропорциям кадра, иначе два снимка одной сцены сошли бы за копии.
        var groupsFound: [[PHAsset]] = []
        for assets in nearHashGroups(hashed) {
            groupsFound += confirmDuplicates(assets)
        }
        // Внутри группы первым идёт лучший файл: больше пикселей, потом больше вес, потом раньше снят.
        var built: [(date: Date, id: String, items: [Item])] = []
        for assets in groupsFound {
            let items = assets.map { (asset: $0, item: makeItem($0)) }.sorted { l, r in
                let lp = l.asset.pixelWidth * l.asset.pixelHeight, rp = r.asset.pixelWidth * r.asset.pixelHeight
                if lp != rp { return lp > rp }
                if l.item.bytes != r.item.bytes { return l.item.bytes > r.item.bytes }
                let ld = l.asset.creationDate ?? .distantPast, rd = r.asset.creationDate ?? .distantPast
                if ld != rd { return ld < rd }
                return l.item.id < r.item.id
            }
            let earliest = assets.compactMap(\.creationDate).min() ?? .distantPast
            built.append((earliest, items[0].item.id, items.map(\.item)))
        }
        // Порядок групп стабилен между сканированиями: по дате, при равенстве по идентификатору.
        built.sort { $0.date != $1.date ? $0.date < $1.date : $0.id < $1.id }
        for (n, g) in built.enumerated() { result.duplicates.append(ItemGroup(id: n + 1, items: g.items)) }
        // Все файлы групп дубликатов из серий убираем целиком, иначе оригинал можно было бы отметить там,
        // а его копии здесь, и удалить все экземпляры сразу.
        let inDuplicates = Set(result.duplicates.flatMap { $0.items.map(\.id) })
        result.similar = ScanResult.removing(inDuplicates, from: result.similar)

        for i in 0..<videos.count {
            autoreleasepool {
                let asset = videos.object(at: i)
                let item = makeItem(asset)
                if !item.sizeKnown { result.unknownSizeVideos += 1 }
                else if item.bytes >= largeVideoBytes { result.largeVideos.append(item) }
            }
            if i % 10 == 0 { progress(Double(photos.count + i) / Double(total)) }
        }
        result.largeVideos.sort { $0.bytes > $1.bytes }
        let all = result.screenshots + result.largeVideos + result.similar.flatMap(\.items)
            + result.duplicates.flatMap(\.items)
        result.localKnown = all.contains(where: \.localKnown)
        progress(1)
        return result
    }

    /// Размер оригинала и та его часть, что реально лежит на iPhone.
    /// При «Оптимизации хранилища» оригинал живёт только в iCloud, на телефоне его нет.
    static func makeItem(_ asset: PHAsset) -> Item {
        var total: Int64 = 0, local: Int64 = 0, known = true
        var flagged = 0
        let resources = PHAssetResource.assetResources(for: asset)
        for r in resources {
            if r.dataSize == nil { known = false }
            let size = Int64(r.dataSize ?? 0)   // публичный API iOS 27; nil = размер ещё неизвестен
            total += size
            // Проверяем у самого объекта: Photos отдаёт подклассы, и проверка по классу
            // PHAssetResource ошибочно говорила, что свойства нет.
            if let isLocal = privateValue(r, "locallyAvailable") as? Bool {
                flagged += 1
                if isLocal { local += size }
            }
        }
        // «На iPhone» известно, только если iOS ответила про все части файла: частичный ответ
        // смешал бы разные смыслы. Неизвестный размер честно 0, а не догадка: см. sizeKnown.
        let localKnown = known && !resources.isEmpty && flagged == resources.count
        return Item(id: asset.localIdentifier, bytes: known ? total : 0,
                    localBytes: localKnown ? local : 0,
                    shared: isShared(asset), sizeKnown: known, localKnown: localKnown)
    }

    /// Общая медиатека: без скрытого свойства iOS не сообщает, где лежит файл.
    /// (Признак «файл на iPhone» определяется по каждому файлу, см. ScanResult.localKnown.)
    static let sharedKnown = PHAsset.instancesRespond(to: NSSelectorFromString("participatesInLibraryScope"))

    /// Скрытые свойства через KVC. Без проверки responds(to:) отсутствующий ключ
    /// роняет приложение (NSUndefinedKeyException), с ней просто вернётся nil.
    static func privateValue(_ object: NSObject, _ key: String) -> Any? {
        object.responds(to: NSSelectorFromString(key)) ? object.value(forKey: key) : nil
    }

    /// Общая медиатека. Публичного API нет, читаем скрытое свойство PHAsset.
    /// Приложение личное, не для App Store. Если в новой iOS свойства не станет, вернёт false.
    static func isShared(_ asset: PHAsset) -> Bool {
        (privateValue(asset, "participatesInLibraryScope") as? Bool) ?? false
    }

    /// Без сети. Для фото только в iCloud это уменьшенная локальная копия или nil:
    /// для поиска похожих её хватает.
    static func thumbnail(_ asset: PHAsset, side: CGFloat) -> CGImage? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        var out: CGImage?
        PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFit, options: o
        ) { img, _ in out = img?.cgImage }
        return out
    }

    static let duplicateDistance: Float = 0.15   // расстояние Vision между копиями, меньше = строже
    static let hashBits = 10                     // сколько из 64 бит хэша могут отличаться у копий

    /// Группы снимков, чьи хэши отличаются не более чем на hashBits бит (связные цепочки).
    /// Точное совпадение не годится: Photos строит миниатюру каждому снимку отдельно, и у копии
    /// она может отличаться на пару пикселей, то есть на несколько бит.
    /// 16 полос по 4 бита: при отличии до 15 бит хотя бы одна полоса совпадает точно,
    /// поэтому сравниваем только снимки с общей полосой, а не все пары.
    static func nearHashGroups(_ items: [(hash: UInt64, asset: PHAsset)]) -> [[PHAsset]] {
        var parent = Array(0..<items.count)
        func find(_ x: Int) -> Int {
            var x = x
            while parent[x] != x { parent[x] = parent[parent[x]]; x = parent[x] }
            return x
        }
        for band in 0..<16 {
            var buckets: [UInt64: [Int]] = [:]
            for (i, it) in items.enumerated() { buckets[(it.hash >> UInt64(band * 4)) & 0xF, default: []].append(i) }
            for ids in buckets.values where ids.count >= 2 {
                for (n, i) in ids.enumerated() {
                    for j in ids[(n + 1)...] where (items[i].hash ^ items[j].hash).nonzeroBitCount <= hashBits {
                        let a = find(i), b = find(j)
                        if a != b { parent[a] = b }
                    }
                }
            }
        }
        var comps: [Int: [PHAsset]] = [:]
        for i in items.indices { comps[find(i), default: []].append(items[i].asset) }
        return comps.values.filter { $0.count >= 2 }
    }
    static let aspectTolerance = 0.02            // допустимая разница пропорций кадра

    /// Из кандидатов с одним хэшем оставляет только подтверждённые копии (жадно, по первому в группе).
    static func confirmDuplicates(_ assets: [PHAsset]) -> [[PHAsset]] {
        var prints: [(PHAsset, VNFeaturePrintObservation)] = []
        for a in assets {
            autoreleasepool {
                if let cg = thumbnail(a, side: 256), let p = featurePrint(cg) { prints.append((a, p)) }
            }
        }
        var groups: [[PHAsset]] = []
        var left = prints
        while let (anchor, ap) = left.first {
            var group = [anchor]
            var rest: [(PHAsset, VNFeaturePrintObservation)] = []
            for (a, p) in left.dropFirst() {
                var d: Float = 1
                try? ap.computeDistance(&d, to: p)
                let ra = Double(anchor.pixelWidth) / Double(max(anchor.pixelHeight, 1))
                let rb = Double(a.pixelWidth) / Double(max(a.pixelHeight, 1))
                if d < duplicateDistance, abs(ra - rb) / max(ra, 0.0001) < aspectTolerance { group.append(a) }
                else { rest.append((a, p)) }
            }
            if group.count >= 2 { groups.append(group) }
            left = rest
        }
        return groups
    }

    /// Разностный хэш: серая копия 9×8, бит = «пиксель ярче соседа справа».
    /// Не зависит от размера и сжатия, поэтому пересохранённая копия даёт тот же хэш.
    /// Однотонные и почти однотонные кадры не хэшируем: иначе все чёрные снимки стали бы «дубликатами».
    static func dHash(_ cg: CGImage) -> UInt64? {
        let w = 9, h = 8
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let raw = ctx.data else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let stride = ctx.bytesPerRow
        let px = raw.bindMemory(to: UInt8.self, capacity: stride * h)
        var hash: UInt64 = 0
        for y in 0..<h {
            for x in 0..<(w - 1) {
                hash <<= 1
                if px[y * stride + x] > px[y * stride + x + 1] { hash |= 1 }
            }
        }
        // Почти однотонный кадр (небо, стена) даёт хэш почти из одних нулей или единиц,
        // и разные такие снимки могли бы совпасть. Требуем хотя бы 8 переходов в обе стороны.
        let ones = hash.nonzeroBitCount
        return (8...56).contains(ones) ? hash : nil
    }

    static func featurePrint(_ cg: CGImage) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return req.results?.first
    }
}
