import SwiftUI
import Photos

struct ViewerTarget: Identifiable {
    let id: String        // с какого файла открыть
    let items: [Item]
    let groupID: Int?
}

struct CategoryView: View {
    let category: Category
    @Environment(Library.self) private var lib
    @State private var selected: Set<String> = []
    @State private var viewer: ViewerTarget?
    @State private var failed = false
    @State private var deleting = false   // второе нажатие во время удаления игнорируется
    @State private var askDelete = false

    private var groups: [ItemGroup] { lib.result.groups(for: category) }
    private var selectedItems: [Item] { groups.flatMap(\.items).filter { selected.contains($0.id) } }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(hint).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 12)
                ForEach(groups) { g in
                    if category.isGrouped {
                        HStack {
                            Text("Группа \(g.id)").font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Button("Все, кроме первого") {
                                for item in g.items.dropFirst() where !item.shared { selected.insert(item.id) }
                            }
                            .font(.caption)
                            // Если все файлы после первого общие, личных для отметки нет: кнопка неактивна, а не «молчит».
                            .disabled(!g.items.dropFirst().contains { !$0.shared })
                            // Общие файлы принадлежат и другим участникам: отмечаются отдельным явным нажатием.
                            if g.items.dropFirst().contains(where: \.shared) {
                                Button("…и общие") {
                                    for item in g.items.dropFirst() { selected.insert(item.id) }
                                }
                                .font(.caption)
                            }
                        }
                        .padding(.horizontal, 12)
                    }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(g.items) { item in
                            Thumb(item: item, asset: lib.assets[item.id], selected: selected.contains(item.id),
                                  onToggle: { toggle(item.id) })
                                .onTapGesture {
                                    viewer = ViewerTarget(id: item.id, items: g.items,
                                                          groupID: category.isGrouped ? g.id : nil)
                                }
                        }
                    }
                }
                if groups.isEmpty { Text("Ничего не найдено").foregroundStyle(.secondary).padding() }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle(category.title)
        .safeAreaInset(edge: .bottom) { bottomBar }
        .fullScreenCover(item: $viewer) { t in
            AssetViewer(target: t, selected: $selected)
        }
        .alert("Не удалось удалить", isPresented: $failed) { Button("OK", role: .cancel) {} }
        .confirmationDialog("Удалить \(selectedItems.count)?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { performDelete() }
        } message: {
            Text(deleteWarnings.joined(separator: "\n"))
        }
    }

    private var hint: String {
        baseHint + (PhotoScanner.sharedKnown ? " Значок с двумя людьми: файл в общей медиатеке." : "")
            + " \(Self.recentlyDeletedNote)"
    }

    static let recentlyDeletedNote = "Удалённое 30 дней лежит в «Недавно удалённых», место на iPhone освободится, когда их очистят."

    private var baseHint: String {
        switch category {
        case .duplicates: "Практически одинаковые кадры и ролики (длительность и три кадра совпадают), в том числе сохранённые повторно в разное время. Первым в группе идёт лучший файл: больше пикселей, затем больше размер, затем раньше снят. «Все, кроме первого» оставит его и не тронет файлы общей медиатеки."
        case .similar: "Серии: похожие, но не одинаковые кадры, снятые в пределах 5 минут. Посмотрите и отметьте лишние. «Все, кроме первого» не тронет файлы общей медиатеки. Нажмите на фото, чтобы посмотреть крупно."
        case .documents: "Снимки документов, чеков, записок и досок. iPhone определил их по виду кадра, бывают ошибки в обе стороны. Среди них могут быть нужные: договоры, гарантии, справки. Смотрите каждый, отметки «всё сразу» здесь нет. Страницы, снятые подряд и попавшие в «Похожие серии», показаны только там."
        case .largeVideos, .screenRecordings: "Нажмите на видео, чтобы посмотреть. Кружок справа выбирает для удаления."
        default: "Нажмите на фото, чтобы посмотреть крупно. Кружок справа выбирает для удаления."
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if !selectedItems.isEmpty {
            // Тот же смысл, что в списке категорий: сколько освободится на самом iPhone.
            let bytes = selectedItems.reduce(Int64(0)) { $0 + $1.freed }
            HStack {
                Button(role: .destructive) {
                    if deleteWarnings.isEmpty { performDelete() } else { askDelete = true }
                } label: {
                    Text("Удалить \(selectedItems.count) (\(formatBytes(bytes)))").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red)
                .disabled(deleting)
            }
            .padding()
            .background(.bar)
        }
    }

    /// Что стоит переспросить перед удалением: общие файлы и группы, где не остаётся ни одного кадра.
    private var deleteWarnings: [String] {
        var w: [String] = []
        // Классификатор мог принять нужную бумагу за мусор: документы всегда переспрашиваем.
        if category == .documents && !selectedItems.isEmpty {
            w.append("Это снимки документов и чеков. Проверьте, что среди них нет договоров, гарантий и справок, которые ещё нужны.")
        }
        let shared = selectedItems.filter(\.shared).count
        if shared > 0 { w.append("Из общей медиатеки: \(shared). Они пропадут у всех участников.") }
        if !PhotoScanner.sharedKnown {
            w.append("Эта версия iOS не сообщает, какие файлы в общей медиатеке. Если среди выбранных есть общие, они пропадут у всех участников.")
        }
        if category.isGrouped {
            let whole = groups.filter { g in g.items.allSatisfy { selected.contains($0.id) } }.count
            if whole > 0 {
                w.append(category == .duplicates
                         ? "Групп, где удалятся все копии: \(whole). От этих фото не останется ни одной."
                         : "Серий, где удалятся все кадры: \(whole). От этих серий ничего не останется.")
            }
        }
        return w
    }

    private func performDelete() {
        guard !deleting else { return }
        deleting = true
        let ids = selected
        Task {
            defer { deleting = false }
            switch await lib.delete(ids: ids) {
            case .deleted:
                selected.subtract(ids)
            case .cancelled:
                break                       // выбор пользователя сохраняется
            case .failed:
                failed = true
            }
            // Исчезнувшие в «Фото» файлы убраны из списков, убираем их и из выбора.
            selected.formIntersection(groups.flatMap(\.items).map(\.id))
        }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }
}

