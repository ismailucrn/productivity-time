import SwiftUI

/// The panel that shows how much time was spent in a day, a week or a month, and on what.
struct SummaryView: View {
    private struct Page: Hashable {
        let period: SummaryPeriod
        let start: Date
    }

    @EnvironmentObject private var model: AppModel
    /// Sets the days and the activities side by side, with the periods before below them.
    let isWide: Bool
    let onClose: () -> Void
    @State private var period = SummaryPeriod.day
    /// The start of a past period. Nil shows the current one, also after it changes at midnight.
    @State private var pastStart: Date?
    @State private var selectedDay: Date?
    /// Shows the periods before in place of the working hours.
    @State private var prefersTrend = false
    /// Where new content comes from.
    @State private var entrance: CGFloat = 10
    @Namespace private var periodChoice

    private var calendar: Calendar { .current }

    var body: some View {
        SidePanel(title: "Summary", identifier: "summary", onClose: onClose) {
            TimelineView(.everyMinute) { context in
                let summary = PeriodSummary(
                    period: period, containing: pastStart ?? context.date,
                    sessions: model.completedSessions, now: context.date, calendar: calendar
                )
                VStack(alignment: .leading, spacing: isWide ? 16 : 10) {
                    if isWide {
                        HStack(spacing: 16) {
                            periodPicker
                            navigation(for: summary)
                        }
                    } else {
                        periodPicker
                        navigation(for: summary)
                    }
                    ZStack {
                        GrowingIn { growth in content(for: summary, growth: growth) }
                            .id(Page(period: period, start: summary.start))
                            .transition(SoftTransition(enteringFrom: entrance))
                    }
                    if isWide {
                        bottomChart(for: summary, now: context.date)
                            .padding(.bottom, 22)
                    }
                }
                .animation(Motion.summary, value: model.completedSessions)
            }
        }
    }

    // MARK: Choosing a period

