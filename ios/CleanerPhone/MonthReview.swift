import SwiftUI
import Photos

// MARK: - Данные

struct Month: Identifiable, Hashable {
    let id: String      // "2026-12"
    let title: String   // "Декабрь 2026"
    let ids: [String]   // фото и видео месяца по времени съёмки
}

enum Months {
    /// Все месяцы медиатеки, новые сверху. Файлы без даты съёмки в месяцы не попадают.
    /// Серии (burst) пропускаем: карточка показывает один кадр, а удаление могло бы забрать всю серию.
    nonisolated static func load() -> [Month] {
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        o.predicate = NSPredicate(format: "mediaType == %d || mediaType == %d",
                                  PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        let cal = Calendar.current
        var byKey: [String: (date: Date, ids: [String])] = [:]
        PHAsset.fetchAssets(with: o).enumerateObjects { a, _, _ in
            guard !a.representsBurst, let d = a.creationDate else { return }
            let c = cal.dateComponents([.year, .month], from: d)
            guard let y = c.year, let m = c.month else { return }
            let key = String(format: "%04d-%02d", y, m)
            byKey[key, default: (d, [])].ids.append(a.localIdentifier)
        }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.dateFormat = "LLLL yyyy"   // именительный падеж: «декабрь 2026»
        return byKey.keys.sorted(by: >).map { k in
            let v = byKey[k]!
            return Month(id: k, title: f.string(from: v.date).capitalized(with: f.locale), ids: v.ids)
        }
    }
}

/// Что уже просмотрено и отмечено в каждом месяце. Хранится между запусками.
/// Отсутствующий ключ читается как пустой набор, так что старые данные ничего не ломают.
enum MonthMarks {
    private static func key(_ kind: String, _ month: String) -> String { "review.\(kind).\(month)" }

    static func reviewed(_ month: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key("seen", month)) ?? [])
    }
    static func marked(_ month: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key("marked", month)) ?? [])
    }
    static func save(_ month: String, reviewed: Set<String>, marked: Set<String>) {
        UserDefaults.standard.set(Array(reviewed), forKey: key("seen", month))
        UserDefaults.standard.set(Array(marked), forKey: key("marked", month))
    }
}

// MARK: - Список месяцев

struct MonthListView: View {
    @State private var months: [Month]?
    @State private var denied = false
    @State private var stats: [String: (seen: Int, marked: Int)] = [:]

