import CryptoKit
import SwiftUI

/// Iconițele oficiale, descărcate la rulare: din App Store pentru aplicații,
/// de pe site (apple-touch-icon) pentru restul. Se păstrează pe telefon.
@MainActor
final class IconStore: ObservableObject {
    static let shared = IconStore()

    @Published private(set) var images: [String: UIImage] = [:]
    private var loading: Set<String> = []
    private let maxAge: TimeInterval = 14 * 24 * 3600

    private let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AppIcons2")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func load(_ apps: [DockApp]) {
        // Aplicațiile proprii (Poze, Notițe...) nu au iconiță de descărcat.
        var stale: [DockApp] = []
        for app in apps where !loading.contains(app.id) && (Catalog.bundleIDs[app.id] != nil || app.url != nil || app.iconURL != nil) {
            let file = file(app.id)
            if images[app.id] == nil, let data = try? Data(contentsOf: file) { images[app.id] = UIImage(data: data) }
            let saved = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            if images[app.id] == nil || Date().timeIntervalSince(saved ?? .distantPast) > maxAge { stale.append(app) }
        }
        guard !stale.isEmpty else { return }
        loading.formUnion(stale.map(\.id))
        Task {
            // App Store poate să nu răspundă din prima; iconița oficială are prioritate.
            let bundles = stale.compactMap { Catalog.bundleIDs[$0.id] }
            var artwork: [String: URL] = [:]
            for attempt in 0..<4 where artwork.isEmpty && !bundles.isEmpty {
                if attempt > 0 { try? await Task.sleep(for: .seconds(attempt * 2)) }
                artwork = await Self.appStoreArtwork(bundles)
            }
            await withTaskGroup(of: (String, Data?, Bool).self) { group in
                for app in stale {
                    let id = app.id, page = Catalog.iconPages[app.id] ?? app.url
                    let store = app.iconURL ?? Catalog.bundleIDs[id].flatMap { artwork[$0] }
                    let expectsStore = app.iconURL != nil || Catalog.bundleIDs[id] != nil
                    group.addTask {
                        if let store, let data = await Self.imageData(store) { return (id, data, true) }
                        guard let page else { return (id, nil, false) }
                        return (id, await Self.siteIcon(page), !expectsStore)
                    }
                }
                for await (id, data, isOfficial) in group {
                    loading.remove(id)
                    guard let data, let image = UIImage(data: data) else { continue }
                    // Varianta de rezervă ține doar până la următoarea pornire și nu înlocuiește una oficială.
                    guard isOfficial || images[id] == nil else { continue }
                    images[id] = image
                    if isOfficial { try? data.write(to: file(id)) }
                }
            }
        }
    }

    private func file(_ id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(name)
    }

    // MARK: Rețea

    private struct Lookup: Decodable {
        struct Entry: Decodable { let bundleId: String; let artworkUrl512: URL }
        let results: [Entry]
    }

    nonisolated private static func appStoreArtwork(_ bundles: [String]) async -> [String: URL] {
        guard !bundles.isEmpty,
              let url = URL(string: "https://itunes.apple.com/lookup?country=us&bundleId=" + bundles.joined(separator: ",")),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let lookup = try? JSONDecoder().decode(Lookup.self, from: data) else { return [:] }
        return Dictionary(lookup.results.map { ($0.bundleId, $0.artworkUrl512) }, uniquingKeysWith: { first, _ in first })
    }

    nonisolated private static func imageData(_ url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, UIImage(data: data) != nil else { return nil }
        return data
    }

    nonisolated private static func siteIcon(_ page: URL) async -> Data? {
        var request = URLRequest(url: page)
        request.setValue(WebViewPool.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        if let (data, response) = try? await URLSession.shared.data(for: request) {
            let html = String(decoding: data, as: UTF8.self)
            let tags = html.matches(of: /(?i)<link\b[^>]*>/).map { String($0.output) }
            let touch = tags.filter { $0.range(of: "apple-touch-icon", options: .caseInsensitive) != nil }
            let png = tags.filter { $0.contains("icon") && $0.contains("image/png") }
            // De obicei ultima variantă e cea mai mare.
            for tag in touch.reversed() + png {
                guard let match = tag.firstMatch(of: /(?i)href\s*=\s*["']?([^"'\s>]+)/) else { continue }
                let href = String(match.output.1).replacingOccurrences(of: "&amp;", with: "&")
                if let url = URL(string: href, relativeTo: response.url ?? page), let icon = await imageData(url.absoluteURL) {
                    return icon
                }
            }
        }
        guard let fallback = URL(string: "/apple-touch-icon.png", relativeTo: page) else { return nil }
        return await imageData(fallback.absoluteURL)
    }
}

/// Iconița unei aplicații, cu forma rotunjită din iOS.
struct AppIcon: View {
    @ObservedObject private var icons = IconStore.shared
    let app: DockApp
    let size: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        ZStack {
            if let image = icons.images[app.id] {
                Color.white
                Image(uiImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(app.color.gradient)
                Image(systemName: app.symbol)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
    }
}

extension View {
    /// Liquid Glass pe iOS 26+, material translucid pe versiunile mai vechi.
    @ViewBuilder
    func glass<S: Shape>(_ shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.clear.tint(tint ?? .white.opacity(0.1)).interactive(interactive), in: shape)
                .overlay(GlassEdge(shape: shape))
        } else {
            background(tint ?? .white.opacity(0.1), in: shape)
                .background(.ultraThinMaterial, in: shape)
                .overlay(GlassEdge(shape: shape))
        }
    }
}

/// Lumina care se prinde pe marginea sticlei.
struct GlassEdge<S: Shape>: View {
    let shape: S
    var body: some View {
        shape.stroke(LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08), .white.opacity(0.22)],
                                    startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            .allowsHitTesting(false)
    }
}
