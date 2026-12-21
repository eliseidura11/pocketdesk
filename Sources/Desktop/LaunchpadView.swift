import SwiftUI

struct LaunchpadView: View {
    @EnvironmentObject var store: DesktopStore
    @ObservedObject var pointer: PointerState

    var body: some View {
        let layout = store.launchpadLayout
        ZStack(alignment: .topLeading) {
            // Fundalul estompat, ca în App Library.
            Wallpaper().blur(radius: 60, opaque: true)
            Color.black.opacity(0.18)
            ForEach(layout.headers) { header in
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(.white.opacity(0.14))
                    .overlay(GlassEdge(shape: RoundedRectangle(cornerRadius: 28, style: .continuous)))
                    .frame(width: header.box.width, height: header.box.height)
                    .offset(x: header.box.minX, y: header.box.minY - store.launchpadScroll)
                Text(header.title)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .offset(x: header.origin.x, y: header.origin.y - store.launchpadScroll)
            }
            ForEach(layout.items) { item in
                let frame = item.frame.offsetBy(dx: 0, dy: -store.launchpadScroll)
                LabeledIcon(app: item.app, size: LaunchpadLayout.icon, hovered: frame.contains(pointer.position))
                    .frame(width: frame.width, height: frame.height, alignment: .top)
                    .offset(x: frame.minX, y: frame.minY)
            }
        }
    }
}
