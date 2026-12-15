import Photos
import AVFoundation

/// Пережимает видео в HEVC 1080p. Оригинал не трогается, пока копия не проверена.
enum VideoCompressor {
    struct Output {
        let original: PHAsset
        let url: URL
        let oldBytes: Int64
        let newBytes: Int64
    }

    enum Skip: Error {
        case notPlain(String)
        case exportFailed(String)
        case broken(String)
        case notSmaller(old: Int64, new: Int64, source: String)
        case lowSpace
        case alreadyCompact(String)

        var text: String {
            switch self {
            case .notPlain(let why): "\(why): сжимаются только обычные видео, пропущено"
            case .exportFailed(let e): "ошибка пересжатия: \(e)"
            case .broken(let why): "копия не прошла проверку: \(why)"
            case .notSmaller(let old, let new, let source):
                "выгоды нет: \(formatBytes(old)) → \(formatBytes(new)). Оригинал \(source), он уже сжат"
            case .lowSpace: "не хватило свободного места на iPhone"
            case .alreadyCompact(let info): "уже компактное (\(info)), сжимать нечего"
            }
        }
    }

    /// Разрешение, кодек и битрейт исходника, для объяснения пропуска.
    static func describe(_ asset: AVAsset) async -> String {
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (size, formats, rate) = try? await track.load(.naturalSize, .formatDescriptions, .estimatedDataRate)
        else { return "неизвестного формата" }
        var codec = "?"
        if let f = formats.first {
            switch CMFormatDescriptionGetMediaSubType(f) {
            case kCMVideoCodecType_HEVC: codec = "HEVC"
            case kCMVideoCodecType_H264: codec = "H.264"
            case let t: codec = String(format: "%08X", t)
            }
        }
        return "\(Int(abs(size.width)))×\(Int(abs(size.height))) \(codec), \(Int(rate / 1_000_000)) Мбит/с"
    }

    /// Оценка без скачивания: по разрешению и среднему битрейту.
    /// iPhone пишет 1080p в HEVC примерно на 6-12 Мбит/с, такое в 1080p не уменьшится.
    /// Выше 16 Мбит/с при 1080p обычно старый H.264, он ужимается почти вдвое.
    /// Это только фильтр, решает всё равно проверка размера готовой копии.
    /// Разрешено сжимать только обычное видео, остальное пропускается целиком.
    /// Это список разрешённого, а не запрещённого: новые режимы съёмки Apple
    /// автоматически попадут в «пропустить». Возвращает причину отказа или nil.
    static func notPlainReason(_ asset: PHAsset) -> String? {
        // Копия создаётся в личной медиатеке, а оригинал пропал бы у всех участников общей.
        if PhotoScanner.isShared(asset) { return "в общей медиатеке" }
        if asset.isHidden { return "скрытое видео" }
        let t = asset.mediaSubtypes
        if t.contains(.videoHighFrameRate) { return "замедленное видео" }
        if t.contains(.videoCinematic) { return "видео «Киноэффект»" }
        if t.contains(.spatialMedia) { return "пространственное видео" }
        if !t.isEmpty { return "видео в особом режиме съёмки" }
        // Правки в «Фото»: замена сделала бы их необратимыми и удалила исходник.
        let edited = PHAssetResource.assetResources(for: asset).contains {
            $0.type == .fullSizeVideo || $0.type == .adjustmentData
        }
        if edited { return "видео с правками в «Фото»" }
        return nil
    }

    static func isShrinkable(_ asset: PHAsset, bytes: Int64) -> Bool {
        if notPlainReason(asset) != nil { return false }
        if max(asset.pixelWidth, asset.pixelHeight) > 1920 { return true }
        guard asset.duration > 0 else { return false }
        return mbps(asset, bytes: bytes) > 16
    }

    static func mbps(_ asset: PHAsset, bytes: Int64) -> Int {
        asset.duration > 0 ? Int(Double(bytes) * 8 / asset.duration / 1_000_000) : 0
    }

