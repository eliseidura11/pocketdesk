import SwiftUI

struct LaunchpadView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject var pointer: PointerState

    var body: some View {
        let layout = store.launchpadLayout
        ZStack(alignment: .topLeading) {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.35)
            ForEach(layout.headers) { header in
                Text(header.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .offset(x: header.origin.x, y: header.origin.y - store.launchpadScroll)
            }
            ForEach(layout.items) { item in
                let frame = item.frame.offsetBy(dx: 0, dy: -store.launchpadScroll)
                cell(item.app, hovered: frame.contains(pointer.position))
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    private func cell(_ app: DockApp, hovered: Bool) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 15, style: .continuous).fill(app.color.gradient)
                Image(systemName: app.symbol)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: LaunchpadLayout.icon, height: LaunchpadLayout.icon)
            .scaleEffect(hovered ? 1.1 : 1)
            Text(app.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 4)
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hovered)
    }
}
