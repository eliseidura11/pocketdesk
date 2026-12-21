import AVFoundation
import Photos
import SwiftUI

/// Galeria foto a telefonului, desenată pe monitor. Monitorul nu primește atingeri,
/// deci click-urile și scroll-ul vin din DesktopStore.
@MainActor
final class GalleryModel: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    enum Access { case unknown, granted, denied }

    static let barHeight: CGFloat = 44
    static let gap: CGFloat = 4

    @Published private(set) var access = Access.unknown
    @Published private(set) var assets: PHFetchResult<PHAsset>?
    @Published private(set) var scroll: CGFloat = 0
    @Published private(set) var selected: Int?
    let player = AVPlayer()
    private var isObserving = false
    private var videoRequest: PHImageRequestID?

    var count: Int { assets?.count ?? 0 }
    var selectedAsset: PHAsset? {
        guard let selected, let assets, selected < assets.count else { return nil }
        return assets.object(at: selected)
    }

    func start() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            Task { @MainActor in self.authorized(status) }
        }
    }

    func stop() {
        select(nil)
        scroll = 0
    }

    private func authorized(_ status: PHAuthorizationStatus) {
        guard status == .authorized || status == .limited else {
            access = .denied
            return
        }
        access = .granted
        if !isObserving {
            isObserving = true
            PHPhotoLibrary.shared().register(self)
        }
        reload()
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in self.reload() }
    }

    private func reload() {
        let openID = selectedAsset?.localIdentifier
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: options)
        assets = result
        // Dacă a apărut o poză nouă, indexul celei deschise s-a mutat.
        guard let openID, let old = selected else { return }
        if old < result.count, result.object(at: old).localIdentifier == openID { return }
        let match = PHAsset.fetchAssets(withLocalIdentifiers: [openID], options: nil).firstObject
        let index = match.map { result.index(of: $0) } ?? NSNotFound
        if index == NSNotFound { select(nil) } else { selected = index }
    }

    // MARK: Geometrie

    static func columns(_ width: CGFloat) -> Int { max(2, Int(width / 176)) }
    static func tile(_ width: CGFloat) -> CGFloat {
        let c = CGFloat(columns(width))
        return (width - gap * (c + 1)) / c
    }
    static func frame(_ index: Int, width: CGFloat) -> CGRect {
        let c = columns(width), side = tile(width)
        return CGRect(x: gap + CGFloat(index % c) * (side + gap),
                      y: gap + CGFloat(index / c) * (side + gap),
                      width: side, height: side)
    }

    func visibleRange(size: CGSize) -> Range<Int> {
        guard count > 0 else { return 0..<0 }
        let c = Self.columns(size.width), step = Self.tile(size.width) + Self.gap
        let first = min(count, max(0, Int(scroll / step)) * c)
        let last = min(count, (Int((scroll + size.height) / step) + 1) * c)
        return first..<max(first, last)
    }

    // MARK: Interacțiune

    func click(at p: CGPoint, size: CGSize) {
        guard access == .granted else { return }
        if selected != nil {
            if p.y < Self.barHeight {
                if p.x < 130 {
                    select(nil)
                } else if p.x > size.width - 200, let asset = selectedAsset, asset.mediaType == .image {
                    WallpaperStore.shared.set(asset)
                }
            } else if p.x < size.width * 0.2 {
                step(-1)
            } else if p.x > size.width * 0.8 {
                step(1)
            } else if selectedAsset?.mediaType == .video {
                if player.timeControlStatus == .paused {
                    if let item = player.currentItem, item.duration.isNumeric, player.currentTime() >= item.duration {
                        player.seek(to: .zero)
                    }
                    player.play()
                } else {
                    player.pause()
                }
            }
            return
        }
        guard p.y >= Self.barHeight else { return }
        let content = CGPoint(x: p.x, y: p.y - Self.barHeight + scroll)
        let grid = CGSize(width: size.width, height: size.height - Self.barHeight)
        if let index = visibleRange(size: grid).first(where: { Self.frame($0, width: size.width).contains(content) }) {
            select(index)
        }
    }

    func scroll(by dy: CGFloat, size: CGSize) {
        guard selected == nil, count > 0 else { return }
        let bottom = Self.frame(count - 1, width: size.width).maxY + Self.gap
        scroll = min(max(0, scroll + dy), max(0, bottom - (size.height - Self.barHeight)))
    }

    func step(_ delta: Int) {
        guard let selected, (0..<count).contains(selected + delta) else { return }
        select(selected + delta)
    }

    func select(_ index: Int?) {
        if let videoRequest { PHImageManager.default().cancelImageRequest(videoRequest) }
        videoRequest = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        selected = index
        guard let asset = selectedAsset, asset.mediaType == .video else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        let id = asset.localIdentifier
        videoRequest = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { item, _ in
            Task { @MainActor in
                guard let item, self.selectedAsset?.localIdentifier == id else { return }
                self.player.replaceCurrentItem(with: item)
                self.player.play()
            }
        }
    }
}

