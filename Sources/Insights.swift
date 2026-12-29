import Carbon
import SwiftUI

struct DayLog: Codable {
  var breaks = 0, snoozes = 0, away = 0
}
final class Insights: ObservableObject {
  static let weeks = 53, kept = weeks * 7
  let defaults = UserDefaults.standard
  @Published var days = [Date: DayLog]()
  @Published var idle = false { didSet { defaults.set(idle, forKey: "idle") } }
  @Published var pack = "Minimal" { didSet { defaults.set(pack, forKey: "pack") } }
  @Published var choices = [0, 0, 0]
  @Published var metric = 0
  @Published var message = ""
  let keys = HotKeys()
  var window: NSWindow?
  var timer: Timer?
  var lastCheck = Date()
  var awaySince: Date?
  let codes = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
  init() {
    days =
      defaults.data(forKey: "days").flatMap {
        try? JSONDecoder().decode([Date: DayLog].self, from: $0)
      } ?? [:]
    pack = defaults.string(forKey: "pack") ?? "Minimal"
    idle = defaults.bool(forKey: "idle")
    for i in 0..<3 { bind(i, defaults.integer(forKey: "key-\(i)")) }
  }
  func bind(_ i: Int, _ choice: Int) {
    guard (0...20).contains(choice) else { return }
    if choice != 0 && choices.contains(choice) {
      message = "Already assigned in GazeFar."
      return
    }
    guard
      keys.bind(
        i, choice == 0 ? nil : codes[(choice - 1) % 10],
        choice > 10 ? optionKey | shiftKey : optionKey)
    else {
      message = "Shortcut unavailable. Pick another."
      return
    }
    message = ""
    choices[i] = choice
    defaults.set(choice, forKey: "key-\(i)")
  }
  func log(_ field: WritableKeyPath<DayLog, Int>, _ count: Int = 1, at date: Date = Date()) {
    let calendar = Calendar.current
    let day = calendar.startOfDay(for: date)
    days[day, default: DayLog()][keyPath: field] += count
    days = days.filter {
      $0.key >= calendar.date(byAdding: .day, value: -Insights.kept, to: calendar.startOfDay(for: Date()))!
    }
    defaults.set(try? JSONEncoder().encode(days), forKey: "days")
  }
  /// Days in a row with at least one break. Today only counts once it has one.
  func streak(_ now: Date = Date()) -> Int {
    let calendar = Calendar.current
    var day = calendar.startOfDay(for: now), count = 0
    if (days[day]?.breaks ?? 0) == 0 { day = calendar.date(byAdding: .day, value: -1, to: day)! }
    while (days[day]?.breaks ?? 0) > 0 {
      count += 1
      day = calendar.date(byAdding: .day, value: -1, to: day)!
    }
    return count
  }
  static func level(_ value: Int, of peak: Int) -> Int {
    value <= 0 ? 0 : min(4, Int((Double(value) / Double(peak) * 4).rounded(.up)))
  }
  func recordAway(_ from: Date, _ to: Date) {
    var start = max(from, Calendar.current.date(byAdding: .day, value: -Insights.kept, to: to)!)
    while start < to {
      let stop = min(Calendar.current.dateInterval(of: .day, for: start)!.end, to)
      log(\.away, Int(stop.timeIntervalSince(start)), at: start)
      start = stop
    }
  }
}
extension App {
  func setupInsights() {
    insights.keys.action = { [weak self] key in
      guard let self else { return }
      if key == 0 {
        if phase != .resting { takeBreak() }
      } else if phase == .resting || phase == .due {
        if key == 1 { snooze() } else { endBreak() }
      }
    }
    insights.$idle.sink { [weak self] enabled in
      guard let self else { return }
      insights.timer?.invalidate()
      if !enabled, insights.awaySince != nil, phase != .paused { nextInterval() }
      insights.awaySince = nil
      insights.lastCheck = Date()
      if enabled {
        let timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
          self?.checkIdle()
        }
        timer.tolerance = 3
        insights.timer = timer
      }
    }.store(in: &subscriptions)
  }
  @discardableResult func checkIdle(
    _ seconds: Double = [
      CGEventType.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .scrollWheel,
      .leftMouseDragged, .flagsChanged,
    ].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min()
      ?? 0, now: Date = Date()
  ) -> Bool {
    guard insights.idle, sleptAt == nil, phase != .paused, phase != .resting, seconds.isFinite
    else { return false }
    let input = now.addingTimeInterval(-seconds)
    let start = insights.awaySince ?? max(input, insights.lastCheck)
    if seconds >= 120 && now.timeIntervalSince(start) >= 120 {
      insights.awaySince = start
      if phase == .due && !editing && panel.isVisible { close() }
      return true
    }
    if let from = insights.awaySince {
      insights.recordAway(from, input)
      insights.awaySince = nil
      nextInterval()
      return true
    }
    return false
  }
  @objc func openInsights() {
    if insights.window == nil {
      let w = NSWindow(
        contentViewController: NSHostingController(rootView: InsightView(stats: insights)))
      w.title = "GazeFar"
      w.isReleasedWhenClosed = false
      w.center()
      insights.window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    insights.window?.makeKeyAndOrderFront(nil)
  }
}
struct InsightView: View {
  @ObservedObject var stats: Insights
  let fields: [KeyPath<DayLog, Int>] = [\.breaks, \.snoozes, \.away]
  func shade(_ level: Int) -> Color {
    level == 0 ? Color.secondary.opacity(0.14) : Color.teal.opacity([0.3, 0.5, 0.75, 1][level - 1])
  }
  func segments(_ values: [String], selection: Binding<Int>) -> some View {
    HStack(spacing: 3) {
      ForEach(values.indices, id: \.self) { i in
        let selected = i == selection.wrappedValue
        SwiftUI.Button {
          selection.wrappedValue = i
        } label: {
          Text(values[i]).font(.system(size: 12, weight: .medium)).frame(
            maxWidth: .infinity, minHeight: 28
          )
          .foregroundStyle(selected ? Color.black : Color.primary)
          .background(
            selected ? Color(red: 0.66, green: 0.85, blue: 0.89) : Color.secondary.opacity(0.12),
            in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
  }
  var body: some View {
    let cal = Calendar.current
    let today = cal.startOfDay(for: Date())
    let offset = (cal.component(.weekday, from: today) + 5) % 7
    let dates = (0..<Insights.weeks * 7).map {
      cal.date(byAdding: .day, value: $0 - (Insights.weeks - 1) * 7 - offset, to: today)!
    }
    let logs = dates.map { stats.days[$0] ?? DayLog() }
    let field = fields[stats.metric]
    // Shades compare with your own busiest day, as GitHub does. Quiet weeks never look full.
    let peak = max(stats.metric == 2 ? 3600 : 8, logs.map { $0[keyPath: field] }.max() ?? 0)
    let streak = stats.streak()
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .firstTextBaseline) {
        Text("\(stats.days[today]?.breaks ?? 0) breaks today").font(.title2.bold())
        Spacer()
        Text("\(streak) day streak").foregroundStyle(.secondary)
      }
      segments(
        [
          "\(logs.reduce(0){$0+$1.breaks}) breaks", "\(logs.reduce(0){$0+$1.snoozes}) snoozes",
          "\(logs.reduce(0){$0+$1.away}/60) min away",
        ], selection: $stats.metric)
      VStack(alignment: .leading, spacing: 5) {
        ZStack(alignment: .topLeading) {
          ForEach(0..<Insights.weeks - 2, id: \.self) { week in
            if let first = dates[week * 7..<week * 7 + 7].first(where: { cal.component(.day, from: $0) == 1 }) {
              Text(first.formatted(.dateTime.month(.abbreviated))).font(.system(size: 10))
                .foregroundStyle(.secondary).fixedSize().offset(x: CGFloat(week) * 13)
            }
          }
        }.frame(height: 13).accessibilityHidden(true)
        LazyHGrid(rows: Array(repeating: GridItem(.fixed(10), spacing: 3), count: 7), spacing: 3) {
          ForEach(dates.indices, id: \.self) { i in
            let date = dates[i]
            let value = logs[i][keyPath: field]
            let label =
              date.formatted(date: .abbreviated, time: .omitted) + " · "
              + (stats.metric == 2 ? "\(value / 60) min away" : "\(value) " + ["breaks", "snoozes"][stats.metric])
            RoundedRectangle(cornerRadius: 2).fill(shade(Insights.level(value, of: peak)))
              .overlay(RoundedRectangle(cornerRadius: 2).stroke(Color.primary.opacity(date == today ? 0.6 : 0)))
              .frame(width: 10, height: 10).opacity(date > today ? 0 : 1).help(label)
              .accessibilityLabel(label).accessibilityHidden(date > today)
          }
        }.frame(height: 88)
      }
      HStack(spacing: 3) {
        Text("Past year · Monday at top")
        Spacer()
        Text("Less")
        ForEach(0..<5, id: \.self) { RoundedRectangle(cornerRadius: 2).fill(shade($0)).frame(width: 10, height: 10) }
        Text("More")
      }.font(.caption).foregroundStyle(.secondary)
      Divider()
      SwiftUI.Toggle("Reset after two minutes without input", isOn: $stats.idle)
      Text("Estimates time away. Reading or watching a video can count as idle.").font(.caption)
        .foregroundStyle(.secondary)
      Text("Sound pack").font(.headline)
      let packs = ["Minimal", "Nature", "Mechanical", "Silent"]
      segments(
        packs,
        selection: Binding(
          get: { packs.firstIndex(of: stats.pack) ?? 0 }, set: { stats.pack = packs[$0] }))
      ForEach(0..<3, id: \.self) { i in
        Picker(
          ["Start break", "Snooze", "Dismiss"][i],
          selection: Binding(get: { stats.choices[i] }, set: { stats.bind(i, $0) })
        ) {
          Text("Off").tag(0)
          ForEach(1...20, id: \.self) { n in
            Text((n > 10 ? "⇧⌥" : "⌥") + String((n - 1) % 10)).tag(n)
          }
        }
      }
      Text(
        stats.message.isEmpty
          ? "Global shortcuts override normal typing for the selected combinations." : stats.message
      ).font(.caption)
    }.padding(24).frame(width: CGFloat(Insights.weeks) * 13 - 3 + 48)
  }
}
