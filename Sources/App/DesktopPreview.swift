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

    /// Click la o poziție din fereastra activă.
    private static func click(_ store: DesktopStore, _ x: CGFloat, _ y: CGFloat) {
        guard let frame = store.focusedWindow?.frame else { return }
        store.pointer.position = CGPoint(x: frame.minX + x, y: frame.minY + y)
        store.primaryClick()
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
            Preferences.shared.set("dim", 0.0)
            if let app = Catalog.app("settings") { store.activate(app: app) }
            // Click în meniul paginii, apoi trage slider-ul „Întunecare”, totul prin cursorul nostru.
            Task {
                try? await Task.sleep(for: .seconds(3))
                click(store, 82, 166)
                try? await Task.sleep(for: .seconds(1))
                guard let frame = store.focusedWindow?.frame else { return }
                store.pointer.position = CGPoint(x: frame.minX + frame.width - 285, y: frame.minY + 243)
                store.beginDrag()
                for _ in 0..<10 {
                    store.dragMoved(by: CGPoint(x: 5, y: 0))
                    try? await Task.sleep(for: .milliseconds(40))
                }
                store.endDrag()
            }
        case "asphalt":
            if let app = Catalog.app("store") { store.activate(app: app) }
            Task {
                try? await Task.sleep(for: .seconds(3))
                click(store, 300, 130)
                try? await Task.sleep(for: .seconds(0.5))
                store.type("asphalt")
                store.type("\n")
                try? await Task.sleep(for: .seconds(2.5))
                click(store, (store.focusedWindow?.frame.width ?? 0) - 80, 262)
            }
        case "dragsnap":
            if let app = Catalog.app("calc") { store.activate(app: app) }
            guard let frame = store.focusedWindow?.frame else { return }
            Task {
                try? await Task.sleep(for: .seconds(3))
                click(store, 60, 560 - 45 - 68 * 3)
                store.pointer.position = CGPoint(x: frame.midX + 60, y: frame.minY + 12)
                store.beginDrag()
                for _ in 0..<12 { store.dragMoved(by: CGPoint(x: 60, y: 12)) }
            }
        case "arrange", "arranged":
            Preferences.shared.update { $0.home = [:]; $0.dock = PrefValues().dock }
            func home(_ id: String) -> CGPoint {
                let frame = store.homeLayout.items.first { $0.app.id == id }?.frame ?? .zero
                return CGPoint(x: frame.midX, y: frame.minY + 40)
            }
            func docked(_ index: Int) -> CGPoint {
                let frame = Layout.dockItemFrame(index: index, count: store.dockApps.count, screen: store.screenSize)
                return CGPoint(x: frame.midX, y: frame.midY)
            }
            // Trage în pași mici, ca un deget.
            func drag(_ from: CGPoint, _ to: CGPoint, release: Bool = true) {
                store.pointer.position = from
                store.beginDrag()
                let step = CGPoint(x: (to.x - from.x) / 40 / store.sensitivity, y: (to.y - from.y) / 40 / store.sensitivity)
                for _ in 0..<40 { store.dragMoved(by: step) }
                if release { store.endDrag() }
            }
            let grid = store.homeLayout
            let corner = grid.frame(grid.capacity - 1)
            drag(home("lichess"), CGPoint(x: corner.midX, y: corner.midY))   // loc gol
            drag(home("figma"), docked(1))                                    // ecran -> Dock
            drag(docked(8), home("notes"))                                    // Dock -> ecran, peste alta
            drag(docked(0), docked(3))                                        // reordonare în Dock
            let order = store.homeLayout.slots.sorted { $0.value < $1.value }.map { "\($0.value):\($0.key)" }
            FileHandle.standardError.write(Data("ARR \(store.pinnedDock.map(\.id)) \(order)\n".utf8))
            if state == "arrange" { drag(home("claude"), docked(5), release: false) }
        case "full":
            if let app = Catalog.app("lichess") { store.activate(app: app) }
            if let id = store.focusedID { store.toggleFullscreen(id) }
        default:
            dock(state, store)
        }
    }
}
#endif
