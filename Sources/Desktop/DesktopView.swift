import SwiftUI

/// Desktopul desenat pe monitorul extern.
struct DesktopView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject private var prefs = Preferences.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let scale = prefs.values.scale
            let size = CGSize(width: geo.size.width / scale, height: geo.size.height / scale)
            ZStack(alignment: .topLeading) {
                Wallpaper()
                    .frame(width: size.width, height: size.height)

                WidgetsView()
                HomeScreenView(pointer: store.pointer)

                if let zone = store.snapPreview {
                    RoundedRectangle(cornerRadius: Layout.windowCorner, style: .continuous)
                        .fill(.white.opacity(0.16))
                        .overlay(RoundedRectangle(cornerRadius: Layout.windowCorner, style: .continuous).strokeBorder(.white.opacity(0.5), lineWidth: 2))
                        .frame(width: zone.width, height: zone.height)
                        .offset(x: zone.minX, y: zone.minY)
                        .zIndex(999_999_998)
                        .transition(.opacity)
                }

                // Ordinea în listă rămâne stabilă; zIndex decide ce e deasupra.
                // Așa WKWebView-urile nu sunt recreate când schimbi fereastra activă.
                ForEach(store.windows) { window in
                    DesktopWindowView(window: window, isFocused: store.focusedID == window.id)
                        .frame(width: window.frame.width, height: window.frame.height)
                        .scaleEffect(window.isMinimized && !reduceMotion ? 0.2 : 1, anchor: .bottom)
                        .opacity(window.isMinimized ? 0 : 1)
                        .offset(x: window.frame.minX, y: window.frame.minY)
                        .zIndex(Double(window.z))
                        .transition(reduceMotion ? .opacity : .scale(scale: 0.86).combined(with: .opacity))
                        .animation(.spring(response: 0.36, dampingFraction: 1), value: window.isMinimized)
                        .animation(.spring(response: 0.36, dampingFraction: 1), value: window.restoreFrame)
                        .animation(.spring(response: 0.36, dampingFraction: 1), value: window.isFullscreen)
                }

                if store.launchpad != nil {
                    LaunchpadView(pointer: store.pointer)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                        .zIndex(999_999_999)
                        .transition(.opacity)
                }

                if !store.isFullscreen {
                    StatusBarView()
                        .frame(width: size.width, height: Layout.menuBarHeight)
                        .zIndex(1_000_000_000)

                    DockView(pointer: store.pointer, screen: size)
                        .zIndex(1_000_000_001)
                }

                if let text = store.searchText {
                    SearchOverlay(text: text).zIndex(1_000_000_002)
                }
                if let menu = store.menu {
                    MenuOverlay(menu: menu, pointer: store.pointer).zIndex(1_000_000_003)
                }
                if let app = store.draggedApp {
                    DraggedIcon(app: app, pointer: store.pointer).zIndex(1_000_000_004)
                }
                if let toast = store.toast {
                    ToastView(text: toast).zIndex(1_000_000_004)
                }

                // Întunecarea și tonul cald din Setări.
                Color.orange.opacity(prefs.values.warmth * 0.24)
                    .overlay(Color.black.opacity(prefs.values.dim))
                    .allowsHitTesting(false)
                    .zIndex(1_000_000_005)

                CursorLayer(pointer: store.pointer)
                    .zIndex(1_000_000_006)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .tint(prefs.accentColor)
            .animation(.easeOut(duration: 0.16), value: store.menu?.items.first?.id)
            .animation(.easeOut(duration: 0.16), value: store.searchText == nil)
            .animation(.easeOut(duration: 0.16), value: store.snapPreview)
            .animation(.spring(response: 0.36, dampingFraction: 1), value: store.toast)
            .animation(.easeOut(duration: 0.2), value: store.isFullscreen)
            .animation(.spring(response: 0.36, dampingFraction: 1), value: store.windows.count)
            .animation(.easeOut(duration: 0.18), value: store.launchpad)
            .onAppear { store.updateScreenSize(geo.size) }
            .onChange(of: geo.size) { _, newSize in store.updateScreenSize(newSize) }
        }
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .environment(\.locale, Locale(identifier: "ro_RO"))
    }
}

// MARK: - Fereastră

