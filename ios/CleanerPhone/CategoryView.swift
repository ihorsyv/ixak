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
    @State private var keepers: [Int: String] = [:]   // выбранный вручную «лучший» кадр группы
    @State private var viewer: ViewerTarget?
    @State private var failed = false
    @State private var preselected = false
    @State private var askCompress = false
    @State private var askSharedDelete = false

    private var groups: [ItemGroup] { lib.result.groups(for: category) }
    private var selectedItems: [Item] { groups.flatMap(\.items).filter { selected.contains($0.id) } }

    /// Ручной выбор действует, только пока этот кадр ещё в группе (его могли удалить).
    private func keeper(_ g: ItemGroup) -> String? {
        if let k = keepers[g.id], g.items.contains(where: { $0.id == k }) { return k }
        return g.keeperID
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                Text(hint).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 12)
                if category == .largeVideos {
                    let ids = groups.flatMap(\.items).filter { $0.shrinkable && !$0.shared }.map(\.id)
                    Button("Выбрать сжимаемые (\(ids.count))") { selected = Set(ids) }
                        .disabled(ids.isEmpty)
                        .padding(.horizontal, 12)
                }
                ForEach(groups) { g in
                    if category.isGrouped { Text("Группа \(g.id)").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(g.items) { item in
                            Thumb(item: item, selected: selected.contains(item.id),
                                  badge: category == .largeVideos && item.shrinkable && !item.shared ? "сожмётся" : nil,
                                  isKeeper: category.isGrouped && item.id == keeper(g),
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
        .onAppear { if !preselected { preselect(); preselected = true } }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .fullScreenCover(item: $viewer) { t in
            AssetViewer(target: t, selected: $selected,
                        keeperID: t.groupID.flatMap { id in groups.first { $0.id == id } }.flatMap(keeper),
                        onKeep: t.groupID.map { gid in { id in makeKeeper(id, group: gid) } })
        }
        .sheet(isPresented: Binding(get: { lib.compression != nil }, set: { if !$0 { lib.compression = nil } })) {
            CompressSheet().environment(lib).interactiveDismissDisabled(lib.compression?.finished != true)
        }
        .alert("Не удалось удалить", isPresented: $failed) { Button("OK", role: .cancel) {} }
        .confirmationDialog("Удалить у всех участников?", isPresented: $askSharedDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { performDelete() }
        } message: {
            Text("Среди выбранных \(selectedItems.filter(\.shared).count) файл(ов) из общей медиатеки. Они пропадут у всех, с кем она общая.")
        }
        .confirmationDialog("Сжать \(selectedItems.count) видео?", isPresented: $askCompress, titleVisibility: .visible) {
            Button("Сжать") {
                let items = selectedItems
                // Отметки снимаются только с реально заменённых: при отказе или остановке выбор остаётся.
                Task { selected.subtract(await lib.compress(items)) }
            }
        } message: {
            Text("Сжимаются только обычные видео: из личной медиатеки, без правок в «Фото» и без особых режимов съёмки. Остальные пропускаются с объяснением. Копия в 1080p HEVC сохранит дату и место съёмки, из альбомов видео пропадёт. Оригиналы уйдут в «Недавно удалённые». Держите приложение открытым.")
        }
    }

    private var hint: String { baseHint + " Значок с двумя людьми: файл в общей медиатеке." }

    private var baseHint: String {
        switch category {
        case .similar: "Нажмите на фото, чтобы посмотреть крупно и выбрать, какой кадр оставить."
        case .largeVideos: "Нажмите на видео, чтобы посмотреть. Метка «сожмётся» у видео в 4K или старом формате: они уменьшатся примерно вдвое. Остальные уже сжаты или особые (общие, скрытые, с правками, «Киноэффект» и т. п.), их можно только удалить."
        default: "Нажмите на фото, чтобы посмотреть крупно. Кружок справа выбирает для удаления."
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if !selected.isEmpty {
            let bytes = selectedItems.reduce(Int64(0)) { $0 + $1.bytes }
            HStack {
                if category == .largeVideos {
                    Button { askCompress = true } label: {
                        Text("Сжать \(selectedItems.count)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button(role: .destructive) {
                    if selectedItems.contains(where: \.shared) { askSharedDelete = true } else { performDelete() }
                } label: {
                    Text("Удалить \(selectedItems.count) (\(formatBytes(bytes)))").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red)
            }
            .padding()
            .background(.bar)
        }
    }

    private func performDelete() {
        let ids = selected
        Task {
            switch await lib.delete(ids: ids) {
            case .deleted:
                // Без повторной автоотметки: ручной выбор в остальных группах сохраняется.
                selected.subtract(ids)
            case .cancelled:
                break                       // выбор пользователя сохраняется
            case .failed:
                failed = true
            }
        }
    }

    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private func makeKeeper(_ id: String, group gid: Int) {
        guard let g = groups.first(where: { $0.id == gid }) else { return }
        keepers[gid] = id
        for item in g.items {
            if item.id == id || item.shared { selected.remove(item.id) } else { selected.insert(item.id) }
        }
    }

    /// Только при первом открытии. Похожие: всё, кроме лучшего кадра. Остальные: ничего.
    private func preselect() {
        guard category.isGrouped else { return }
        // Файлы общей медиатеки заранее не отмечаем: удаление уберёт их у всех участников.
        selected = Set(groups.flatMap { g in g.items.filter { $0.id != keeper(g) && !$0.shared }.map(\.id) })
    }
}

struct Thumb: View {
    let item: Item
    let selected: Bool
    var badge: String? = nil
    let isKeeper: Bool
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
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(badge).font(.caption2.bold()).padding(.horizontal, 4).padding(.vertical, 2)
                        .background(.green).foregroundStyle(.white).clipShape(Capsule()).padding(4)
                }
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if item.shared { Image(systemName: "person.2.fill") }
                    if item.localBytes == 0 { Image(systemName: "icloud") }
                    Text(isKeeper ? "Оставить" : formatBytes(item.bytes))
                }
                .font(.caption2).padding(2).background(.black.opacity(0.6)).foregroundStyle(.white).padding(2)
            }
            .task {
                guard image == nil,
                      let asset = PHAsset.fetchAssets(withLocalIdentifiers: [item.id], options: nil).firstObject else { return }
                image = await loadImage(asset, side: 300, highQuality: false)
            }
    }
}

/// Загрузка картинки ровно с одним ответом, даже если Photos шлёт черновик и финал.
func loadImage(_ asset: PHAsset, side: CGFloat, highQuality: Bool) async -> UIImage? {
    await withCheckedContinuation { cont in
        let o = PHImageRequestOptions()
        o.deliveryMode = highQuality ? .highQualityFormat : .opportunistic
        // Миниатюры iOS всегда держит на телефоне, в iCloud идём только за крупной картинкой.
        o.isNetworkAccessAllowed = highQuality
        var resumed = false
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                               contentMode: .aspectFill, options: o) { img, info in
            guard !resumed else { return }
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let failed = info?[PHImageErrorKey] != nil || (info?[PHImageCancelledKey] as? Bool) == true
            if !degraded || failed { resumed = true; cont.resume(returning: img) }
        }
    }
}