struct Thumb: View {
    let item: Item
    let asset: PHAsset?
    let selected: Bool
    let onToggle: () -> Void
    @State private var image: UIImage?

    var body: some View {
        Color.gray.opacity(0.15)
            .aspectRatio(1, contentMode: .fit)
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .clipped()
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                Button(action: onToggle) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(selected ? .red : .white)
                        .shadow(radius: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if item.shared { Image(systemName: "person.2.fill") }
                    // Размер 0 значит «ещё неизвестен», а не «в iCloud».
                    if item.cloudOnly { Image(systemName: "icloud") }
                    Text(item.bytes > 0 ? formatBytes(item.bytes) : "размер ?")
                }
                .font(.caption2).padding(2).background(.black.opacity(0.6)).foregroundStyle(.white).padding(2)
            }
            .task {
                // Запрос отменяется, когда ячейка уходит с экрана (.task отменяется вместе с ней).
                guard image == nil,
                      let asset = asset ?? PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
                let img = await loadImage(asset, side: 300, highQuality: false)
                if !Task.isCancelled { image = img }
            }
    }
}

/// Загрузка картинки ровно с одним ответом, даже если Photos шлёт черновик и финал.
/// Отмена задачи отменяет и запрос к Photos: при быстрой прокрутке не копятся лишние загрузки.
func loadImage(_ asset: PHAsset, side: CGFloat, highQuality: Bool) async -> UIImage? {
    let request = ImageRequest()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { cont in
            request.start(cont, asset: asset, side: side, highQuality: highQuality)
        }
    } onCancel: {
        request.cancel()
    }
}

/// Один запрос картинки: id запроса и признак «ответ уже отдан» под общим замком,
/// потому что ответы Photos и отмена приходят с разных потоков.
private final class ImageRequest: @unchecked Sendable {
    private let lock = NSLock()
    private var id: PHImageRequestID?
    private var cancelled = false
    private var resumed = false
    private var draft: UIImage?   // черновик: без сети для файлов только в iCloud финал придёт пустым
    private var cont: CheckedContinuation<UIImage?, Never>?

    func start(_ cont: CheckedContinuation<UIImage?, Never>, asset: PHAsset, side: CGFloat, highQuality: Bool) {
        lock.lock()
        if cancelled { lock.unlock(); cont.resume(returning: nil); return }
        self.cont = cont
        lock.unlock()
        let o = PHImageRequestOptions()
        o.deliveryMode = highQuality ? .highQualityFormat : .opportunistic
        // Миниатюры iOS всегда держит на телефоне, в iCloud идём только за крупной картинкой.
        o.isNetworkAccessAllowed = highQuality
        // Ответ может прийти синхронно, прямо внутри requestImage: замок здесь не держим.
        let rid = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                        contentMode: .aspectFill, options: o) { [self] img, info in
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let failed = info?[PHImageErrorKey] != nil || (info?[PHImageCancelledKey] as? Bool) == true
            // «Файл в iCloud» без сети тоже окончательный ответ, лучше уже не будет.
            let inCloud = (info?[PHImageResultIsInCloudKey] as? Bool) == true
            lock.lock()
            if degraded && !failed && !inCloud { draft = img ?? draft; lock.unlock(); return }
            finish(img ?? draft)
        }
        lock.lock()
        id = rid
        let cancelNow = cancelled
        lock.unlock()
        // Отмена пришла, пока запрос создавался: задача уже завершена в cancel(), а сам запрос
        // (например, загрузка из iCloud) ещё идёт. Отменяем его сейчас. Отмена завершённого запроса безвредна.
        if cancelNow { PHImageManager.default().cancelImageRequest(rid) }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let rid = id
        // Не ждём ответа Photos на отмену: задача завершается сразу, поздний ответ будет пропущен.
        finish(nil)
        if let rid { PHImageManager.default().cancelImageRequest(rid) }
    }

    /// Вызывать под замком; снимает его.
    private func finish(_ img: UIImage?) {
        guard !resumed, let c = cont else { lock.unlock(); return }
        resumed = true
        cont = nil
        lock.unlock()
        c.resume(returning: img)
    }
}
