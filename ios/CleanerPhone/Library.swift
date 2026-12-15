import Photos
import SwiftUI

@MainActor
@Observable
final class Library {
    enum State { case idle, denied, scanning(Double), done }

    var state: State = .idle
    var result = ScanResult()
    var limited = false   // доступ только к выбранным фото: просканирована часть медиатеки

    func scan() async {
        if case .scanning = state { return }   // повторное нажатие не запускает второй скан
        state = .scanning(0)
        // Когда гаснет экран, iOS замораживает приложение и скан встаёт: не даём экрану гаснуть.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { state = .denied; return }
        limited = status == .limited
        let r = await Task.detached(priority: .userInitiated) {
            PhotoScanner.scan { p in Task { @MainActor in self.updateProgress(p) } }
        }.value
        result = r
        state = .done
    }

    private func updateProgress(_ p: Double) {
        // Обновления приходят отдельными задачами и могут перепутаться: назад не откатываемся.
        if case .scanning(let cur) = state, p > cur { state = .scanning(p) }
    }

    enum DeleteOutcome { case deleted, cancelled, failed }

    /// Показывает системное подтверждение; файлы уходят в «Недавно удалённые».
    func delete(ids: Set<String>) async -> DeleteOutcome {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
        // Файлы могли удалить в «Фото» после сканирования: убираем их из списков сразу.
        var found = Set<String>()
        assets.enumerateObjects { a, _, _ in found.insert(a.localIdentifier) }
        let missing = ids.subtracting(found)
        if !missing.isEmpty { result.remove(ids: missing) }
        if found.isEmpty { return .deleted }   // удалять уже нечего, системный запрос не нужен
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
