#if DEBUG
import SwiftUI

/// Doar pentru verificare (Mac Catalyst): `-desktopPreview launchpad` salvează o captură în /tmp.
/// Deschide totul prin click-uri reale pe cursor, ca să verifice și hit-testing-ul.
@MainActor
enum DesktopPreview {
    static func controller() -> UIViewController? {
        guard let state = UserDefaults.standard.string(forKey: "desktopPreview") else { return nil }
        let size = CGSize(width: 1920, height: 1080)
        let store = DesktopStore.shared
        store.externalDisplayConnected(size: size)
        if state == "phone" { return UIHostingController(rootView: PhoneControlView().environmentObject(store)) }
        Preferences.shared.set("scale", 1.0)
        run(state, store)
        let root = GeometryReader { geo in
            DesktopView()
                .environmentObject(store)
                .frame(width: size.width, height: size.height)
                .scaleEffect(min(geo.size.width / size.width, geo.size.height / size.height))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .ignoresSafeArea()
        .background(.black)
        let host = UIHostingController(rootView: root)
        Task {
            try? await Task.sleep(for: .seconds(60))
            let view: UIView = host.view
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1300 / max(view.bounds.width, 1)
            let image = UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
                view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
            }
            try? image.jpegData(compressionQuality: 0.6)?.write(to: URL(fileURLWithPath: "/tmp/\(state).jpg"))
            exit(0)
        }
        return host
    }

    private static func dock(_ id: String, _ store: DesktopStore) {
        let apps = store.dockApps
        guard let index = apps.firstIndex(where: { $0.id == id }) else { return }
        let frame = Layout.dockItemFrame(index: index, count: apps.count, screen: store.screenSize)
        store.pointer.position = CGPoint(x: frame.midX, y: frame.midY)
        store.primaryClick()
    }

    private static func run(_ state: String, _ store: DesktopStore) {
        switch state {
        case "home":
            store.goHome()
        case "wallpaper":
            store.goHome()
            store.openWallpaper()
            if let frame = store.focusedWindow?.frame {
                let tile = WallpaperStore.frame(2, width: frame.width)
                store.pointer.position = CGPoint(x: frame.minX + tile.midX, y: frame.minY + Layout.titleBarHeight + tile.midY)
                store.primaryClick()
            }
        case "lichess", "vscode":
            store.goHome()
            if let item = store.homeLayout.items.first(where: { $0.app.id == state }) {
                store.pointer.position = CGPoint(x: item.frame.midX, y: item.frame.midY)
                store.primaryClick()
            }
        case "settings", "files", "store", "widgets", "calc", "tasks":
            if let app = Catalog.app(state) { store.activate(app: app) }
        case "snap":
            if let a = Catalog.app("lichess"), let b = Catalog.app("settings") {
                store.activate(app: a)
                if let id = store.focusedID { store.snap(id, to: .left) }
                store.activate(app: b)
                if let id = store.focusedID { store.snap(id, to: .right) }
            }
            store.pointer.position = CGPoint(x: 500, y: 60)
            store.secondaryClick()
        case "search":
            store.toggleSearch()
            store.type("li")
        case "scale":
            Preferences.shared.set("scale", 1.25)
            if let app = Catalog.app("settings") { store.activate(app: app) }
            // Trage un slider din pagină, cu cursorul nostru, după ce s-a încărcat.
        case "full":
            if let app = Catalog.app("lichess") { store.activate(app: app) }
            if let id = store.focusedID { store.toggleFullscreen(id) }
        default:
            dock(state, store)
        }
    }
}
#endif
