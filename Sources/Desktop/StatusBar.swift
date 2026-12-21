import Network
import SwiftUI

@MainActor
final class SystemStatus: ObservableObject {
    @Published private(set) var battery: Float = -1
    @Published private(set) var charging = false
    @Published private(set) var network = "wifi"
    private let monitor = NWPathMonitor()

    init() {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh), name: UIDevice.batteryLevelDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: UIDevice.batteryStateDidChangeNotification, object: nil)
        refresh()
        monitor.pathUpdateHandler = { [weak self] path in
            let symbol = path.status != .satisfied ? "wifi.slash"
                : path.usesInterfaceType(.cellular) ? "antenna.radiowaves.left.and.right" : "wifi"
            Task { @MainActor in self?.network = symbol }
        }
        monitor.start(queue: DispatchQueue(label: "pocketdesk.network"))
    }

    @objc private func refresh() {
        battery = UIDevice.current.batteryLevel
        charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
    }

    var batterySymbol: String {
        if charging { return "battery.100percent.bolt" }
        switch battery {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

/// Bara de stare din iPadOS: ora și data în stânga, rețeaua și bateria în dreapta.
struct StatusBarView: View {
    @StateObject private var status = SystemStatus()

    var body: some View {
        HStack(spacing: 8) {
            TimelineView(.everyMinute) { context in
                HStack(spacing: 8) {
                    Text(context.date, format: .dateTime.hour().minute())
                    Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                }
            }
            Spacer()
            Image(systemName: status.network)
            if status.battery >= 0 {
                Text("\(Int((status.battery * 100).rounded()))%")
                Image(systemName: status.batterySymbol).symbolRenderingMode(.hierarchical)
            }
            Image(systemName: "magnifyingglass").padding(.leading, 8)
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.35), radius: 3)
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
