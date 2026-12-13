import Foundation
import SwiftUI

/// Date and time widths never move the shared middle-dot position.
struct AlignedTimestamp: View {
    @Environment(\.paceContentScale) private var scale
    let date: Date

    var dateText: String {
        date.formatted(.dateTime.month(.abbreviated).day().locale(Locale(identifier: "en_US_POSIX")))
    }

    var timeText: String {
        date.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute(.twoDigits)
            .locale(Locale(identifier: "en_US_POSIX")))
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: PaceMenuLayout.timestampGap * scale) {
            PaceInkText(value: dateText, monospacedDigits: true).fixedSize()
                .frame(width: PaceMenuLayout.timestampDateWidth * scale, alignment: .trailing)
            PaceInkText(value: "·").fixedSize()
                .frame(width: PaceMenuLayout.timestampSeparatorWidth * scale)
            PaceInkText(value: timeText, monospacedDigits: true).fixedSize()
                .frame(width: PaceMenuLayout.timestampTimeWidth * scale, alignment: .leading)
        }
        .frame(width: PaceMenuLayout.dateWidth * scale, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(dateText), \(timeText)")
    }
}

extension Date {
    var paceTimestamp: String {
        formatted(.dateTime.month(.abbreviated).day()) + " " + formatted(.dateTime.hour().minute())
    }

    func paceTimestamp(date: Date.FormatStyle.DateStyle, time: Date.FormatStyle.TimeStyle) -> String {
        formatted(date: date, time: .omitted) + " " + formatted(date: .omitted, time: time)
    }
}
