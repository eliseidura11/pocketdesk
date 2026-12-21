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

    let dockApps: [DockApp] = [
        DockApp(id: "browser", name: "Browser", symbol: "safari.fill",
                color: Color(red: 0.16, green: 0.50, blue: 1.00), url: URL(string: "https://www.google.com"), kind: .web),
        DockApp(id: "youtube", name: "YouTube", symbol: "play.rectangle.fill",
                color: Color(red: 0.93, green: 0.20, blue: 0.20), url: URL(string: "https://www.youtube.com"), kind: .web),
        DockApp(id: "gmail", name: "Gmail", symbol: "envelope.fill",
                color: Color(red: 0.95, green: 0.55, blue: 0.15), url: URL(string: "https://mail.google.com"), kind: .web),
        DockApp(id: "figma", name: "Figma", symbol: "pencil.and.outline",
                color: Color(red: 0.60, green: 0.35, blue: 0.95), url: URL(string: "https://www.figma.com/files"), kind: .web),
        DockApp(id: "notion", name: "Notion", symbol: "doc.text.fill",
                color: Color(white: 0.35), url: URL(string: "https://www.notion.so"), kind: .web),
        DockApp(id: "notes", name: "Notițe", symbol: "note.text",
                color: Color(red: 0.95, green: 0.78, blue: 0.20), url: nil, kind: .notes),
        DockApp(id: "about", name: "Ajutor", symbol: "questionmark.circle.fill",
                color: Color(red: 0.20, green: 0.70, blue: 0.55), url: nil, kind: .about),
    ]

    private var browserApp: DockApp { dockApps[0] }

    private let webPool = WebViewPool()
    private var titleObservers: [UUID: NSKeyValueObservation] = [:]
    private var nextZ = 1

    private enum DragMode {
        case none
        case move(UUID)
        case resize(UUID)
    }
    private var drag: DragMode = .none
    private var dragDistance: CGFloat = 0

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
        if windows.isEmpty, let help = dockApps.first(where: { $0.id == "about" }) {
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
    }

    func primaryClick() {
        let p = cursor

        for (index, app) in dockApps.enumerated()
        where Layout.dockItemFrame(index: index, count: dockApps.count, screen: screenSize).contains(p) {
            activate(app: app)
            return
        }

        if p.y < Layout.menuBarHeight { return }

        guard let window = topWindow(at: p) else {
            focusedID = nil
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

        if window.kind == .web, let web = webPool.existing(for: window.id) {
            let contentPoint = CGPoint(x: local.x, y: local.y - Layout.titleBarHeight)
            WebInput.click(web, at: contentPoint, viewSize: window.contentSize)
        }
    }

    // MARK: - Drag (ține apăsat pe trackpad și trage)

    func beginDrag() {
        pointer.isPressed = true
        dragDistance = 0
        drag = .none
        let p = cursor
        guard p.y >= Layout.menuBarHeight, let window = topWindow(at: p) else { return }
        focus(window.id)
        let local = CGPoint(x: p.x - window.frame.minX, y: p.y - window.frame.minY)
        if local.x > window.frame.width - Layout.resizeHandle,
           local.y > window.frame.height - Layout.resizeHandle {
            drag = .resize(window.id)
        } else if local.y < Layout.titleBarHeight {
            drag = .move(window.id)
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
        case .none:
            break
        }
    }

    func endDrag() {
        let wasPlainHold: Bool
        if case .none = drag { wasPlainHold = true } else { wasPlainHold = false }
        drag = .none
        pointer.isPressed = false
        // Ținut apăsat fără să miști = click obișnuit.
        if wasPlainHold, dragDistance < 6 {
            primaryClick()
        }
    }

    // MARK: - Scroll (două degete)

    func scroll(by translation: CGPoint) {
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
        case .about:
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
        case .about:
            break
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
        if let existing = windows.last(where: { $0.appID == app.id }) {
            mutate(existing.id) { $0.isMinimized = false }
            focus(existing.id)
        } else {
            open(app: app)
        }
    }

    func open(app: DockApp, url: URL? = nil) {
        let area = Layout.workArea(screen: screenSize, dockCount: dockApps.count)
        let size: CGSize
        switch app.kind {
        case .web:
            size = CGSize(width: min(1180, area.width * 0.72), height: min(800, area.height * 0.88))
        case .notes, .about:
            size = CGSize(width: min(520, area.width * 0.5), height: min(420, area.height * 0.7))
        }
        let cascade = CGFloat(windows.count % 6) * 28
        let x = min(max(area.minX, area.midX - size.width / 2 - 60 + cascade), area.maxX - size.width)
        let y = min(area.minY + 16 + cascade, area.maxY - size.height)

        nextZ += 1
        let window = DesktopWindow(id: UUID(),
                                   appID: app.id,
                                   title: app.name,
                                   kind: app.kind,
                                   frame: CGRect(x: max(x, area.minX), y: max(y, area.minY), width: size.width, height: size.height),
                                   z: nextZ)
        windows.append(window)
        focusedID = window.id

        if app.kind == .web, let target = url ?? app.url {
            let web = webPool.webView(for: window.id)
            let id = window.id
            titleObservers[id] = web.observe(\.title, options: [.new]) { [weak self] web, _ in
                let title = web.title ?? ""
                Task { @MainActor in self?.setTitle(title, for: id) }
            }
            web.load(URLRequest(url: target))
        }
    }

    func close(_ id: UUID) {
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
