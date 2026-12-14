//
//  SessionAnalytics.swift
//  lucky7
//

import SwiftUI
import SwiftData
import UIKit
import FamilyControls
import ManagedSettings

struct SessionAnalytics: View {
    var sessionId: UUID
    var videoFrames: [UIImage] = []
    var onClose: (() -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @Query private var sessions: [Session]

    @StateObject private var distractionStat = DistractionStat()

    @State private var isShowingWrappedVideo = false
    /// Poster frame pulled from the saved wrapped video when no live capture
    /// frames are handed in (e.g. when opened from History).
    @State private var extractedThumbnail: UIImage?
    @State private var showDeleteConfirm = false
    @State private var fullscreenSnapshot: FullscreenSnapshot?
    @State private var isShowingShareComposer = false
    @State private var isEditingSession = false
    @State private var showDeleteError = false
    @ScaledMetric(relativeTo: .body) private var distractionHeadingHeight = 14.0
    @ScaledMetric(relativeTo: .body) private var distractionAppHeight = 15.0
    @ScaledMetric(relativeTo: .body) private var distractionReasonHeight = 18.0

    init(sessionId: UUID, videoFrames: [UIImage] = [], onClose: (() -> Void)? = nil) {
        self.sessionId = sessionId
        self.videoFrames = videoFrames
        self.onClose = onClose
        _sessions = Query(filter: #Predicate<Session> { $0.id == sessionId })
    }

    // MARK: - Derived data

    private var session: Session? { sessions.first }

    private var savedSnapshots: [UIImage] {
        // Only the first 3 are ever shown, so decode just those — decoding all
        // stored images on every render spikes memory and crashes past ~4 photos.
        (session?.snapshotImages ?? []).prefix(3).compactMap { UIImage(data: $0) }
    }

    /// The video thumbnail always uses captured frames from the session video —
    /// the live capture frames when available, otherwise a frame extracted from
    /// the saved wrapped video. Never the user's activity snapshots.
    private var thumbnailImage: UIImage? {
        videoFrames.first ?? extractedThumbnail
    }

    private var displayTitle: String {
        let t = session?.title ?? ""
        return t.isEmpty ? "Untitled session" : t
    }

    private var displaySummary: String {
        let s = session?.summary ?? ""
        return s.isEmpty ? "No description added for this session yet." : s
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        TimeFormatter.shortDuration(seconds)
    }

    private func formatDistractionDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours) hour\(hours == 1 ? "" : "s")") }
        if minutes > 0 { parts.append("\(minutes) min") }
        if seconds > 0 || parts.isEmpty { parts.append("\(seconds) sec") }
        return parts.joined(separator: " ")
    }

    private var durationBreakdown: (whole: Int, focus: Int, distracted: Int) {
        let whole = max(0, Int((session?.actualDuration ?? 0).rounded()))
        let distracted = min(
            whole,
            max(0, Int(distractionStat.totalDistractionDuration.rounded()))
        )
        let focus = max(0, Int((session?.focusDuration(distractedDuration: distractionStat.totalDistractionDuration) ?? 0).rounded()))
        return (whole, focus, distracted)
    }

    private var wholeSessionText: String {
        formatDuration(TimeInterval(durationBreakdown.whole))
    }

    private var focusDurationText: String {
        formatDuration(TimeInterval(durationBreakdown.focus))
    }

    private var distractedDurationText: String {
        formatDuration(TimeInterval(durationBreakdown.distracted))
    }

    private var dateText: String {
        guard let start = session?.startTime else { return "" }
        return start
            .formatted(.dateTime.day().month(.abbreviated).year())
            .uppercased()
    }

    private var distractionCountText: String {
        distractionStat.distractionCount == 0 ? "-" : "\(distractionStat.distractionCount)x"
    }

    private var shareableVideoURL: URL? {
        playableVideoURL
    }

    private var shareMetadata: WrapShareMetadata {
        WrapShareMetadata(
            title: displayTitle,
            duration: formatDuration(session?.focusDuration() ?? 0),
            date: dateText.capitalized
        )
    }

    private var sourceContainsMetadata: Bool {
        guard let shareableVideoURL else { return false }
        return WrapStorage.sessionMasterContainsMetadata(shareableVideoURL)
    }

