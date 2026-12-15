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
        result.localKnown = all.contains(where: \.localKnown)
        progress(1)
        return result
    }

    /// Размер оригинала и та его часть, что реально лежит на iPhone.
    /// При «Оптимизации хранилища» оригинал живёт только в iCloud, на телефоне его нет.
    static func makeItem(_ asset: PHAsset) -> Item {
        var total: Int64 = 0, local: Int64 = 0, known = true, localFlag = false
        for r in PHAssetResource.assetResources(for: asset) {
            if r.dataSize == nil { known = false }
            let size = Int64(r.dataSize ?? 0)   // публичный API iOS 27; nil = размер ещё неизвестен
            total += size
            // Проверяем у самого объекта: Photos отдаёт подклассы, и проверка по классу
            // PHAssetResource ошибочно говорила, что свойства нет.
            if let isLocal = privateValue(r, "locallyAvailable") as? Bool {
                localFlag = true
                if isLocal { local += size }
            }
        }
        // Неизвестный размер честно 0, а не догадка: см. sizeKnown.
        return Item(id: asset.localIdentifier, bytes: known ? total : 0,
                    localBytes: known ? (localFlag ? local : total) : 0,
                    shared: isShared(asset), sizeKnown: known, localKnown: localFlag)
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

    static func featurePrint(_ cg: CGImage) -> VNFeaturePrintObservation? {
        let req = VNGenerateImageFeaturePrintRequest()
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return req.results?.first
    }
}
