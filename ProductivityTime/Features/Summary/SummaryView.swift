import SwiftUI

/// The panel that shows how much time was spent today and this week, and on what.
struct SummaryView: View {
    private enum Period { case today, week }

    @EnvironmentObject private var model: AppModel
    let onClose: () -> Void
    @State private var period = Period.today
    @State private var selectedDay: Date?
    @Namespace private var periodChoice

    var body: some View {
        SidePanel(title: "Summary", identifier: "summary", onClose: onClose) {
            periodPicker
            // Moves on to the new day when the panel stays open past midnight.
            TimelineView(.everyMinute) { context in
                let week = WeekSummary(sessions: model.completedSessions, now: context.date, calendar: .current)
                ZStack {
                    GrowingIn { growth in content(for: week, growth: growth) }
                        .id(period)
                        .transition(SoftTransition(enteringFrom: period == .week ? 10 : -10))
                }
                .animation(Motion.summary, value: model.completedSessions)
            }
        }
    }

    private var periodPicker: some View {
        HStack(spacing: 2) {
            periodButton("Today", .today, identifier: "summary.today")
            periodButton("This Week", .week, identifier: "summary.week")
        }
        .background { SlidingBackground(id: period, namespace: periodChoice, color: .white) }
        .padding(3)
        .background(Color.panelControl, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Period")
    }

    private func periodButton(_ title: String, _ value: Period, identifier: String) -> some View {
        let isSelected = period == value
        return Button {
            withAnimation(Motion.selection) {
                period = value
                selectedDay = nil
            }
        } label: {
            Text(title).frame(width: 152)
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

    /// The bars and rows fill up with `growth`, from 0 to 1.
    private func content(for week: WeekSummary, growth: Double) -> some View {
        let chosenDay = period == .today ? week.today : week.days.first { $0.start == selectedDay }
        let totals = chosenDay?.totals ?? week.totals
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    totalText(totals.duration)
                    Text(caption(for: totals, chosenDay: chosenDay))
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.panelSecondaryText)
                        .accessibilityIdentifier("summary.caption")
                }
                // A text that changes its width while animated is cut off.
                .transaction { $0.animation = nil }
                if period == .week { columns(for: week, growth: growth) }
                if !totals.activities.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(totals.activities) { total in
                            row(for: total, share: totals.share(of: total) * growth, isFirst: total.id == totals.activities.first?.id)
                                .transition(SoftTransition())
                        }
                    }
                }
                if model.activeSession != nil && (chosenDay == nil || chosenDay == week.today) {
                    Text("The running session is added when it is completed.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.panelSecondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Keeps the ring of a selected day inside the scroll view, which clips.
            .padding(.top, 2)
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
    }

    private func caption(for totals: SessionTotals, chosenDay: WeekSummary.Day?) -> String {
        if period == .today && totals.sessionCount == 0 { return "Completed sessions add up here." }
        let count = totals.sessionCount == 1 ? "1 session" : "\(totals.sessionCount) sessions"
        guard period == .week, let chosenDay else { return count }
        return "\(chosenDay.start.formatted(.dateTime.weekday(.wide))) · \(count)"
    }

    /// Large numbers with small units.
    private func totalText(_ duration: Duration) -> some View {
        let text = SummaryPresentation.totalText(for: duration)
        let words = text.split(separator: " ").map(String.init)
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            ForEach(Array(words.enumerated()), id: \.offset) { index, word in
                Text(word)
                    .font(.system(size: index.isMultiple(of: 2) ? 46 : 19, weight: .heavy).width(.expanded))
                    .padding(.trailing, index.isMultiple(of: 2) ? 0 : 6)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .accessibilityIdentifier("summary.total")
    }

    // MARK: Days

    private func columns(for week: WeekSummary, growth: Double) -> some View {
        let longest = week.days.map(\.totals.duration).max() ?? .zero
        return HStack(spacing: 0) {
            ForEach(week.days) { day in
                if day.id != week.days.first?.id { Spacer(minLength: 0) }
                column(for: day, longest: longest, growth: growth, isToday: day == week.today)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Days of this week")
    }

    private func column(for day: WeekSummary.Day, longest: Duration, growth: Double, isToday: Bool) -> some View {
        let isSelected = day.start == selectedDay
        let time = day.totals.sessionCount == 0 ? "No sessions" : SummaryPresentation.totalText(for: day.totals.duration)
        let description = "\(day.start.formatted(.dateTime.weekday(.wide))): \(time)"
        return Button { withAnimation(Motion.summary) { selectedDay = isSelected ? nil : day.start } } label: {
            VStack(spacing: 8) {
                stack(for: day.totals, longest: longest)
                    .scaleEffect(y: growth, anchor: .bottom)
                    .opacity(selectedDay == nil || isSelected ? 1 : 0.45)
                    .frame(width: 34, height: SummaryPresentation.columnHeight, alignment: .bottom)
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
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(description)
        .accessibilityLabel(description)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(isToday ? "summary.day.today" : "summary.day")
    }

    /// The activities keep the same order in every column.
    private func stack(for totals: SessionTotals, longest: Duration) -> some View {
        let parts = totals.activities.sorted {
            (colorOrder(of: $0), $0.id.uuidString) > (colorOrder(of: $1), $1.id.uuidString)
        }
        return VStack(spacing: SummaryPresentation.columnGap) {
            ForEach(parts) { part in
                Color(hex: palette(for: part).fill)
                    .frame(height: SummaryPresentation.partHeight(
                        part.duration, in: totals, longest: longest
                    ))
            }
        }
    }

    // MARK: Activities

    /// A small version of the window: the activity's color fills its share of the total.
    private func row(for total: SessionTotals.ActivityTotal, share: Double, isFirst: Bool) -> some View {
        let palette = palette(for: total)
        let time = SessionPresentation.compactDurationText(for: total.duration)
        let name = activity(for: total)?.name.value ?? total.title
        return HStack(spacing: 12) {
            Text(name)
                .font(isFirst ? .system(size: 23, weight: .heavy).width(.expanded) : .system(size: 16, weight: .bold))
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text(time)
                .font(.system(size: 16, weight: .bold))
                .fixedSize()
        }
        .lineLimit(1)
        .padding(.horizontal, 16)
        .frame(height: isFirst ? 76 : 44)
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

    private func activity(for total: SessionTotals.ActivityTotal) -> Activity? {
        model.activities.first { $0.id == total.id }
    }

    private func palette(for total: SessionTotals.ActivityTotal) -> ActivityPalette {
        .palette(for: activity(for: total))
    }

    private func colorOrder(of total: SessionTotals.ActivityTotal) -> Int {
        activity(for: total)?.colorIndex ?? .max
    }
}

enum SummaryPresentation {
    static let columnHeight: CGFloat = 110
    static let columnGap: CGFloat = 2

    static func totalText(for duration: Duration) -> String {
        duration > .zero ? SessionPresentation.compactDurationText(for: duration) : "0 min"
    }

    /// The height of one activity in a day's column. The longest day fills its column, gaps included.
    static func partHeight(_ duration: Duration, in totals: SessionTotals, longest: Duration) -> CGFloat {
        guard longest > .zero, totals.duration > .zero else { return 0 }
        let height = columnHeight * (totals.duration / longest)
        let gaps = columnGap * CGFloat(totals.activities.count - 1)
        return max(0, height - gaps) * (duration / totals.duration)
    }
}
