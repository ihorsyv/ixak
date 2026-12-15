import Photos
import Vision
import UIKit

enum PhotoScanner {
    static let largeVideoBytes: Int64 = 100 * 1024 * 1024
    static let similarDistance: Float = 0.35      // меньше = строже
    static let similarWindow: TimeInterval = 300  // сравниваем снимки в пределах 5 минут
    static let blurThreshold: Double = 40         // дисперсия лапласиана, подбирается по факту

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
                guard let cg = thumbnail(asset, side: 256) else { return }

                if sharpness(cg) < blurThreshold {
                    result.blurry.append(makeItem(asset))
                }

                guard let print = featurePrint(cg) else { return }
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
                var item = makeItem(asset)
                if item.bytes >= largeVideoBytes {
                    item.shrinkable = VideoCompressor.isShrinkable(asset, bytes: item.mainBytes)
                    result.largeVideos.append(item)
                }
            }
            if i % 10 == 0 { progress(Double(photos.count + i) / Double(total)) }
        }
        result.largeVideos.sort { $0.bytes > $1.bytes }
        progress(1)
        return result
    }

    /// Размер оригинала и та его часть, что реально лежит на iPhone.
    /// При «Оптимизации хранилища» оригинал живёт только в iCloud, на телефоне его нет.
    static func makeItem(_ asset: PHAsset) -> Item {
        var total: Int64 = 0, local: Int64 = 0
        var video: Int64 = 0, fullSizeVideo: Int64 = 0
        for r in PHAssetResource.assetResources(for: asset) {
            let size = Int64(r.dataSize ?? 0)   // публичный API iOS 27; nil = размер ещё неизвестен
            total += size
            if localKnown, (privateValue(r, "locallyAvailable") as? Bool) == true { local += size }
            if r.type == .video { video += size }
            if r.type == .fullSizeVideo { fullSizeVideo += size }
        }
        // Текущая версия видео: после правок в «Фото» это fullSizeVideo, иначе оригинал.
        let main = fullSizeVideo > 0 ? fullSizeVideo : video
        return Item(id: asset.localIdentifier, bytes: total, localBytes: localKnown ? local : total,
                    mainBytes: main > 0 ? main : total, shared: isShared(asset))
    }

    /// Лежит ли файл на iPhone, знает только скрытое свойство. Если в новой iOS его нет,
    /// приложение не делит размер на «на iPhone» и «в iCloud», а показывает только полный.
    static let localKnown = PHAssetResource.instancesRespond(to: NSSelectorFromString("locallyAvailable"))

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

    /// Только локальные копии: фото, лежащие лишь в iCloud, пропускаются.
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

    /// Дисперсия лапласиана на уменьшенной серой копии: чем ниже, тем размытее.
    static func sharpness(_ cg: CGImage) -> Double {
        // Уменьшаем до 128 по длинной стороне с сохранением пропорций и не увеличиваем мелкие:
        // растяжение сглаживает картинку, и резкая панорама выглядела бы размытой.
        let scale = min(1, 128 / Double(max(cg.width, cg.height)))
        let w = Int(Double(cg.width) * scale), h = Int(Double(cg.height) * scale)
        guard w >= 3, h >= 3 else { return .infinity }
        // Буфер выделяет сам CGContext (data: nil), пиксели читаем через ctx.data.
        guard let ctx = CGContext(
            data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ), let raw = ctx.data else { return .infinity }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let stride = ctx.bytesPerRow
        let px = raw.bindMemory(to: UInt8.self, capacity: stride * h)

        var sum = 0.0, sumSq = 0.0, count = 0.0
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                let c = Int(px[y * stride + x])
                let l = Double(4 * c - Int(px[y * stride + x - 1]) - Int(px[y * stride + x + 1])
                               - Int(px[(y - 1) * stride + x]) - Int(px[(y + 1) * stride + x]))
                sum += l; sumSq += l * l; count += 1
            }
        }
        let mean = sum / count
        return sumSq / count - mean * mean
    }
}
