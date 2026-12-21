import Photos
import SwiftUI

@MainActor
struct WidgetLayout {
    struct Item: Identifiable {
        let id: String
        let frame: CGRect
    }
    static let side: CGFloat = 176, gap: CGFloat = 18
    static let medium: Set<String> = ["weather", "notes"]

    private(set) var items: [Item] = []
    private(set) var bottom: CGFloat

    init(ids: [String], screen: CGSize) {
        let left = screen.width * 0.09, right = screen.width * 0.91
        var x = left, y = Layout.menuBarHeight + 34
        bottom = Layout.menuBarHeight + 14
        for id in ids {
            let width = Self.medium.contains(id) ? Self.side * 2 + Self.gap : Self.side
            if x + width > right, x > left {
                x = left
                y += Self.side + Self.gap
            }
            items.append(Item(id: id, frame: CGRect(x: x, y: y, width: width, height: Self.side)))
            x += width + Self.gap
            bottom = y + Self.side
        }
    }
}

struct WidgetsView: View {
    @EnvironmentObject var store: DesktopStore

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(store.widgetLayout.items) { item in
                WidgetCard(id: item.id)
                    .frame(width: item.frame.width, height: item.frame.height)
                    .scaleEffect(store.draggedWidget == item.id ? 1.05 : 1)
                    .offset(x: item.frame.minX, y: item.frame.minY)
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 1), value: Preferences.shared.values.widgets)
        .animation(.spring(response: 0.3, dampingFraction: 1), value: store.draggedWidget)
    }
}

struct WidgetCard: View {
    @EnvironmentObject var store: DesktopStore
    let id: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background(.black.opacity(0.22))
            .clipShape(shape)
            .glass(shape)
            .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
    }

    @ViewBuilder
    private var content: some View {
        switch id {
        case "clock": ClockWidget()
        case "weather": WeatherWidget()
        case "calendar": CalendarWidget()
        case "battery": BatteryWidget()
        case "photo": PhotoWidget()
        case "notes":
            VStack(alignment: .leading, spacing: 8) {
                Label("Notițe", systemImage: "note.text").font(.system(size: 14, weight: .semibold)).foregroundStyle(.yellow)
                Text(store.notesText.isEmpty ? "Nicio notiță" : store.notesText).font(.system(size: 15)).lineLimit(6)
                Spacer(minLength: 0)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        default: SystemWidget()
        }
    }
}

private struct ClockWidget: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let parts = Calendar.current.dateComponents([.hour, .minute, .second], from: context.date)
            let second = Double(parts.second ?? 0), minute = Double(parts.minute ?? 0) + second / 60
            let hour = Double((parts.hour ?? 0) % 12) + minute / 60
            ZStack {
                Circle().fill(.white)
                ForEach(1..<13) { number in
                    let angle = Double(number) * .pi / 6
                    Text("\(number)")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.black)
                        .offset(x: sin(angle) * 57, y: -cos(angle) * 57)
                }
                hand(length: 36, width: 5, color: .black, turn: hour / 12)
                hand(length: 54, width: 4, color: .black, turn: minute / 60)
                hand(length: 60, width: 1.5, color: .orange, turn: second / 60)
                Circle().fill(.orange).frame(width: 7, height: 7)
            }
            .padding(14)
        }
    }

    private func hand(length: CGFloat, width: CGFloat, color: Color, turn: Double) -> some View {
        Capsule().fill(color).frame(width: width, height: length).offset(y: -length / 2).rotationEffect(.degrees(turn * 360))
    }
}

private struct CalendarWidget: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            let calendar = Calendar.current, today = context.date
            let start = calendar.dateInterval(of: .month, for: today)?.start ?? today
            let blanks = (calendar.component(.weekday, from: start) + 5) % 7
            let days = calendar.range(of: .day, in: .month, for: today)?.count ?? 30
            let current = calendar.component(.day, from: today)
            VStack(alignment: .leading, spacing: 5) {
                Text(today, format: .dateTime.month(.wide)).textCase(.uppercase)
                    .font(.system(size: 13, weight: .bold)).foregroundStyle(.red)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 2) {
                    ForEach(Array(["L", "M", "M", "J", "V", "S", "D"].enumerated()), id: \.offset) { _, day in
                        Text(day).foregroundStyle(.white.opacity(0.6))
                    }
                    ForEach(0..<(blanks + days), id: \.self) { index in
                        let day = index - blanks + 1
                        Text(day > 0 ? "\(day)" : " ")
                            .frame(width: 19, height: 17)
                            .background(Circle().fill(day == current ? .red : .clear).frame(width: 19, height: 19))
                    }
                }
                .font(.system(size: 11, weight: .semibold))
            }
            .padding(14)
        }
    }
}

private struct BatteryWidget: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { _ in
            let info = SystemInfo.shared, level = max(0, info.battery)
            VStack(spacing: 8) {
                ZStack {
                    Circle().stroke(.white.opacity(0.2), lineWidth: 9)
                    Circle().trim(from: 0, to: Double(level) / 100)
                        .stroke(level <= 20 ? .red : .green, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: info.isCharging ? "bolt.fill" : "iphone").font(.system(size: 26, weight: .medium))
                }
                .frame(width: 86, height: 86)
                Text(info.battery < 0 ? "–" : "\(level)%").font(.system(size: 20, weight: .semibold))
                Text(info.thermalName).font(.system(size: 13)).foregroundStyle(.white.opacity(0.7))
            }
        }
    }
}

