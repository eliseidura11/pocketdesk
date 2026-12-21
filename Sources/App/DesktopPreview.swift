#if DEBUG
import SwiftUI

/// Doar pentru verificare în simulator: `-desktopPreview launchpad` arată desktopul pe ecranul telefonului.
/// Deschide totul prin click-uri reale pe cursor, ca să verifice și hit-testing-ul.
@MainActor
enum DesktopPreview {
    static func controller() -> UIViewController? {
        guard let state = UserDefaults.standard.string(forKey: "desktopPreview") else { return nil }
        let size = CGSize(width: 1920, height: 1080)
        let store = DesktopStore.shared
        store.externalDisplayConnected(size: size)
        run(state, store)
        let root = GeometryReader { geo in
            DesktopView()
                .environmentObject(store)
                .frame(width: size.width, height: size.height)
                .scaleEffect(min(geo.size.height / size.width, geo.size.width / size.height))
                .rotationEffect(.degrees(90))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .ignoresSafeArea()
        .background(.black)
        return UIHostingController(rootView: root)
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
        case "launchpad", "games":
            dock(state, store)
        case "photo":
            dock("photos", store)
            Task {
                try? await Task.sleep(for: .seconds(4))
                guard let frame = store.focusedWindow?.frame else { return }
                store.pointer.position = CGPoint(x: frame.minX + 260, y: frame.minY + 160)
                store.primaryClick()
            }
        case "chess":
            dock("games", store)
            if let item = store.launchpadLayout.items.first(where: { $0.app.id == "chess" }) {
                store.pointer.position = CGPoint(x: item.frame.midX, y: item.frame.midY)
                store.primaryClick()
            }
        default:
            dock(state, store)
        }
    }
}
#endif
