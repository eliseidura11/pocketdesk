import AVFoundation
import SwiftUI
import UIKit

// MARK: - Ecranul telefonului (trackpad + controale)

final class PhoneSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = PhoneRootViewController()
        #if DEBUG
        if let preview = DesktopPreview.controller() { window.rootViewController = preview }
        #endif
        self.window = window
        window.makeKeyAndVisible()
    }
}

final class PhoneRootViewController: UIViewController {
    /// Ținem înregistrarea în viață cât timp există controller-ul (iOS 27+).
    private var displayRegistration: Any?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let host = UIHostingController(rootView: PhoneControlView().environmentObject(DesktopStore.shared))
        host.view.backgroundColor = .black
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)

        PhonePrompts.shared.host = self
        // Aproape invizibile: prin ele se schimbă volumul și ieșirea audio din Setări.
        for control in [SystemInfo.shared.volumeView, SystemInfo.shared.routePicker] as [UIView] {
            control.alpha = 0.02
            control.isUserInteractionEnabled = false
            control.isAccessibilityElement = false
            view.insertSubview(control, at: 0)
        }
        #if !targetEnvironment(macCatalyst)
        // Fără asta iOS nu raportează volumul; muzica din alte aplicații continuă.
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
        try? AVAudioSession.sharedInstance().setActive(true)
        #endif
        registerExternalDisplay()
    }

    private func registerExternalDisplay() {
        // Începând cu SDK-ul iOS 27, sistemul nu mai conectează automat scena
        // windowExternalDisplayNonInteractive: trebuie înregistrat un accessory.
        #if !targetEnvironment(macCatalyst)
        if #available(iOS 27.0, *) {
            let configuration = UISceneConfiguration(name: nil, sessionRole: .windowExternalDisplayNonInteractive)
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
            let accessory = UISceneAccessory.externalNonInteractive(sceneConfiguration: configuration)
            displayRegistration = registerSceneAccessory(accessory)
        }
        #endif
    }
}

// MARK: - Monitorul extern (desktopul)

final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene,
               willConnectTo session: UISceneSession,
               options connectionOptions: UIScene.ConnectionOptions) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        let host = UIHostingController(rootView: DesktopView().environmentObject(DesktopStore.shared))
        host.view.backgroundColor = .black
        window.rootViewController = host
        // Nu facem fereastra "key": tastatura rămâne pe telefon.
        window.isHidden = false
        self.window = window

        SystemInfo.shared.externalScreen = windowScene.screen
        DesktopStore.shared.externalDisplayConnected(size: windowScene.coordinateSpace.bounds.size)
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        window = nil
        DesktopStore.shared.externalDisplayDisconnected()
        UIApplication.shared.isIdleTimerDisabled = false
    }
}