private struct SystemWidget: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 3)) { _ in
            VStack(alignment: .leading, spacing: 9) {
                Label("Sistem", systemImage: "cpu").font(.system(size: 14, weight: .semibold)).foregroundStyle(.cyan)
                line("Memorie", "\(SystemInfo.shared.memoryMB) MB")
                line("Rețea", SystemInfo.shared.networkName)
                line("Ferestre", "\(DesktopStore.shared.windows.count)")
                Spacer(minLength: 0)
            }
            .padding(16)
        }
    }

    private func line(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 12)).foregroundStyle(.white.opacity(0.65))
            Text(value).font(.system(size: 16, weight: .semibold)).lineLimit(1)
        }
    }
}

private struct PhotoWidget: View {
    @State private var asset: PHAsset?

    var body: some View {
        ZStack {
            if let asset {
                AssetImage(asset: asset, pixels: CGSize(width: 500, height: 500), fill: true)
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 28))
                    Text("Deschide Poze ca să dai acces").font(.system(size: 13)).multilineTextAlignment(.center)
                }
                .padding(14)
            }
        }
        .frame(width: WidgetLayout.side, height: WidgetLayout.side)
        .clipped()
        .task {
            while !Task.isCancelled {
                if [.authorized, .limited].contains(PHPhotoLibrary.authorizationStatus(for: .readWrite)) {
                    let options = PHFetchOptions()
                    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                    options.fetchLimit = 60
                    let recent = PHAsset.fetchAssets(with: .image, options: options)
                    if recent.count > 0 { asset = recent.object(at: Int.random(in: 0..<recent.count)) }
                }
                try? await Task.sleep(for: .seconds(asset == nil ? 10 : 600))
            }
        }
    }
}

// MARK: - Vreme

@MainActor
final class WeatherModel: ObservableObject {
    static let shared = WeatherModel()

    struct Day: Identifiable { let id: Date; let code: Int; let high: Int; let low: Int }
    @Published private(set) var temperature: Int?
    @Published private(set) var code = 0
    @Published private(set) var isDay = true
    @Published private(set) var days: [Day] = []
    private var updated = Date.distantPast

    private struct Reply: Decodable {
        struct Current: Decodable { let temperature_2m: Double; let weather_code: Int; let is_day: Int }
        struct Daily: Decodable {
            let time: [String]; let weather_code: [Int]; let temperature_2m_max: [Double]; let temperature_2m_min: [Double]
        }
        let current: Current
        let daily: Daily
    }

    func refresh(force: Bool = false) {
        guard force || Date().timeIntervalSince(updated) > 1800 else { return }
        updated = Date()
        let prefs = Preferences.shared.values
        let address = "https://api.open-meteo.com/v1/forecast?latitude=\(prefs.latitude)&longitude=\(prefs.longitude)"
            + "&current=temperature_2m,weather_code,is_day&daily=weather_code,temperature_2m_max,temperature_2m_min&timezone=auto&forecast_days=5"
        Task {
            guard let url = URL(string: address), let (data, _) = try? await URLSession.shared.data(from: url),
                  let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
                updated = Date().addingTimeInterval(-1740)
                return
            }
            let parser = DateFormatter()
            parser.locale = Locale(identifier: "en_US_POSIX")
            parser.dateFormat = "yyyy-MM-dd"
            temperature = Int(reply.current.temperature_2m.rounded())
            code = reply.current.weather_code
            isDay = reply.current.is_day == 1
            let daily = reply.daily
            let count = min(daily.time.count, daily.weather_code.count, daily.temperature_2m_max.count, daily.temperature_2m_min.count)
            days = (0..<count).compactMap { index in
                parser.date(from: daily.time[index]).map {
                    Day(id: $0, code: daily.weather_code[index], high: Int(daily.temperature_2m_max[index].rounded()),
                        low: Int(daily.temperature_2m_min[index].rounded()))
                }
            }
        }
    }

    static func symbol(_ code: Int, day: Bool = true) -> String {
        switch code {
        case 0: return day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...57: return "cloud.drizzle.fill"
        case 61...67, 80...82: return "cloud.rain.fill"
        case 71...77, 85, 86: return "cloud.snow.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

private struct WeatherWidget: View {
    @ObservedObject private var model = WeatherModel.shared
    @ObservedObject private var prefs = Preferences.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(prefs.values.city).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                    Text(model.temperature.map { "\($0)°" } ?? "–").font(.system(size: 46, weight: .light))
                }
                Spacer()
                Image(systemName: WeatherModel.symbol(model.code, day: model.isDay))
                    .symbolRenderingMode(.multicolor).font(.system(size: 34))
            }
            Spacer(minLength: 0)
            HStack {
                ForEach(model.days) { day in
                    VStack(spacing: 4) {
                        Text(day.id, format: .dateTime.weekday(.abbreviated)).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75))
                        Image(systemName: WeatherModel.symbol(day.code)).symbolRenderingMode(.multicolor).font(.system(size: 17)).frame(height: 20)
                        Text("\(day.high)° \(day.low)°").font(.system(size: 12, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(18)
        .background(LinearGradient(colors: [Catalog.hex(0x2F7FD6).opacity(0.75), Catalog.hex(0x17427E).opacity(0.6)], startPoint: .top, endPoint: .bottom))
        .task {
            while !Task.isCancelled {
                model.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }
}
