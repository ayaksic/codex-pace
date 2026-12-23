import CodexPaceCore
import SwiftUI

struct WorkloadSummary {
    struct Day: Identifiable {
        let id: Date
        let hours: [WorkloadHour]
        var updates: Int { hours.reduce(0) { $0 + $1.updates } }
        var tokens: Int { hours.reduce(0) { $0 + $1.tokens } }
        var exhausted: Int { hours.reduce(0) { $0 + $1.exhausted } }
    }

    let days: [Day]
    let counts: [Int]
    let recent: [WorkloadHour]
    init(_ history: WorkloadHistory) {
        let calendar = UsagePatterns.eastern
        let grouped = Dictionary(grouping: history.hours) { calendar.startOfDay(for: $0.date) }
        days = grouped.map { Day(id: $0.key, hours: $0.value) }.sorted { $0.id > $1.id }
        let start = history.asOf.addingTimeInterval(-HistoryWindow.duration)
        recent = history.hours.filter { $0.date >= start && $0.date <= history.asOf }
        var observed = Array(repeating: Set<Date>(), count: 24)
        for point in recent {
            observed[calendar.component(.hour, from: point.date)].insert(calendar.startOfDay(for: point.date))
        }
        counts = observed.map(\.count)
    }
}

struct WorkloadView: View {
    let history: WorkloadHistory
    private let summary: WorkloadSummary
    let allMacs: Bool
    init(_ history: WorkloadHistory, allMacs: Bool = false) {
        self.allMacs = allMacs
        self.history = history
        summary = WorkloadSummary(history)
    }

    private static let time: Date.FormatStyle = {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().hour().minute()
        style.timeZone = UsagePatterns.eastern.timeZone
        return style
    }()

    private func label(_ date: Date, includingYear: Bool = false) -> String {
        var format = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        if includingYear { format = format.year() }
        format.timeZone = UsagePatterns.eastern.timeZone
        return date.formatted(format)
    }

    private func number(_ n: Int) -> String {
        n.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if history.partial { Text("Some local readings couldn’t be imported.").foregroundStyle(.orange) }
            if history.skipped > 0 {
                Text("Unidentified local logs · Last 13 weeks · \(history.skipped)")
                    .font(.callout).foregroundStyle(.secondary)
                    .help("These logs contain recent token updates that couldn’t be linked to your account and were skipped.")
            }
            if summary.days.isEmpty {
                Text(allMacs ? "No activity recorded in 13 weeks." : "No matching workload recorded on this Mac.")
            } else {
                HStack {
                    Text("Last 13 weeks").font(.headline)
                    Spacer()
                    Text("As of \(history.asOf.formatted(Self.time)) ET").foregroundStyle(.secondary)
                }
                HStack(spacing: 4) {
                    PatternMetric("Active hours", summary.recent.count.formatted())
                    PatternMetric("Token updates", summary.recent.reduce(0) { $0 + $1.updates }.formatted())
                    PatternMetric("Updates at 0%", summary.recent.reduce(0) { $0 + $1.exhausted }.formatted())
                }
                .padding(.vertical, 9)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                if let net = history.creditChange {
                    HStack {
                        Text("Account credit change").foregroundStyle(.secondary)
                        Spacer()
                        Text(net.formatted(.number.sign(strategy: .always()).precision(.fractionLength(0...2))))
                            .fontWeight(.medium)
                    }.help("Last balance minus first observed balance. Includes all devices and adjustments.")
                }
                Divider()
                HStack {
                    Text("Active days by hour").font(.headline)
                    Spacer()
                    Text("Eastern time").foregroundStyle(.secondary)
                }
                Grid(horizontalSpacing: 3, verticalSpacing: 4) {
                    GridRow {
                        Color.clear.frame(width: 24, height: 1)
                        ForEach(0..<12) { h in Text(h == 0 ? "12" : String(h)) }
                    }.foregroundStyle(.secondary)
                    ForEach(0..<2) { half in
                        GridRow {
                            Text(half == 0 ? "AM" : "PM").foregroundStyle(.secondary)
                            ForEach(0..<12) { h in
                                let n = summary.counts[h + half * 12]
                                let intensity = Double(n) / Double(max(1, summary.counts.max() ?? 0))
                                Text(n == 0 ? "—" : String(n))
                                    .frame(maxWidth: .infinity, minHeight: 24)
                                    .background(n == 0 ? Color.secondary.opacity(0.08) : Color.blue.opacity(0.12 + intensity * 0.42),
                                                in: RoundedRectangle(cornerRadius: 4))
                                    .accessibilityLabel("\(h == 0 ? 12 : h) \(half == 0 ? "AM" : "PM"), \(n) observed days")
                            }
                        }
                    }
                }.font(.callout)
                Divider()
                HStack {
                    Text("\(summary.days.count) recorded \(summary.days.count == 1 ? "day" : "days")").font(.headline)
                    Spacer()
                    Text("Tokens include cached input").font(.callout).foregroundStyle(.secondary)
                }
                row("Date", "Hours", "Updates", "At 0%", "Tokens").foregroundStyle(.secondary)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(summary.days) { day in
                            row(label(day.id), String(day.hours.count), day.updates.formatted(),
                                day.exhausted.formatted(), number(day.tokens))
                                .frame(height: 16)
                                .help("\(label(day.id, includingYear: true))\n\(day.tokens.formatted()) tokens · \(day.hours.reduce(0) { $0 + $1.cached }.formatted()) cached input · \(day.hours.reduce(0) { $0 + $1.output }.formatted()) output")
                        }
                    }
                }.frame(height: min(7, CGFloat(summary.days.count)) * 24 - 8)
                Text("At 0% counts updates after runout. A dash means no observations.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }.monospacedDigit()
    }

    private func row(_ date: String, _ hours: String, _ updates: String, _ zero: String, _ tokens: String) -> some View {
        HStack(spacing: 6) {
            Text(date).frame(maxWidth: .infinity, alignment: .leading)
            Text(hours).frame(width: 42, alignment: .trailing)
            Text(updates).frame(width: 68, alignment: .trailing)
            Text(zero).frame(width: 56, alignment: .trailing)
            Text(tokens).frame(width: 78, alignment: .trailing)
        }.font(.body).padding(.trailing, 12)
    }
}