    var body: some View {
        List {
            if denied {
                Text("Нет доступа к фото. Разрешите его в Настройках iPhone.")
                Button("Открыть настройки") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            } else if let months {
                Section {
                    ForEach(months) { m in
                        NavigationLink(value: m) { row(m) }
                    }
                } footer: {
                    Text("Карточки по одной: влево отметить на удаление, вправо оставить. Ничего не удаляется, пока вы не нажмёте «Удалить» в итоге месяца. Прогресс сохраняется. Серии снимков (зажатый затвор) здесь не показываются, их удобнее разбирать в «Фото».")
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Разбор по месяцам")
        .navigationDestination(for: Month.self) { MonthReviewView(month: $0) }
        // При каждом возврате из месяца: обновить счётчики и сами месяцы (что-то могли удалить).
        .onAppear { Task { await reload() } }
    }

    private func row(_ m: Month) -> some View {
        let s = stats[m.id]
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(m.title)
                Text("\(m.ids.count) шт." + (s.map { $0.seen > 0 ? " · разобрано \($0.seen)" : "" } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let s, s.marked > 0 {
                Text("отмечено \(s.marked)").font(.caption).foregroundStyle(.red)
            } else if let s, s.seen >= m.ids.count {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        }
    }

    private func reload() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else { denied = true; return }
        denied = false
        let loaded = await Task.detached(priority: .userInitiated) { Months.load() }.value
        var st: [String: (Int, Int)] = [:]
        for m in loaded {
            let ids = Set(m.ids)
            st[m.id] = (MonthMarks.reviewed(m.id).intersection(ids).count, MonthMarks.marked(m.id).intersection(ids).count)
        }
        stats = st
        months = loaded
    }
}

// MARK: - Разбор месяца

struct MonthReviewView: View {
    let month: Month
    @State private var assets: [String: PHAsset]?
    @State private var reviewed: Set<String> = []
    @State private var marked: Set<String> = []
    @State private var history: [String] = []   // для «Назад», только в пределах захода
    @State private var drag: CGSize = .zero
    @State private var flying = false           // карточка улетает: новые решения не принимаем
    @State private var showSummary = false
    @State private var viewing: PHAsset?

    /// Неразобранные файлы, которые ещё есть в медиатеке, по порядку съёмки.
    private var queue: [PHAsset] {
        guard let assets else { return [] }
        return month.ids.lazy.filter { !reviewed.contains($0) }.compactMap { assets[$0] }.prefix(2).map { $0 }
    }
    private var total: Int { assets?.count ?? month.ids.count }
    private var doneCount: Int { assets.map { a in reviewed.filter { a[$0] != nil }.count } ?? 0 }
    private var markedHere: Set<String> { assets.map { a in marked.filter { a[$0] != nil } } ?? [] }

    var body: some View {
        VStack(spacing: 16) {
            if assets == nil {
                Spacer(); ProgressView(); Spacer()
            } else if let current = queue.first {
                Text("\(doneCount + 1) из \(total)").font(.subheadline).foregroundStyle(.secondary)
                ZStack {
                    // Обе карточки в одном ForEach: следующая, выйдя вперёд, остаётся тем же видом
                    // с уже загруженной картинкой, а не грузится заново.
                    ForEach(queue.reversed(), id: \.localIdentifier) { a in
                        let front = a == current
                        SwipeCard(asset: a)
                            .overlay(alignment: .top) { if front { stamp } }
                            .scaleEffect(front ? 1 : 0.94)
                            .opacity(front ? 1 : 0.6)
                            .offset(x: front ? drag.width : 0, y: front ? drag.height * 0.2 : 0)
                            .rotationEffect(.degrees(front ? Double(drag.width) / 25 : 0))
                            .zIndex(front ? 1 : 0)
                            .allowsHitTesting(front)
                            .gesture(DragGesture()
                                .onChanged { if !flying { drag = $0.translation } }
                                .onEnded { v in
                                    // Карточка уже улетает: короткое касание не возвращает её в центр.
                                    guard !flying else { return }
                                    if v.translation.width < -110 { decide(a, delete: true) }
                                    else if v.translation.width > 110 { decide(a, delete: false) }
                                    else { withAnimation(.spring) { drag = .zero } }
                                })
                            .onTapGesture { viewing = a }
                    }
                }
                .padding(.horizontal, 16)
                buttons(current)
            } else {
                Spacer()
                Image(systemName: "checkmark.circle").font(.system(size: 56)).foregroundStyle(.green)
                Text("Месяц разобран").font(.title3.bold())
                Text(markedHere.isEmpty ? "Ничего не отмечено на удаление." : "Отмечено на удаление: \(markedHere.count).")
                    .foregroundStyle(.secondary)
                if !markedHere.isEmpty {
                    Button("Посмотреть и удалить") { showSummary = true }.buttonStyle(.borderedProminent).tint(.red)
                }
                if !history.isEmpty { Button("Назад к последнему") { undo() } }
                Spacer()
            }
        }
        .padding(.bottom, 12)
        .navigationTitle(month.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !markedHere.isEmpty {
                Button("Итог (\(markedHere.count))") { showSummary = true }
            }
        }
        // После итога файлы могли удалить: перечитываем месяц, иначе счётчик и «Назад» видят удалённое.
        .sheet(isPresented: $showSummary, onDismiss: { Task { await loadAssets() } }) {
            MonthSummaryView(month: month, assets: assets ?? [:], marked: $marked)
        }
        .fullScreenCover(item: $viewing) { a in
            ZStack(alignment: .topLeading) {
                Color.black.ignoresSafeArea()
                AssetPage(id: a.localIdentifier, isCurrent: true)
                Button { viewing = nil } label: {
                    Image(systemName: "xmark").font(.title3).padding(16).foregroundStyle(.white)
                }
            }
        }
        .onChange(of: marked) { save() }
        // Закрытие полноэкранного просмотра запускает .task заново: загружаем только при первом входе.
        .task {
            guard assets == nil else { return }
            reviewed = MonthMarks.reviewed(month.id)
            marked = MonthMarks.marked(month.id)
            await loadAssets()
        }
    }

    /// Файлы месяца, которые ещё есть в медиатеке. Пропавшие убираем из истории «Назад».
    private func loadAssets() async {
        let ids = Set(month.ids)
        let found = await Task.detached(priority: .userInitiated) { Library.fetch(ids) }.value
        assets = found
        history.removeAll { found[$0] == nil }
    }

    @ViewBuilder private var stamp: some View {
        if drag.width < -30 {
            label("УДАЛИТЬ", .red).opacity(min(1, Double(-drag.width) / 110))
        } else if drag.width > 30 {
            label("ОСТАВИТЬ", .green).opacity(min(1, Double(drag.width) / 110))
        }
    }

    private func label(_ t: String, _ c: Color) -> some View {
        Text(t).font(.title2.bold()).foregroundStyle(c)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(c, lineWidth: 3))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8))
            .padding(.top, 24)
    }

    private func buttons(_ current: PHAsset) -> some View {
        HStack(spacing: 28) {
            round("trash.fill", .red) { decide(current, delete: true) }
                .accessibilityLabel("Удалить")
            round("arrow.uturn.backward", .gray) { undo() }
                .disabled(history.isEmpty || flying)
                .accessibilityLabel("Назад")
            round("checkmark", .green) { decide(current, delete: false) }
                .accessibilityLabel("Оставить")
        }
    }

    private func round(_ icon: String, _ c: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title2.bold()).foregroundStyle(c)
                .frame(width: 64, height: 64)
                .background(Theme.card, in: Circle())
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        }
    }

    private func decide(_ a: PHAsset, delete: Bool) {
        guard !flying else { return }
        flying = true
        // Решение сохраняем сразу, до анимации: если уйти с экрана, пока карточка летит,
        // отложенная запись могла бы взять пустые наборы и стереть прогресс месяца.
        let id = a.localIdentifier
        var newReviewed = reviewed, newMarked = marked
        newReviewed.insert(id)
        if delete { newMarked.insert(id) } else { newMarked.remove(id) }
        MonthMarks.save(month.id, reviewed: newReviewed, marked: newMarked)
        withAnimation(.easeIn(duration: 0.18)) { drag = CGSize(width: delete ? -600 : 600, height: drag.height) }
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            reviewed = newReviewed
            marked = newMarked
            history.append(id)
            drag = .zero
            flying = false
        }
    }

    private func undo() {
        guard !flying, let id = history.popLast() else { return }
        reviewed.remove(id)
        marked.remove(id)
        save()
    }

    private func save() { MonthMarks.save(month.id, reviewed: reviewed, marked: marked) }
}

