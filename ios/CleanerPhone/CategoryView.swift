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
    @State private var askDelete = false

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
                ForEach(groups) { g in
                    if category.isGrouped { Text("Группа \(g.id)").font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                        ForEach(g.items) { item in
                            Thumb(item: item, selected: selected.contains(item.id),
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
        .alert("Не удалось удалить", isPresented: $failed) { Button("OK", role: .cancel) {} }
        .confirmationDialog("Удалить \(selectedItems.count)?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) { performDelete() }
        } message: {
            Text(deleteWarnings.joined(separator: "\n"))
        }
    }

    private var hint: String { baseHint + " Значок с двумя людьми: файл в общей медиатеке." }

    private var baseHint: String {
        switch category {
        case .similar: "Нажмите на фото, чтобы посмотреть крупно и выбрать, какой кадр оставить."
        case .largeVideos: "Нажмите на видео, чтобы посмотреть. Кружок справа выбирает для удаления."
        default: "Нажмите на фото, чтобы посмотреть крупно. Кружок справа выбирает для удаления."
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if !selected.isEmpty {
            let bytes = selectedItems.reduce(Int64(0)) { $0 + $1.bytes }
            HStack {
                Button(role: .destructive) {
                    if deleteWarnings.isEmpty { performDelete() } else { askDelete = true }
                } label: {
                    Text("Удалить \(selectedItems.count) (\(formatBytes(bytes)))").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(.red)
            }
            .padding()
            .background(.bar)
        }
    }

    /// Что стоит переспросить перед удалением: общие файлы и группы, где не остаётся ни одного кадра.
    private var deleteWarnings: [String] {
        var w: [String] = []
        let shared = selectedItems.filter(\.shared).count
        if shared > 0 { w.append("Из общей медиатеки: \(shared). Они пропадут у всех участников.") }
        if category.isGrouped {
            let whole = groups.filter { g in g.items.allSatisfy { selected.contains($0.id) } }.count
            if whole > 0 { w.append("Групп, где удалятся все кадры: \(whole). От этих серий ничего не останется.") }
        }
        return w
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
        let old = keeper(g)
        keepers[gid] = id
        // Меняем только два кадра: новый «оставить» снимаем, прежний отмечаем.
        // Остальной ручной выбор в группе не трогаем.
        selected.remove(id)
        if let old, old != id, let o = g.items.first(where: { $0.id == old }), !o.shared { selected.insert(old) }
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
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if item.shared { Image(systemName: "person.2.fill") }
                    // Размер 0 значит «ещё неизвестен», а не «в iCloud».
                    if item.bytes > 0, item.localBytes == 0 { Image(systemName: "icloud") }
                    Text(isKeeper ? "Оставить" : (item.bytes > 0 ? formatBytes(item.bytes) : "размер ?"))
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
        var draft: UIImage?   // черновик: без сети для файлов только в iCloud финал придёт пустым
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                               contentMode: .aspectFill, options: o) { img, info in
            guard !resumed else { return }
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            let failed = info?[PHImageErrorKey] != nil || (info?[PHImageCancelledKey] as? Bool) == true
            if degraded && !failed { draft = img ?? draft; return }
            resumed = true
            cont.resume(returning: img ?? draft)
        }
    }
}