    private var playableVideoURL: URL? {
        WrapStorage.resolveVideoURL(session?.wrappedVideoPath)
    }

    private func logVideoResolution() {
        guard let session else {
            RecordingDiagnostics.log("Analytics session missing id=\(sessionId)")
            return
        }
        let wrapped = WrapStorage.resolveVideoURL(session.wrappedVideoPath)
        let raw = WrapStorage.resolveVideoURL(session.rawClipPath)
        RecordingDiagnostics.log("Analytics session=\(sessionId) storedWrapped=\(session.wrappedVideoPath ?? "nil") resolvedWrapped=\(wrapped?.lastPathComponent ?? "nil") storedRaw=\(session.rawClipPath ?? "nil") resolvedRaw=\(raw?.lastPathComponent ?? "nil") playable=\(playableVideoURL?.lastPathComponent ?? "nil")")
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    statsCard
                    detailCard
                    distractionsCard
                    deleteButton
                }
                .padding(.horizontal, 16)
                .padding(.top, 64)
                .padding(.bottom, 38)
                .frame(maxWidth: 450)
                .frame(maxWidth: .infinity)
            }
            .scrollClipDisabled()
            .background {
                Color("SessionDetailsBlue")
                    .overlay {
                        GeometryReader { geometry in
                            Image("AnalyticsPattern")
                                .resizable()
                                .frame(width: 786.807, height: 839.155)
                                .position(x: geometry.size.width / 2 + 0.4, y: 463.578)
                                .accessibilityHidden(true)
                        }
                    }
                    .clipped()
                    .ignoresSafeArea()
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(action: close) { Image(systemName: "chevron.left").font(.system(size: 20)) }
                        .tint(.white)
                        .accessibilityLabel("Back to My Sessions")
                        .accessibilityInputLabels(["back", "close", "done"])
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isEditingSession = true } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 20))
                    }
                    .tint(.white)
                    .disabled(session == nil)
                    .accessibilityLabel("Edit session details")
                }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
                ToolbarItem(placement: .topBarTrailing) { shareButton }
            }
        }
        .preferredColorScheme(.dark)
        .overlay {
            if showDeleteConfirm { deleteConfirmation }
        }
        .navigationBarBackButtonHidden(true)
        .fullScreenCover(isPresented: $isEditingSession) {
            SessionDetails(
                sessionId: sessionId,
                videoFrames: videoFrames.isEmpty ? (thumbnailImage.map { [$0] } ?? []) : videoFrames,
                isEditing: true,
                onSave: { isEditingSession = false }
            )
        }
        .alert("Could not delete session", isPresented: $showDeleteError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Your session and its video are safe. Please try again.")
        }
        .hidesFloatingTabBar()
        .onAppear {
            if let session {
                distractionStat.fetchDistractions(for: session, context: context)
            } else {
                distractionStat.fetchDistractions(for: sessionId, context: context)
            }
            logVideoResolution()
        }
        .task(id: sessionId) {
            await loadThumbnailIfNeeded()
        }
        .fullScreenCover(isPresented: $isShowingWrappedVideo) {
            // The cover starts a fresh hierarchy, so it needs its own stack for the toolbar.
            NavigationStack {
                WrappedVideoScreen(kind: .session(sessionId), videoFrames: videoFrames, isModal: true)
            }
        }
        .fullScreenCover(isPresented: $isShowingShareComposer) {
            if let sourceURL = shareableVideoURL {
                WrapShareComposer(
                    sourceURL: sourceURL,
                    metadata: shareMetadata,
                    sourceContainsMetadata: sourceContainsMetadata
                )
            }
        }
        .fullScreenCover(item: $fullscreenSnapshot) { item in
            SnapshotViewer(images: savedSnapshots, startIndex: item.id)
        }
    }

    // MARK: - Subviews
    private var shareButton: some View {
        Button {
            isShowingShareComposer = true
        } label: {
            shareIcon
        }
        .buttonStyle(.plain)
        .disabled(shareableVideoURL == nil)
    }

    private var shareIcon: some View {
        Image(systemName: "square.and.arrow.up")
            .font(.system(size: 20))
            .foregroundColor(.white)
            .contentShape(Rectangle())
            .opacity(shareableVideoURL == nil ? 0.45 : 1)
            .accessibilityLabel("Share session wrap")
            .accessibilityHint(
                shareableVideoURL == nil
                    ? "The final wrap video is unavailable"
                    : "Opens template and sharing options for this session"
            )
            .accessibilityInputLabels(["share", "share session", "export"])
    }

    private var statsCard: some View {
        PatternBorderedCard(edges: [.top], cornerRadius: 24, stripHeight: 10, stripWidth: 360) {
            VStack(spacing: 32) {
                Color.clear.frame(height: 88)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 18),
                                   count: dynamicTypeSize.isAccessibilitySize ? 1 : 2),
                    spacing: 18
                ) {
                    StatView(title: "Whole Session", value: wholeSessionText)
                    StatView(title: "Focus Duration", value: focusDurationText)
                    StatView(title: "Distraction Count", value: distractionCountText)
                    StatView(title: "Distracted Duration", value: distractedDurationText)
                }
                .padding(.horizontal, 8)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 32)
        }
        .overlay(alignment: .top) { playPreview.offset(y: -88) }
    }

    private var playPreview: some View {
        Button {
            guard playableVideoURL != nil else { return }
            isShowingWrappedVideo = true
        } label: {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Group {
                        if let frame = thumbnailImage {
                            Image(uiImage: frame)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: "person.crop.circle.fill")
                                .resizable()
                                .scaledToFill()
                                .foregroundColor(.gray.opacity(0.5))
                                .background(Color.white)
                        }
                    }
                    .frame(width: 210, height: 208)
                    .clipShape(Capsule())
                    .offset(x: -1)

                    Image("AnalyticsPreviewRing")
                        .resizable()
                        .frame(width: 214, height: 214)
                }
                .frame(width: 208, height: 208)
                .mask {
                    Image("AnalyticsPreviewMask")
                        .resizable()
                        .frame(width: 210, height: 210)
                }
                .compositingGroup()
                .shadow(color: .black, radius: 0, y: 3)

                Image(systemName: "arrowtriangle.forward.fill")
                    .font(.system(size: 18, weight: .black))
                    .foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Color.black))
                    .opacity(playableVideoURL == nil ? 0.45 : 1)
            }
            .frame(width: 208, height: 208)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(playableVideoURL == nil)
        .accessibilityLabel("Play session wrap video")
        .accessibilityHint(playableVideoURL == nil ? "The wrap is still finishing" : "Opens the timelapse video for this session")
        .accessibilityInputLabels(["play", "play video", "watch wrap"])
    }

    private var detailCard: some View {
        PatternBorderedCard(edges: [], cornerRadius: 24) {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Text(displayTitle)
                        .font(.custom("Special Gothic Expanded One", size: 20))
                        .multilineTextAlignment(.center)
                        .foregroundColor(.black)

                    Text(displaySummary)
                        .multilineTextAlignment(.center)
                        .font(.system(size: 13))
                        .foregroundColor(Color("SessionDetailsBlack80"))
                        .lineSpacing(2.5)
                }

                if savedSnapshots.isEmpty {
                    snapshotsEmptyLabel
                } else {
                    snapshotRow
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 32)
        }
    }

    private var distractionsCard: some View {
        PatternBorderedCard(edges: [.bottom], cornerRadius: 24, stripHeight: 10, stripWidth: 360) {
            VStack(spacing: 24) {
                Text("YOUR DISTRACTIONS")
                    .font(.custom("Special Gothic Expanded One", size: 12))
                    .foregroundStyle(Color("SessionDetailsBlack"))
                    .frame(minHeight: distractionHeadingHeight)

                if distractionStat.distractions.isEmpty {
                    Text("No distractions recorded for this session.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color("SessionDetailsBlack80"))
                        .multilineTextAlignment(.center)
                } else {
                    VStack(spacing: 0) {
                        ForEach(distractionStat.distractions) { distraction in
                            distractionRow(distraction)
                                .overlay(alignment: .bottom) {
                                    if distraction.id != distractionStat.distractions.last?.id {
                                        Rectangle().fill(Color.black.opacity(0.2)).frame(height: 1)
                                    }
                                }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 32)
        }
    }

    private func distractionRow(_ distraction: Distraction) -> some View {
        let token = distraction.tokenData.flatMap { try? JSONDecoder().decode(ApplicationToken.self, from: $0) }
        let reason = distraction.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = session.map { distraction.duration(overlapping: $0) } ?? max(distraction.distractionDuration, 0)
        return HStack(alignment: .top, spacing: 16) {
            Group {
                if let token {
                    Label(token).labelStyle(.iconOnly)
                } else {
                    Image(systemName: "questionmark.app.dashed")
                        .foregroundStyle(.gray)
                }
            }
            .font(.system(size: 30))
            .frame(width: 32, height: 32)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(distraction.resolvedAppName ?? "Blocked App")
                        .font(.custom("Special Gothic Expanded One", size: 14))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(formatDistractionDuration(duration))
                        .font(.system(size: 10))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(height: distractionAppHeight)
                Text(reason.isEmpty ? "No reason recorded." : reason)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.black.opacity(0.8))
                    .lineSpacing(2.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minHeight: distractionReasonHeight, alignment: .leading)
            }
            .foregroundStyle(.black)
        }
        .padding(.vertical, 12)
        .padding(.trailing, 8)
        .accessibilityElement(children: .combine)
    }

    // No photos → keep this compact so the card doesn't reserve empty space.
    private var snapshotsEmptyLabel: some View {
        Text("No activity snapshots added for this session.")
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(.gray)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.top, 8)
    }

    // Show only the photos that exist — each keeps its third-of-the-row
    // size, left-aligned, with no grey placeholder filling empty slots.
    //
    // Kept OUT of `detailCard` on purpose: folded into that one chained
    // expression it pushed Swift's type-checker past its per-expression time
    // limit, which broke SwiftUI previews across the module ("unable to
    // type-check this expression in reasonable time"). Small views = fast solve.
    private var snapshotRow: some View {
        GeometryReader { geo in
            let tile = (geo.size.width - 24) / 3   // two 12pt gaps → same size as a full 3-up row
            HStack(spacing: 12) {
                ForEach(Array(savedSnapshots.enumerated()), id: \.offset) { index, image in
                    snapshotTile(image: image, index: index, width: tile)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: 153)
        .padding(.horizontal, 10)
    }

    // A fixed-size clear box owns the layout, so a landscape photo
    // can never stretch the row — the image just fills it and crops.
    private func snapshotTile(image: UIImage, index: Int, width: CGFloat) -> some View {
        Color.clear
            .frame(width: width, height: 153)
            .overlay {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.black, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .accessibilityLabel("Activity snapshot \(index + 1)")
            .accessibilityHint("Opens snapshot full screen")
            .accessibilityAddTraits(.isButton)
            .onTapGesture {
                fullscreenSnapshot = FullscreenSnapshot(id: index)
            }
    }

    private var deleteButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { showDeleteConfirm = true }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .bold))
                Text("DELETE")
                    .font(.custom("Special Gothic Expanded One", size: 14))
            }
            .foregroundStyle(Color("SessionDetailsRed"))
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(.white, in: Capsule())
            .overlay(Capsule().stroke(Color("SessionDetailsRed"), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 359)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel("Delete session")
        .accessibilityHint("Permanently deletes this session and its video")
        .accessibilityInputLabels(["delete", "remove session"])
    }

    // MARK: - Delete confirmation modal

    private var deleteConfirmation: some View {
        ZStack {
            Color.black.opacity(0.45)
                .ignoresSafeArea()
                .onTapGesture { dismissDeleteConfirm() }

            VStack(spacing: 18) {
                HStack(alignment: .top, spacing: 8) {
                    Text("Delete this Session")
                        .font(.custom("Special Gothic Expanded One", size: 22))
                        .foregroundColor(.black)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .fixedSize(horizontal: false, vertical: true)

                    Button(action: dismissDeleteConfirm) {
                        Image(systemName: "xmark")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(.black)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                }

                Text("You're about to permanently delete your session, including the timelapse and analytics.\nAre you sure?")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Color(UIColor.darkGray))
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)

                HStack(spacing: 14) {
                    Button {
                        showDeleteConfirm = false
                        deleteSession()
                    } label: {
                        Text("DELETE")
                            .font(.custom("Special Gothic Expanded One", size: 15))
                            .foregroundColor(Color("ButtonRed"))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(RoundedRectangle(cornerRadius: 30).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 30).stroke(Color("ButtonRed"), lineWidth: 2))
                    }
                    .accessibilityLabel("Confirm delete")
                    .accessibilityInputLabels(["delete", "confirm delete"])

                    Button(action: dismissDeleteConfirm) {
                        Text("CANCEL")
                            .font(.custom("Special Gothic Expanded One", size: 15))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(RoundedRectangle(cornerRadius: 30).fill(Color.black))
                    }
                    .accessibilityLabel("Cancel delete")
                    .accessibilityInputLabels(["cancel", "keep session"])
                }
                .padding(.top, 4)
            }
            .padding(24)
            .background(RoundedRectangle(cornerRadius: 24).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.black, lineWidth: 2))
            .padding(.horizontal, 12)
        }
        .zIndex(2)
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private func dismissDeleteConfirm() {
        withAnimation(.easeInOut(duration: 0.2)) { showDeleteConfirm = false }
    }

    // MARK: - Actions

    private func close() {
        if let onClose {
            // The live flow tears down recording and opens My Sessions.
            onClose()
        } else {
            // Opened from History: pop back to My Sessions.
            NotificationCenter.default.post(name: .returnToMySessionsTab, object: nil)
            dismiss()
        }
    }

    private func deleteSession() {
        if let session = session {
            do {
                try SessionDeletion.delete(session, context: context)
            } catch {
                // Nothing was removed; stay here so the user can retry.
                showDeleteError = true
                return
            }
            distractionStat.distractions = []
        }
        close()
    }

    /// Extracts a poster frame from the saved wrapped video when no live capture
    /// frames were passed in, so History still shows a real video frame (never a
    /// user snapshot). Decoding happens off the main thread.
    private func loadThumbnailIfNeeded() async {
        guard videoFrames.isEmpty, extractedThumbnail == nil,
              let url = shareableVideoURL else { return }

        let frame = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let image = SessionRecordingViewModel.extractPreviewFrames(from: url, count: 1).first
                continuation.resume(returning: image)
            }
        }
        extractedThumbnail = frame
    }
}