// MARK: - Interfață

struct GalleryView: View {
    @ObservedObject var model: GalleryModel

    var body: some View {
        GeometryReader { geo in
            switch model.access {
            case .unknown:
                message("photo.on.rectangle.angled", "Permite accesul la poze pe telefon.")
            case .denied:
                message("lock.fill", "Accesul la poze e oprit.\nPe iPhone: Setări → Confidențialitate și securitate → Poze → PocketDesk.")
            case .granted:
                if let asset = model.selectedAsset {
                    viewer(asset)
                } else {
                    grid(geo.size)
                }
            }
        }
        .background(.black.opacity(0.25))
    }

    private func message(_ symbol: String, _ text: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 40, weight: .light))
            Text(text).font(.system(size: 16)).multilineTextAlignment(.center)
        }
        .foregroundStyle(.white.opacity(0.75))
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func grid(_ size: CGSize) -> some View {
        let area = CGSize(width: size.width, height: max(0, size.height - GalleryModel.barHeight))
        return VStack(spacing: 0) {
            bar { Text(model.count == 1 ? "1 element" : "\(model.count) elemente") }
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(model.visibleRange(size: area), id: \.self) { index in
                    if let assets = model.assets, index < assets.count {
                        let asset = assets.object(at: index)
                        let frame = GalleryModel.frame(index, width: size.width)
                        thumbnail(asset, side: frame.width)
                            .offset(x: frame.minX, y: frame.minY - model.scroll)
                    }
                }
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .clipped()
        }
    }

    private func thumbnail(_ asset: PHAsset, side: CGFloat) -> some View {
        AssetImage(asset: asset, pixels: CGSize(width: side * 2, height: side * 2), fill: true)
            .frame(width: side, height: side)
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                if asset.mediaType == .video {
                    Text(Duration.seconds(asset.duration).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(6)
                }
            }
    }

    private func viewer(_ asset: PHAsset) -> some View {
        VStack(spacing: 0) {
            bar {
                Label("Înapoi", systemImage: "chevron.left")
                Spacer()
                if let date = asset.creationDate {
                    Text(date, format: .dateTime.day().month(.wide).year().hour().minute())
                }
                Spacer()
                if asset.mediaType == .image {
                    Label("Setează ca fundal", systemImage: "photo.artframe")
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.white.opacity(0.16), in: Capsule())
                }
            }
            ZStack {
                if asset.mediaType == .video {
                    PlayerSurface(player: model.player)
                } else {
                    AssetImage(asset: asset, pixels: CGSize(width: 2600, height: 2600), fill: false)
                }
                HStack {
                    arrow("chevron.left")
                    Spacer()
                    arrow("chevron.right")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func arrow(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.4), in: Circle())
            .padding(14)
    }

    private func bar<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack { content() }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: GalleryModel.barHeight)
    }
}

struct AssetImage: View {
    let asset: PHAsset
    let pixels: CGSize
    let fill: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            Color(white: fill ? 0.14 : 0.05)
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fill ? .fill : .fit)
            }
        }
        .task(id: asset.localIdentifier) {
            image = nil
            for await next in Self.load(asset, pixels: pixels, fill: fill) { image = next }
        }
    }

    /// Întâi varianta mică, apoi cea bună (descărcată din iCloud dacă e nevoie).
    private static func load(_ asset: PHAsset, pixels: CGSize, fill: Bool) -> AsyncStream<UIImage> {
        AsyncStream { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            let id = PHImageManager.default().requestImage(
                for: asset, targetSize: pixels, contentMode: fill ? .aspectFill : .aspectFit, options: options
            ) { image, info in
                if let image { continuation.yield(image) }
                if (info?[PHImageResultIsDegradedKey] as? Bool) != true { continuation.finish() }
            }
            continuation.onTermination = { reason in
                if case .cancelled = reason { PHImageManager.default().cancelImageRequest(id) }
            }
        }
    }
}

struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.backgroundColor = .black
        (view.layer as? AVPlayerLayer)?.player = player
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {}
}