struct DesktopWindowView: View {
    @EnvironmentObject var store: DesktopStore
    let window: DesktopWindow
    let isFocused: Bool

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: window.isFullscreen ? 0 : Layout.windowCorner, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 0) {
            titleBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            // Fereastra e material translucid; sticla rămâne pentru Dock și butoane.
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity((isFocused ? 0.75 : 0.85) - Preferences.shared.values.glass * 0.65)
            }
        }
        .clipShape(shape)
        // Muchia prinde lumină de sus, ca sticla.
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(isFocused ? 0.5 : 0.22), .white.opacity(0.08)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1))
        .overlay(alignment: .bottomTrailing) { resizeGrip }
        .shadow(color: .black.opacity(isFocused ? 0.55 : 0.3),
                radius: isFocused ? 30 : 14,
                y: isFocused ? 16 : 6)
    }

    private var titleBar: some View {
        ZStack {
            Color.clear
            Text(window.title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(isFocused ? 0.9 : 0.5))
                .lineLimit(1)
                .padding(.horizontal, 96)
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
        case .web, .system:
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
        case .wallpaper:
            WallpaperPicker()
        case .launchpad, .storeApp:
            EmptyView()
        }
    }

    private var resizeGrip: some View {
        // Mânerul curbat de colț, ca la ferestrele din iPadOS.
        Circle()
            .trim(from: 0.03, to: 0.22)
            .stroke(.white.opacity(0.6), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
            .frame(width: 30, height: 30)
            .padding(5)
            .opacity(isFocused && !window.isFullscreen ? 1 : 0)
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
            Text(text.isEmpty && !showCaret ? "Scrie o notiță" : text + (showCaret ? "▍" : ""))
                .font(.system(size: 17))
                .foregroundStyle(Color(white: 0.92))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
        }
        .defaultScrollAnchor(.bottom)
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
        Tip(symbol: "cursorarrow.click.2", text: "Atinge cu două degete: click dreapta"),
        Tip(symbol: "apps.iphone", text: "Ține apăsat pe o iconiță și trage: o așezi pe ecran sau în Dock"),
        Tip(symbol: "rectangle.split.2x1", text: "Trage o fereastră în marginea ecranului ca să o lipești"),
        Tip(symbol: "gearshape", text: "Setări: ecran, sunet, conexiune, widget-uri și scurtături"),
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
    }
}

// MARK: - Ecranul principal

struct HomeScreenView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject var pointer: PointerState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(store.homeLayout.items) { item in
                LabeledIcon(app: item.app, size: Preferences.shared.values.iconSize, showsLabel: Preferences.shared.values.labels, hovered: item.frame.contains(pointer.position))
                    .frame(width: item.frame.width, height: item.frame.height, alignment: .top)
                    .opacity(store.iconDrag?.id == item.app.id ? 0.3 : 1)
                    .offset(x: item.frame.minX, y: item.frame.minY)
                    .animation(.spring(response: 0.34, dampingFraction: 1), value: item.frame)
            }
        }
    }
}

/// Iconița trasă, sub cursor.
struct DraggedIcon: View {
    let app: DockApp
    @ObservedObject var pointer: PointerState

    var body: some View {
        let size = Preferences.shared.values.iconSize * 1.12
        AppIcon(app: app, size: size)
            .shadow(color: .black.opacity(0.4), radius: 18, y: 10)
            .offset(x: pointer.position.x - size / 2, y: pointer.position.y - size / 2)
    }
}

struct LabeledIcon: View {
    let app: DockApp
    let size: CGFloat
    var showsLabel = true
    let hovered: Bool

    var body: some View {
        VStack(spacing: 8) {
            AppIcon(app: app, size: size)
                .shadow(color: .black.opacity(0.22), radius: 7, y: 3)
                .scaleEffect(hovered ? 1.08 : 1)
            Text(app.name)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                .lineLimit(1)
                .opacity(showsLabel ? 1 : 0)
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovered)
    }
}

// MARK: - Dock

struct DockView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject var pointer: PointerState
    let screen: CGSize

    var body: some View {
        let apps = store.dockApps
        let dock = Layout.dockFrame(count: apps.count, screen: screen)
        ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: dock.width, height: dock.height)
                .glass(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .offset(x: dock.minX, y: dock.minY)
                .animation(.spring(response: 0.34, dampingFraction: 1), value: dock)

            // Linia dintre aplicațiile fixe și cele deschise recent.
            let divider = Layout.dockItemFrame(index: store.pinnedDock.count, count: apps.count, screen: screen)
            Capsule()
                .fill(.white.opacity(0.3))
                .frame(width: 1, height: 44)
                .offset(x: divider.minX - Layout.dockSpacing / 2, y: divider.midY - 22)

            ForEach(Array(apps.enumerated()), id: \.element.id) { index, app in
                let frame = Layout.dockItemFrame(index: index, count: apps.count, screen: screen)
                let hovered = frame.contains(pointer.position)
                AppIcon(app: app, size: Layout.dockIcon)
                    .scaleEffect(hovered ? 1.1 : 1)
                    .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovered)
                    .opacity(store.iconDrag?.id == app.id ? 0.3 : 1)
                    .offset(x: frame.minX, y: frame.minY)
                    .animation(.spring(response: 0.34, dampingFraction: 1), value: frame)
            }
        }
        .frame(width: screen.width, height: screen.height, alignment: .topLeading)
    }
}

// MARK: - Cursor

/// Cursorul rotund din iPadOS, centrat pe punctul în care se dă click.
struct CursorLayer: View {
    @ObservedObject var pointer: PointerState

    var body: some View {
        Circle()
            .fill(Color(white: 0.75).opacity(0.65))
            .overlay(Circle().strokeBorder(.black.opacity(0.35), lineWidth: 1))
            .overlay(Circle().inset(by: 1).strokeBorder(.white.opacity(0.7), lineWidth: 1))
            .frame(width: 22, height: 22)
            .scaleEffect(pointer.isPressed ? 0.8 : 1)
            .shadow(color: .black.opacity(0.3), radius: 2)
            .offset(x: pointer.position.x - 11, y: pointer.position.y - 11)
            .animation(.easeOut(duration: 0.12), value: pointer.isPressed)
    }
}
