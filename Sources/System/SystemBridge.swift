import UIKit
import WebKit

/// Leagă paginile de sistem (Setări, Fișiere etc.) de aplicație. Paginile de pe internet nu au acces la el.
@MainActor
final class SystemBridge: NSObject, WKScriptMessageHandler {
    static let shared = SystemBridge()
    private let views = NSHashTable<WKWebView>.weakObjects()
    private var timer: Timer?
    private var store: DesktopStore { .shared }

    func makeView(page: String) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(self, name: "pd")
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        views.add(web)
        if let file = Bundle.main.url(forResource: "system", withExtension: "html"),
           var parts = URLComponents(url: file, resolvingAgainstBaseURL: false) {
            parts.queryItems = [URLQueryItem(name: "page", value: page)]
            if let url = parts.url { web.loadFileURL(url, allowingReadAccessTo: file) }
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                MainActor.assumeIsolated { SystemBridge.shared.push() }
            }
        }
        return web
    }

    func push() {
        let open = views.allObjects
        guard !open.isEmpty else {
            timer?.invalidate()
            timer = nil
            return
        }
        var state = SystemInfo.shared.snapshot(space: store.screenSize)
        state["prefs"] = Preferences.shared.dictionary
        state["windows"] = store.windows.map { window -> [String: Any] in
            ["id": window.id.uuidString, "title": window.title, "web": window.kind == .web,
             "minimized": window.isMinimized, "muted": store.isMuted(window.id)]
        }
        state["storeApps"] = store.storeApps.map { ["id": $0.id, "name": $0.name, "icon": $0.icon.absoluteString] as [String: Any] }
        open.forEach { call("pdState", [state], on: $0) }
    }

    private func reply(_ name: String, _ value: Any, to web: WKWebView?) {
        if let web { call("pdReply", [name, value], on: web) }
    }

    private func call(_ function: String, _ arguments: [Any], on web: WKWebView) {
        guard let data = try? JSONSerialization.data(withJSONObject: arguments), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.\(function) && window.\(function)(...\(json)); null", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, message.frameInfo.request.url?.isFileURL == true,
              let body = message.body as? [String: Any], let command = body["cmd"] as? String else { return }
        let web = message.webView
        let path = body["path"] as? String ?? ""
        let windowID = (body["id"] as? String).flatMap(UUID.init(uuidString:))

        switch command {
        case "ready": break
        case "set": set(body["key"] as? String ?? "", body["value"])
        case "wifi": SystemInfo.shared.openSettings("WIFI")
        case "bluetooth": SystemInfo.shared.openSettings("Bluetooth")
        case "route": SystemInfo.shared.showRoutes()
        case "speed": SystemInfo.shared.testSpeed()
        case "openApp": if let app = Catalog.app(body["id"] as? String ?? "") { store.activate(app: app) }
        case "focus": if let windowID { store.reveal(windowID) }
        case "close": if let windowID { store.close(windowID) }
        case "mute": if let windowID { store.toggleMute(windowID) }
        case "widget": if let id = body["id"] as? String { store.toggleWidget(id) }
        case "citySearch": searchCity(body["q"] as? String ?? "", web)
        case "city":
            if let name = body["name"] as? String, let lat = body["lat"] as? Double, let lon = body["lon"] as? Double {
                Preferences.shared.update { $0.city = name; $0.latitude = lat; $0.longitude = lon }
                WeatherModel.shared.refresh(force: true)
                reply("cities", [Any](), to: web)
            }
        case "storeSearch": searchStore(body["q"] as? String ?? "", web)
        case "storeAdd":
            if let id = body["id"] as? Int, let name = body["name"] as? String,
               let icon = (body["icon"] as? String).flatMap(URL.init(string:)) {
                store.addStoreApp(StoreApp(id: id, name: name, icon: icon, isGame: body["game"] as? Bool ?? false))
            }
        case "storeRemove": if let id = body["id"] as? Int { store.removeStoreApp(id) }
        case "storeOpen":
            if let app = store.storeApps.first(where: { $0.id == body["id"] as? Int }) { store.activate(app: Catalog.app(for: app)) }
        case "files": list(path, web)
        case "fileOpen": if let url = FileStore.url(path) { store.openFile(url) }
        case "share": if let url = FileStore.url(path) { PhonePrompts.shared.share(url) }
        case "folder":
            if let folder = FileStore.url(path) {
                try? FileManager.default.createDirectory(at: FileStore.freeURL("Folder nou", in: folder), withIntermediateDirectories: true)
                list(path, web)
            }
        case "import":
            PhonePrompts.shared.pickFiles(multiple: true) { urls in
                guard let folder = FileStore.url(path) else { return }
                for url in urls ?? [] {
                    try? FileManager.default.copyItem(at: url, to: FileStore.freeURL(url.lastPathComponent, in: folder))
                }
                self.list(path, web)
            }
        case "delete":
            guard !path.isEmpty, let url = FileStore.url(path), url != FileStore.root else { return }
            store.showMenu([
                MenuItem(title: "Șterge „\(url.lastPathComponent)”", symbol: "trash", isDestructive: true) {
                    try? FileManager.default.removeItem(at: url)
                    self.list((path as NSString).deletingLastPathComponent, web)
                },
                MenuItem(title: "Renunță", symbol: "xmark") {},
            ])
        default: break
        }
        push()
    }

    private func set(_ key: String, _ value: Any?) {
        guard let value else { return }
        switch key {
        case "volume": if let number = value as? Double { SystemInfo.shared.volume = number }
        case "brightness": if let number = value as? Double { UIScreen.main.brightness = min(max(number, 0), 1) }
        default: Preferences.shared.set(key, value)
        }
    }

    func list(_ path: String, _ web: WKWebView?) {
        if let listing = FileStore.listing(path) { reply("files", listing, to: web) }
    }

    // MARK: Căutări

    private static func json(_ base: String, _ query: [String: String]) async -> [String: Any]? {
        var parts = URLComponents(string: base)
        parts?.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts?.url, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func searchCity(_ text: String, _ web: WKWebView?) {
        guard !text.isEmpty else { return }
        Task {
            let result = await Self.json("https://geocoding-api.open-meteo.com/v1/search", ["name": text, "count": "6", "language": "ro"])
            let cities = (result?["results"] as? [[String: Any]] ?? []).compactMap { item -> [String: Any]? in
                guard let name = item["name"], let lat = item["latitude"], let lon = item["longitude"] else { return nil }
                let region = [item["admin1"] as? String, item["country"] as? String].compactMap { $0 }.joined(separator: ", ")
                return ["name": name, "lat": lat, "lon": lon, "region": region]
            }
            reply("cities", cities, to: web)
            if cities.isEmpty { store.notify("Nu am găsit orașul") }
        }
    }

    private func searchStore(_ text: String, _ web: WKWebView?) {
        guard !text.isEmpty else { return }
        let country = Locale.current.region?.identifier.lowercased() ?? "ro"
        Task {
            let result = await Self.json("https://itunes.apple.com/search",
                                         ["term": text, "entity": "software", "limit": "12", "country": country])
            let apps = (result?["results"] as? [[String: Any]] ?? []).compactMap { item -> [String: Any]? in
                guard let id = item["trackId"], let name = item["trackName"],
                      let icon = item["artworkUrl512"] ?? item["artworkUrl100"] else { return nil }
                // Genul 6014 înseamnă Jocuri, în orice limbă.
                let game = (item["genreIds"] as? [String])?.contains("6014") ?? false
                return ["id": id, "name": name, "icon": icon, "genre": item["primaryGenreName"] ?? "", "game": game]
            }
            reply("store", apps, to: web)
        }
    }
}
