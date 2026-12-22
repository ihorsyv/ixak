import SwiftUI
import Photos
import AVKit

/// Полноэкранный просмотр с листанием. Фото и видео подгружаются из iCloud при необходимости.
struct AssetViewer: View {
    let target: ViewerTarget
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var current: String

    init(target: ViewerTarget, selected: Binding<Set<String>>) {
        self.target = target
        _selected = selected
        _current = State(initialValue: target.id)
    }

    private var index: Int { target.items.firstIndex { $0.id == current } ?? 0 }
    private var item: Item? { target.items.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(target.items) { AssetPage(id: $0.id, isCurrent: $0.id == current).tag($0.id) }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
        .overlay(alignment: .top) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.title3).padding(12)
                }
                Spacer()
                if let item {
                    Text("\(index + 1) из \(target.items.count) · \(item.bytes > 0 ? formatBytes(item.bytes) : "размер ?")\(item.cloudOnly ? " · в iCloud" : "")\(PhotoScanner.sharedKnown ? (item.shared ? " · общая" : " · личная") : "")")
                        .font(.footnote)
                }
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .foregroundStyle(.white)
            .padding(.horizontal)
        }
        .overlay(alignment: .bottom) {
            HStack {
                let isSel = selected.contains(current)
                Button {
                    if isSel { selected.remove(current) } else { selected.insert(current) }
                } label: {
                    Label(isSel ? "Удалить: да" : "Удалить: нет",
                          systemImage: isSel ? "checkmark.circle.fill" : "circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).tint(isSel ? .red : .gray)
            }
            .padding()
        }
    }
}

struct AssetPage: View {
    let id: String
    let isCurrent: Bool   // TabView готовит соседние страницы заранее, грузим только открытую
    @State private var image: UIImage?
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
            } else if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if failed {
                Text("Не удалось загрузить").foregroundStyle(.white)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: isCurrent) { if isCurrent { await load() } else { player?.pause() } }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        guard image == nil, player == nil else { return }
        // Файл могли удалить в «Фото» после сканирования.
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            failed = true
            return
        }
        if asset.mediaType == .video {
            let o = PHVideoRequestOptions()
            o.isNetworkAccessAllowed = true
            o.deliveryMode = .automatic
            let item: AVPlayerItem? = await withCheckedContinuation { c in
                PHImageManager.default().requestPlayerItem(forVideo: asset, options: o) { item, _ in c.resume(returning: item) }
            }
            if let item { player = AVPlayer(playerItem: item) } else { failed = true }
        } else {
            image = await loadImage(asset, side: 2048, highQuality: true)
            // Отмена (пролистали дальше) не ошибка: при возврате загрузка начнётся заново.
            if image == nil && !Task.isCancelled { failed = true }
        }
    }
}
