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
    let onChoose: (Date) -> Void

    var body: some View {
        let longest = trend.items.map(\.duration).max() ?? .zero
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.panelSecondaryText)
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

    private var title: String {
        let unit = switch period {
        case .day: "days"
        case .week: "weeks"
        case .month: "months"
        }
        return "\(trend.endsNow ? "Last " : "")\(trend.items.count) \(unit)"
    }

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

private extension PeriodSummary {
    var longestDay: Duration { days.map(\.totals.duration).max() ?? .zero }
}