struct SwipeCard: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        RoundedRectangle(cornerRadius: 24).fill(Theme.card)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else if failed {
                    Text("Не удалось загрузить").foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            }
            .overlay(alignment: .bottomLeading) { caption }
            .clipShape(RoundedRectangle(cornerRadius: 24))
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .task(id: asset.localIdentifier) {
                // Крупно и при необходимости из iCloud: следующая карточка грузится заранее, пока смотрят эту.
                guard image == nil else { return }   // уже загружена: не качаем снова после закрытия просмотра
                let img = await loadImage(asset, side: 1200, highQuality: true)
                if Task.isCancelled { return }
                image = img
                failed = img == nil
            }
    }

    private var caption: some View {
        HStack(spacing: 6) {
            if PhotoScanner.isShared(asset) { Image(systemName: "person.2.fill") }
            if asset.mediaType == .video {
                Image(systemName: "play.fill")
                Text(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
            }
            if let d = asset.creationDate {
                Text(d.formatted(.dateTime.day().month(.wide).hour().minute().locale(Locale(identifier: "ru_RU"))))
            }
        }
        .font(.footnote).padding(.horizontal, 8).padding(.vertical, 4)
        .background(.black.opacity(0.6), in: Capsule()).foregroundStyle(.white)
        .padding(12)
    }
}

