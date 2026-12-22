import Photos
import SwiftUI

@MainActor
@Observable
final class Library {
    enum State { case idle, denied, scanning(Double), done }

    var state: State = .idle
    var result = ScanResult()
    var limited = false   // доступ только к выбранным фото: просканирована часть медиатеки
    /// Объекты Photos для найденных файлов, полученные одним запросом после скана:
    /// миниатюры не ищут каждая свой файл на главном потоке.
    @ObservationIgnored private(set) var assets: [String: PHAsset] = [:]
    @ObservationIgnored private var watcher: LibraryWatcher?
    @ObservationIgnored private var syncing = false
    @ObservationIgnored private var syncAgain = false

    func scan() async {
        if case .scanning = state { return }   // повторное нажатие не запускает второй скан
        state = .scanning(0)
        // Когда гаснет экран, iOS замораживает приложение и скан встаёт: не даём экрану гаснуть.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = false }
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { state = .denied; return }
        limited = status == .limited
        let (r, found) = await Task.detached(priority: .userInitiated) {
            let r = PhotoScanner.scan { p in Task { @MainActor in self.updateProgress(p) } }
            return (r, Self.fetch(r.allIDs))
        }.value
        assets = found
        result = r
        state = .done
        // Пока шёл скан, в «Фото» могли что-то удалить: сверяемся сразу и дальше следим за изменениями.
        if watcher == nil { watcher = LibraryWatcher { [weak self] in Task { @MainActor in await self?.syncRemoved() } } }
        await syncRemoved()
    }

    /// Убирает из результатов файлы, которых больше нет в «Фото» (удалены там или скрыты из доступа).
    /// Изменения приходят пачками: пока идёт одна сверка, следующая только запоминается.
    func syncRemoved() async {
        guard case .done = state else { return }
        if syncing { syncAgain = true; return }
        syncing = true
        defer { syncing = false }
        repeat {
            syncAgain = false
            let ids = result.allIDs
            let missing = await Task.detached(priority: .utility) { Self.missing(from: ids) }.value
            if !missing.isEmpty { result.remove(ids: missing) }
        } while syncAgain
    }

    nonisolated static func missing(from ids: Set<String>) -> Set<String> {
        ids.subtracting(fetch(ids).keys)
    }

    nonisolated static func fetch(_ ids: Set<String>) -> [String: PHAsset] {
        guard !ids.isEmpty else { return [:] }
        var found: [String: PHAsset] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: Array(ids), options: nil)
            .enumerateObjects { a, _, _ in found[a.localIdentifier] = a }
        return found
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

/// Подписка на изменения медиатеки. iOS присылает их и после возврата в приложение,
/// если удаляли в «Фото», пока iXAK был в фоне.
final class LibraryWatcher: NSObject, PHPhotoLibraryChangeObserver {
    private let onChange: @Sendable () -> Void
    init(onChange: @escaping @Sendable () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
    func photoLibraryDidChange(_ changeInstance: PHChange) { onChange() }
}
