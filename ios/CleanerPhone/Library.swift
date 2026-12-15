import Photos
import SwiftUI

@MainActor
@Observable
final class Library {
    enum State { case idle, denied, scanning(Double), done }

    struct CompressState {
        var total: Int
        var done = 0
        var current = 0.0
        var saved: Int64 = 0
        var skipped = 0
        var finished = false
        var cancelled = false
        var committing = false   // ждём ответа iOS на замену, остановить уже нельзя
        var message: String?
        var log: [String] = []   // по строке на каждое пропущенное видео, с причиной
    }

    var state: State = .idle
    var result = ScanResult()
    var compression: CompressState?

    func scan() async {
        if case .scanning = state { return }   // повторное нажатие не запускает второй скан
        state = .scanning(0)
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { state = .denied; return }
        let r = await Task.detached(priority: .userInitiated) {
            PhotoScanner.scan { p in Task { @MainActor in self.updateProgress(p) } }
        }.value
        result = r
        state = .done
    }

    private func updateProgress(_ p: Double) {
        if case .scanning = state { state = .scanning(p) }
    }

    enum DeleteOutcome { case deleted, cancelled, failed }

    /// Показывает системное подтверждение; файлы уходят в «Недавно удалённые».
    func delete(ids: Set<String>) async -> DeleteOutcome {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets)
            }
            result.remove(ids: ids)
            return .deleted
        } catch let e as PHPhotosError where e.code == .userCancelled {
            return .cancelled
        } catch {
            return .failed
        }
    }

    /// «Остановить»: текущее видео дорабатывается, потом все копии выбрасываются.
    func stopCompression() {
        compression?.cancelled = true
    }

    /// Сжимает по одному, потом заменяет все оригиналы одним подтверждением.
    /// Возвращает id заменённых оригиналов, чтобы снять с них отметку.
    @discardableResult
    func compress(_ items: [Item]) async -> Set<String> {
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        compression = CompressState(total: items.count)
        var outputs: [VideoCompressor.Output] = []

        for item in items {
            if compression?.cancelled == true { break }
            compression?.current = 0
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else {
                compression?.skipped += 1; compression?.done += 1; continue
            }
            do {
                let o = try await VideoCompressor.compress(asset, oldBytes: item.bytes, compareBytes: item.mainBytes) { p in
                    Task { @MainActor in self.compression?.current = p }
                }
                if compression?.cancelled == true { VideoCompressor.discard([o]); break }
                outputs.append(o)
                compression?.saved += o.oldBytes - o.newBytes
            } catch VideoCompressor.Skip.lowSpace {
                compression?.message = "Мало свободного места, остальные видео пропущены."
                break
            } catch let skip as VideoCompressor.Skip {
                compression?.skipped += 1
                compression?.log.append(skip.text)
            } catch {
                compression?.skipped += 1
                compression?.log.append(error.localizedDescription)
            }
            compression?.done += 1
        }

        // Остановили: ничего не заменяем, даже уже сжатые.
        if compression?.cancelled == true {
            VideoCompressor.discard(outputs)
            compression?.saved = 0
            compression?.message = "Остановлено. Оригиналы не тронуты."
            compression?.finished = true
            return []
        }
        var replaced = Set<String>()
        if !outputs.isEmpty {
            compression?.committing = true
            do {
                try await VideoCompressor.commit(outputs)
                replaced = Set(outputs.map(\.original.localIdentifier))
                result.remove(ids: replaced)
            } catch {
                compression?.saved = 0
                compression?.message = "Замена отменена, оригиналы не тронуты: \(error.localizedDescription)"
            }
        }
        compression?.finished = true
        return replaced
    }

    nonisolated static func storage() -> (free: Int64, total: Int64)? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
              let free = v.volumeAvailableCapacityForImportantUsage,
              let total = v.volumeTotalCapacity else { return nil }
        return (free, Int64(total))
    }
}
