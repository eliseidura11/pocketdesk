import SwiftUI
import UIKit

// MARK: - Trackpad

struct TrackpadSurface: UIViewRepresentable {
    @EnvironmentObject var store: DesktopStore

    func makeUIView(context: Context) -> TrackpadUIView {
        TrackpadUIView(store: store)
    }

    func updateUIView(_ uiView: TrackpadUIView, context: Context) {}
}

/// Gesturi:
/// - un deget: mișcă cursorul (cu accelerație)
/// - atingere: click
/// - două degete: scroll; atingere cu două degete: click dreapta
/// - ține apăsat ~0,35 s, apoi trage: drag (mută / redimensionează ferestre)
final class TrackpadUIView: UIView, UIGestureRecognizerDelegate {
    private let store: DesktopStore
    private var isDragging = false
    private var lastHoldPoint: CGPoint = .zero
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let heavyHaptic = UIImpactFeedbackGenerator(style: .medium)

    init(store: DesktopStore) {
        self.store = store
        super.init(frame: .zero)
        backgroundColor = .clear
        isMultipleTouchEnabled = true
        addHint()

        let move = UIPanGestureRecognizer(target: self, action: #selector(handleMove(_:)))
        move.minimumNumberOfTouches = 1
        move.maximumNumberOfTouches = 1

        let scroll = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
        scroll.minimumNumberOfTouches = 2
        scroll.maximumNumberOfTouches = 2

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))

        let hold = UILongPressGestureRecognizer(target: self, action: #selector(handleHold(_:)))
        hold.minimumPressDuration = 0.35
        hold.allowableMovement = 10

        let secondary = UITapGestureRecognizer(target: self, action: #selector(handleSecondaryTap(_:)))
        secondary.numberOfTouchesRequired = 2

        for recognizer in [move, scroll, tap, secondary, hold] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func addHint() {
        let label = UILabel()
        label.text = "Trackpad\nun deget: cursor · atinge: click\ndouă degete: scroll sau click dreapta\nține și trage: mută"
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = UIColor(white: 1, alpha: 0.55)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.isUserInteractionEnabled = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: centerXAnchor),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
        ])
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UILongPressGestureRecognizer || otherGestureRecognizer is UILongPressGestureRecognizer
    }

    @objc private func handleMove(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        guard !isDragging else { return }
        let velocity = gesture.velocity(in: self)
        let speed = hypot(velocity.x, velocity.y)
        let acceleration = 1 + min(speed / 1400, 1.5)
        store.moveCursor(by: CGPoint(x: translation.x * acceleration, y: translation.y * acceleration))
    }

    @objc private func handleScroll(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        store.scroll(by: translation)
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        lightHaptic.impactOccurred()
        store.primaryClick()
    }

    @objc private func handleSecondaryTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        heavyHaptic.impactOccurred()
        store.secondaryClick()
    }

    @objc private func handleHold(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            isDragging = true
            lastHoldPoint = point
            heavyHaptic.impactOccurred()
            store.beginDrag()
        case .changed:
            let delta = CGPoint(x: point.x - lastHoldPoint.x, y: point.y - lastHoldPoint.y)
            lastHoldPoint = point
            store.dragMoved(by: delta)
        case .ended, .cancelled, .failed:
            if isDragging {
                isDragging = false
                store.endDrag()
            }
        default:
            break
        }
    }
}

// MARK: - Captura tastaturii

/// O vedere invizibilă care primește textul de la tastatura de pe ecran
/// sau de la o tastatură Bluetooth și îl trimite spre fereastra activă.
final class KeyCaptureView: UIView, UIKeyInput {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onKey: ((KeyStroke, Bool) -> Void)?
    /// Într-un joc pe tot ecranul toate tastele trec ca apăsare/ridicare, nu ca text.
    var wantsRawKeys: () -> Bool = { false }

    var hasText: Bool { true }
    override var canBecomeFirstResponder: Bool { true }

    func insertText(_ text: String) { if !wantsRawKeys() { onInsert?(text) } }
    func deleteBackward() { if !wantsRawKeys() { onDelete?() } }

