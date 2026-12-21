import ImageIO
import Photos
import SwiftUI

struct WallpaperPreset: Identifiable {
    let id: String
    let name: String
    /// Nouă culori, pe o grilă de 3×3.
    let colors: [Color]

    static let all: [WallpaperPreset] = [
        preset("aurora", "Auroră", [0x0B1036, 0x3A1E78, 0x0D2B63, 0x7B3FB8, 0xE0679A, 0x3566D6, 0x141B52, 0x2C6FD1, 0x0A2247]),
        preset("sunset", "Apus", [0x2B1B52, 0x7A2C6B, 0xC2456B, 0x8A3A78, 0xF0785A, 0xFFB26B, 0x3C2160, 0xB54A6E, 0xF59A62]),
        preset("ocean", "Ocean", [0x04263F, 0x0A5C7D, 0x0B3C66, 0x117E9C, 0x3FC1C9, 0x1C7FC4, 0x06304F, 0x1A6FA8, 0x0A2A52]),
        preset("meadow", "Luncă", [0x0E3B34, 0x2C7A5B, 0x7FB77E, 0x1C5E57, 0x5FB08A, 0xD6D58E, 0x0C2F3A, 0x23706A, 0x4C9A7C]),
        preset("graphite", "Grafit", [0x15171C, 0x2B2F38, 0x1B1E25, 0x3A404C, 0x5B6474, 0x2A2E37, 0x101216, 0x252932, 0x17191F]),
    ]

    static func preset(_ id: String, _ name: String, _ values: [UInt32]) -> WallpaperPreset {
        WallpaperPreset(id: id, name: name, colors: values.map(Catalog.hex))
    }
}

/// Fundalul ales: unul presetat sau o poză. Se păstrează între porniri.
@MainActor
final class WallpaperStore: ObservableObject {
    static let shared = WallpaperStore()
    private static let key = "wallpaper", photoID = "photo"

    @Published private(set) var selection: String
    @Published private(set) var photo: UIImage?

    private let file: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("wallpaper.jpg")
    }()

    init() {
        selection = UserDefaults.standard.string(forKey: Self.key) ?? WallpaperPreset.all[0].id
        photo = UIImage(contentsOfFile: file.path)
    }

    var usesPhoto: Bool { selection == Self.photoID && photo != nil }
    var preset: WallpaperPreset { WallpaperPreset.all.first { $0.id == selection } ?? WallpaperPreset.all[0] }

    private func select(_ id: String) {
        selection = id
        UserDefaults.standard.set(id, forKey: Self.key)
    }

    func set(_ image: UIImage) {
        photo = image
        select(Self.photoID)
        let file = file
        Task.detached { try? image.jpegData(compressionQuality: 0.9)?.write(to: file, options: .atomic) }
    }

    func set(_ asset: PHAsset) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 3840, height: 3840),
                                              contentMode: .aspectFit, options: options) { image, _ in
            Task { @MainActor in if let image { self.set(image) } }
        }
    }

    func pickPhoto() {
        PhonePrompts.shared.pickPhoto { url in
            guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 3840,
                  ] as CFDictionary) else { return }
            self.set(UIImage(cgImage: image))
        }
    }

    // MARK: Fereastra „Fundal”: 0 = alege o poză, 1 = poza actuală (dacă există), apoi presetările

    var tileCount: Int { 1 + (photo == nil ? 0 : 1) + WallpaperPreset.all.count }

    func preset(at index: Int) -> WallpaperPreset? {
        let position = index - (photo == nil ? 1 : 2)
        return WallpaperPreset.all.indices.contains(position) ? WallpaperPreset.all[position] : nil
    }

    static func frame(_ index: Int, width: CGFloat) -> CGRect {
        let columns = max(2, Int(width / 230)), gap: CGFloat = 18
        let side = (width - gap * CGFloat(columns + 1)) / CGFloat(columns)
        let height = side * 0.62 + 28
        return CGRect(x: gap + CGFloat(index % columns) * (side + gap),
                      y: 8 + CGFloat(index / columns) * (height + gap), width: side, height: height)
    }

    func click(at point: CGPoint, width: CGFloat) {
        guard let index = (0..<tileCount).first(where: { Self.frame($0, width: width).contains(point) }) else { return }
        if index == 0 {
            pickPhoto()
        } else if let preset = preset(at: index) {
            select(preset.id)
        } else {
            select(Self.photoID)
        }
    }
}

struct Wallpaper: View {
    @ObservedObject private var store = WallpaperStore.shared

    var body: some View {
        ZStack {
            if store.usesPhoto, let photo = store.photo {
                FillImage(image: photo)
                // Umbră fină sus și jos, ca ora și numele să rămână lizibile pe poze deschise.
                LinearGradient(stops: [.init(color: .black.opacity(0.28), location: 0), .init(color: .clear, location: 0.18),
                                       .init(color: .clear, location: 0.75), .init(color: .black.opacity(0.22), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                PresetGradient(preset: store.preset)
            }
        }
        .id(store.usesPhoto ? "photo\(store.photo.hashValue)" : store.preset.id)
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.35), value: store.selection)
    }
}

struct FillImage: View {
    let image: UIImage
    var body: some View {
        Color.clear.overlay(Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)).clipped()
    }
}

struct PresetGradient: View {
    let preset: WallpaperPreset

    var body: some View {
        if #available(iOS 18.0, *) {
            MeshGradient(width: 3, height: 3,
                         points: [[0, 0], [0.45, 0], [1, 0], [0, 0.4], [0.42, 0.55], [1, 0.42], [0, 1], [0.6, 1], [1, 1]],
                         colors: preset.colors)
        } else {
            LinearGradient(colors: [preset.colors[0], preset.colors[4], preset.colors[8]],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

struct WallpaperPicker: View {
    @ObservedObject private var store = WallpaperStore.shared

    var body: some View {
        GeometryReader { geo in
            ForEach(0..<store.tileCount, id: \.self) { index in
                let frame = WallpaperStore.frame(index, width: geo.size.width)
                tile(index)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    private func tile(_ index: Int) -> some View {
        let preset = store.preset(at: index)
        let selected = index > 0 && (preset.map { !store.usesPhoto && $0.id == store.preset.id } ?? store.usesPhoto)
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return VStack(spacing: 8) {
            ZStack {
                if let preset {
                    PresetGradient(preset: preset)
                } else if index == 0 {
                    Color.white.opacity(0.12)
                    Image(systemName: "photo.badge.plus").font(.system(size: 30, weight: .medium))
                } else if let photo = store.photo {
                    FillImage(image: photo)
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.2), lineWidth: 1))
            .overlay(shape.inset(by: -4).stroke(Color.accentColor, lineWidth: selected ? 3 : 0))
            Text(preset?.name ?? (index == 0 ? "Alege din Poze" : "Poza ta"))
                .font(.system(size: 14, weight: selected ? .semibold : .medium))
                .frame(height: 20)
        }
        .foregroundStyle(.white)
    }
}
