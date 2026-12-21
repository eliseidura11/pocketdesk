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
/// - două degete: scroll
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
        backgroundColor = UIColor(white: 0.1, alpha: 1)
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

        for recognizer in [move, scroll, tap, hold] {
            recognizer.delegate = self
            addGestureRecognizer(recognizer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func addHint() {
        let label = UILabel()
        label.text = "Trackpad\nun deget: cursor · atinge: click\ndouă degete: scroll · ține și trage: mută"
        label.numberOfLines = 0
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 13, weight: .medium)
        label.textColor = UIColor(white: 1, alpha: 0.25)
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
    var onKey: ((SpecialKey, Bool) -> Void)?

    var hasText: Bool { true }
    override var canBecomeFirstResponder: Bool { true }

    func insertText(_ text: String) { onInsert?(text) }
    func deleteBackward() { onDelete?() }

    private static let keys: [UIKeyboardHIDUsage: SpecialKey] = [
        .keyboardLeftArrow: .left, .keyboardRightArrow: .right, .keyboardUpArrow: .up,
        .keyboardDownArrow: .down, .keyboardEscape: .escape, .keyboardTab: .tab,
    ]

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
            guard let code = press.key?.keyCode, let key = Self.keys[code] else { return true }
            onKey?(key, down)
            return false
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
    let onKey: (SpecialKey, Bool) -> Void

    func makeUIView(context: Context) -> KeyCaptureView {
        let view = KeyCaptureView()
        view.onInsert = onInsert
        view.onDelete = onDelete
        view.onKey = onKey
        return view
    }

    func updateUIView(_ view: KeyCaptureView, context: Context) {
        view.onInsert = onInsert
        view.onDelete = onDelete
        view.onKey = onKey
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
