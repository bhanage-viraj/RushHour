//
//  MonitorScreen.swift
//  lucky7
//

import SwiftUI
import SwiftData

struct MonitorScreen: View {
    /// Stays alive behind the Home tab, so the banner has to know when to stop moving.
    var isActiveTab = true
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Session.startTime, order: .reverse) private var sessions: [Session]
    @Query private var periodWraps: [PeriodWrap]
    @Query private var distractions: [Distraction]
    @State private var showSearch = false
    @State private var showSettings = false
    @State private var weeklyNotReady = false

    /// Sessions grouped by their actual calendar month (newest first), then by their
    /// calendar week within that month. Cross-month weeks are split at the month
    /// boundary so a September session can never be counted in October.
    private var monthGroups: [MonthGroup] {
        let calendar = Calendar.current
        // Only for the "Week 1" label. In much of Europe a month can start with week 0.
        var weekNumbers = calendar
        weekNumbers.minimumDaysInFirstWeek = 1
        let now = Date()
        let currentMonthStart = calendar.date(from: calendar.dateComponents([.year, .month], from: now))
        let currentWeekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start

        // Month first is important: grouping by week first lets a week spanning two
        // months carry records from the previous month into the next one.
        let sessionsByMonth = Dictionary(grouping: sessions) { session -> Date in
            calendar.date(
                from: calendar.dateComponents([.year, .month], from: session.startTime)
            ) ?? session.startTime
        }

        return sessionsByMonth.keys.sorted(by: >).map { monthStart in
            let monthSessions = sessionsByMonth[monthStart] ?? []
            let byWeekStart = Dictionary(grouping: monthSessions) { session -> Date in
                calendar.dateInterval(of: .weekOfYear, for: session.startTime)?.start
                    ?? session.startTime
            }
            let weeks: [WeekGroup] = byWeekStart.map { weekStart, weekSessions in
                let sorted = weekSessions.sorted { $0.startTime > $1.startTime }
                let representativeDate = sorted.first?.startTime ?? weekStart
                let weekNumber = weekNumbers.component(.weekOfMonth, from: representativeDate)

                return WeekGroup(
                    // Use the first date belonging to this month as the identity. This
                    // makes both sides of a cross-month week distinct segments.
                    id: max(weekStart, monthStart),
                    monthStart: monthStart,
                    number: weekNumber,
                    sessions: sorted,
                    totalDuration: sorted.reduce(0) { $0 + $1.focusDuration() },
                    isCurrent: monthStart == currentMonthStart && weekStart == currentWeekStart
                )
            }
                .sorted { $0.id > $1.id }

            return MonthGroup(
                id: monthStart,
                weeks: weeks,
                totalDuration: monthSessions.reduce(0) { $0 + $1.focusDuration() },
                isCurrentMonth: monthStart == currentMonthStart
            )
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header

                if monthGroups.isEmpty {
                    emptyState
                } else {
                    feed
                }
            }
            .background {
                Color("CanvasBlue")
                    .overlay {
                        Image("PatternBackground")
                            .resizable()
                            .scaledToFill()
                    }
                    .clipped()
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
            .overlay {
                if weeklyNotReady {
                    WrapNotReadyModal(
                        title: "Not ready yet",
                        message: "Your weekly analytics isn't ready yet. Please wait until the end of the week.",
                        onDismiss: { weeklyNotReady = false }
                    )
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showSearch) {
                SessionSearchView()
            }
        }
        .task {
            // Keep recaps fresh when viewing history (no-op when nothing's due).
            await WrapRollupService.rollUpIfNeeded(context: modelContext)
        }
        .fullScreenCover(isPresented: $showSettings) {
            SettingsScreen()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 19))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Settings")
            .accessibilityHint("Opens app settings")

            Spacer()

            Text("My Sessions")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
                .accessibilityAddTraits(.isHeader)

            Spacer()

            Button {
                showSearch = true
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 19, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Search sessions")
            .accessibilityHint("Search by title or date")
            .accessibilityInputLabels(["search", "find session"])
        }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 20)
    }

    // MARK: - Feed

    private var feed: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 16) {
                if let year = YearWrapped(sessions: sessions, distractions: distractions) {
                    WrappedBanner(year: year, isVisible: isActiveTab)
                }

                ForEach(monthGroups) { month in
                    MonthHeader(title: month.title)

                    // The monthly rewind only appears once its recap has actually been
                    // generated (so the current, in-progress month shows no button).
                    if periodWraps.contains(where: { $0.kind == "monthly" && $0.periodKey == month.periodKey }) {
                        NavigationLink {
                            WrappedVideoScreen(
                                kind: .monthly(
                                    periodKey: month.periodKey,
                                    periodEnd: month.periodEnd,
                                    title: "\(month.rewindName) Rewind",
                                    periodLabel: month.title,
                                    duration: month.totalDuration
                                ),
                                videoFrames: month.snapshotFrames
                            )
                        } label: {
                            RewindRow(
                                title: "\(month.rewindName) Rewind",
                                duration: TimeFormatter.shortDuration(month.totalDuration)
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(month.weeks) { week in
                        WeekCard(week: week, onBlocked: { weeklyNotReady = true })
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 110)
        }
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: 8) {
            Spacer()
            Image(systemName: "play.tv")
                .font(.system(size: 36))
                .foregroundColor(.white.opacity(0.7))
                .accessibilityDecorative()
            Text("No sessions yet")
                .font(.custom("Special Gothic Expanded One", size: 23))
                .foregroundColor(.white)
            Text("Complete a Rush Hour session to save your \ntimelapses and reviews here.")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.white.opacity(0.7))
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Grouping models

struct MonthGroup: Identifiable {
    let id: Date            // first day of the month
    let weeks: [WeekGroup]
    let totalDuration: TimeInterval
    let isCurrentMonth: Bool

    /// "JUNE 2026"
    var title: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: id).uppercased()
    }

    /// "June" — used for the rewind label.
    var rewindName: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM"
        return formatter.string(from: id)
    }

    var periodKey: String { WrapStorage.monthKey(for: id) }
    var periodEnd: Date { Calendar.current.dateInterval(of: .month, for: id)?.end ?? id }

    /// Decoded snapshots from every session in the month, used as wrap preview frames.
    var snapshotFrames: [UIImage] {
        weeks.flatMap { $0.snapshotFrames }
    }
}

