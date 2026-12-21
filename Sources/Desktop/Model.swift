import SwiftUI

enum WindowKind: Equatable {
    case web
    case notes
    case about
    case photos
    case remotePC
    case wallpaper
    /// Pagină de sistem (Setări, Fișiere...), desenată din system.html.
    case system
    /// Aplicație de pe iPhone: se deschide în afara PocketDesk.
    case storeApp
    /// Nu e o fereastră: deschide grila cu toate aplicațiile.
    case launchpad
}

struct DesktopWindow: Identifiable, Equatable {
    let id: UUID
    var appID: String
    var title: String
    var kind: WindowKind
    var frame: CGRect
    var z: Int
    var isMinimized = false
    /// Cadrul de dinainte de maximizare (nil = fereastra nu e maximizată).
    var restoreFrame: CGRect?
    /// Cadrul de dinainte de ecranul complet (nil = fereastră normală).
    var windowedFrame: CGRect?
    var isFullscreen: Bool { windowedFrame != nil }

    var contentSize: CGSize {
        CGSize(width: frame.width, height: max(frame.height - Layout.titleBarHeight, 0))
    }
}

/// Geometria desktopului. Atât desenarea, cât și hit-testing-ul folosesc
/// aceleași funcții, ca un click să cadă exact unde se vede elementul.
@MainActor
enum Layout {
    static let menuBarHeight: CGFloat = 34
    static let titleBarHeight: CGFloat = 40
    static let windowCorner: CGFloat = 22

    /// Se schimbă din Setări.
    static var dockIcon: CGFloat = 64
    static let dockSpacing: CGFloat = 16
    static let dockPadding: CGFloat = 13
    static let dockBottomMargin: CGFloat = 14

    static let resizeHandle: CGFloat = 24
    static let minWindowSize = CGSize(width: 360, height: 240)

    static let trafficLightCenters: [CGFloat] = [24, 46, 68]
    static let trafficLightRadius: CGFloat = 6.5

    static func dockFrame(count: Int, screen: CGSize) -> CGRect {
        let width = CGFloat(count) * dockIcon + CGFloat(max(count - 1, 0)) * dockSpacing + dockPadding * 2
        let height = dockIcon + dockPadding * 2
        return CGRect(x: (screen.width - width) / 2,
                      y: screen.height - height - dockBottomMargin,
                      width: width,
                      height: height)
    }

    static func dockItemFrame(index: Int, count: Int, screen: CGSize) -> CGRect {
        let dock = dockFrame(count: count, screen: screen)
        return CGRect(x: dock.minX + dockPadding + CGFloat(index) * (dockIcon + dockSpacing),
                      y: dock.minY + dockPadding,
                      width: dockIcon,
                      height: dockIcon)
    }

    /// Zona în care pot sta ferestrele: sub bara de meniu, deasupra dock-ului.
    static func workArea(screen: CGSize, dockCount: Int) -> CGRect {
        let dock = dockFrame(count: dockCount, screen: screen)
        return CGRect(x: 8,
                      y: menuBarHeight + 8,
                      width: max(screen.width - 16, minWindowSize.width),
                      height: max(dock.minY - menuBarHeight - 16, minWindowSize.height))
    }
}

extension URL {
    /// Transformă ce scrie utilizatorul într-o adresă: domeniu sau căutare Google.
    static func fromUserInput(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("http://") || text.hasPrefix("https://") {
            return URL(string: text)
        }
        if !text.contains(" "), text.contains("."), let url = URL(string: "https://" + text) {
            return url
        }
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: text)]
        return components?.url
    }
}
