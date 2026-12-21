import GameController
import UIKit
import WebKit

/// Paginile de pe monitor nu sunt în fereastra activă a sistemului, așa că s-ar putea să nu
/// vadă controllerul. Îl citim noi și îl trimitem paginii prin `navigator.getGamepads()`.
@MainActor
final class GamepadBridge: NSObject {
    private var link: CADisplayLink?
    private var last = ""
    private weak var lastTarget: WKWebView?
    var target: () -> WKWebView? = { nil }

    func start() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: .GCControllerDidConnect, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: .GCControllerDidDisconnect, object: nil)
        refresh()
    }

    private var pad: GCExtendedGamepad? {
        GCController.current?.extendedGamepad ?? GCController.controllers().lazy.compactMap(\.extendedGamepad).first
    }

    @objc private func refresh() {
        if pad != nil, link == nil {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        } else if pad == nil {
            link?.invalidate()
            link = nil
            send("null,null", to: lastTarget)
            lastTarget = nil
        }
    }

    @objc private func tick() {
        guard let pad else { return }
        let web = target()
        if web !== lastTarget {
            // Fereastra părăsită nu trebuie să rămână cu un buton apăsat.
            send("null,null", to: lastTarget)
            lastTarget = web
            last = ""
        }
        guard let web else { return }
        let axes = [pad.leftThumbstick.xAxis.value, -pad.leftThumbstick.yAxis.value,
                    pad.rightThumbstick.xAxis.value, -pad.rightThumbstick.yAxis.value]
        let buttons: [Float] = [
            pad.buttonA.value, pad.buttonB.value, pad.buttonX.value, pad.buttonY.value,
            pad.leftShoulder.value, pad.rightShoulder.value, pad.leftTrigger.value, pad.rightTrigger.value,
            pad.buttonOptions?.value ?? 0, pad.buttonMenu.value,
            pad.leftThumbstickButton?.value ?? 0, pad.rightThumbstickButton?.value ?? 0,
            pad.dpad.up.value, pad.dpad.down.value, pad.dpad.left.value, pad.dpad.right.value,
            pad.buttonHome?.value ?? 0,
        ]
        let state = "[\(Self.join(axes))],[\(Self.join(buttons))]"
        guard state != last else { return }
        last = state
        send(state, to: web)
    }

    private static func join(_ values: [Float]) -> String {
        values.map { String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), $0) }.joined(separator: ",")
    }

    private func send(_ state: String, to web: WKWebView?) {
        web?.evaluateJavaScript("window.__pdPad && window.__pdPad(\(state)); null", completionHandler: nil)
    }
}
