import SwiftUI

enum WindowKind: Equatable {
    case web
    case notes
    case about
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

    var contentSize: CGSize {
        CGSize(width: frame.width, height: max(frame.height - Layout.titleBarHeight, 0))
    }
}

struct DockApp: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let color: Color
    let url: URL?
    let kind: WindowKind
}

/// Geometria desktopului. Atât desenarea, cât și hit-testing-ul folosesc
/// aceleași funcții, ca un click să cadă exact unde se vede elementul.
enum Layout {
    static let menuBarHeight: CGFloat = 30
    static let titleBarHeight: CGFloat = 34
    static let windowCorner: CGFloat = 12

    static let dockIcon: CGFloat = 54
    static let dockSpacing: CGFloat = 12
    static let dockPadding: CGFloat = 10
    static let dockBottomMargin: CGFloat = 10

    static let resizeHandle: CGFloat = 24
    static let minWindowSize = CGSize(width: 360, height: 240)

    static let trafficLightCenters: [CGFloat] = [18, 38, 58]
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
