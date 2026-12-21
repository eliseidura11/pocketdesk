import SwiftUI

struct MenuItem: Identifiable {
    let id = UUID()
    let title: String
    let symbol: String
    var isDestructive = false
    let action: () -> Void
}

/// Meniul de click dreapta.
@MainActor
struct DesktopMenu {
    static let row: CGFloat = 40, width: CGFloat = 280, padding: CGFloat = 7
    let items: [MenuItem]
    let frame: CGRect

    init(items: [MenuItem], at point: CGPoint, screen: CGSize) {
        self.items = items
        let height = CGFloat(items.count) * Self.row + Self.padding * 2
        frame = CGRect(x: max(8, min(point.x, screen.width - Self.width - 8)),
                       y: max(8, min(point.y, screen.height - height - 8)), width: Self.width, height: height)
    }

    func rowFrame(_ index: Int) -> CGRect {
        CGRect(x: frame.minX + Self.padding, y: frame.minY + Self.padding + CGFloat(index) * Self.row,
               width: Self.width - Self.padding * 2, height: Self.row)
    }
}

struct OverlayGlass<S: Shape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View {
        content
            .background(.ultraThinMaterial, in: shape)
            .overlay(GlassEdge(shape: shape))
            .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
    }
}

struct MenuOverlay: View {
    let menu: DesktopMenu
    @ObservedObject var pointer: PointerState

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(menu.items.enumerated()), id: \.element.id) { index, item in
                let hovered = menu.rowFrame(index).contains(pointer.position)
                HStack(spacing: 12) {
                    Image(systemName: item.symbol).frame(width: 22)
                    Text(item.title).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(item.isDestructive ? Catalog.hex(0xFF6961) : .white)
                .padding(.horizontal, 12)
                .frame(height: DesktopMenu.row)
                .background(.white.opacity(hovered ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
        }
        .padding(DesktopMenu.padding)
        .frame(width: menu.frame.width, height: menu.frame.height)
        .modifier(OverlayGlass(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)))
        .offset(x: menu.frame.minX, y: menu.frame.minY)
        .transition(.opacity)
    }
}

struct SearchResult: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let app: DockApp?
    let action: () -> Void
}

@MainActor
enum SearchLayout {
    static let field: CGFloat = 64, row: CGFloat = 56

    static func frame(results: Int, screen: CGSize) -> CGRect {
        let width = min(680, screen.width - 40)
        let height = field + (results == 0 ? 0 : CGFloat(results) * row + 10)
        return CGRect(x: (screen.width - width) / 2, y: screen.height * 0.16, width: width, height: height)
    }

    static func rowFrame(_ index: Int, in frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + 8, y: frame.minY + field + CGFloat(index) * row, width: frame.width - 16, height: row)
    }
}

struct SearchOverlay: View {
    @EnvironmentObject var store: DesktopStore
    let text: String

    var body: some View {
        let results = store.searchResults
        let frame = SearchLayout.frame(results: results.count, screen: store.screenSize)
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Image(systemName: "magnifyingglass").font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.7))
                Text(text.isEmpty ? "Caută aplicații sau pe web" : text + "▏")
                    .font(.system(size: 25))
                    .foregroundStyle(.white.opacity(text.isEmpty ? 0.5 : 1))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
            .frame(height: SearchLayout.field)
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                HStack(spacing: 14) {
                    if let app = result.app {
                        AppIcon(app: app, size: 36)
                    } else {
                        Image(systemName: "globe").font(.system(size: 21)).frame(width: 36, height: 36)
                    }
                    Text(result.title).font(.system(size: 17, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(result.subtitle).font(.system(size: 14)).foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 14)
                .frame(height: SearchLayout.row)
                .background(.white.opacity(index == store.searchIndex ? 0.18 : 0), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 8)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .frame(width: frame.width, height: frame.height)
        .modifier(OverlayGlass(shape: RoundedRectangle(cornerRadius: 30, style: .continuous)))
        .offset(x: frame.minX, y: frame.minY)
        .transition(.opacity)
    }
}

struct ToastView: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 22).padding(.vertical, 13)
            .modifier(OverlayGlass(shape: Capsule()))
            .padding(.top, Layout.menuBarHeight + 14)
            .frame(maxWidth: .infinity, alignment: .top)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}
