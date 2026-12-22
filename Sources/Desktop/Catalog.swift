import SwiftUI

enum AppCategory: String, CaseIterable, Identifiable {
    case system = "PocketDesk"
    case work = "Muncă"
    case creative = "Foto, video, design"
    case games = "Jocuri"
    case social = "Social și media"
    case mine = "Adăugate de tine"
    var id: String { rawValue }
}

struct DockApp: Identifiable {
    let id: String
    let name: String
    let symbol: String
    let color: Color
    let url: URL?
    let kind: WindowKind
    var category: AppCategory = .work
    /// Iconița oficială, când o știm direct.
    var iconURL: URL?
}

/// O pagină salvată de utilizator în Launchpad.
struct PinnedSite: Codable, Identifiable, Equatable {
    var id: String { "pin:" + url.absoluteString }
    let name: String
    let url: URL
}

/// Aplicație sau joc din App Store, adăugat ca scurtătură.
struct StoreApp: Codable, Identifiable, Equatable {
    let id: Int
    let name: String
    let icon: URL
    let isGame: Bool
}

@MainActor
enum Catalog {
    static let apps: [DockApp] = [
        system("settings", "Setări", "gearshape.fill", 0x7C7C80),
        system("files", "Fișiere", "folder.fill", 0x2E9BF0),
        system("store", "Adaugă aplicații", "plus.app.fill", 0x3D7BF5),
        system("widgets", "Widget-uri", "square.grid.2x2.fill", 0xA35BE8),
        DockApp(id: "wallpaper", name: "Fundal", symbol: "photo.artframe", color: hex(0x3FA7D6), url: nil, kind: .wallpaper, category: .system),
        DockApp(id: "notes", name: "Notițe", symbol: "note.text", color: hex(0xE8B923), url: nil, kind: .notes, category: .system),
        system("calc", "Calculator", "plus.forwardslash.minus", 0xF09A1A),
        system("tasks", "Activitate", "waveform.path.ecg", 0x30A46C),
        DockApp(id: "about", name: "Ajutor", symbol: "questionmark.circle.fill", color: hex(0x33B28C), url: nil, kind: .about, category: .system),

        // Muncă
        web("browser", "Browser", "safari.fill", 0x2980FF, "https://www.google.com", .work),
        web("outlook", "Outlook", "envelope.fill", 0x1273CC, "https://outlook.office.com/mail/", .work),
        web("outlook-personal", "Outlook personal", "envelope.open.fill", 0x3C9BE8, "https://outlook.live.com/mail/", .work),
        web("teams", "Teams", "person.2.fill", 0x5B5FC7, "https://teams.microsoft.com/v2/", .work),
        web("gmail", "Gmail", "tray.full.fill", 0xE8743B, "https://mail.google.com", .work),
        web("notion", "Notion", "doc.text.fill", 0x595959, "https://www.notion.so", .work),
        web("claude", "Claude", "sparkles", 0xD97757, "https://claude.ai", .work),
        web("vscode", "VS Code", "chevron.left.forwardslash.chevron.right", 0x1F7FC4, "https://vscode.dev", .work),
        web("github", "GitHub", "chevron.left.forwardslash.chevron.right", 0x444C56, "https://github.com", .work),


        // Foto, video, design
        DockApp(id: "photos", name: "Poze", symbol: "photo.on.rectangle.angled", color: hex(0xE85D8A), url: nil, kind: .photos, category: .creative),
        web("lightroom", "Lightroom", "camera.aperture", 0x1B6FA8, "https://lightroom.adobe.com", .creative),
        DockApp(id: "premiere", name: "Premiere (PC)", symbol: "film.stack", color: hex(0x7A5CE0), url: nil, kind: .remotePC, category: .creative),
        web("photoshop", "Photoshop", "wand.and.stars", 0x2C7BE5, "https://photoshop.adobe.com", .creative),
        web("figma", "Figma", "pencil.and.outline", 0x9959F2, "https://www.figma.com/files", .creative),
        web("canva", "Canva", "paintpalette.fill", 0x12B5C9, "https://www.canva.com", .creative),

        // Jocuri
        web("xbox", "Xbox", "gamecontroller.fill", 0x1E8E3E, "https://www.xbox.com/play", .games),
        web("gfn", "GeForce NOW", "bolt.fill", 0x6FA80A, "https://play.geforcenow.com", .games),
        DockApp(id: "pcgames", name: "Moonlight", symbol: "desktopcomputer", color: hex(0x4A6CF7), url: nil, kind: .remotePC, category: .games),
        web("poki", "Poki", "puzzlepiece.fill", 0xF25C54, "https://poki.com", .games),
        web("lichess", "Lichess", "checkerboard.rectangle", 0x6B9B37, "https://lichess.org", .games),

        // Social și media
        web("youtube", "YouTube", "play.rectangle.fill", 0xED3333, "https://www.youtube.com", .social),
        web("twitch", "Twitch", "tv.fill", 0x8F4DFF, "https://www.twitch.tv", .social),
        web("whatsapp", "WhatsApp", "phone.bubble.fill", 0x25B35A, "https://web.whatsapp.com", .social),
        web("instagram", "Instagram", "camera.fill", 0xD6408F, "https://www.instagram.com", .social),
        web("linkedin", "LinkedIn", "briefcase.fill", 0x1666B0, "https://www.linkedin.com", .social),
        web("maps", "Google Maps", "map.fill", 0x34A06B, "https://www.google.com/maps", .social),
    ]