    private var periodPicker: some View {
        HStack(spacing: 2) {
            periodButton("Day", .day, identifier: "summary.period.day")
            periodButton("Week", .week, identifier: "summary.period.week")
            periodButton("Month", .month, identifier: "summary.period.month")
        }
        .background { SlidingBackground(id: period, namespace: periodChoice, color: .white) }
        .padding(3)
        .background(Color.panelControl, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
    }

    private func periodButton(_ title: String, _ value: SummaryPeriod, identifier: String) -> some View {
        let isSelected = period == value
        return Button {
            withAnimation(Motion.selection) {
                let order = SummaryPeriod.allCases
                entrance = (order.firstIndex(of: value) ?? 0) < (order.firstIndex(of: period) ?? 0) ? -10 : 10
                period = value
                pastStart = nil
                selectedDay = nil
            }
        } label: {
            Text(title).frame(width: isWide ? 80 : 100)
        }
        .buttonStyle(PillButtonStyle(
            foreground: isSelected ? .panel : .white,
            height: 44,
            horizontalPadding: 0,
            fontSize: 14
        ))
        .slidingBackgroundTarget(value, in: periodChoice)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    private func navigation(for summary: PeriodSummary) -> some View {
        HStack(spacing: 6) {
            Text(SummaryPresentation.title(of: period, summary: summary))
                .font(.system(size: 16, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                // A text that changes its width while animated is cut off.
                .transaction { $0.animation = nil }
                .accessibilityIdentifier("summary.period")
            Spacer(minLength: 0)
            if summary.today == nil {
                Button("Today") { show(.now, from: summary) }
                    .buttonStyle(PillButtonStyle(background: .white, foreground: .panel, height: 44, horizontalPadding: 12, fontSize: 14))
                    .help("Go back to today")
                    .accessibilityIdentifier("summary.current")
                    .transition(SoftTransition())
            }
            stepButton("Previous", systemImage: "chevron.left", offset: -1, from: summary)
                .disabled(!summary.hasEarlierSessions)
                .accessibilityIdentifier("summary.previous")
            stepButton("Next", systemImage: "chevron.right", offset: 1, from: summary)
                .disabled(summary.today != nil)
                .accessibilityIdentifier("summary.next")
        }
    }

    private func stepButton(_ title: String, systemImage: String, offset: Int, from summary: PeriodSummary) -> some View {
        Button { show(period.start(offset, from: summary.start, calendar: calendar), from: summary) } label: {
            Image(systemName: systemImage)
        }
        .buttonStyle(PillButtonStyle(background: .panelControl, foreground: .white, height: 44, horizontalPadding: 0))
        .help(title)
        .accessibilityLabel(title)
    }

    private func show(_ date: Date, from summary: PeriodSummary) {
        let start = period.interval(containing: date, calendar: calendar).start
        let current = period.interval(containing: .now, calendar: calendar).start
        guard start != summary.start else { return }
        withAnimation(Motion.selection) {
            entrance = start < summary.start ? -10 : 10
            pastStart = start < current ? start : nil
            selectedDay = nil
        }
    }

    // MARK: Content

    /// The working hours, or the periods before.
    private func bottomChart(for summary: PeriodSummary, now: Date) -> some View {
        let trend = PeriodTrend(
            period: period, shownStart: summary.start, sessions: model.completedSessions, now: now, calendar: calendar
        )
        return ZStack {
            if let hours = summary.workingHours, !prefersTrend {
                WorkingHoursView(
                    hours: hours, barHeight: 48,
                    trendTitle: SummaryPresentation.title(of: trend, period: period),
                    onShowTrend: { withAnimation(Motion.selection) { prefersTrend = true } }
                )
                .transition(SoftTransition())
            } else {
                SummaryTrendView(
                    period: period, trend: trend, shownStart: summary.start,
                    onShowHours: summary.workingHours == nil ? nil : { withAnimation(Motion.selection) { prefersTrend = false } }
                ) { show($0, from: summary) }
                    .transition(SoftTransition())
            }
        }
    }

    /// The bars and rows fill up with `growth`, from 0 to 1.
    private func content(for summary: PeriodSummary, growth: Double) -> some View {
        let chosenDay = period == .day ? nil : summary.days.first { $0.start == selectedDay }
        let totals = chosenDay?.totals ?? summary.totals
        return ScrollView {
            Group {
                if isWide && period != .day {
                    HStack(alignment: .top, spacing: 24) {
                        chart(for: summary, growth: growth)
                            .frame(width: 320)
                        VStack(alignment: .leading, spacing: 12) {
                            header(for: summary, chosenDay: chosenDay)
                            rows(for: totals, growth: growth, isStacked: true)
                            runningNote(for: summary, chosenDay: chosenDay)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 16) {
                        header(for: summary, chosenDay: chosenDay)
                        chart(for: summary, growth: growth)
                        if let timeline = summary.timeline { DayTimelineView(timeline: timeline, growth: growth) }
                        if !isWide, let hours = summary.workingHours { WorkingHoursView(hours: hours, barHeight: 32) }
                        rows(for: totals, growth: growth, isStacked: false)
                        runningNote(for: summary, chosenDay: chosenDay)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // Keeps the ring of a selected day inside the scroll view, which clips.
            .padding(.horizontal, 4)
            .padding(.top, 2)
            .padding(.bottom, isWide ? 4 : 20)
        }
        .scrollIndicators(.never)
        .padding(.horizontal, -4)
    }

    private func header(for summary: PeriodSummary, chosenDay: PeriodSummary.Day?) -> some View {
        let totals = chosenDay?.totals ?? summary.totals
        return VStack(alignment: .leading, spacing: 4) {
            totalText(totals.duration)
            Text(caption(for: totals, summary: summary, chosenDay: chosenDay))
                .foregroundStyle(Color.panelSecondaryText)
                .accessibilityIdentifier("summary.caption")
            if chosenDay == nil, let comparison = summary.comparison {
                Text(SummaryPresentation.text(for: comparison, period: period))
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("summary.comparison")
            }
        }
        .font(.system(size: 14, weight: .medium))
        .fixedSize(horizontal: false, vertical: true)
        // A text that changes its width while animated is cut off.
        .transaction { $0.animation = nil }
    }

    private func caption(for totals: SessionTotals, summary: PeriodSummary, chosenDay: PeriodSummary.Day?) -> String {
        if period == .day && summary.today != nil && totals.sessionCount == 0 { return "Completed sessions add up here." }
        let count = totals.sessionCount == 1 ? "1 session" : "\(totals.sessionCount) sessions"
        guard let chosenDay else { return count }
        return "\(SummaryPresentation.dayName(chosenDay.start)) · \(count)"
    }

    /// Large numbers with small units.
    private func totalText(_ duration: Duration) -> some View {
        let text = SummaryPresentation.totalText(for: duration)
        let words = text.split(separator: " ").map(String.init)
        let isSmall = isWide && period != .day
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(.system(size: index.isMultiple(of: 2) ? (isSmall ? 36 : 46) : (isSmall ? 16 : 19), weight: .heavy).width(.expanded))
                    .padding(.trailing, index.isMultiple(of: 2) ? 0 : 6)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("summary.total")
    }

    @ViewBuilder
    private func runningNote(for summary: PeriodSummary, chosenDay: PeriodSummary.Day?) -> some View {
        if model.activeSession != nil, let today = summary.today, chosenDay == nil || chosenDay == today {
            Text("The running session is added when it is completed.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.panelSecondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func chart(for summary: PeriodSummary, growth: Double) -> some View {
        switch period {
        case .day: EmptyView()
        case .week: WeekColumns(summary: summary, height: isWide ? 290 : SummaryPresentation.columnHeight, growth: growth, selectedDay: $selectedDay)
        case .month: MonthCalendar(summary: summary, calendar: calendar, isLarge: isWide, growth: growth, selectedDay: $selectedDay)
        }
    }

    // MARK: Activities

    @ViewBuilder
    private func rows(for totals: SessionTotals, growth: Double, isStacked: Bool) -> some View {
        if !totals.activities.isEmpty {
            VStack(spacing: 6) {
                ForEach(totals.activities) { total in
                    row(
                        for: total, share: totals.share(of: total) * growth,
                        isFirst: total.id == totals.activities.first?.id, isStacked: isStacked
                    )
                    .transition(SoftTransition())
                }
            }
        }
    }

    /// A small version of the window: the activity's color fills its share of the total.
    private func row(for total: SessionTotals.ActivityTotal, share: Double, isFirst: Bool, isStacked: Bool) -> some View {
        let activity = model.activity(for: total)
        let palette = ActivityPalette.palette(for: activity)
        let time = SessionPresentation.compactDurationText(for: total.duration)
        let name = activity?.name.value ?? total.title
        let layout = isStacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            Text(name)
                .font(isFirst ? .system(size: isStacked ? 21 : 23, weight: .heavy).width(.expanded) : .system(size: 16, weight: .bold))
                .minimumScaleFactor(0.7)
            if !isStacked { Spacer(minLength: 0) }
            Text(time)
                .font(.system(size: 16, weight: .bold))
                .fixedSize()
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: isFirst ? 76 : (isStacked ? 52 : 44))
        .foregroundStyle(Color(hex: palette.ink))
        .background {
            GeometryReader { proxy in
                Color(hex: palette.ground)
                    .overlay(alignment: .leading) {
                        Color(hex: palette.fill).frame(width: proxy.size.width * share)
                    }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFirst ? 20 : 14))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name), \(time)")
        .accessibilityIdentifier("summary.activity")
    }
}

extension AppModel {
    /// Nil when the activity was deleted.
    func activity(for total: SessionTotals.ActivityTotal) -> Activity? {
        activities.first { $0.id == total.id }
    }
}

enum SummaryPresentation {
    static let columnHeight: CGFloat = 110
    static let columnGap: CGFloat = 2
    static let wideWidth: CGFloat = 620

    /// The timer keeps the room that it has beside a panel in the smallest window.
    static func isWide(windowWidth: CGFloat) -> Bool {
        windowWidth >= 1_080
    }

    static func totalText(for duration: Duration) -> String {
        duration > .zero ? SessionPresentation.compactDurationText(for: duration) : "0 min"
    }

    /// A short text for the small bars, without the minutes of longer times.
    static func roundedText(for duration: Duration) -> String {
        guard duration >= .seconds(3_600) else { return "\(Int(max(0, duration.timeInterval) / 60)) min" }
        return "\(Int((duration.timeInterval / 3_600).rounded())) hr"
    }

    /// The height of one activity in a day's column. The longest day fills its column, gaps included.
    static func partHeight(
        _ duration: Duration, in totals: SessionTotals, longest: Duration,
        columnHeight: CGFloat = Self.columnHeight, gap: CGFloat = Self.columnGap
    ) -> CGFloat {
        guard longest > .zero, totals.duration > .zero else { return 0 }
        let height = columnHeight * (totals.duration / longest)
        let gaps = gap * CGFloat(totals.activities.count - 1)
        return max(0, height - gaps) * (duration / totals.duration)
    }

    static func title(of trend: PeriodTrend, period: SummaryPeriod) -> String {
        let unit = switch period {
        case .day: "days"
        case .week: "weeks"
        case .month: "months"
        }
        return "\(trend.endsNow ? "Last " : "")\(trend.items.count) \(unit)"
    }

    /// Names the usual hours, once there are any.
    static func title(of hours: WorkingHours, locale: Locale = .autoupdatingCurrent) -> String {
        guard !hours.usualRanges.isEmpty else { return "Hours of the day" }
        let ranges = hours.usualRanges.map { "\(hourText($0.lowerBound, locale: locale))–\(hourText($0.upperBound, locale: locale))" }
        return "Mostly \(ranges.joined(separator: " and "))"
    }

    /// A full hour as the Mac shows the time, such as 13:00 or 1 PM.
    static func hourText(_ hour: Int, locale: Locale = .autoupdatingCurrent) -> String {
        // In UTC, where no hour is left out when the clocks change.
        var style = Date.FormatStyle(locale: locale, timeZone: .gmt).hour()
        if [.zeroToTwentyThree, .oneToTwentyFour].contains(locale.hourCycle) { style = style.minute() }
        return Date(timeIntervalSinceReferenceDate: Double(hour % 24) * 3_600).formatted(style)
    }

    /// The empty places before the first day of a month, in a calendar that starts with the first weekday.
    static func leadingBlanks(before date: Date, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: date) - calendar.firstWeekday + 7) % 7
    }

    static func title(of period: SummaryPeriod, summary: PeriodSummary) -> String {
        name(of: period, start: summary.start, lastDay: summary.days.last?.start ?? summary.start)
    }

    static func name(of period: SummaryPeriod, start: Date, lastDay: Date) -> String {
        switch period {
        case .day: start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        case .week: dayRange(start, lastDay)
        case .month: start.formatted(.dateTime.month(.wide).year())
        }
    }

    static func dayName(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    static func text(for comparison: PeriodSummary.Comparison, period: SummaryPeriod) -> String {
        let other = comparison.isWholePeriod && period == .month
            ? comparison.firstDay.formatted(.dateTime.month(.wide))
            : dayRange(comparison.firstDay, comparison.lastDay)
        let isLess = comparison.difference < .zero
        let size = isLess ? .zero - comparison.difference : comparison.difference
        guard size >= .seconds(60) else { return "Same as \(other)" }
        return "\(SessionPresentation.compactDurationText(for: size)) \(isLess ? "less" : "more") than \(other)"
    }

    private static func dayRange(_ first: Date, _ last: Date) -> String {
        guard first < last else { return first.formatted(.dateTime.month(.abbreviated).day()) }
        // The system adds the years to a range over New Year, which makes it too long.
        guard Calendar.current.isDate(first, equalTo: last, toGranularity: .year) else {
            return "\(dayRange(first, first)) – \(dayRange(last, last))"
        }
        return (first..<last).formatted(.interval.month(.abbreviated).day())
    }
}