extension PHAsset: @retroactive Identifiable {
    public var id: String { localIdentifier }
}

// MARK: - Итог месяца

struct MonthSummaryView: View {
    let month: Month
    let assets: [String: PHAsset]
    @Binding var marked: Set<String>
    @Environment(Library.self) private var lib
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Item]?
    @State private var viewer: ViewerTarget?
    @State private var askDelete = false
    @State private var deleting = false
    @State private var failed = false

    /// Список собирается один раз при открытии: снятая отметка не убирает снимок из сетки,
    /// его можно отметить снова.
    private var selectedItems: [Item] { (items ?? []).filter { marked.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Снимите отметку с того, что хотите оставить. Нажмите на снимок, чтобы посмотреть крупно. \(CategoryView.recentlyDeletedNote)")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 12)
                    if let items {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                            ForEach(items) { item in
                                Thumb(item: item, asset: assets[item.id], selected: marked.contains(item.id),
                                      onToggle: { toggle(item.id) })
                                    .onTapGesture { viewer = ViewerTarget(id: item.id, items: items, groupID: nil) }
                            }
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    }
                }
                .padding(.horizontal, 2)
            }
            .navigationTitle("Итог: \(month.title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Готово") { dismiss() } }
            .safeAreaInset(edge: .bottom) { bottomBar }
            .fullScreenCover(item: $viewer) { AssetViewer(target: $0, selected: $marked) }
            .alert("Не удалось удалить", isPresented: $failed) { Button("OK", role: .cancel) {} }
            .confirmationDialog("Удалить \(selectedItems.count)?", isPresented: $askDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) { performDelete() }
            } message: {
                Text(warnings.joined(separator: "\n"))
            }
        }
        .task {
            guard items == nil else { return }   // сетку собираем один раз, иначе снятые отметки исчезнут
            let list = month.ids.filter { marked.contains($0) }.compactMap { assets[$0] }
            items = await Task.detached(priority: .userInitiated) { list.map(PhotoScanner.makeItem) }.value
        }
    }

    @ViewBuilder private var bottomBar: some View {
        if !selectedItems.isEmpty {
            let bytes = selectedItems.reduce(Int64(0)) { $0 + $1.freed }
            Button(role: .destructive) {
                if warnings.isEmpty { performDelete() } else { askDelete = true }
            } label: {
                Text("Удалить \(selectedItems.count) (\(formatBytes(bytes)))").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent).tint(.red)
            .disabled(deleting)
            .padding()
            .background(.bar)
        }
    }

    private var warnings: [String] {
        var w: [String] = []
        let shared = selectedItems.filter(\.shared).count
        if shared > 0 { w.append("Из общей медиатеки: \(shared). Они пропадут у всех участников.") }
        if !PhotoScanner.sharedKnown {
            w.append("Эта версия iOS не сообщает, какие файлы в общей медиатеке. Если среди выбранных есть общие, они пропадут у всех участников.")
        }
        return w
    }

    private func toggle(_ id: String) {
        if marked.contains(id) { marked.remove(id) } else { marked.insert(id) }
    }

    private func performDelete() {
        guard !deleting else { return }
        deleting = true
        let ids = Set(selectedItems.map(\.id))
        Task {
            defer { deleting = false }
            switch await lib.delete(ids: ids) {
            case .deleted:
                marked.subtract(ids)
                dismiss()
            case .cancelled: break
            case .failed: failed = true
            }
        }
    }
}
