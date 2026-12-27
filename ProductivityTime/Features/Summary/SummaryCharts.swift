import SwiftUI

/// The days of a week as columns, filled with the colors of their activities.
struct WeekColumns: View {
    let summary: PeriodSummary
    let height: CGFloat
    let growth: Double
    @Binding var selectedDay: Date?

    var body: some View {
        let longest = summary.longestDay
        HStack(spacing: 0) {
            ForEach(summary.days) { day in
                if day.id != summary.days.first?.id { Spacer(minLength: 0) }
                DayButton(day: day, summary: summary, selectedDay: $selectedDay) { isSelected, isToday in
                    VStack(spacing: 8) {
                        ActivityStack(totals: day.totals, longest: longest, height: height, gap: SummaryPresentation.columnGap)
                            .scaleEffect(y: growth, anchor: .bottom)
                            .opacity(selectedDay == nil || isSelected ? 1 : 0.45)
                            .frame(width: 34, height: height, alignment: .bottom)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .padding(3)
                            .background(Color.panelTrack, in: RoundedRectangle(cornerRadius: 13))
                            .overlay {
                                if isSelected { RoundedRectangle(cornerRadius: 13).stroke(.white, lineWidth: 2) }
                            }
                        Text(day.start, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isToday || isSelected ? .white : Color.panelSecondaryText)
                            .fixedSize()
                    }
                    .frame(width: 40)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days of the week")
    }
}

/// The days of a month as a calendar. Each day fills up with the colors of its activities.
struct MonthCalendar: View {
    let summary: PeriodSummary
    let calendar: Calendar
    let isLarge: Bool
    let growth: Double
    @Binding var selectedDay: Date?

    var body: some View {
        let longest = summary.longestDay
        let blanks = SummaryPresentation.leadingBlanks(before: summary.start, calendar: calendar)
        // A month over six weeks takes the same room as one over five.
        let height: CGFloat = isLarge ? (blanks + summary.days.count > 35 ? 36 : 47) : 28
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 5) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.panelSecondaryText)
                    .accessibilityHidden(true)
            }
            ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(summary.days) { day in
                DayButton(day: day, summary: summary, selectedDay: $selectedDay) { isSelected, isToday in
                    VStack(spacing: 3) {
                        ActivityStack(totals: day.totals, longest: longest, height: height, gap: 1)
                            .scaleEffect(y: growth, anchor: .bottom)
                            .opacity(selectedDay == nil || isSelected ? 1 : 0.45)
                            .frame(maxWidth: .infinity)
                            .frame(height: height, alignment: .bottom)
                            .background(Color.panelTrack)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                            .overlay {
                                if isSelected { RoundedRectangle(cornerRadius: 11).stroke(.white, lineWidth: 2).padding(-2) }
                            }
                        Text("\(calendar.component(.day, from: day.start))")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(isToday || isSelected ? .white : Color.panelSecondaryText)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days of the month")
    }
}

/// Selects a day, or takes the selection back. Days that are still to come cannot be selected.
private struct DayButton<Label: View>: View {
    let day: PeriodSummary.Day
    let summary: PeriodSummary
    @Binding var selectedDay: Date?
    /// Gets whether the day is selected, and whether it is today.
    @ViewBuilder let label: (Bool, Bool) -> Label

    var body: some View {
        let isSelected = day.start == selectedDay
        let isToday = day == summary.today
        let time = day.totals.sessionCount == 0 ? "No sessions" : SummaryPresentation.totalText(for: day.totals.duration)
        let description = "\(SummaryPresentation.dayName(day.start)): \(time)"
        Button { withAnimation(Motion.summary) { selectedDay = isSelected ? nil : day.start } } label: {
            label(isSelected, isToday)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(summary.today.map { day.start > $0.start } ?? false)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(isToday ? "summary.day.today" : "summary.day")
    }
}

/// The time of a day in the colors of its activities, which keep the same order on every day.
private struct ActivityStack: View {
    @EnvironmentObject private var model: AppModel
    let totals: SessionTotals
    let longest: Duration
    let height: CGFloat
    let gap: CGFloat

    var body: some View {
        let parts = totals.activities.sorted {
            (colorOrder(of: $0), $0.id.uuidString) > (colorOrder(of: $1), $1.id.uuidString)
        }
        VStack(spacing: gap) {
            ForEach(parts) { part in
                Color(hex: ActivityPalette.palette(for: model.activity(for: part)).fill)
                    .frame(height: SummaryPresentation.partHeight(
                        part.duration, in: totals, longest: longest, columnHeight: height, gap: gap
                    ))
            }
        }
    }

    private func colorOrder(of total: SessionTotals.ActivityTotal) -> Int {
        model.activity(for: total)?.colorIndex ?? .max
    }
}

/// The totals of a few periods in a row, which can be clicked to go there.
struct SummaryTrendView: View {
    private static let barHeight: CGFloat = 48

    let period: SummaryPeriod
    let trend: PeriodTrend
    let shownStart: Date
    /// Shows the working hours instead. Nil when there are none.
    let onShowHours: (() -> Void)?
    let onChoose: (Date) -> Void

    var body: some View {
        let longest = trend.items.map(\.duration).max() ?? .zero
        VStack(alignment: .leading, spacing: 10) {
            ChartTitle(
                text: title, isFinding: false,
                switchTitle: "Hours", switchIdentifier: "summary.hours.show", onSwitch: onShowHours
            )
            HStack(spacing: 14) {
                // By position, so that the bars change their height when the periods move on.
                ForEach(Array(trend.items.enumerated()), id: \.offset) { _, item in
                    bar(for: item, longest: longest)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private var title: String { SummaryPresentation.title(of: trend, period: period) }

    private func bar(for item: PeriodTrend.Item, longest: Duration) -> some View {
        let isShown = item.start == shownStart
        let share = longest > .zero ? item.duration / longest : 0
        let description = "\(name(of: item)): \(SummaryPresentation.totalText(for: item.duration))"
        return Button { onChoose(item.start) } label: {
            VStack(spacing: 6) {
                (isShown ? Color.white : Color(hex: 0x666676))
                    .frame(height: Self.barHeight * share)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.barHeight, alignment: .bottom)
                    .background(Color.panelTrack)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 4) {
                    Text(shortName(of: item))
                    Spacer(minLength: 0)
                    Text(SummaryPresentation.roundedText(for: item.duration))
                }
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(isShown ? .white : Color.panelSecondaryText)
                .transaction { $0.animation = nil }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!item.hasHistory && !isShown)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .accessibilityIdentifier("summary.trend")
    }

    private func name(of item: PeriodTrend.Item) -> String {
        period == .week
            ? "Week of \(item.start.formatted(.dateTime.month(.abbreviated).day()))"
            : SummaryPresentation.name(of: period, start: item.start, lastDay: item.start)
    }

    private func shortName(of item: PeriodTrend.Item) -> String {
        switch period {
        case .day: item.start.formatted(.dateTime.weekday(.abbreviated))
        case .week: item.start.formatted(.dateTime.month(.abbreviated).day())
        case .month: item.start.formatted(.dateTime.month(.abbreviated))
        }
    }
}

/// The line above a small chart, with a quiet button that shows another chart in its place.
private struct ChartTitle: View {
    let text: String
    let isFinding: Bool
    let switchTitle: String
    let switchIdentifier: String
    let onSwitch: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            Text(text)
                .foregroundStyle(isFinding ? .white : Color.panelSecondaryText)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .accessibilityIdentifier("summary.chart.title")
            Spacer(minLength: 0)
            if let onSwitch {
                Button(action: onSwitch) {
                    Text(switchTitle)
                        .foregroundStyle(Color.panelSecondaryText)
                        .fixedSize()
                        .padding(8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-8)
                .accessibilityLabel("Show \(switchTitle)")
                .accessibilityIdentifier(switchIdentifier)
            }
        }
        .font(.system(size: 14, weight: .semibold))
        // A text that changes its width while animated is cut off.
        .transaction { $0.animation = nil }
    }
}

/// The work of a week or a month over the hours of the day. The usual hours are white and named in the title.
struct WorkingHoursView: View {
    let hours: WorkingHours
    let barHeight: CGFloat
    /// The chart that can be shown instead. Without it there is no button.
    var trendTitle = ""
    var onShowTrend: (() -> Void)?

    var body: some View {
        let title = SummaryPresentation.title(of: hours)
        let shown = hours.shownHours
        let longest = hours.seconds.max() ?? 0
        VStack(alignment: .leading, spacing: 10) {
            ChartTitle(
                text: title, isFinding: !hours.usualRanges.isEmpty,
                switchTitle: trendTitle, switchIdentifier: "summary.trend.show", onSwitch: onShowTrend
            )
            VStack(spacing: 6) {
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(shown, id: \.self) { hour in
                        RoundedRectangle(cornerRadius: 4)
                            .fill(hours.isUsual(hour) ? .white : Color(hex: 0x666676))
                            .frame(height: max(3, barHeight * (longest > 0 ? hours.seconds[hour] / longest : 0)))
                            .frame(maxWidth: .infinity)
                            .help("\(SummaryPresentation.hourText(hour)): \(SummaryPresentation.totalText(for: .seconds(hours.seconds[hour])))")
                    }
                }
                .frame(height: barHeight, alignment: .bottom)
                HStack(spacing: 0) {
                    let marks = Array(stride(from: shown.lowerBound, through: 24, by: 6))
                    ForEach(marks, id: \.self) { hour in
                        if hour != marks.first { Spacer(minLength: 0) }
                        Text(SummaryPresentation.hourText(hour))
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.panelSecondaryText)
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Hours of the day")
        .accessibilityIdentifier("summary.hours")
    }
}

/// The sessions of a day on one thin line, in the colors of their activities. The breaks stay empty.
struct DayTimelineView: View {
    @EnvironmentObject private var model: AppModel
    let timeline: DayTimeline
    let growth: Double

    var body: some View {
        let start = SessionPresentation.timeText(timeline.span.start)
        let end = SessionPresentation.timeText(timeline.span.end)
        VStack(spacing: 6) {
            GeometryReader { proxy in
                ForEach(Array(timeline.parts.enumerated()), id: \.offset) { _, part in
                    let place = timeline.place(of: part)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: ActivityPalette.palette(for: model.activities.first { $0.id == part.activityID }).fill))
                        .frame(width: max(3, proxy.size.width * place.length))
                        .offset(x: min(proxy.size.width * place.start, proxy.size.width - 3))
                }
            }
            .frame(height: 10)
            .opacity(growth)
            .background(Color.panelTrack)
            .clipShape(Capsule())
            HStack {
                Text(start)
                Spacer(minLength: 0)
                Text(end)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.panelSecondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Worked between \(start) and \(end)")
        .accessibilityIdentifier("summary.timeline")
    }
}

private extension PeriodSummary {
    var longestDay: Duration { days.map(\.totals.duration).max() ?? .zero }
}