// MARK: - Reusable Stat View Component

struct StatView: View {
    var title: String
    var value: String
    @ScaledMetric(relativeTo: .body) private var labelHeight = 16.0
    @ScaledMetric(relativeTo: .body) private var valueHeight = 34.0

    var body: some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.system(size: 12))
                .foregroundColor(.black.opacity(0.7))
                .frame(height: labelHeight)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(value)
                .font(.custom("Special Gothic Expanded One", size: 28))
                .foregroundColor(.black)
                .frame(height: valueHeight)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title.replacingOccurrences(of: " ", with: " ").lowercased().capitalized)
        .accessibilityValue(value)
    }
}

// MARK: - Fullscreen Snapshot Viewer

/// Identifies which snapshot to open in the fullscreen viewer.
struct FullscreenSnapshot: Identifiable {
    let id: Int
}

/// Fullscreen, swipeable viewer for the saved activity snapshots.
struct SnapshotViewer: View {
    let images: [UIImage]
    let startIndex: Int

    @Environment(\.dismiss) private var dismiss
    @State private var selection: Int

    init(images: [UIImage], startIndex: Int) {
        self.images = images
        self.startIndex = startIndex
        _selection = State(initialValue: startIndex)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            TabView(selection: $selection) {
                ForEach(Array(images.enumerated()), id: \.offset) { index, image in
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: images.count > 1 ? .automatic : .never))
            .accessibilityLabel("Activity snapshot viewer")
            .accessibilityValue("Snapshot \(selection + 1) of \(images.count)")

            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                    .accessibilityHint("Returns to session analytics")
                }
                Spacer()
            }
            .padding(20)
        }
    }
}

#Preview {
    SessionAnalytics(sessionId: UUID(), videoFrames: [])
        .modelContainer(for: [Session.self, Distraction.self], inMemory: true)
}
