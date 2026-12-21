import AVFoundation
import AVKit
import GameController
import MediaPlayer
import Network
import UIKit

/// Tot ce poate afla o aplicație despre telefon, fără permisiuni speciale.
@MainActor
final class SystemInfo {
    static let shared = SystemInfo()

    private let monitor = NWPathMonitor()
    private var path: NWPath?
    private(set) var speed = ""
    weak var externalScreen: UIScreen?

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        monitor.pathUpdateHandler = { path in Task { @MainActor in SystemInfo.shared.path = path } }
        monitor.start(queue: DispatchQueue(label: "pocketdesk.info"))
    }

    // MARK: Rețea

    var isOnline: Bool { path?.status == .satisfied }

    var networkName: String {
        guard let path, path.status == .satisfied else { return "Fără internet" }
        if path.usesInterfaceType(.wiredEthernet) { return "Ethernet" }
        if path.usesInterfaceType(.wifi) { return "Wi-Fi" }
        if path.usesInterfaceType(.cellular) { return "Date mobile" }
        return "Altă conexiune"
    }

    private var localIP: String {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return "–" }
        defer { freeifaddrs(list) }
        var found = "–"
        var cursor = list
        while let item = cursor {
            defer { cursor = item.pointee.ifa_next }
            guard let address = item.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.pointee.ifa_name).hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                found = String(cString: host)
            }
        }
        return found
    }

    func testSpeed() {
        guard speed != "Se testează…", let url = URL(string: "https://speed.cloudflare.com/__down?bytes=25000000") else { return }
        speed = "Se testează…"
        Task {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
            let start = Date()
            if let (data, response) = try? await URLSession.shared.data(for: request),
               (response as? HTTPURLResponse)?.statusCode == 200, data.count > 100_000 {
                let megabits = Double(data.count) * 8 / 1_000_000 / Date().timeIntervalSince(start)
                speed = "\(megabits.formatted(.number.precision(.fractionLength(megabits < 10 ? 1 : 0)))) Mbps"
            } else {
                speed = "Nu a mers"
            }
        }
    }

    // MARK: Sunet

    /// Trebuie să stea în ecranul telefonului, altfel iOS ignoră schimbarea volumului.
    let volumeView = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
    let routePicker = AVRoutePickerView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    var volume: Double {
        get { Double(AVAudioSession.sharedInstance().outputVolume) }
        set { volumeView.subviews.compactMap { $0 as? UISlider }.first?.value = Float(min(max(newValue, 0), 1)) }
    }

    func showRoutes() {
        routePicker.subviews.compactMap { $0 as? UIButton }.first?.sendActions(for: .touchUpInside)
    }

    private var routeName: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Difuzor"
    }

    // MARK: Telefon

    var memoryMB: Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : 0
    }

    var thermalName: String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "Normală"
        case .fair: return "Ușor cald"
        case .serious: return "Cald"
        case .critical: return "Prea cald"
        @unknown default: return "–"
        }
    }

    var battery: Int { Int((UIDevice.current.batteryLevel * 100).rounded()) }
    var isCharging: Bool { [.charging, .full].contains(UIDevice.current.batteryState) }

    private var diskFree: String {
        let values = try? URL.documentsDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return (values?.volumeAvailableCapacityForImportantUsage ?? 0).formatted(.byteCount(style: .file))
    }

    func snapshot(space: CGSize) -> [String: Any] {
        let size = externalScreen?.currentMode?.size ?? space
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return [
            "net": ["status": isOnline ? "Conectat" : "Deconectat", "type": networkName, "ip": localIP,
                    "saver": path?.isConstrained == true ? "Pornit" : "Oprit", "speed": speed],
            "audio": ["volume": volume, "route": routeName],
            "display": ["native": "\(Int(size.width)) × \(Int(size.height))",
                        "space": "\(Int(space.width)) × \(Int(space.height))",
                        "hz": externalScreen.map { "\($0.maximumFramesPerSecond) Hz" } ?? "–",
                        "brightness": Double(UIScreen.main.brightness)],
            "input": ["mouse": GCMouse.mice().isEmpty ? "Neconectat" : "Conectat",
                      "keyboard": GCKeyboard.coalesced == nil ? "Neconectată" : "Conectată",
                      "pad": GCController.controllers().first?.vendorName ?? "Neconectat"],
            "about": ["version": version, "device": UIDevice.current.name,
                      "system": "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)",
                      "battery": battery < 0 ? "–" : "\(battery)%\(isCharging ? ", se încarcă" : "")",
                      "thermal": thermalName, "memory": "\(memoryMB) MB", "disk": diskFree],
        ]
    }

    /// Ecranele de Wi-Fi și Bluetooth nu au o adresă oficială; dacă nu merg, deschidem Setările aplicației.
    func openSettings(_ pane: String) {
        let fallback = { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
        guard let url = URL(string: "App-Prefs:root=\(pane)") else { return fallback() }
        UIApplication.shared.open(url) { opened in if !opened { fallback() } }
    }
}
