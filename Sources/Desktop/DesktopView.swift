import SwiftUI

/// Desktopul desenat pe monitorul extern.
struct DesktopView: View {
    @EnvironmentObject var store: DesktopStore

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                Wallpaper()
                    .frame(width: geo.size.width, height: geo.size.height)

                // Ordinea în listă rămâne stabilă; zIndex decide ce e deasupra.
                // Așa WKWebView-urile nu sunt recreate când schimbi fereastra activă.
                ForEach(store.windows) { window in
                    DesktopWindowView(window: window, isFocused: store.focusedID == window.id)
                        .frame(width: window.frame.width, height: window.frame.height)
                        .scaleEffect(window.isMinimized ? 0.2 : 1, anchor: .bottom)
                        .opacity(window.isMinimized ? 0 : 1)
                        .offset(x: window.frame.minX, y: window.frame.minY)
                        .zIndex(Double(window.z))
                        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: window.isMinimized)
                        .animation(.spring(response: 0.32, dampingFraction: 0.85), value: window.restoreFrame)
                }

                if store.launchpad != nil {
                    LaunchpadView(pointer: store.pointer)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .zIndex(999_999_999)
                        .transition(.opacity)
                }

                MenuBarView()
                    .frame(width: geo.size.width, height: Layout.menuBarHeight)
                    .zIndex(1_000_000_000)

                DockView(pointer: store.pointer, screen: geo.size)
                    .zIndex(1_000_000_001)

                CursorLayer(pointer: store.pointer)
                    .zIndex(1_000_000_002)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .animation(.easeOut(duration: 0.18), value: store.launchpad)
            .onAppear { store.updateScreenSize(geo.size) }
            .onChange(of: geo.size) { _, newSize in store.updateScreenSize(newSize) }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
    }
}

// MARK: - Fundal

struct Wallpaper: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.06, green: 0.07, blue: 0.18),
                                    Color(red: 0.18, green: 0.09, blue: 0.30),
                                    Color(red: 0.04, green: 0.16, blue: 0.28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle()
                .fill(Color(red: 0.95, green: 0.45, blue: 0.55).opacity(0.35))
                .frame(width: 700, height: 700)
                .blur(radius: 140)
                .offset(x: -380, y: -180)
            Circle()
                .fill(Color(red: 0.30, green: 0.55, blue: 1.00).opacity(0.35))
                .frame(width: 800, height: 800)
                .blur(radius: 160)
                .offset(x: 420, y: 240)
        }
        .clipped()
    }
}

// MARK: - Fereastră

struct DesktopWindowView: View {
    @EnvironmentObject var store: DesktopStore
    let window: DesktopWindow
    let isFocused: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: Layout.windowCorner, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(white: 0.11))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(isFocused ? 0.18 : 0.08), lineWidth: 1))
        .overlay(alignment: .bottomTrailing) { resizeGrip }
        .shadow(color: .black.opacity(isFocused ? 0.55 : 0.3),
                radius: isFocused ? 30 : 14,
                y: isFocused ? 16 : 6)
    }

    private var titleBar: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Text(window.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(isFocused ? 0.9 : 0.5))
                .lineLimit(1)
                .padding(.horizontal, 84)
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(lightColor(index))
                    .frame(width: Layout.trafficLightRadius * 2, height: Layout.trafficLightRadius * 2)
                    .position(x: Layout.trafficLightCenters[index], y: Layout.titleBarHeight / 2)
            }
        }
        .frame(height: Layout.titleBarHeight)
    }

    @ViewBuilder
    private var content: some View {
        switch window.kind {
        case .web:
            if let web = store.webView(for: window.id) {
                WebViewHost(webView: web)
            } else {
                Color.black
            }
        case .notes:
            NotesContent(text: store.notesText, showCaret: isFocused)
        case .about:
            AboutContent()
        case .photos:
            GalleryView(model: store.gallery)
        case .remotePC:
            RemotePCContent()
        case .launchpad:
            EmptyView()
        }
    }

    private var resizeGrip: some View {
        Image(systemName: "arrow.down.right")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.white.opacity(0.35))
            .frame(width: Layout.resizeHandle, height: Layout.resizeHandle)
            .background(Circle().fill(.black.opacity(0.25)).frame(width: 18, height: 18))
            .opacity(isFocused ? 1 : 0)
    }

    private func lightColor(_ index: Int) -> Color {
        guard isFocused else { return Color(white: 0.4) }
        switch index {
        case 0: return Color(red: 1.00, green: 0.37, blue: 0.34)
        case 1: return Color(red: 1.00, green: 0.74, blue: 0.18)
        default: return Color(red: 0.16, green: 0.79, blue: 0.25)
        }
    }
}

struct NotesContent: View {
    let text: String
    let showCaret: Bool