struct WeekGroup: Identifiable {
    let id: Date            // start of this week segment, clamped to its month
    let monthStart: Date    // used to keep analytics inside the displayed month
    let number: Int         // actual Calendar week-of-month, including empty weeks
    let sessions: [Session]
    let totalDuration: TimeInterval
    let isCurrent: Bool     // contains today — starts expanded

    var title: String { "Week \(number)" }

    /// Decoded snapshots from every session this week, used as wrap preview frames.
    var snapshotFrames: [UIImage] {
        sessions.flatMap { $0.snapshotImages }.compactMap { UIImage(data: $0) }
    }
}

// MARK: - Week card (collapsible)

struct WeekCard: View {
    let week: WeekGroup
    /// Called instead of navigating when the week hasn't ended yet.
    var onBlocked: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var userExpanded: Bool
    @State private var hasLoadedRows = false

    init(week: WeekGroup, onBlocked: @escaping () -> Void = {}) {
        self.week = week
        self.onBlocked = onBlocked
        // Current week starts expanded; past weeks start collapsed.
        _userExpanded = State(initialValue: week.isCurrent)
    }

    /// Current week starts expanded, but the user can collapse it.
    private var isExpanded: Bool {
        userExpanded
    }

    /// The "Week N" pill label.
    private var weekPill: some View {
        HStack(spacing: 6) {
            Text(week.title)
                .font(.system(size: 14, weight: .heavy))
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 12, weight: .bold))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Capsule().fill(Color.black))
        .accessibilityLabel("\(week.title) analytics")
        .accessibilityHint("Opens weekly focus statistics")
        .accessibilityInputLabels(["week \(week.number)", "analytics", "week analytics"])
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                // The "Week N" pill opens the weekly analytics — but only once the week has
                // ended. During the in-progress week it shows a "not ready" popup instead.
                if week.isCurrent {
                    Button(action: onBlocked) { weekPill }
                        .buttonStyle(.plain)
                } else {
                    NavigationLink {
                        WeeklyAnalyticScreen(
                            weekStart: week.id,
                            segmentMonthStart: week.monthStart
                        )
                    } label: { weekPill }
                    .buttonStyle(.plain)
                }

                // The remaining header area toggles the disclosure.
                Button(action: toggleExpanded) {
                    HStack(spacing: 12) {
                        Spacer(minLength: 0)
                        Text(TimeFormatter.shortDuration(week.totalDuration))
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundColor(.black)

                        Image(systemName: "chevron.down")
                            .rotationEffect(.degrees(isExpanded ? -180 : 0))
                            .font(.system(size: 14, weight: .bold))
                            .foregroundColor(.black)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Collapse \(week.title)" : "Expand \(week.title)")
                .accessibilityValue(TimeFormatter.longDuration(week.totalDuration))
                .accessibilityHint("Shows or hides sessions in this week")
            }
            .padding(16)

            VStack(spacing: 0) {
                if isExpanded || hasLoadedRows {
                    VStack(spacing: 0) {
                        ForEach(week.sessions) { session in
                            rowDivider

                            NavigationLink {
                                // No live capture frames here; SessionAnalytics pulls a
                                // poster frame from the saved wrapped video instead of
                                // showing an activity snapshot.
                                SessionAnalytics(sessionId: session.id)
                            } label: {
                                SessionRow(session: session, showsCard: false)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Opens session analytics and video")
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .transition(.identity)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: isExpanded ? nil : 0, alignment: .top)
            .clipped()
            .allowsHitTesting(isExpanded)
            .accessibilityHidden(!isExpanded)
        }
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.white)
                .overlay(
                    RoundedRectangle(cornerRadius: 24)
                        .stroke(Color.black, lineWidth: 2)
                )
        )
    }

    private func toggleExpanded() {
        // Retain opened rows so collapse clips them instead of removing them mid-motion.
        hasLoadedRows = true
        withAnimation(reduceMotion ? nil : .smooth(duration: isExpanded ? 0.20 : 0.32)) {
            userExpanded.toggle()
        }
    }

    /// Hairline separator between the header and each session row.
    private var rowDivider: some View {
        Rectangle()
            .fill(Color.black.opacity(0.08))
            .frame(height: 1)
            .padding(.horizontal, 16)
    }
}