    /// Копия должна быть хотя бы на 15% меньше, иначе замена не имеет смысла.
    static let minGain = 0.85

    /// oldBytes: все ресурсы файла, столько освободит замена.
    /// compareBytes: текущая версия видео, с ней сравнивается копия.
    static func compress(_ asset: PHAsset, oldBytes: Int64, compareBytes: Int64,
                         progress: @escaping (Double) -> Void) async throws -> Output {
        if let why = notPlainReason(asset) { throw Skip.notPlain(why) }
        // Не скачиваем из iCloud то, что заведомо не уменьшится.
        guard isShrinkable(asset, bytes: compareBytes) else {
            throw Skip.alreadyCompact("\(asset.pixelWidth)×\(asset.pixelHeight), \(mbps(asset, bytes: compareBytes)) Мбит/с")
        }
        // Нужно место под загрузку из iCloud и под копию.
        if let free = Library.storage()?.free, free < oldBytes + 1_000_000_000 { throw Skip.lowSpace }

        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.version = .current            // с учётом обрезки и правок
        opts.deliveryMode = .highQualityFormat
        opts.progressHandler = { p, _, _, _ in progress(p * 0.3) }

        let session: AVAssetExportSession = try await withCheckedThrowingContinuation { c in
            PHImageManager.default().requestExportSession(
                forVideo: asset, options: opts, exportPreset: AVAssetExportPresetHEVC1920x1080
            ) { s, _ in
                if let s { c.resume(returning: s) } else { c.resume(throwing: Skip.exportFailed("видео не загрузилось из iCloud")) }
            }
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
        let watcher = Task {
            for await state in session.states(updateInterval: 0.5) {
                if case .exporting(let p) = state { progress(0.3 + 0.7 * p.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        do {
            try await session.export(to: url, as: .mov)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw Skip.exportFailed(error.localizedDescription)
        }

        // Проверка копии: играется, длительность совпадает, размер действительно меньше.
        let copy = AVURLAsset(url: url)
        let playable = (try? await copy.load(.isPlayable)) ?? false
        let seconds = (try? await copy.load(.duration).seconds) ?? 0
        let newBytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        guard playable, newBytes > 0, abs(seconds - asset.duration) < 1.5 else {
            try? FileManager.default.removeItem(at: url)
            throw Skip.broken(playable ? "длительность \(Int(seconds)) с вместо \(Int(asset.duration)) с" : "не воспроизводится")
        }
        guard Double(newBytes) < Double(compareBytes) * minGain else {
            try? FileManager.default.removeItem(at: url)
            throw Skip.notSmaller(old: compareBytes, new: newBytes, source: await describe(session.asset))
        }
        return Output(original: asset, url: url, oldBytes: oldBytes, newBytes: newBytes)
    }

    /// Одно изменение библиотеки на все копии: iOS спросит подтверждение один раз.
    /// Если пользователь откажет, не создастся ничего и ничего не удалится.
    static func commit(_ outputs: [Output]) async throws {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                for o in outputs {
                    let req = PHAssetCreationRequest.forAsset()
                    let ro = PHAssetResourceCreationOptions()
                    ro.shouldMoveFile = true
                    req.addResource(with: .video, fileURL: o.url, options: ro)
                    req.creationDate = o.original.creationDate
                    req.location = o.original.location
                    req.isFavorite = o.original.isFavorite
                    // Сканер скрытые не видит, но видео могли скрыть уже после сканирования.
                    req.isHidden = o.original.isHidden
                }
                PHAssetChangeRequest.deleteAssets(outputs.map(\.original) as NSArray)
            }
        } catch {
            discard(outputs)
            throw error
        }
    }

    static func discard(_ outputs: [Output]) {
        for o in outputs { try? FileManager.default.removeItem(at: o.url) }
    }
}
