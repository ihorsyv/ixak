import AVFoundation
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
                if i % 10 == 0 { progress(0.8 * Double(i) / Double(max(photos.count, 1))) }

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

        // Дубликаты. Близкий хэш только кандидат: каждая пара подтверждается сравнением по Vision
        // и по пропорциям кадра, иначе два снимка одной сцены сошли бы за копии.
        var groupsFound = confirmedDuplicateGroups(hashed) { progress(0.8 + 0.05 * $0) }
        var videoAssets: [PHAsset] = []
        videos.enumerateObjects { a, _, _ in videoAssets.append(a) }
        groupsFound += confirmedVideoDuplicateGroups(videoAssets) { progress(0.85 + 0.05 * $0) }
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
            if i % 10 == 0 { progress(0.9 + 0.1 * Double(i) / Double(max(videos.count, 1))) }
        }
        // Ролики из групп дубликатов в «Больших видео» не повторяем: иначе оригинал отметили бы там,
        // а копии здесь, и удалились бы все экземпляры.
        result.largeVideos.removeAll { inDuplicates.contains($0.id) }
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

    static let aspectTolerance = 0.02            // допустимая разница пропорций кадра
    static let maxCandidatesPerPhoto = 20        // предел: у снимка проверяем не больше стольких соседей по хэшу

    /// Пары снимков, чьи хэши отличаются не более чем на hashBits бит из 64.
    /// Точное совпадение не годится: Photos строит миниатюру каждому снимку отдельно, и у копии
    /// она может отличаться на пару пикселей, то есть на несколько бит.
    /// 16 полос по 4 бита: при отличии до 15 бит хотя бы одна полоса совпадает точно,
    /// поэтому сравниваем только снимки с общей полосой, а не все пары.
    /// У каждого снимка берём не больше maxCandidatesPerPhoto ближайших по хэшу кандидатов (ограничение, не гарантия).
    static func nearHashPairs(_ items: [(hash: UInt64, asset: PHAsset)]) -> [(Int, Int)] {
        var seen = Set<UInt64>()
        var all: [(bits: Int, i: Int, j: Int)] = []
        for band in 0..<16 {
            var buckets: [UInt64: [Int]] = [:]
            for (i, it) in items.enumerated() { buckets[(it.hash >> UInt64(band * 4)) & 0xF, default: []].append(i) }
            for ids in buckets.values where ids.count >= 2 {
                for (n, i) in ids.enumerated() {
                    for j in ids[(n + 1)...] {
                        let bits = (items[i].hash ^ items[j].hash).nonzeroBitCount
                        if bits <= hashBits, seen.insert(UInt64(min(i, j)) << 32 | UInt64(max(i, j))).inserted {
                            all.append((bits, min(i, j), max(i, j)))
                        }
                    }
                }
            }
        }
        // Сначала самые близкие пары, при равенстве по номерам: результат не зависит от порядка словаря.
        all.sort { ($0.bits, $0.i, $0.j) < ($1.bits, $1.i, $1.j) }
        var count = [Int](repeating: 0, count: items.count)
        var pairs: [(Int, Int)] = []
        for p in all where count[p.i] < maxCandidatesPerPhoto && count[p.j] < maxCandidatesPerPhoto {
            pairs.append((p.i, p.j)); count[p.i] += 1; count[p.j] += 1
        }
        return pairs
    }

    static let sameMomentSeconds: TimeInterval = 10   // кадры серии: разные моменты, а не копии

    /// Копиями считаются только пары, подтверждённые по Vision и по пропорциям кадра.
    /// Группа собирается из подтверждённых пар; одного совпадения хэша для этого мало.
    /// Отпечаток Vision у каждого снимка считается один раз.
    static func confirmedDuplicateGroups(_ items: [(hash: UInt64, asset: PHAsset)],
                                         progress: (Double) -> Void) -> [[PHAsset]] {
        let pairs = nearHashPairs(items)
        var prints: [Int: VNFeaturePrintObservation?] = [:]
        func printOf(_ i: Int) -> VNFeaturePrintObservation? {
            if let cached = prints[i] { return cached }
            var p: VNFeaturePrintObservation?
            autoreleasepool { if let cg = thumbnail(items[i].asset, side: 256) { p = featurePrint(cg) } }
            prints[i] = p
            return p
        }
        let groups = anchorGroups(count: items.count, pairs: pairs, progress: progress) { i, j in
            let ra = Double(items[i].asset.pixelWidth) / Double(max(items[i].asset.pixelHeight, 1))
            let rb = Double(items[j].asset.pixelWidth) / Double(max(items[j].asset.pixelHeight, 1))
            guard abs(ra - rb) / max(ra, 0.0001) < aspectTolerance else { return false }
            // Копия хранит ту же дату съёмки или отличается на месяцы. Разница от 0,001 до 10 секунд:
            // соседние кадры одной серии, это разные моменты.
            if let di = items[i].asset.creationDate, let dj = items[j].asset.creationDate {
                let gap = abs(di.timeIntervalSince(dj))
                if gap > 0.001 && gap <= sameMomentSeconds { return false }
            }
            guard let pi = printOf(i), let pj = printOf(j) else { return false }
            var d: Float = 1
            try? pi.computeDistance(&d, to: pj)
            return d < duplicateDistance
        }
        return groups.map { $0.map { items[$0].asset } }
    }

    /// Группы по якорю: снимок входит в группу, только если подтверждён именно с её первым снимком.
    /// Цепочка A~B, B~C без A~C группу не склеивает (иначе плавная серия кадров стала бы «копиями»).
    /// same(x, y) вызывается лишь для пар, где хотя бы один ещё не в группе.
    static func anchorGroups(count: Int, pairs: [(Int, Int)], progress: (Double) -> Void,
                             same: (Int, Int) -> Bool) -> [[Int]] {
        var anchorOf = [Int](repeating: -1, count: count)
        var members: [Int: [Int]] = [:]
        for (n, (i, j)) in pairs.enumerated() {
            if n % 20 == 0 { progress(Double(n) / Double(max(pairs.count, 1))) }
            let ai = anchorOf[i], aj = anchorOf[j]
            if ai != -1 && aj != -1 { continue }   // обе уже в группах (в одной или в разных)
            if ai == -1 && aj == -1 {
                if same(i, j) { anchorOf[i] = i; anchorOf[j] = i; members[i] = [i, j] }
            } else {
                let (anchor, other) = ai != -1 ? (ai, j) : (aj, i)
                if same(anchor, other) { anchorOf[other] = anchor; members[anchor, default: []].append(other) }
            }
        }
        return Array(members.values)
    }

    static let minFrameSpread: Float = 0.05      // меньше: кадры ролика считаем одинаковыми
    static let videoDurationTolerance = 0.1      // секунды: у копий длительность совпадает почти точно

    /// Копии видео. Кандидаты: та же длительность (до 0,1 с) и пропорции кадра, не больше
    /// maxCandidatesPerPhoto соседей у ролика. Подтверждение: три кадра (10%, 50%, 90%) должны
    /// совпасть по Vision. Ролики только в iCloud (файла на iPhone нет) пропускаются.
    static func confirmedVideoDuplicateGroups(_ videos: [PHAsset], progress: (Double) -> Void) -> [[PHAsset]] {
        let order = videos.indices.filter { videos[$0].duration > 0 }
            .sorted { videos[$0].duration < videos[$1].duration }
        var pairs: [(Int, Int)] = []
        var count = [Int](repeating: 0, count: videos.count)
        for (n, i) in order.enumerated() {
            for j in order[(n + 1)...] {
                if videos[j].duration - videos[i].duration > videoDurationTolerance { break }
                guard count[i] < maxCandidatesPerPhoto, count[j] < maxCandidatesPerPhoto else { continue }
                let ra = Double(videos[i].pixelWidth) / Double(max(videos[i].pixelHeight, 1))
                let rb = Double(videos[j].pixelWidth) / Double(max(videos[j].pixelHeight, 1))
                guard abs(ra - rb) / max(ra, 0.0001) < aspectTolerance else { continue }
                pairs.append((i, j)); count[i] += 1; count[j] += 1
            }
        }
        var frames: [Int: [VNFeaturePrintObservation]?] = [:]
        func framesOf(_ i: Int) -> [VNFeaturePrintObservation]? {
            if let cached = frames[i] { return cached }
            var out: [VNFeaturePrintObservation]?
            autoreleasepool { out = videoPrints(videos[i]) }
            frames[i] = out
            return out
        }
        let groups = anchorGroups(count: videos.count, pairs: pairs, progress: progress) { i, j in
            guard let a = framesOf(i), let b = framesOf(j) else { return false }
            return zip(a, b).allSatisfy { x, y in
                var d: Float = 1
                try? x.computeDistance(&d, to: y)
                return d < duplicateDistance
            }
        }
        return groups.map { $0.map { videos[$0] } }
    }

    /// Отпечатки трёх кадров ролика. nil, если файла нет на iPhone или кадр не получен.
    static func videoPrints(_ asset: PHAsset) -> [VNFeaturePrintObservation]? {
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = false
        o.deliveryMode = .fastFormat
        let lock = NSLock()
        var loaded: AVAsset?
        let sem = DispatchSemaphore(value: 0)
        PHImageManager.default().requestAVAsset(forVideo: asset, options: o) { a, _, _ in
            lock.lock(); loaded = a; lock.unlock(); sem.signal()
        }
        // Зависший запрос не должен останавливать весь скан: через 10 секунд ролик пропускаем.
        guard sem.wait(timeout: .now() + 10) == .success else { return nil }
        lock.lock(); let av = loaded; lock.unlock()
        guard let av else { return nil }
        let gen = AVAssetImageGenerator(asset: av)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 256, height: 256)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 0.5, preferredTimescale: 600)
        var out: [VNFeaturePrintObservation] = []
        for f in [0.1, 0.5, 0.9] {
            let t = CMTime(seconds: asset.duration * f, preferredTimescale: 600)
            guard let cg = try? gen.copyCGImage(at: t, actualTime: nil), let p = featurePrint(cg) else { return nil }
            out.append(p)
        }
        // Почти одинаковые кадры в начале, середине и конце: тёмный или неподвижный ролик.
        // Такие у разных роликов совпали бы случайно, поэтому их копии не ищем.
        var spread: Float = 0
        try? out[0].computeDistance(&spread, to: out[2])
        var mid: Float = 0
        try? out[0].computeDistance(&mid, to: out[1])
        return max(spread, mid) < minFrameSpread ? nil : out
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