    var body: some View {
        ScrollView {
            Text(text + (showCaret ? "▍" : ""))
                .font(.system(size: 15, design: .monospaced))
                .foregroundStyle(Color(white: 0.92))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
        }
        .defaultScrollAnchor(.bottom)
        .background(Color(red: 0.13, green: 0.12, blue: 0.09))
    }
}

struct AboutContent: View {
    private struct Tip: Identifiable {
        let symbol: String
        let text: String
        var id: String { text }
    }

    private let tips: [Tip] = [
        Tip(symbol: "hand.point.up.left", text: "Un deget: mișcă cursorul"),
        Tip(symbol: "hand.tap", text: "Atinge: click"),
        Tip(symbol: "arrow.up.and.down", text: "Două degete: scroll"),
        Tip(symbol: "hand.draw", text: "Ține apăsat și trage: mută fereastra din bara de titlu, redimensionează din colț sau trage slidere în pagini"),
        Tip(symbol: "square.grid.3x3.fill", text: "Prima pictogramă din Dock: toate aplicațiile"),
        Tip(symbol: "pin", text: "Butonul cu pioneză de pe telefon adaugă pagina curentă la aplicații"),
        Tip(symbol: "keyboard", text: "Butonul de tastatură de pe telefon (merge și cu o tastatură Bluetooth)"),
        Tip(symbol: "globe", text: "Scrie o adresă sau o căutare în bara de sus de pe telefon"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("PocketDesk")
                .font(.system(size: 26, weight: .bold))
            Text("Desktopul tău din iPhone.")
                .foregroundStyle(.secondary)
            ForEach(tips) { tip in
                Label(tip.text, systemImage: tip.symbol)
                    .font(.system(size: 14))
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(white: 0.11))
    }
}

// MARK: - Bara de meniu

struct MenuBarView: View {
    @EnvironmentObject var store: DesktopStore

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "square.grid.2x2.fill")
            Text("PocketDesk").fontWeight(.bold)
            Text(store.focusedWindow?.title ?? "Desktop")
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Spacer()
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.ultraThinMaterial)
    }
}

// MARK: - Dock

struct DockView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject var pointer: PointerState
    let screen: CGSize

    var body: some View {
        let count = store.dockApps.count
        let dock = Layout.dockFrame(count: count, screen: screen)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.15)))
                .frame(width: dock.width, height: dock.height)
                .offset(x: dock.minX, y: dock.minY)

            ForEach(Array(store.dockApps.enumerated()), id: \.element.id) { index, app in
                let frame = Layout.dockItemFrame(index: index, count: count, screen: screen)
                DockIcon(app: app,
                         isRunning: store.isRunning(app.id),
                         isHovered: frame.contains(pointer.position))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
        .allowsHitTesting(false)
    }
}

struct DockIcon: View {
    let app: DockApp
    let isRunning: Bool
    let isHovered: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(LinearGradient(colors: [app.color, app.color.opacity(0.72)],
                                     startPoint: .top, endPoint: .bottom))
            Image(systemName: app.symbol)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
        }
        .scaleEffect(isHovered ? 1.14 : 1, anchor: .bottom)
        .overlay(alignment: .bottom) {
            if isRunning {
                Circle().fill(.white.opacity(0.85)).frame(width: 4, height: 4).offset(y: 8)
            }
        }
        .overlay(alignment: .top) {
            if isHovered {
                Text(app.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .fixedSize()
                    .offset(y: -36)
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: isHovered)
    }
}

// MARK: - Cursor

struct CursorLayer: View {
    @ObservedObject var pointer: PointerState

    var body: some View {
        CursorView(pressed: pointer.isPressed)
            .offset(x: pointer.position.x, y: pointer.position.y)
    }
}

struct CursorView: View {
    let pressed: Bool

    var body: some View {
        CursorShape()
            .fill(.white)
            .overlay(CursorShape().stroke(.black, lineWidth: 1.2))
            .frame(width: 14, height: 21)
            .scaleEffect(pressed ? 0.85 : 1, anchor: .topLeading)
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            .allowsHitTesting(false)
    }
}

/// Săgeata clasică, cu vârful în (0, 0), ca poziția cursorului să fie exact vârful.
struct CursorShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 14
        let sy = rect.height / 21
        let points: [CGPoint] = [
            CGPoint(x: 0, y: 0),
            CGPoint(x: 0, y: 17),
            CGPoint(x: 4, y: 13.2),
            CGPoint(x: 7, y: 20),
            CGPoint(x: 9.6, y: 18.9),
            CGPoint(x: 6.7, y: 12.3),
            CGPoint(x: 12.4, y: 12.3),
        ].map { CGPoint(x: $0.x * sx, y: $0.y * sy) }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}