    static let launchpad = DockApp(id: "launchpad", name: "Biblioteca de aplicații", symbol: "square.grid.3x3.fill",
                                   color: hex(0x6B7280), url: nil, kind: .launchpad)
    /// Iconițe oficiale publicate în altă parte decât pe pagina aplicației.
    static let iconPages = ["vscode": URL(string: "https://code.visualstudio.com")!]

    /// Aplicațiile din App Store ale căror iconițe oficiale le afișăm.
    static let bundleIDs = [
        "outlook": "com.microsoft.Office.Outlook", "outlook-personal": "com.microsoft.Office.Outlook",
        "teams": "com.microsoft.skype.teams", "gmail": "com.google.Gmail", "notion": "notion.id",
        "claude": "com.anthropic.claude", "github": "com.github.stormbreaker.prod",
        "lightroom": "com.adobe.lrmobilephone", "premiere": "com.adobe.premiere.ios",
        "photoshop": "com.adobe.photoshop.ios", "figma": "com.figma.FigmaMirror", "canva": "com.canva.canvaeditor",
        "xbox": "com.microsoft.smartglass", "pcgames": "com.moonlight-stream.Moonlight", "lichess": "org.lichess.mobileV2",
        "youtube": "com.google.ios.youtube", "twitch": "tv.twitch", "whatsapp": "net.whatsapp.WhatsApp",
        "instagram": "com.burbn.instagram", "linkedin": "com.linkedin.LinkedIn", "maps": "com.google.Maps",
    ]

    static func app(_ id: String) -> DockApp? { apps.first { $0.id == id } }

    static func app(for site: PinnedSite) -> DockApp {
        DockApp(id: site.id, name: site.name, symbol: "globe", color: hex(0x4B7BA6),
                url: site.url, kind: .web, category: .mine)
    }

    static func app(for item: StoreApp) -> DockApp {
        DockApp(id: "store:\(item.id)", name: item.name, symbol: "app.fill", color: hex(0x4B7BA6),
                url: URL(string: "https://apps.apple.com/app/id\(item.id)"), kind: .storeApp,
                category: item.isGame ? .games : .mine, iconURL: item.icon)
    }

    private static func system(_ id: String, _ name: String, _ symbol: String, _ color: UInt32) -> DockApp {
        DockApp(id: id, name: name, symbol: symbol, color: hex(color), url: nil, kind: .system, category: .system)
    }

    private static func web(_ id: String, _ name: String, _ symbol: String, _ color: UInt32,
                            _ url: String, _ category: AppCategory) -> DockApp {
        DockApp(id: id, name: name, symbol: symbol, color: hex(color), url: URL(string: url), kind: .web, category: category)
    }

    static func hex(_ value: UInt32) -> Color {
        Color(red: Double((value >> 16) & 0xFF) / 255,
              green: Double((value >> 8) & 0xFF) / 255,
              blue: Double(value & 0xFF) / 255)
    }
}

/// Geometria Launchpad-ului, folosită și la desenare, și la click.
@MainActor
struct LaunchpadLayout {
    struct Item: Identifiable {
        let app: DockApp
        let frame: CGRect
        var id: String { app.id }
    }
    struct Header: Identifiable {
        let title: String
        let origin: CGPoint
        /// Cardul din spatele categoriei.
        let box: CGRect
        var id: String { title }
    }

