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
    @Published var notesText = "Notițele tale apar aici. Apasă butonul de tastatură de pe telefon și scrie.\n"
    @Published var sensitivity: Double = 2.2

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
        IconStore.shared.load(allApps)
        webPool.onPopup = { [weak self] id, url in self?.openPopup(id, url) }
        webPool.onClose = { [weak self] id in self?.close(id) }
        gamepad.target = { [weak self] in
            guard let self, let window = self.focusedWindow else { return nil }
            return self.webPool.existing(for: window.id)
        }
        gamepad.start()
    }

    var allApps: [DockApp] { Catalog.apps + pinned.map(Catalog.app(for:)) }

    /// Pictogramele fixe, plus aplicațiile deschise care nu sunt fixate.
    var dockApps: [DockApp] {
        var result = Catalog.dockIDs.compactMap(Catalog.app)
        var seen = Set(result.map(\.id))
        for window in windows where seen.insert(window.appID).inserted {
            if let app = openApps[window.appID] { result.append(app) }
        }
        return result + [Catalog.launchpad]
    }

    var homeLayout: HomeLayout {
        HomeLayout(apps: allApps.filter { !Catalog.dockIDs.contains($0.id) }, screen: screenSize)
    }

    /// Ca gestul Acasă din iOS: ascunde tot și arată ecranul principal.
    func goHome() {
        launchpad = nil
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
    }
    private var drag: DragMode = .none
    private var dragDistance: CGFloat = 0
    private var lastHover = Date.distantPast

    private let scrollSpeed: CGFloat = 1.6

    private var cursor: CGPoint {
        get { pointer.position }
        set { pointer.position = newValue }
    }

    // MARK: - Monitor

    func externalDisplayConnected(size: CGSize) {
        isExternalConnected = true
        updateScreenSize(size)
        cursor = CGPoint(x: screenSize.width / 2, y: screenSize.height / 2)
        if windows.isEmpty, let help = Catalog.app("about") {
            open(app: help)
        }
    }

    func externalDisplayDisconnected() {
        isExternalConnected = false
    }

    func updateScreenSize(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != screenSize else { return }
        screenSize = size
        clampCursor()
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
        guard launchpad == nil, Date().timeIntervalSince(lastHover) > 0.04,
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

    func primaryClick() {
        let p = cursor

        for (index, app) in dockApps.enumerated()
        where Layout.dockItemFrame(index: index, count: dockApps.count, screen: screenSize).contains(p) {
            activate(app: app)
            return
        }

        if launchpad != nil {
            let content = CGPoint(x: p.x, y: p.y + launchpadScroll)
            let hit = p.y >= Layout.menuBarHeight ? launchpadLayout.items.first { $0.frame.contains(content) } : nil
            launchpad = nil
            if let hit { activate(app: hit.app) }
            return
        }

        if p.y < Layout.menuBarHeight { return }

        guard let window = topWindow(at: p) else {
            focusedID = nil
            if let item = homeLayout.items.first(where: { $0.frame.contains(p) }) { activate(app: item.app) }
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
        case .web:
            if let web = webPool.existing(for: window.id) {
                WebInput.click(web, at: point, viewSize: window.contentSize)
            }
        case .photos:
            gallery.click(at: point, size: window.contentSize)
        case .remotePC:
            UIApplication.shared.open(RemotePCContent.moonlight)
        case .wallpaper:
            WallpaperStore.shared.click(at: point, width: window.contentSize.width)
        case .notes, .about, .launchpad:
            break
        }
    }

    // MARK: - Drag (ține apăsat pe trackpad și trage)

    func beginDrag() {
        pointer.isPressed = true
        dragDistance = 0
        drag = .none
        let p = cursor
        guard launchpad == nil, p.y >= Layout.menuBarHeight, let window = topWindow(at: p) else { return }
        focus(window.id)
        let local = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        if local.x > window.frame.width - Layout.resizeHandle,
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
            mutate(id) { w in
                w.frame.origin.x += d.x
                w.frame.origin.y = max(Layout.menuBarHeight, w.frame.origin.y + d.y)
                w.restoreFrame = nil
            }
        case .resize(let id):
            mutate(id) { w in
                w.frame.size.width = max(Layout.minWindowSize.width, w.frame.width + d.x)
                w.frame.size.height = max(Layout.minWindowSize.height, w.frame.height + d.y)
                w.restoreFrame = nil
            }
        case .web(let id):
            webDrag(.move, id)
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
        var wasPlainHold = false
        switch drag {
        case .none:
            wasPlainHold = true
        case .web(let id):
            webDrag(.up, id)
            wasPlainHold = true
        case .move, .resize:
            break
        }
        drag = .none
        pointer.isPressed = false
        // Ținut apăsat fără să miști = click obișnuit.
        if wasPlainHold, dragDistance < 6 {
            primaryClick()
        }
    }

    // MARK: - Scroll (două degete)

    func scroll(by translation: CGPoint) {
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
              window.kind == .web,
              let web = webPool.existing(for: window.id) else { return }
        let local = CGPoint(x: cursor.x - window.frame.minX,
                            y: cursor.y - window.frame.minY - Layout.titleBarHeight)
        // Scroll "natural": conținutul urmează degetele.
        let delta = CGPoint(x: -translation.x * scrollSpeed, y: -translation.y * scrollSpeed)
        WebInput.scroll(web, at: local, by: delta, viewSize: window.contentSize)
    }

    // MARK: - Tastatură

    func type(_ text: String) {
        guard let window = focusedWindow else { return }
        switch window.kind {
        case .web:
            guard let web = webPool.existing(for: window.id) else { return }
            if text == "\n" {
                WebInput.pressEnter(web)
            } else {
                WebInput.insert(text, into: web)
            }
        case .notes:
            notesText += text
        case .about, .photos, .remotePC, .wallpaper, .launchpad:
            break
        }
    }

    func backspace() {
        guard let window = focusedWindow else { return }
        switch window.kind {
        case .web:
            if let web = webPool.existing(for: window.id) { WebInput.backspace(web) }
        case .notes:
            if !notesText.isEmpty { notesText.removeLast() }
        case .about, .photos, .remotePC, .wallpaper, .launchpad:
            break
        }
    }

    /// Săgeți, Esc și Tab de la o tastatură fizică.
    func press(_ key: KeyStroke, down: Bool) {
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
        if let existing = windows.last(where: { $0.appID == app.id }) {
            mutate(existing.id) { $0.isMinimized = false }
            focus(existing.id)
        } else {
            open(app: app)
        }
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
        case .web, .photos, .launchpad:
            size = CGSize(width: min(1180, area.width * 0.72), height: min(800, area.height * 0.88))
        case .wallpaper:
            size = CGSize(width: min(780, area.width * 0.8), height: min(520, area.height * 0.85))
        case .notes, .about, .remotePC:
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

        if app.kind == .web {
            let web = webPool.webView(for: id)
            titleObservers[id] = web.observe(\.title, options: [.new]) { [weak self] web, _ in
                let title = web.title ?? ""
                Task { @MainActor in self?.setTitle(title, for: id) }
            }
            if let target = url ?? app.url { web.load(URLRequest(url: target)) }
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
        guard !title.isEmpty else { return }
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
