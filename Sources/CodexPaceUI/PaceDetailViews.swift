import SwiftUI

struct PatternMetric: View {
    let label: String
    let value: String
    let color: Color

    init(_ label: String, _ value: String, color: Color = .primary) {
        self.label = label
        self.value = value
        self.color = color
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

struct QuietScheduleView: View {
    let quiet: QuietHours
    var showsWeeklyTotal = false

    static func weeklyTotal(_ quiet: QuietHours) -> String {
        let slots = quiet.weekdays.isEmpty ? 7 * quiet.overall.count
            : quiet.weekdays.reduce(0) { $0 + $1.window.count }
        return Duration.seconds(slots * 1800).formatted(.units(allowed: [.hours, .minutes], width: .narrow))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(showsWeeklyTotal ? Self.weeklyTotal(quiet) + " quiet per week" : "Quiet hours",
                      systemImage: "moon").font(.headline)
                Spacer()
                Text("Eastern time").foregroundStyle(.secondary)
            }
            if quiet.weekdays.isEmpty {
                HStack {
                    Text(quiet.learned ? "Every day" : "Default").foregroundStyle(.secondary)
                    Spacer()
                    Text(quiet.overall.scheduleTime).fontWeight(.medium)
                }
            } else {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 5) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { index in
                        let day = quiet.weekdays[index]
                        GridRow {
                            Text(QuietHours.names[index]).fontWeight(.medium)
                            Text(day.window.scheduleTime)
                                .foregroundStyle(day.window.count == 0 ? Color.secondary : .primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(day.specific ? "\(day.dates) dates" : quiet.learned ? "Overall" : "Default")
                                .foregroundStyle(.secondary).gridColumnAlignment(.trailing)
                        }
                        .accessibilityElement(children: .combine)
                        .help("\(QuietHours.names[index]) · \(day.window.label) · \(day.dates) dates with activity")
                    }
                }
            }
        }
    }
}