struct CompressSheet: View {
    @Environment(Library.self) private var lib
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 16) {
            if let c = lib.compression {
                if c.finished {
                    Image(systemName: "checkmark.circle").font(.largeTitle).foregroundStyle(.green)
                    Text("Сэкономлено \(formatBytes(c.saved))").font(.title3)
                    if c.skipped > 0 {
                        Text("Пропущено \(c.skipped), оригиналы не тронуты:").font(.footnote)
                        ScrollView {
                            ForEach(Array(c.log.enumerated()), id: \.offset) { _, line in
                                Text("• " + line).font(.footnote).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .frame(maxHeight: 160)
                    }
                    if let m = c.message { Text(m).font(.footnote) }
                    Button("Готово") { lib.compression = nil; dismiss() }.buttonStyle(.borderedProminent)
                } else {
                    Text("Сжатие \(min(c.done + 1, c.total)) из \(c.total)").font(.headline)
                    ProgressView(value: c.current)
                    Text("Уже сэкономлено \(formatBytes(c.saved))").font(.footnote).foregroundStyle(.secondary)
                    Text("Не закрывайте приложение и не блокируйте экран. В конце iOS спросит разрешение заменить оригиналы.")
                        .font(.footnote).multilineTextAlignment(.center)
                    if c.committing {
                        Text("Заменяю оригиналы…").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Button(c.cancelled ? "Остановлю после текущего видео…" : "Остановить после текущего видео", role: .destructive) {
                            lib.stopCompression()
                        }
                        .disabled(c.cancelled)
                    }
                }
            }
        }
        .padding()
        .presentationDetents([.medium])
    }
}