    static let cell = CGSize(width: 116, height: 108)
    static let icon: CGFloat = 62
    static let headerHeight: CGFloat = 44

    private(set) var items: [Item] = []
    private(set) var headers: [Header] = []
    private(set) var contentHeight: CGFloat = 0

    init(apps: [DockApp], categories: [AppCategory], screen: CGSize) {
        let columns = max(3, min(10, Int((screen.width - 160) / Self.cell.width)))
        let left = (screen.width - CGFloat(columns) * Self.cell.width) / 2
        var y = Layout.menuBarHeight + 28
        for category in categories {
            let group = apps.filter { $0.category == category }
            guard !group.isEmpty else { continue }
            let height = CGFloat((group.count + columns - 1) / columns) * Self.cell.height
            headers.append(Header(title: category.rawValue, origin: CGPoint(x: left + 14, y: y),
                                  box: CGRect(x: left - 14, y: y - 14, width: CGFloat(columns) * Self.cell.width + 28,
                                              height: Self.headerHeight + height + 14)))
            y += Self.headerHeight
            for (index, app) in group.enumerated() {
                let origin = CGPoint(x: left + CGFloat(index % columns) * Self.cell.width,
                                     y: y + CGFloat(index / columns) * Self.cell.height)
                items.append(Item(app: app, frame: CGRect(origin: origin, size: Self.cell)))
            }
            y += height + 30
        }
        contentHeight = y
    }
}

/// Grila ecranului principal. Iconițele stau unde le-a pus utilizatorul; celelalte ocupă locurile libere.
@MainActor
struct HomeLayout {
    let columns: Int
    let capacity: Int
    let cell: CGSize
    let origin: CGPoint
    private(set) var items: [LaunchpadLayout.Item] = []
    private(set) var slots: [String: Int] = [:]

    init(apps: [DockApp], placed: [String: Int], top: CGFloat, iconSize: CGFloat, screen: CGSize) {
        columns = max(4, min(12, Int(screen.width * 0.82 / (iconSize + 86))))
        cell = CGSize(width: screen.width * 0.82 / CGFloat(columns), height: iconSize + 50)
        origin = CGPoint(x: screen.width * 0.09, y: top)
        capacity = columns * max(0, Int((Layout.dockFrame(count: 1, screen: screen).minY - top) / cell.height))

        var taken: Set<Int> = []
        for app in apps {
            if let slot = placed[app.id], (0..<capacity).contains(slot), taken.insert(slot).inserted { slots[app.id] = slot }
        }
        var next = 0
        for app in apps where slots[app.id] == nil {
            while taken.contains(next) { next += 1 }
            guard next < capacity else { break }
            taken.insert(next)
            slots[app.id] = next
        }
        for app in apps {
            if let slot = slots[app.id] { items.append(.init(app: app, frame: frame(slot))) }
        }
    }

    func frame(_ slot: Int) -> CGRect {
        CGRect(x: origin.x + CGFloat(slot % columns) * cell.width, y: origin.y + CGFloat(slot / columns) * cell.height,
               width: cell.width, height: cell.height)
    }

    func slot(at p: CGPoint) -> Int? {
        let column = Int(((p.x - origin.x) / cell.width).rounded(.down)), row = Int(((p.y - origin.y) / cell.height).rounded(.down))
        guard (0..<columns).contains(column), row >= 0, row * columns + column < capacity else { return nil }
        return row * columns + column
    }

    /// Pune iconița pe un loc. Dacă e ocupat, vecinele se dau la o parte până la primul loc gol.
    static func insert(_ id: String, at target: Int, into slots: [String: Int], capacity: Int) -> [String: Int] {
        var bySlot = Dictionary(slots.filter { $0.key != id }.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        if let gap = (target..<max(target, capacity)).first(where: { bySlot[$0] == nil }) {
            for slot in stride(from: gap, to: target, by: -1) { bySlot[slot] = bySlot[slot - 1] }
        } else if let gap = (0..<target).last(where: { bySlot[$0] == nil }) {
            for slot in gap..<target { bySlot[slot] = bySlot[slot + 1] }
        }
        bySlot[target] = id
        return Dictionary(bySlot.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
    }
}