// MARK: - Subcomponents

struct MonthHeader: View {
    var title: String

    var body: some View {
        Text(title)
            .font(.custom("Special Gothic Expanded One", size: 24))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
    }
}

struct SessionRow: View {
    let session: Session
    /// When false the row is rendered bare (no white card / shadow) so it can sit
    /// inside the Week card with divider lines. Search keeps the standalone card.
    var showsCard: Bool = true
    /// Poster frame extracted from the saved wrapped video (a real session frame,
    /// not a user-uploaded activity snapshot).
    @State private var posterFrame: UIImage?

    private var monthText: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM"
        return formatter.string(from: session.startTime).uppercased()
    }

    private var dayText: String {
        String(Calendar.current.component(.day, from: session.startTime))
    }

    private var titleText: String {
        session.title.isEmpty ? "Untitled Session" : session.title
    }

    /// Extracts a poster frame from the saved wrapped video. Raw clips are export
    /// sources only, so sessions without a final wrap keep the placeholder.
    private func loadPosterFrame() async {
        guard posterFrame == nil, let url = posterSourceURL else { return }
        let frame = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let image = SessionRecordingViewModel.extractPreviewFrames(from: url, count: 1).first
                continuation.resume(returning: image)
            }
        }
        posterFrame = frame
    }

    private var posterSourceURL: URL? {
        WrapStorage.resolveVideoURL(session.wrappedVideoPath)
    }

    private var posterTaskKey: String {
        session.wrappedVideoPath ?? ""
    }

    var body: some View {
        HStack(spacing: 16) {
            // Date column
            VStack(spacing: 2) {
                Text(monthText)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.gray)
                Text(dayText)
                    .font(.system(size: 14, weight: .heavy))
                    .foregroundColor(.gray)
            }
            .frame(width: 40)

            // Thumbnail: a real frame from the session video, otherwise a placeholder.
            Group {
                if let posterFrame {
                    Image(uiImage: posterFrame)
                        .resizable()
                        .scaledToFill()
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.gray.opacity(0.3))
                        .overlay(
                            Image(systemName: "person.crop.rectangle.fill")
                                .foregroundColor(.gray)
                        )
                }
            }
            .frame(width: 50, height: 50)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .task(id: posterTaskKey) {
                posterFrame = nil
                await loadPosterFrame()
            }

            // Text content
            VStack(alignment: .leading, spacing: 4) {
                Text(titleText)
                    .font(.system(size: 16, weight: .black))
                    .foregroundColor(.black)
                    .lineLimit(2)
                Text(TimeFormatter.longDuration(session.focusDuration()))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color.black.opacity(0.7))
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.black)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .background(cardBackground)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(titleText), \(monthText) \(dayText)")
        .accessibilityValue(TimeFormatter.longDuration(session.focusDuration()))
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private var cardBackground: some View {
        if showsCard {
            RoundedRectangle(cornerRadius: 20)
                .fill(Color.white)
                // Neo-brutalist solid shadow
                .background(
                    RoundedRectangle(cornerRadius: 20)
                        .fill(Color.black)
                        .offset(y: 4)
                )
        }
    }
}

