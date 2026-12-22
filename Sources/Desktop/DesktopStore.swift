import Combine
import SwiftUI
import WebKit

/// Poziția cursorului stă separat: se schimbă de 60 de ori pe secundă și nu vrem
/// ca toate ferestrele să se redeseneze la fiecare mișcare.
@MainActor
final class PointerState: ObservableObject {
    @Published var position = CGPoint(x: 960, y: 540)
    @Published var isPressed = false
}

/// Starea comună: telefonul o modifică (trackpad, tastatură), monitorul o desenează.
@MainActor
final class DesktopStore: ObservableObject {
    static let shared = DesktopStore()

    let pointer = PointerState()

    @Published private(set) var windows: [DesktopWindow] = []
    @Published private(set) var focusedID: UUID?
    @Published private(set) var screenSize = CGSize(width: 1920, height: 1080)
    @Published private(set) var isExternalConnected = false
    @Published var notesText = UserDefaults.standard.string(forKey: "notes") ?? "" {
        didSet { UserDefaults.standard.set(notesText, forKey: "notes") }
    }
    @Published private(set) var storeApps: [StoreApp] = []
    @Published private(set) var draggedWidget: String?
    /// Locul în care se va lipi fereastra trasă.
    @Published private(set) var snapPreview: CGRect?
    @Published private(set) var menu: DesktopMenu?
    /// nil = căutarea e închisă.
    @Published private(set) var searchText: String?
    @Published private(set) var searchIndex = 0
    @Published private(set) var toast: String?
    /// Crește când vrem ca telefonul să deschidă tastatura.
    @Published private(set) var keyboardRequests = 0

    private let prefs = Preferences.shared
    private let mouse = MouseBridge()
    private var subscriptions: Set<AnyCancellable> = []
    private var physicalSize = CGSize(width: 1920, height: 1080)

    var sensitivity: Double {
        get { prefs.values.sensitivity }
        set { prefs.update { $0.sensitivity = newValue } }
    }

    /// nil = închis; altfel, categoriile afișate.
    @Published private(set) var launchpad: [AppCategory]?
    @Published private(set) var launchpadScroll: CGFloat = 0
    @Published private(set) var pinned: [PinnedSite] = []