    /// Trimise mereu: tastele pe care insertText nu le vede.
    private static let special: [UIKeyboardHIDUsage: (String, Int)] = [
        .keyboardLeftArrow: ("ArrowLeft", 37), .keyboardUpArrow: ("ArrowUp", 38),
        .keyboardRightArrow: ("ArrowRight", 39), .keyboardDownArrow: ("ArrowDown", 40),
        .keyboardEscape: ("Escape", 27), .keyboardTab: ("Tab", 9), .keyboardF1: ("F1", 112),
        .keyboardHome: ("Home", 36), .keyboardEnd: ("End", 35),
        .keyboardPageUp: ("PageUp", 33), .keyboardPageDown: ("PageDown", 34),
        .keyboardDeleteForward: ("Delete", 46),
    ]
    /// Trimise doar împreună cu ⌘ sau ⌃.
    private static let punctuation: [UIKeyboardHIDUsage: (String, String, Int)] = [
        .keyboardSlash: ("/", "Slash", 191), .keyboardComma: (",", "Comma", 188), .keyboardPeriod: (".", "Period", 190),
        .keyboardOpenBracket: ("[", "BracketLeft", 219), .keyboardCloseBracket: ("]", "BracketRight", 221),
        .keyboardHyphen: ("-", "Minus", 189), .keyboardEqualSign: ("=", "Equal", 187),
        .keyboardGraveAccentAndTilde: ("`", "Backquote", 192), .keyboardBackslash: ("\\", "Backslash", 220),
        .keyboardReturnOrEnter: ("Enter", "Enter", 13), .keyboardDeleteOrBackspace: ("Backspace", "Backspace", 8),
        .keyboardSpacebar: (" ", "Space", 32),
    ]
    private static let modifiers: [UIKeyboardHIDUsage: (String, String, Int)] = [
        .keyboardLeftShift: ("Shift", "ShiftLeft", 16), .keyboardRightShift: ("Shift", "ShiftRight", 16),
        .keyboardLeftControl: ("Control", "ControlLeft", 17), .keyboardLeftAlt: ("Alt", "AltLeft", 18),
    ]
    private var repeater: Timer?

    private static func stroke(_ key: UIKey, raw everything: Bool) -> KeyStroke? {
        let flags = key.modifierFlags
        let shortcut = everything || flags.contains(.command) || flags.contains(.control)
        var stroke: KeyStroke
        let raw = key.keyCode.rawValue
        if let (name, code) = special[key.keyCode] {
            stroke = KeyStroke(name: name, code: name, keyCode: code)
        } else if everything, let (name, code, keyCode) = modifiers[key.keyCode] {
            stroke = KeyStroke(name: name, code: code, keyCode: keyCode)
        } else if !shortcut {
            return nil
        } else if let (name, code, keyCode) = punctuation[key.keyCode] {
            stroke = KeyStroke(name: name, code: code, keyCode: keyCode)
        } else if (4...29).contains(raw), let letter = UnicodeScalar(raw - 4 + 65).map(String.init) {
            stroke = KeyStroke(name: flags.contains(.shift) ? letter : letter.lowercased(), code: "Key" + letter, keyCode: raw - 4 + 65)
        } else if (30...39).contains(raw) {
            let digit = (raw - 29) % 10
            stroke = KeyStroke(name: String(digit), code: "Digit\(digit)", keyCode: 48 + digit)
        } else {
            return nil
        }
        stroke.command = flags.contains(.command)
        stroke.control = flags.contains(.control)
        stroke.shift = flags.contains(.shift)
        stroke.option = flags.contains(.alternate)
        return stroke
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: true)
        if !rest.isEmpty { super.pressesBegan(rest, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: false)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let rest = forward(presses, down: false)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    /// Trimite tastele speciale și întoarce ce a rămas pentru sistem.
    private func forward(_ presses: Set<UIPress>, down: Bool) -> Set<UIPress> {
        presses.filter { press in
            guard let key = press.key, let stroke = Self.stroke(key, raw: wantsRawKeys()) else { return true }
            repeater?.invalidate()
            onKey?(stroke, down)
            // iOS nu repetă tastele ținute apăsat, deci o facem noi pentru săgeți și ștergere.
            if down, stroke.name.hasPrefix("Arrow") || stroke.name == "Delete" {
                repeater = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.startRepeating(stroke) }
                }
            }
            return false
        }
    }

    private func startRepeating(_ stroke: KeyStroke) {
        repeater = Timer.scheduledTimer(withTimeInterval: 0.045, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.isFirstResponder else { return timer.invalidate() }
                self.onKey?(stroke, true)
            }
        }
    }

    // UITextInputTraits
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var keyboardAppearance: UIKeyboardAppearance = .dark
}

struct KeyCaptureRepresentable: UIViewRepresentable {
    @Binding var isActive: Bool
    let onInsert: (String) -> Void
    let onDelete: () -> Void
    let onKey: (KeyStroke, Bool) -> Void
    let wantsRawKeys: () -> Bool

    func makeUIView(context: Context) -> KeyCaptureView {
        let view = KeyCaptureView()
        view.onInsert = onInsert
        view.onDelete = onDelete
        view.onKey = onKey
        view.wantsRawKeys = wantsRawKeys
        return view
    }

    func updateUIView(_ view: KeyCaptureView, context: Context) {
        view.onInsert = onInsert
        view.onDelete = onDelete
        view.onKey = onKey
        view.wantsRawKeys = wantsRawKeys
        let shouldBeActive = isActive
        DispatchQueue.main.async {
            if shouldBeActive, !view.isFirstResponder {
                view.becomeFirstResponder()
            } else if !shouldBeActive, view.isFirstResponder {
                view.resignFirstResponder()
            }
        }
    }
}
