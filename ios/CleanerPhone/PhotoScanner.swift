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

        var forDuplicates: [PHAsset] = []   // дубликаты ищутся по всей медиатеке, не только рядом по времени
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
                forDuplicates.append(asset)
                // Пропущенное фото разрывает серию: кадры по обе стороны не склеиваем.
                guard let cg = thumbnail(asset, side: 256) else { flush(); return }

                let (fp, isDocument) = analyze(cg)
                if isDocument { result.documents.append(makeItem(asset)) }
                guard let print = fp else { flush(); return }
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

        // Дубликаты: одинаковые размеры и дата съёмки, затем подтверждение по Vision.
        var groupsFound = confirmedDuplicateGroups(forDuplicates) { progress(0.8 + 0.05 * $0) }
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
                // Записи экрана своей категорией, даже маленькие и с ещё неизвестным размером.
                if asset.mediaSubtypes.contains(.videoScreenRecording) {
                    result.screenRecordings.append(item)
                    if !item.sizeKnown { result.unknownSizeRecordings += 1 }
                }
                else if !item.sizeKnown { result.unknownSizeVideos += 1 }
                else if item.bytes >= largeVideoBytes { result.largeVideos.append(item) }
            }
            if i % 10 == 0 { progress(0.9 + 0.1 * Double(i) / Double(max(videos.count, 1))) }
        }
        // Ролики из групп дубликатов в «Больших видео» не повторяем: иначе оригинал отметили бы там,
        // а копии здесь, и удалились бы все экземпляры.
        result.largeVideos.removeAll { inDuplicates.contains($0.id) }
        result.largeVideos.sort { $0.bytes > $1.bytes }
        result.screenRecordings.removeAll { inDuplicates.contains($0.id) }
        // Кадры серий тоже не повторяем: в «Похожих» первый кадр оставляют, а здесь его могли бы удалить следом.
        let inSimilar = Set(result.similar.flatMap { $0.items.map(\.id) })
        result.documents.removeAll { inDuplicates.contains($0.id) || inSimilar.contains($0.id) }
        result.screenRecordings.sort { $0.bytes > $1.bytes }
        let all = result.screenshots + result.documents + result.screenRecordings + result.largeVideos + result.similar.flatMap(\.items)
            + result.duplicates.flatMap(\.items)
        // Деление «на iPhone / в iCloud» показываем, только если оно известно для всех файлов с известным размером:
        // иначе у неизвестных в «на iPhone» попал бы их полный размер.
        let sized = all.filter(\.sizeKnown)
        result.localKnown = !sized.isEmpty && sized.allSatisfy(\.localKnown)
        result.localPartlyKnown = sized.contains(where: \.localKnown)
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
    static let maxBucket = 10                    // больше одинаковых «размер + дата» подряд: не копии, а импорт с общей датой
    static let videoDurationTolerance = 0.1      // секунды: у копий длительность совпадает почти точно
    static let minFrameSpread: Float = 0.05      // меньше: кадры ролика считаем одинаковыми

    /// Копия в «Фото» хранит те же размеры в пикселях и ту же дату съёмки (до миллисекунды).
    /// Серия кадров или два снимка одной сцены различаются датой, поэтому в одну корзину не попадают.
    /// Корзины крошечные, перебор внутри них мгновенный. Копии с изменённой датой не ищем сознательно:
    /// их нельзя отличить от двух разных снимков одного предмета.
    static func bucketKey(_ a: PHAsset) -> String? {
        guard let d = a.creationDate else { return nil }
        return "\(a.pixelWidth)x\(a.pixelHeight)@\(Int((d.timeIntervalSince1970 * 1000).rounded()))"
    }

    /// Группы по якорю внутри корзин: снимок входит в группу, только если подтверждён с её первым снимком.
    /// same(x, y) работает с номерами в массиве assets.
    static func confirmedGroups(_ assets: [PHAsset], progress: (Double) -> Void,
                                same: (Int, Int) -> Bool) -> [[PHAsset]] {
        var buckets: [String: [Int]] = [:]
        for (i, a) in assets.enumerated() { if let k = bucketKey(a) { buckets[k, default: []].append(i) } }
        let work = buckets.keys.sorted().compactMap { k -> [Int]? in
            let ids = buckets[k]!
            return ids.count >= 2 && ids.count <= maxBucket ? ids : nil
        }
        var out: [[PHAsset]] = []
        for (n, ids) in work.enumerated() {
            progress(Double(n) / Double(max(work.count, 1)))
            var groups: [[Int]] = []
            for i in ids {
                if let g = groups.firstIndex(where: { same($0[0], i) }) { groups[g].append(i) } else { groups.append([i]) }
            }
            out += groups.filter { $0.count >= 2 }.map { $0.map { assets[$0] } }
        }
        return out
    }

    /// Копии фото: корзина «размер + дата», подтверждение по Vision и по пропорциям кадра.
    static func confirmedDuplicateGroups(_ photos: [PHAsset], progress: (Double) -> Void) -> [[PHAsset]] {
        var prints: [Int: VNFeaturePrintObservation?] = [:]
        func printOf(_ i: Int) -> VNFeaturePrintObservation? {
            if let cached = prints[i] { return cached }
            var p: VNFeaturePrintObservation?
            autoreleasepool { if let cg = thumbnail(photos[i], side: 256) { p = featurePrint(cg) } }
            prints[i] = p
            return p
        }
        return confirmedGroups(photos, progress: progress) { i, j in
            guard let pi = printOf(i), let pj = printOf(j) else { return false }
            var d: Float = 1
            try? pi.computeDistance(&d, to: pj)
            return d < duplicateDistance
        }
    }

    /// Копии видео: корзина «размер + дата», длительность до 0,1 с, три кадра (10%, 50%, 90%) по Vision.
    /// Ролики только в iCloud (файла на iPhone нет) пропускаются.
    static func confirmedVideoDuplicateGroups(_ videos: [PHAsset], progress: (Double) -> Void) -> [[PHAsset]] {
        var frames: [Int: [VNFeaturePrintObservation]?] = [:]
        // Общий лимит времени на этап: после него новые ролики не разбираем.
        let deadline = Date().addingTimeInterval(120)
        func framesOf(_ i: Int) -> [VNFeaturePrintObservation]? {
            if let cached = frames[i] { return cached }
            if Date() > deadline { return nil }
            var out: [VNFeaturePrintObservation]?
            autoreleasepool { out = videoPrints(videos[i]) }
            frames[i] = out
            return out
        }
        return confirmedGroups(videos, progress: progress) { i, j in
            guard abs(videos[i].duration - videos[j].duration) <= videoDurationTolerance,
                  let a = framesOf(i), let b = framesOf(j) else { return false }
            return zip(a, b).allSatisfy { x, y in
                var d: Float = 1
                try? x.computeDistance(&d, to: y)
                return d < duplicateDistance
            }
        }
    }

    /// Отпечатки трёх кадров ролика. nil, если файла нет на iPhone или кадр не получен.
    static func videoPrints(_ asset: PHAsset) -> [VNFeaturePrintObservation]? {
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = false
        o.deliveryMode = .fastFormat
        let lock = NSLock()
        var loaded: AVAsset?
        let sem = DispatchSemaphore(value: 0)
        let requestID = PHImageManager.default().requestAVAsset(forVideo: asset, options: o) { a, _, _ in
            lock.lock(); loaded = a; lock.unlock(); sem.signal()
        }
        // Зависший запрос не должен останавливать весь скан: через 5 секунд отменяем его и ролик пропускаем.
        guard sem.wait(timeout: .now() + 5) == .success else {
            PHImageManager.default().cancelImageRequest(requestID)
            return nil
        }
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

    /// Метки классификатора Vision, которые значат «снимок бумаги или записи».
    /// Паспорта и банковские карты сознательно не берём: их не стоит предлагать к удалению списком.
    static let documentLabels: Set<String> = ["document", "receipt", "handwriting", "whiteboard",
                                              "sticky_note", "ticket", "flipchart", "newspaper"]

    /// Отпечаток для похожих и признак документа за один проход по картинке.
    /// Документ засчитываем только при высокой точности (порог, который советует Apple), лучше пропустить, чем ошибиться.
    static func analyze(_ cg: CGImage) -> (VNFeaturePrintObservation?, Bool) {
        // Отдельными вызовами: сбой классификатора не должен ломать поиск похожих.
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        let printReq = VNGenerateImageFeaturePrintRequest()
        try? handler.perform([printReq])
        let classReq = VNClassifyImageRequest()
        try? handler.perform([classReq])
        let isDocument = (classReq.results ?? []).contains {
            documentLabels.contains($0.identifier) && $0.hasMinimumRecall(0.01, forPrecision: 0.9)
        }
        return (printReq.results?.first, isDocument)
    }

    static func featurePrint(_ cg: CGImage) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return req.results?.first
    }
}
