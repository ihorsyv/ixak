import SwiftUI
import Photos
import AVKit

/// Полноэкранный просмотр с листанием. Фото и видео подгружаются из iCloud при необходимости.
struct AssetViewer: View {
    let target: ViewerTarget
    @Binding var selected: Set<String>
    let keeperID: String?
    let onKeep: ((String) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var current: String

    init(target: ViewerTarget, selected: Binding<Set<String>>, keeperID: String?, onKeep: ((String) -> Void)?) {
        self.target = target
        _selected = selected
        self.keeperID = keeperID
        self.onKeep = onKeep
        _current = State(initialValue: target.id)
    }

    private var index: Int { target.items.firstIndex { $0.id == current } ?? 0 }
    private var item: Item? { target.items.first { $0.id == current } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $current) {
                ForEach(target.items) { AssetPage(id: $0.id).tag($0.id) }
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
                    Text("\(index + 1) из \(target.items.count) · \(formatBytes(item.bytes))\(item.localBytes == 0 ? " · в iCloud" : "") · \(item.shared ? "общая" : "личная")")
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
                if let onKeep {
                    Button { onKeep(current) } label: {
                        Label(current == keeperID ? "Оставлен" : "Оставить этот",
                              systemImage: current == keeperID ? "star.fill" : "star")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).tint(.white)
                }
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
        .task { await load() }
        .onDisappear { player?.pause() }
    }

    private func load() async {
        guard image == nil, player == nil else { return }
        // Файл могли удалить в «Фото» или заменить сжатием после сканирования.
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
            if image == nil { failed = true }
        }
    }
}
