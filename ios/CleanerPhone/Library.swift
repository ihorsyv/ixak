import Photos
import SwiftUI

@MainActor
@Observable
final class Library {
    enum State { case idle, denied, scanning(Double), done }

    var state: State = .idle
    var result = ScanResult()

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

    nonisolated static func storage() -> (free: Int64, total: Int64)? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys),
              let free = v.volumeAvailableCapacityForImportantUsage,
              let total = v.volumeTotalCapacity else { return nil }
        return (free, Int64(total))
    }
}
