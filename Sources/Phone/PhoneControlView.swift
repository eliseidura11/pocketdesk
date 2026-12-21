import SwiftUI

/// Ce vezi pe iPhone: bara de adrese, butoane și trackpad-ul.
struct PhoneControlView: View {
    @EnvironmentObject var store: DesktopStore
    @State private var address = ""
    @State private var keyboardOn = false
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            header
            if store.isExternalConnected {
                addressBar
                toolbar
                TrackpadSurface()
                    .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 34, style: .continuous))
                    .overlay(GlassEdge(shape: RoundedRectangle(cornerRadius: 34, style: .continuous)))
                speedSlider
            } else {
                notConnected
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            // Același fundal ca pe monitor, estompat.
            Wallpaper()
                .blur(radius: 40, opaque: true)
                .overlay(.black.opacity(0.25))
                .ignoresSafeArea()
        }
        .background(
            KeyCaptureRepresentable(isActive: $keyboardOn,
                                    onInsert: { store.type($0) },
                                    onDelete: { store.backspace() },
                                    onKey: { store.press($0, down: $1) },
                                    wantsRawKeys: { store.wantsRawKeys })
                .frame(width: 1, height: 1)
                .opacity(0.01)
        )
        .preferredColorScheme(.dark)
        .onChange(of: store.keyboardRequests) { _, _ in
            addressFocused = false
            keyboardOn = true
        }
        .onChange(of: addressFocused) { _, focused in
            if focused { keyboardOn = false }
        }
        .onChange(of: store.isExternalConnected) { _, connected in
            if !connected { keyboardOn = false }
        }
    }

    private var header: some View {
        HStack {
            Text("PocketDesk")
                .font(.system(size: 28, weight: .bold))
            Spacer()
            if store.isExternalConnected {
                Button { if let app = Catalog.app("settings") { store.activate(app: app) } } label: {
                    Image(systemName: "gearshape.fill").font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .glass(Circle(), interactive: true)
                .accessibilityLabel("Setări")
            }
            HStack(spacing: 6) {
                Circle()
                    .fill(store.isExternalConnected ? Color.green : Color.gray)
                    .frame(width: 8, height: 8)
                Text(store.isExternalConnected
                     ? "Monitor · \(String(Int(store.screenSize.width)))×\(String(Int(store.screenSize.height)))"
                     : "Fără monitor")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .glass(Capsule())
        }
    }

    private var addressBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Caută sau scrie o adresă", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit {
                    store.openAddress(address)
                    address = ""
                    addressFocused = false
                }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .glass(Capsule())
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            toolButton("house.fill", label: "Ecranul principal") { store.goHome() }
            toolButton("magnifyingglass", label: "Caută") { store.toggleSearch() }
            toolButton("chevron.left", label: "Înapoi") { store.goBack() }
            toolButton("arrow.clockwise", label: "Reîncarcă") { store.reload() }
            toolButton("plus.square.on.square", label: "Fereastră nouă") { store.newBrowserWindow() }
            toolButton("pin", label: "Adaugă sau scoate pagina din aplicații") { store.togglePin() }
            toolButton(keyboardOn ? "keyboard.chevron.compact.down" : "keyboard", label: "Tastatură", highlighted: keyboardOn) {
                addressFocused = false
                keyboardOn.toggle()
            }
        }
    }

    private func toolButton(_ symbol: String, label: String, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 46)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(Capsule(), interactive: true, tint: highlighted ? .accentColor.opacity(0.6) : nil)
        .accessibilityLabel(label)
    }

    private var speedSlider: some View {
        HStack(spacing: 10) {
            Image(systemName: "tortoise.fill").foregroundStyle(.secondary)
            Slider(value: $store.sensitivity, in: 1...4)
            Image(systemName: "hare.fill").foregroundStyle(.secondary)
        }
        .padding(.horizontal, 4)
    }

    private var notConnected: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "display")
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(.secondary)
            Text("Conectează un monitor")
                .font(.system(size: 20, weight: .semibold))
            Text("Folosește un cablu USB-C către HDMI sau DisplayPort, ori AirPlay (Oglindire ecran). Desktopul apare pe monitor, iar telefonul devine trackpad.")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 12)
    }
}
