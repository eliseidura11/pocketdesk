import GameController

/// Mouse cu fir sau Bluetooth, citit direct: iOS nu îi duce cursorul pe monitor.
@MainActor
final class MouseBridge: NSObject {
    private weak var store: DesktopStore?

    func start(_ store: DesktopStore) {
        self.store = store
        NotificationCenter.default.addObserver(self, selector: #selector(attach), name: .GCMouseDidConnect, object: nil)
        attach()
    }

    @objc private func attach() {
        for mouse in GCMouse.mice() {
            guard let input = mouse.mouseInput else { continue }
            input.mouseMovedHandler = { [weak self] _, dx, dy in
                MainActor.assumeIsolated {
                    guard let store = self?.store else { return }
                    let delta = CGPoint(x: CGFloat(dx) * 0.5, y: -CGFloat(dy) * 0.5)
                    if store.pointer.isPressed { store.dragMoved(by: delta) } else { store.moveCursor(by: delta) }
                }
            }
            input.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated {
                    if pressed { self?.store?.beginDrag() } else { self?.store?.endDrag() }
                }
            }
            input.rightButton?.pressedChangedHandler = { [weak self] _, _, pressed in
                MainActor.assumeIsolated { if pressed { self?.store?.secondaryClick() } }
            }
            input.scroll.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated { self?.store?.scroll(by: CGPoint(x: CGFloat(x) * 12, y: CGFloat(y) * 12)) }
            }
        }
    }
}