struct RewindRow: View {
    var title: String
    var duration: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.circle")
                .font(.system(size: 24, weight: .heavy))
                .frame(width: 24, height: 31)

            Text(title)
                .font(.custom("Special Gothic Expanded One", size: 20))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            Text(duration)
                .font(.system(size: 12, weight: .heavy))
                .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background {
            GeometryReader { geometry in
                let scale = geometry.size.width / 354
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        let gradient = Gradient(stops: [
                            .init(color: Color(red: 211 / 255, green: 0, blue: 4 / 255), location: 0),
                            .init(color: Color(red: 239 / 255, green: 163 / 255, blue: 0), location: 0.533654),
                            .init(color: Color(red: 0, green: 171 / 255, blue: 28 / 255), location: 1)
                        ])
                        context.fill(
                            Path(CGRect(origin: .zero, size: size)),
                            with: .linearGradient(gradient, startPoint: .zero,
                                                  endPoint: CGPoint(x: size.width, y: 0))
                        )
                    }
                    Image("MonthlyRewindHalo")
                        .resizable()
                        .frame(width: 276 * scale, height: 276 * scale)
                        .position(x: 177 * scale, y: 46 * scale)
                    Image("MonthlyRewindCenter")
                        .resizable()
                        .frame(width: 173 * scale, height: 173 * scale)
                        .position(x: geometry.size.width / 2 + 0.5 * scale,
                                  y: geometry.size.height / 2 + 17 * scale)
                    Image("MonthlyRewindOuter")
                        .resizable()
                        .frame(width: 354 * scale, height: 354 * scale)
                        .position(x: 177 * scale, y: 46 * scale)
                }
            }
            .accessibilityHidden(true)
            // The pattern is much taller than the row. Clipping only hides that, it still takes taps meant for the cards around it.
            .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.black, lineWidth: 1))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(duration)")
        .accessibilityHint("Plays the monthly session rewind video")
    }
}

// MARK: - Preview

@MainActor
func sampleMonitorContainer() -> ModelContainer {
    let container = try! ModelContainer(
        for: Session.self, PeriodWrap.self,
        configurations: ModelConfiguration(isStoredInMemoryOnly: true)
    )
    let context = container.mainContext
    let calendar = Calendar.current
    let now = Date()

    let samples: [(daysAgo: Int, duration: TimeInterval, title: String)] = [
        (0,  3 * 3600 + 20 * 60, "Morning Session Rush!"),
        (1,  3 * 3600 + 20 * 60, "Morning Session Rush!"),
        (2,  3 * 3600 + 20 * 60, "Morning Session Rush!"),
        (9,  2 * 3600 + 10 * 60, "Last Week Grind"),
        (35, 2 * 3600 + 45 * 60, "Late Night Grind"),
        (40, 50 * 60,            "Quick Focus"),
    ]

    for sample in samples {
        let start = calendar.date(byAdding: .day, value: -sample.daysAgo, to: now) ?? now
        context.insert(
            Session(
                userId: UUID(),
                duration: sample.duration,
                startTime: start,
                endTime: start.addingTimeInterval(sample.duration),
                title: sample.title
            )
        )
    }
    try? context.save()

    return container
}

#Preview {
    MonitorScreen()
        .modelContainer(sampleMonitorContainer())
}