    let gallery = GalleryModel()
    private let gamepad = GamepadBridge()
    private static let pinnedKey = "pinnedSites"

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.pinnedKey),
           let saved = try? JSONDecoder().decode([PinnedSite].self, from: data) {
            pinned = saved
        }
        if let data = UserDefaults.standard.data(forKey: "storeApps"),
           let saved = try? JSONDecoder().decode([StoreApp].self, from: data) {
            storeApps = saved
        }
        // Setările noi se văd imediat pe monitor.
        prefs.$values.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.objectWillChange.send()
            self.webPool.applyStyle()
            self.updateScreenSize(self.physicalSize)
        }.store(in: &subscriptions)
        NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.saveSession() }
        }.store(in: &subscriptions)
        mouse.start(self)
        IconStore.shared.load(allApps)
        webPool.onPopup = { [weak self] id, url in self?.openPopup(id, url) }
        webPool.onClose = { [weak self] id in self?.close(id) }
        gamepad.target = { [weak self] in
            guard let self, let window = self.focusedWindow else { return nil }
            return self.webPool.existing(for: window.id)
        }
        gamepad.start()
    }

    var allApps: [DockApp] { Catalog.apps + storeApps.map { Catalog.app(for: $0) } + pinned.map { Catalog.app(for: $0) } }

    // MARK: - Așezarea iconițelor

    enum DropTarget: Equatable { case dock(Int), home(Int) }
    struct IconDrag: Equatable {
        let id: String
        var target: DropTarget?
    }

    /// Iconița trasă acum și locul în care ar ajunge.
    @Published private(set) var iconDrag: IconDrag?

    var draggedApp: DockApp? { iconDrag.flatMap { drag in allApps.first { $0.id == drag.id } } }

    /// Iconițele fixate în Dock; în timpul tragerii, exact cum ar rămâne după eliberare.
    var pinnedDock: [DockApp] {
        var ids = prefs.values.dock
        if let iconDrag {
            ids.removeAll { $0 == iconDrag.id }
            if case .dock(let index) = iconDrag.target { ids.insert(iconDrag.id, at: min(index, ids.count)) }
        }
        let apps = Dictionary(allApps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { apps[$0] }
    }

    /// Pictogramele fixe, plus aplicațiile deschise care nu sunt fixate.
    var dockApps: [DockApp] {
        var result = pinnedDock
        var seen = Set(result.map(\.id))
        if let iconDrag { seen.insert(iconDrag.id) }
        for window in windows where seen.insert(window.appID).inserted {
            if let app = openApps[window.appID] { result.append(app) }
        }
        return result + [Catalog.launchpad]
    }

    private var dockLimit: Int { max(4, Int((screenSize.width - 80) / (Layout.dockIcon + Layout.dockSpacing)) - 2) }

    private func homeLayout(_ apps: [DockApp], _ placed: [String: Int]) -> HomeLayout {
        HomeLayout(apps: apps, placed: placed, top: widgetLayout.bottom + 34, iconSize: prefs.values.iconSize, screen: screenSize)
    }

    var homeLayout: HomeLayout {
        let docked = Set(pinnedDock.map(\.id))
        let apps = allApps.filter { !docked.contains($0.id) }
        guard let iconDrag else { return homeLayout(apps, prefs.values.home) }
        let others = apps.filter { $0.id != iconDrag.id }
        let base = homeLayout(others, prefs.values.home)
        guard case .home(let slot) = iconDrag.target else { return base }
        return homeLayout(apps, HomeLayout.insert(iconDrag.id, at: slot, into: base.slots, capacity: base.capacity))
    }

    private func dropTarget(for id: String, at p: CGPoint) -> DropTarget? {
        let others = prefs.values.dock.filter { $0 != id }
        let running = dockApps.count - pinnedDock.count
        let dock = Layout.dockFrame(count: others.count + 1 + running, screen: screenSize)
        if dock.insetBy(dx: -30, dy: -22).contains(p) {
            guard others.count < dockLimit else { return nil }
            let step = Layout.dockIcon + Layout.dockSpacing
            let index = Int(((p.x - dock.minX - Layout.dockPadding + Layout.dockSpacing / 2) / step).rounded(.down))
            return .dock(min(max(index, 0), others.count))
        }
        return homeLayout([], [:]).slot(at: p).map { .home($0) }
    }

    private func finishIconDrag() {
        guard let drag = iconDrag else { return }
        let dock = pinnedDock.map(\.id), slots = homeLayout.slots
        iconDrag = nil
        guard let target = drag.target else {
            let bar = Layout.dockFrame(count: dockApps.count, screen: screenSize).insetBy(dx: -30, dy: -22)
            if bar.contains(cursor) { notify("Dock-ul e plin. Scoate întâi o iconiță.") }
            return
        }
        prefs.update {
            $0.dock = dock
            if case .home = target { $0.home = slots } else { $0.home[drag.id] = nil }
        }
    }

    private func setDocked(_ id: String, _ docked: Bool) {
        guard !docked || prefs.values.dock.count < dockLimit else { return notify("Dock-ul e plin. Scoate întâi o iconiță.") }
        prefs.update {
            $0.dock.removeAll { $0 == id }
            if docked {
                $0.dock.append(id)
                $0.home[id] = nil
            }
        }
    }

    private func resetIcons() {
        prefs.update {
            $0.home = [:]
            $0.dock = PrefValues().dock
        }
    }

    var widgetLayout: WidgetLayout { WidgetLayout(ids: prefs.values.widgets, screen: screenSize) }

    func toggleWidget(_ id: String) {
        prefs.update { values in
            if values.widgets.contains(id) { values.widgets.removeAll { $0 == id } } else { values.widgets.append(id) }
        }
    }

    func addStoreApp(_ app: StoreApp) {
        guard !storeApps.contains(where: { $0.id == app.id }) else { return }
        storeApps.append(app)
        saveStoreApps()
        notify("\(app.name) e pe ecranul principal")
    }

    func removeStoreApp(_ id: Int) {
        storeApps.removeAll { $0.id == id }
        saveStoreApps()
    }

    private func saveStoreApps() {
        IconStore.shared.load(allApps)
        if let data = try? JSONEncoder().encode(storeApps) { UserDefaults.standard.set(data, forKey: "storeApps") }
    }

    func isMuted(_ id: UUID) -> Bool { webPool.mutedIDs.contains(id) }
    func toggleMute(_ id: UUID) { webPool.setMuted(id, !isMuted(id)) }

    func notify(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(3))
            if toast == text { toast = nil }
        }
    }

    /// Ca gestul Acasă din iOS: ascunde tot și arată ecranul principal.
    func goHome() {
        launchpad = nil
        menu = nil
        searchText = nil
        for id in windows.filter(\.isFullscreen).map(\.id) { toggleFullscreen(id) }
        for window in windows { mutate(window.id) { $0.isMinimized = true } }
        focusedID = nil
    }

    func openWallpaper() {
        if let app = Catalog.app("wallpaper") { activate(app: app) }
    }

    private var openApps: [String: DockApp] = [:]
    private var browserApp: DockApp { Catalog.apps[0] }

    var launchpadLayout: LaunchpadLayout {
        LaunchpadLayout(apps: allApps, categories: launchpad ?? [], screen: screenSize)
    }

    private let webPool = WebViewPool()
    private var titleObservers: [UUID: NSKeyValueObservation] = [:]
    private var nextZ = 1

    private enum DragMode {
        case none
        case move(UUID)
        case resize(UUID)
        case web(UUID)
        case widget(String)
        case icon(String)
    }
    private var drag: DragMode = .none
    private var dragDistance: CGFloat = 0
    private var lastHover = Date.distantPast

    private var scrollSpeed: CGFloat { prefs.values.scrollSpeed * (prefs.values.naturalScroll ? 1 : -1) }

    private var cursor: CGPoint {
        get { pointer.position }
        set { pointer.position = newValue }
    }

    // MARK: - Monitor

    func externalDisplayConnected(size: CGSize) {
        isExternalConnected = true
        updateScreenSize(size)
        cursor = CGPoint(x: screenSize.width / 2, y: screenSize.height / 2)
        guard windows.isEmpty else { return }
        if prefs.values.restore, restoreSession() { return }
        if !UserDefaults.standard.bool(forKey: "welcomed"), let help = Catalog.app("about") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            open(app: help)
        }
    }

    func externalDisplayDisconnected() {
        isExternalConnected = false
        saveSession()
    }

    /// Primește mărimea reală a monitorului; desktopul lucrează la mărimea împărțită la scară.
    func updateScreenSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        physicalSize = size
        let scaled = CGSize(width: size.width / prefs.values.scale, height: size.height / prefs.values.scale)
        guard scaled != screenSize else { return }
        screenSize = scaled
        clampCursor()
        let area = Layout.workArea(screen: scaled, dockCount: 1)
        for index in windows.indices {
            if windows[index].isFullscreen {
                windows[index].frame = fullscreenFrame
                continue
            }
            // Nicio fereastră nu rămâne în afara ecranului micșorat.
            var frame = windows[index].frame
            frame.size.width = min(frame.width, area.width)
            frame.size.height = min(frame.height, area.height)
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
            windows[index].frame = frame
        }
    }

    // MARK: - Sesiunea

    private struct SavedWindow: Codable {
        let appID: String
        let url: URL?
        let frame: CGRect
        let isMinimized: Bool
    }

    private func saveSession() {
        let saved = windows.sorted { $0.z < $1.z }.compactMap { window -> SavedWindow? in
            guard window.appID != "popup", !window.appID.hasPrefix("file:") else { return nil }
            let url = window.kind == .web ? webPool.existing(for: window.id)?.url : nil
            return SavedWindow(appID: window.appID, url: url, frame: window.windowedFrame ?? window.frame, isMinimized: window.isMinimized)
        }
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: "session") }
    }

    private func restoreSession() -> Bool {
        guard let data = UserDefaults.standard.data(forKey: "session"),
              let saved = try? JSONDecoder().decode([SavedWindow].self, from: data) else { return false }
        for item in saved.prefix(8) {
            guard let app = allApps.first(where: { $0.id == item.appID }) else { continue }
            let id = UUID()
            open(app: app, url: item.url, id: id)
            mutate(id) {
                $0.frame = item.frame.intersection(CGRect(origin: .zero, size: screenSize)).width > 200 ? item.frame : $0.frame
                $0.isMinimized = item.isMinimized
            }
        }
        focusTopVisible()
        return !windows.isEmpty
    }

    // MARK: - Interogări pentru UI

    var focusedWindow: DesktopWindow? {
        windows.first { $0.id == focusedID && !$0.isMinimized }
    }

    func isRunning(_ appID: String) -> Bool {
        windows.contains { $0.appID == appID }
    }

    func webView(for id: UUID) -> WKWebView? {
        webPool.existing(for: id)
    }

    // MARK: - Cursor și click

    func moveCursor(by delta: CGPoint) {
        let factor = CGFloat(sensitivity)
        cursor = clamped(CGPoint(x: cursor.x + delta.x * factor, y: cursor.y + delta.y * factor))
        if case .none = drag { hover() }
    }

    /// Anunță pagina de sub cursor că mouse-ul s-a mișcat (meniuri la hover, desen etc.).
    private func hover() {
        guard launchpad == nil, menu == nil, searchText == nil, Date().timeIntervalSince(lastHover) > 0.04,
              let window = topWindow(at: cursor), let web = webPool.existing(for: window.id),
              let point = contentPoint(in: window) else { return }
        lastHover = Date()
        WebInput.pointer(.move, on: web, at: point, viewSize: window.contentSize)
    }

    /// Cursorul în coordonatele conținutului ferestrei; nil pe bara de titlu.
    private func contentPoint(in window: DesktopWindow) -> CGPoint? {
        let y = cursor.y - window.frame.minY - Layout.titleBarHeight
        return y >= 0 ? CGPoint(x: cursor.x - window.frame.minX, y: y) : nil
    }

    var isFullscreen: Bool { focusedWindow?.isFullscreen == true }

    /// Joc pe tot ecranul: tastele merg direct la joc, cu apăsare și ridicare.
    var wantsRawKeys: Bool {
        guard let window = focusedWindow, window.isFullscreen, menu == nil, searchText == nil else { return false }
        return openApps[window.appID]?.category == .games
    }

    func primaryClick() {
        let p = cursor

        if let open = menu {
            menu = nil
            if let index = open.items.indices.first(where: { open.rowFrame($0).contains(p) }) { open.items[index].action() }
            return
        }
        if searchText != nil {
            let results = searchResults
            let frame = SearchLayout.frame(results: results.count, screen: screenSize)
            if let index = results.indices.first(where: { SearchLayout.rowFrame($0, in: frame).contains(p) }) {
                searchText = nil
                results[index].action()
            } else if !frame.contains(p) {
                searchText = nil
            }
            return
        }

        if !isFullscreen {
        for (index, app) in dockApps.enumerated()
        where Layout.dockItemFrame(index: index, count: dockApps.count, screen: screenSize).contains(p) {
            activate(app: app)
            return
        }
        }

        if launchpad != nil {
            let content = CGPoint(x: p.x, y: p.y + launchpadScroll)
            let hit = p.y >= Layout.menuBarHeight ? launchpadLayout.items.first { $0.frame.contains(content) } : nil
            launchpad = nil
            if let hit { activate(app: hit.app) }
            return
        }

        if p.y < Layout.menuBarHeight, !isFullscreen {
            if p.x > screenSize.width - 56 {
                toggleSearch()
            } else if p.x > screenSize.width - 230, let settings = Catalog.app("settings") {
                activate(app: settings)
            }
            return
        }

        guard let window = topWindow(at: p) else {
            focusedID = nil
            if let item = homeLayout.items.first(where: { $0.frame.contains(p) }) {
                activate(app: item.app)
            } else if let widget = widgetLayout.items.first(where: { $0.frame.contains(p) }) {
                let target = ["photo": "photos", "notes": "notes", "weather": "widgets", "battery": "settings", "system": "tasks"][widget.id]
                if let app = target.flatMap({ Catalog.app($0) }) { activate(app: app) }
            }
            return
        }
        focus(window.id)

        let local = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        if local.y < Layout.titleBarHeight {
            switch trafficLight(at: local) {
            case 0: close(window.id)
            case 1: minimize(window.id)
            case 2: toggleMaximize(window.id)
            default: break
            }
            return
        }

        let point = CGPoint(x: local.x, y: local.y - Layout.titleBarHeight)
        switch window.kind {
        case .web, .system:
            if let web = webPool.existing(for: window.id) {
                WebInput.click(web, at: point, viewSize: window.contentSize)
            }
        case .photos:
            gallery.click(at: point, size: window.contentSize)
        case .remotePC:
            UIApplication.shared.open(RemotePCContent.moonlight)
        case .wallpaper:
            WallpaperStore.shared.click(at: point, width: window.contentSize.width)
        case .notes, .about, .launchpad, .storeApp:
            break
        }
    }

    // MARK: - Click dreapta

    func showMenu(_ items: [MenuItem]) {
        menu = DesktopMenu(items: items, at: cursor, screen: screenSize)
    }

    func secondaryClick() {
        let p = cursor
        menu = nil
        searchText = nil
        guard launchpad == nil else { return }

        if !isFullscreen, let index = dockApps.indices.first(where: {
            Layout.dockItemFrame(index: $0, count: dockApps.count, screen: screenSize).contains(p)
        }) {
            let app = dockApps[index]
            let open = windows.filter { $0.appID == app.id }
            var items = [MenuItem(title: "Deschide", symbol: "arrow.up.forward.app") { self.activate(app: app) }]
            if app.kind == .web { items.append(MenuItem(title: "Fereastră nouă", symbol: "plus.square.on.square") { self.open(app: app) }) }
            if allApps.contains(where: { $0.id == app.id }) {
                let docked = prefs.values.dock.contains(app.id)
                items.append(MenuItem(title: docked ? "Scoate din Dock" : "Păstrează în Dock", symbol: docked ? "minus.circle" : "dock.rectangle") {
                    self.setDocked(app.id, !docked)
                })
            }
            if !open.isEmpty {
                items.append(MenuItem(title: "Închide", symbol: "xmark", isDestructive: true) { open.forEach { self.close($0.id) } })
            }
            return showMenu(items)
        }

        guard let window = topWindow(at: p) else { return showHomeMenu(at: p) }
        focus(window.id)
        guard let point = contentPoint(in: window), let web = webPool.existing(for: window.id), window.kind == .web else {
            return showWindowMenu(window)
        }
        WebInput.secondaryClick(web, at: point, viewSize: window.contentSize) { info in
            guard info["handled"] as? Bool != true else { return }
            self.showPageMenu(web, info)
        }
    }

    private func showHomeMenu(at p: CGPoint) {
        if let item = homeLayout.items.first(where: { $0.frame.contains(p) }) {
            var items = [MenuItem(title: "Deschide", symbol: "arrow.up.forward.app") { self.activate(app: item.app) },
                         MenuItem(title: "Adaugă în Dock", symbol: "dock.rectangle") { self.setDocked(item.app.id, true) }]
            if let app = storeApps.first(where: { "store:\($0.id)" == item.app.id }) {
                items.append(MenuItem(title: "Elimină de pe ecran", symbol: "minus.circle", isDestructive: true) { self.removeStoreApp(app.id) })
            } else if let site = pinned.first(where: { $0.id == item.app.id }) {
                items.append(MenuItem(title: "Elimină de pe ecran", symbol: "minus.circle", isDestructive: true) { self.unpin(site) })
            }
            return showMenu(items)
        }
        if let widget = widgetLayout.items.first(where: { $0.frame.contains(p) }) {
            return showMenu([
                MenuItem(title: "Alege widget-uri", symbol: "square.grid.2x2") { self.openSystem("widgets") },
                MenuItem(title: "Elimină widget-ul", symbol: "minus.circle", isDestructive: true) { self.toggleWidget(widget.id) },
            ])
        }
        showMenu([
            MenuItem(title: "Schimbă fundalul", symbol: "photo.artframe") { self.openSystem("wallpaper") },
            MenuItem(title: "Adaugă widget-uri", symbol: "square.grid.2x2") { self.openSystem("widgets") },
            MenuItem(title: "Adaugă aplicații", symbol: "plus.app") { self.openSystem("store") },
            MenuItem(title: "Aranjează iconițele automat", symbol: "square.grid.3x3") { self.resetIcons() },
            MenuItem(title: "Setări", symbol: "gearshape") { self.openSystem("settings") },
        ])
    }

    private func openSystem(_ id: String) {
        if let app = Catalog.app(id) { activate(app: app) }
    }

    private func showWindowMenu(_ window: DesktopWindow) {
        let id = window.id
        var items = [
            MenuItem(title: "Jumătatea stângă", symbol: "rectangle.lefthalf.filled") { self.snap(id, to: .left) },
            MenuItem(title: "Jumătatea dreaptă", symbol: "rectangle.righthalf.filled") { self.snap(id, to: .right) },
            MenuItem(title: window.restoreFrame == nil ? "Mărește" : "Mărime normală", symbol: "rectangle.fill") { self.toggleMaximize(id) },
            MenuItem(title: window.isFullscreen ? "Ieși din ecran complet" : "Ecran complet", symbol: "arrow.up.left.and.arrow.down.right") { self.toggleFullscreen(id) },
        ]
        if window.kind == .web {
            let muted = isMuted(id)
            items.append(MenuItem(title: muted ? "Pornește sunetul" : "Oprește sunetul", symbol: muted ? "speaker.wave.2" : "speaker.slash") { self.toggleMute(id) })
        }
        items.append(MenuItem(title: "Închide", symbol: "xmark", isDestructive: true) { self.close(id) })
        showMenu(items)
    }

    private func showPageMenu(_ web: WKWebView, _ info: [String: Any]) {
        var items: [MenuItem] = []
        if let link = (info["link"] as? String).flatMap(URL.init(string:)), link.scheme == "https" || link.scheme == "http" {
            items.append(MenuItem(title: "Deschide în fereastră nouă", symbol: "plus.square.on.square") { self.open(app: self.browserApp, url: link) })
            items.append(MenuItem(title: "Copiază linkul", symbol: "link") { UIPasteboard.general.url = link })
        }
        if let image = (info["image"] as? String).flatMap(URL.init(string:)), image.scheme == "https" || image.scheme == "http" {
            items.append(MenuItem(title: "Salvează imaginea", symbol: "square.and.arrow.down") {
                web.startDownload(using: URLRequest(url: image)) { $0.delegate = self.webPool }
            })
        }
        if let text = info["text"] as? String, !text.isEmpty {
            items.append(MenuItem(title: "Copiază", symbol: "doc.on.doc") { UIPasteboard.general.string = text })
        }
        if web.canGoBack { items.append(MenuItem(title: "Înapoi", symbol: "chevron.left") { web.goBack() }) }
        items.append(MenuItem(title: "Lipește", symbol: "doc.on.clipboard") {
            if let text = UIPasteboard.general.string { WebInput.insert(text, into: web) }
        })
        items.append(MenuItem(title: "Reîncarcă", symbol: "arrow.clockwise") { web.reload() })
        showMenu(items)
    }

    // MARK: - Căutare

    func toggleSearch() {
        menu = nil
        launchpad = nil
        searchIndex = 0
        searchText = searchText == nil ? "" : nil
        if searchText != nil { keyboardRequests += 1 }
    }

    var searchResults: [SearchResult] {
        guard let text = searchText?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return [] }
        let matches = allApps.filter { $0.name.localizedStandardContains(text) }
            .sorted { a, b in
                let first = a.name.lowercased().hasPrefix(text.lowercased()), second = b.name.lowercased().hasPrefix(text.lowercased())
                return first && !second
            }
        var results = matches.prefix(5).map { app in
            SearchResult(id: app.id, title: app.name, subtitle: "Aplicație", app: app) { self.activate(app: app) }
        }
        if let url = URL.fromUserInput(text) {
            let isSearch = url.host() == "www.google.com" && url.path() == "/search"
            results.append(SearchResult(id: "web", title: text, subtitle: isSearch ? "Caută pe Google" : "Deschide site-ul", app: nil) {
                self.open(app: self.browserApp, url: url)
            })
        }
        return results
    }

    private func editSearch(_ change: (inout String) -> Void) {
        guard var text = searchText else { return }
        change(&text)
        searchText = text
        searchIndex = 0
    }

    // MARK: - Drag (ține apăsat pe trackpad și trage)

    func beginDrag() {
        pointer.isPressed = true
        dragDistance = 0
        drag = .none
        let p = cursor
        guard menu == nil, searchText == nil else { return }
        if !isFullscreen, let index = dockApps.indices.first(where: {
            Layout.dockItemFrame(index: $0, count: dockApps.count, screen: screenSize).contains(p)
        }) {
            let id = dockApps[index].id
            if allApps.contains(where: { $0.id == id }) { drag = .icon(id) }
            return
        }
        if launchpad != nil {
            let content = CGPoint(x: p.x, y: p.y + launchpadScroll)
            if let item = launchpadLayout.items.first(where: { $0.frame.contains(content) }) { drag = .icon(item.app.id) }
            return
        }
        guard p.y >= Layout.menuBarHeight || isFullscreen else { return }
        guard let window = topWindow(at: p) else {
            if let widget = widgetLayout.items.first(where: { $0.frame.contains(p) }) { drag = .widget(widget.id) }
            if let item = homeLayout.items.first(where: { $0.frame.contains(p) }) { drag = .icon(item.app.id) }
            return
        }
        focus(window.id)
        let local = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        if !window.isFullscreen, local.x > window.frame.width - Layout.resizeHandle,
           local.y > window.frame.height - Layout.resizeHandle {
            drag = .resize(window.id)
        } else if local.y < Layout.titleBarHeight {
            drag = .move(window.id)
        } else if let web = webPool.existing(for: window.id), let point = contentPoint(in: window) {
            drag = .web(window.id)
            WebInput.pointer(.down, on: web, at: point, viewSize: window.contentSize)
        }
    }

    func dragMoved(by delta: CGPoint) {
        let old = cursor
        moveCursor(by: delta)
        let d = CGPoint(x: cursor.x - old.x, y: cursor.y - old.y)
        dragDistance += hypot(d.x, d.y)

        switch drag {
        case .move(let id):
            guard dragDistance > 4 else { return }
            mutate(id) { w in
                if let old = w.restoreFrame {
                    // O fereastră lipită revine la mărimea ei, sub cursor.
                    let ratio = (cursor.x - w.frame.minX) / max(w.frame.width, 1)
                    w.frame = CGRect(x: cursor.x - old.width * ratio, y: w.frame.minY, width: old.width, height: old.height)
                    w.restoreFrame = nil
                }
                w.frame.origin.x += d.x
                w.frame.origin.y = max(Layout.menuBarHeight, w.frame.origin.y + d.y)
            }
            let zone = prefs.values.snap ? snapZone(at: cursor).map(snapFrame) : nil
            if zone != snapPreview { snapPreview = zone }
        case .resize(let id):
            mutate(id) { w in
                w.frame.size.width = max(Layout.minWindowSize.width, w.frame.width + d.x)
                w.frame.size.height = max(Layout.minWindowSize.height, w.frame.height + d.y)
                w.restoreFrame = nil
            }
        case .web(let id):
            webDrag(.move, id)
        case .icon(let id):
            guard dragDistance > 6 else { return }
            // Trasă din bibliotecă, iconița ajunge pe ecranul principal.
            launchpad = nil
            let next = IconDrag(id: id, target: dropTarget(for: id, at: cursor))
            if next != iconDrag { iconDrag = next }
        case .widget(let id):
            guard dragDistance > 6 else { return }
            draggedWidget = id
            if let over = widgetLayout.items.first(where: { $0.frame.contains(cursor) })?.id, over != id {
                prefs.update { values in
                    guard let from = values.widgets.firstIndex(of: id), let to = values.widgets.firstIndex(of: over) else { return }
                    values.widgets.remove(at: from)
                    values.widgets.insert(id, at: to)
                }
            }
        case .none:
            break
        }
    }

    private func webDrag(_ phase: WebInput.Phase, _ id: UUID) {
        guard let window = windows.first(where: { $0.id == id }), let web = webPool.existing(for: id) else { return }
        let point = CGPoint(x: cursor.x - window.frame.minX,
                            y: cursor.y - window.frame.minY - Layout.titleBarHeight)
        WebInput.pointer(phase, on: web, at: point, viewSize: window.contentSize)
    }

    func endDrag() {
        switch drag {
        case .web(let id):
            webDrag(.up, id)
        case .move(let id):
            if let frame = snapPreview {
                mutate(id) {
                    $0.restoreFrame = $0.frame
                    $0.frame = frame
                }
            }
        case .icon:
            finishIconDrag()
        case .none, .resize, .widget:
            break
        }
        drag = .none
        snapPreview = nil
        draggedWidget = nil
        pointer.isPressed = false
        // Ținut apăsat fără să miști = click obișnuit.
        if dragDistance < 6 { primaryClick() }
    }

    // MARK: - Lipirea ferestrelor

    enum SnapZone { case left, right, full, topLeft, topRight, bottomLeft, bottomRight }

    private func snapZone(at p: CGPoint) -> SnapZone? {
        let edge: CGFloat = 6, corner = screenSize.height * 0.2
        if p.x <= edge { return p.y < corner ? .topLeft : p.y > screenSize.height - corner ? .bottomLeft : .left }
        if p.x >= screenSize.width - edge - 1 { return p.y < corner ? .topRight : p.y > screenSize.height - corner ? .bottomRight : .right }
        return p.y <= edge ? .full : nil
    }

    private func snapFrame(_ zone: SnapZone) -> CGRect {
        let area = Layout.workArea(screen: screenSize, dockCount: 1), gap: CGFloat = 8
        let half = CGSize(width: (area.width - gap) / 2, height: (area.height - gap) / 2)
        let right = area.minX + half.width + gap, low = area.minY + half.height + gap
        switch zone {
        case .full: return area
        case .left: return CGRect(x: area.minX, y: area.minY, width: half.width, height: area.height)
        case .right: return CGRect(x: right, y: area.minY, width: half.width, height: area.height)
        case .topLeft: return CGRect(origin: area.origin, size: half)
        case .topRight: return CGRect(origin: CGPoint(x: right, y: area.minY), size: half)
        case .bottomLeft: return CGRect(origin: CGPoint(x: area.minX, y: low), size: half)
        case .bottomRight: return CGRect(origin: CGPoint(x: right, y: low), size: half)
        }
    }

    func snap(_ id: UUID, to zone: SnapZone) {
        if windows.first(where: { $0.id == id })?.isFullscreen == true { toggleFullscreen(id) }
        let frame = snapFrame(zone)
        mutate(id) {
            if $0.restoreFrame == nil { $0.restoreFrame = $0.frame }
            $0.frame = frame
        }
    }

    // Bara de titlu rămâne deasupra marginii de sus a ecranului.
    private var fullscreenFrame: CGRect {
        CGRect(x: 0, y: -Layout.titleBarHeight, width: screenSize.width, height: screenSize.height + Layout.titleBarHeight)
    }

    func toggleFullscreen(_ id: UUID) {
        let full = fullscreenFrame
        mutate(id) {
            if let old = $0.windowedFrame {
                $0.frame = old
                $0.windowedFrame = nil
            } else {
                $0.windowedFrame = $0.frame
                $0.frame = full
                $0.isMinimized = false
            }
        }
        focus(id)
        if isFullscreen { notify("Ieși cu ⌃⌥F sau cu butonul Acasă de pe telefon") }
    }

    func reveal(_ id: UUID) {
        launchpad = nil
        mutate(id) { $0.isMinimized = false }
        focus(id)
    }

    /// Scurtăturile PocketDesk. Întoarce true dacă tasta a fost folosită.
    private func handleShortcut(_ key: KeyStroke) -> Bool {
        if key.option, !key.control, !key.command, key.name == "Tab" {
            // Cea mai veche fereastră vine în față, deci Tab repetat trece prin toate.
            if let next = windows.filter({ $0.id != focusedID }).min(by: { $0.z < $1.z }) { reveal(next.id) }
            return true
        }
        guard key.control, key.option else { return false }
        let id = focusedWindow?.id
        switch key.code {
        case "Space": toggleSearch()
        case "KeyH": goHome()
        case "ArrowLeft": if let id { snap(id, to: .left) }
        case "ArrowRight": if let id { snap(id, to: .right) }
        case "ArrowUp": if let id { snap(id, to: .full) }
        case "ArrowDown": if let id { minimize(id) }
        case "KeyF": if let id { toggleFullscreen(id) }
        case "KeyW": if let id { close(id) }
        default: return false
        }
        return true
    }

    // MARK: - Scroll (două degete)

    func scroll(by translation: CGPoint) {
        menu = nil
        if launchpad != nil {
            let limit = max(0, launchpadLayout.contentHeight - Layout.dockFrame(count: 1, screen: screenSize).minY)
            launchpadScroll = min(max(0, launchpadScroll - translation.y * scrollSpeed), limit)
            return
        }
        if let window = topWindow(at: cursor), window.kind == .photos {
            gallery.scroll(by: -translation.y * scrollSpeed * 1.5, size: window.contentSize)
            return
        }
        guard let window = topWindow(at: cursor),
              let web = webPool.existing(for: window.id) else { return }
        let local = CGPoint(x: cursor.x - window.frame.minX,
                            y: cursor.y - window.frame.minY - Layout.titleBarHeight)
        // Scroll "natural": conținutul urmează degetele.
        let delta = CGPoint(x: -translation.x * scrollSpeed, y: -translation.y * scrollSpeed)
        WebInput.scroll(web, at: local, by: delta, viewSize: window.contentSize)
    }

    // MARK: - Tastatură

    func type(_ text: String) {
        if searchText != nil {
            if text == "\n" {
                let results = searchResults, index = searchIndex
                searchText = nil
                if results.indices.contains(index) { results[index].action() }
            } else {
                editSearch { $0 += text }
            }
            return
        }
        guard let window = focusedWindow else { return }
        switch window.kind {
        case .web, .system:
            guard let web = webPool.existing(for: window.id) else { return }
            if text == "\n" {
                WebInput.pressEnter(web)
            } else {
                WebInput.insert(text, into: web)
            }
        case .notes:
            notesText += text
        case .about, .photos, .remotePC, .wallpaper, .launchpad, .storeApp:
            break
        }
    }

    func backspace() {
        if searchText != nil { return editSearch { _ = $0.popLast() } }
        guard let window = focusedWindow else { return }
        switch window.kind {
        case .web, .system:
            if let web = webPool.existing(for: window.id) { WebInput.backspace(web) }
        case .notes:
            if !notesText.isEmpty { notesText.removeLast() }
        case .about, .photos, .remotePC, .wallpaper, .launchpad, .storeApp:
            break
        }
    }

    /// Săgeți, Esc și Tab de la o tastatură fizică.
    func press(_ key: KeyStroke, down: Bool) {
        if down, handleShortcut(key) { return }
        if menu != nil {
            if down, key.name == "Escape" { menu = nil }
            return
        }
        if searchText != nil {
            guard down else { return }
            switch key.name {
            case "Escape": searchText = nil
            case "ArrowDown": searchIndex = min(searchIndex + 1, max(0, searchResults.count - 1))
            case "ArrowUp": searchIndex = max(0, searchIndex - 1)
            default: break
            }
            return
        }
        if launchpad != nil {
            if down, key.name == "Escape" { launchpad = nil }
            return
        }
        guard let window = focusedWindow else { return }
        if window.kind == .photos {
            guard down else { return }
            switch key.name {
            case "ArrowLeft": gallery.step(-1)
            case "ArrowRight": gallery.step(1)
            case "Escape": gallery.select(nil)
            default: break
            }
        } else if key.command, key.name.lowercased() == "v" {
            if down, let text = UIPasteboard.general.string { paste(text, in: window) }
        } else if let web = webPool.existing(for: window.id) {
            WebInput.key(key, down: down, on: web)
        }
    }

    private func paste(_ text: String, in window: DesktopWindow) {
        if window.kind == .notes {
            notesText += text
        } else if let web = webPool.existing(for: window.id) {
            WebInput.insert(text, into: web)
        }
    }

    // MARK: - Launchpad

    func toggleLaunchpad(_ categories: [AppCategory] = AppCategory.allCases) {
        launchpadScroll = 0
        launchpad = launchpad == categories ? nil : categories
    }

    /// Adaugă pagina curentă în Launchpad sau o scoate, dacă e deja acolo.
    func togglePin() {
        guard let window = focusedWindow, let web = webPool.existing(for: window.id), let url = web.url,
              url.scheme == "https" || url.scheme == "http" else { return }
        if pinned.contains(where: { $0.url == url }) {
            pinned.removeAll { $0.url == url }
        } else {
            let title = web.title ?? ""
            pinned.append(PinnedSite(name: title.isEmpty ? (url.host() ?? "Pagină") : title, url: url))
        }
        savePinned()
        notify(pinned.contains { $0.url == url } ? "Adăugat pe ecranul principal" : "Scos de pe ecranul principal")
    }

    private func unpin(_ site: PinnedSite) {
        pinned.removeAll { $0.id == site.id }
        savePinned()
    }

    private func savePinned() {
        IconStore.shared.load(allApps)
        if let data = try? JSONEncoder().encode(pinned) {
            UserDefaults.standard.set(data, forKey: Self.pinnedKey)
        }
    }

    // MARK: - Navigare din telefon

    func openAddress(_ raw: String) {
        guard let url = URL.fromUserInput(raw) else { return }
        if let window = focusedWindow, window.kind == .web, let web = webPool.existing(for: window.id) {
            web.load(URLRequest(url: url))
        } else {
            open(app: browserApp, url: url)
        }
    }

    func newBrowserWindow() {
        open(app: browserApp)
    }

    func goBack() {
        guard let window = focusedWindow, let web = webPool.existing(for: window.id), web.canGoBack else { return }
        web.goBack()
    }

    func reload() {
        guard let window = focusedWindow, let web = webPool.existing(for: window.id) else { return }
        web.reload()
    }

    // MARK: - Ferestre

    func activate(app: DockApp) {
        if app.kind == .launchpad {
            toggleLaunchpad()
            return
        }
        launchpad = nil
        if app.kind == .storeApp {
            if let url = app.url { UIApplication.shared.open(url) }
            return
        }
        if let existing = windows.last(where: { $0.appID == app.id }) {
            reveal(existing.id)
        } else {
            open(app: app)
        }
    }

    /// Deschide un fișier pe care îl știe WebKit: PDF, imagini, video, documente Office.
    func openFile(_ url: URL) {
        let known: Set<String> = ["pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "svg", "txt", "md", "csv", "json", "html", "htm",
                                  "mp4", "mov", "m4v", "mp3", "m4a", "wav", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "pages", "numbers", "key"]
        guard known.contains(url.pathExtension.lowercased()) else { return notify("Nu știu să deschid acest fișier. Folosește Trimite.") }
        open(app: DockApp(id: "file:" + url.lastPathComponent, name: url.lastPathComponent, symbol: "doc.fill",
                          color: Catalog.hex(0x2E9BF0), url: nil, kind: .web), url: url)
    }

    /// Fereastra unui pop-up; pagina ei e creată deja de WebKit.
    private func openPopup(_ id: UUID, _ url: URL?) {
        open(app: DockApp(id: "popup", name: url?.host() ?? "Fereastră nouă", symbol: "macwindow", color: Catalog.hex(0x6B7280),
                          url: nil, kind: .web), id: id)
    }

    func open(app: DockApp, url: URL? = nil, id: UUID = UUID()) {
        let area = Layout.workArea(screen: screenSize, dockCount: dockApps.count)
        let size: CGSize
        switch app.kind {
        case .system:
            size = app.id == "calc" ? CGSize(width: 380, height: min(560, area.height))
                : CGSize(width: min(980, area.width * 0.8), height: min(680, area.height * 0.88))
        case .web, .photos, .launchpad, .storeApp:
            size = CGSize(width: min(1180, area.width * 0.72), height: min(800, area.height * 0.88))
        case .wallpaper:
            size = CGSize(width: min(780, area.width * 0.8), height: min(520, area.height * 0.85))
        case .about:
            size = CGSize(width: min(660, area.width * 0.7), height: min(600, area.height * 0.9))
        case .notes, .remotePC:
            size = CGSize(width: min(560, area.width * 0.6), height: min(440, area.height * 0.8))
        }
        let cascade = CGFloat(windows.count % 6) * 28
        let x = min(max(area.minX, area.midX - size.width / 2 - 60 + cascade), area.maxX - size.width)
        let y = min(area.minY + 16 + cascade, area.maxY - size.height)

        nextZ += 1
        openApps[app.id] = app
        let window = DesktopWindow(id: id,
                                   appID: app.id,
                                   title: app.name,
                                   kind: app.kind,
                                   frame: CGRect(x: max(x, area.minX), y: max(y, area.minY), width: size.width, height: size.height),
                                   z: nextZ)
        windows.append(window)
        focusedID = window.id
        if app.kind == .photos { gallery.start() }
        if app.kind == .system { webPool.systemView(for: id, page: app.id) }

        if app.kind == .web {
            let web = webPool.webView(for: id)
            titleObservers[id] = web.observe(\.title, options: [.new]) { [weak self] web, _ in
                let title = web.title ?? ""
                Task { @MainActor in self?.setTitle(title, for: id) }
            }
            if let target = url ?? app.url {
                // Un fișier local primește acces doar la el însuși.
                if target.isFileURL { web.loadFileURL(target, allowingReadAccessTo: target) } else { web.load(URLRequest(url: target)) }
            }
        }
    }

    func close(_ id: UUID) {
        if windows.first(where: { $0.id == id })?.kind == .photos { gallery.stop() }
        windows.removeAll { $0.id == id }
        titleObservers[id] = nil
        webPool.remove(id)
        if focusedID == id { focusTopVisible() }
    }

    func minimize(_ id: UUID) {
        mutate(id) { $0.isMinimized = true }
        if focusedID == id { focusTopVisible() }
    }

    func toggleMaximize(_ id: UUID) {
        let area = Layout.workArea(screen: screenSize, dockCount: dockApps.count)
        if windows.first(where: { $0.id == id })?.isFullscreen == true { return toggleFullscreen(id) }
        mutate(id) { w in
            if let restore = w.restoreFrame {
                w.frame = restore
                w.restoreFrame = nil
            } else {
                w.restoreFrame = w.frame
                w.frame = area
            }
        }
    }

    // MARK: - Ajutătoare

    private func setTitle(_ title: String, for id: UUID) {
        guard !title.isEmpty, windows.first(where: { $0.id == id })?.appID.hasPrefix("file:") != true else { return }
        mutate(id) { $0.title = title }
    }

    private func focus(_ id: UUID) {
        nextZ += 1
        let z = nextZ
        mutate(id) { $0.z = z }
        focusedID = id
    }

    private func focusTopVisible() {
        focusedID = windows.filter { !$0.isMinimized }.max(by: { $0.z < $1.z })?.id
    }

    private func topWindow(at point: CGPoint) -> DesktopWindow? {
        windows
            .filter { !$0.isMinimized && $0.frame.contains(point) }
            .max(by: { $0.z < $1.z })
    }

    private func trafficLight(at local: CGPoint) -> Int? {
        for (index, centerX) in Layout.trafficLightCenters.enumerated() {
            let distance = hypot(local.x - centerX, local.y - Layout.titleBarHeight / 2)
            if distance <= Layout.trafficLightRadius + 4 { return index }
        }
        return nil
    }

    private func mutate(_ id: UUID, _ change: (inout DesktopWindow) -> Void) {
        guard let index = windows.firstIndex(where: { $0.id == id }) else { return }
        change(&windows[index])
    }

    private func clampCursor() {
        cursor = clamped(cursor)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), screenSize.width - 1),
                y: min(max(point.y, 0), screenSize.height - 1))
    }
}
