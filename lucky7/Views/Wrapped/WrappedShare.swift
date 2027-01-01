// Views/Wrapped/WrappedShare.swift
// Last screen: swipe through the cards and send one somewhere.

import MessageUI
import SwiftUI

struct WrappedShareScreen: View {
    @ObservedObject var story: WrappedStory
    let layout: WrappedLayout

    private enum Item: Equatable {
        case picture(UIImage), yearVideo
        /// The picture shows until the video is ready.
        case persona(UIImage)
    }

    private struct Card: Identifiable {
        let id: String
        let item: Item
    }

    private static let personaID = "Your persona"

    @State private var cards: [Card] = []
    @State private var selected: String?
    @State private var personaVideo = WrappedStory.Video.making
    @State private var isSaving = false
    @State private var notice: String?
    @State private var imageShare: ImageSharePayload?
    @State private var videoShare: VideoSharePayload?
    @State private var messageShare: MessageSharePayload?

    private var panelHeight: CGFloat { 144 + layout.safeBottom }
    private var cardsTop: CGFloat { layout.cardTop + 23 }
    private var carouselHeight: CGFloat { layout.size.height - cardsTop - panelHeight - 44 }
    private var cardHeight: CGFloat { min(carouselHeight, (layout.size.width - 80) * 16 / 9) }
    private var cardWidth: CGFloat { cardHeight * 9 / 16 }
    private var isSheetOpen: Bool { imageShare != nil || videoShare != nil || messageShare != nil }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: cardsTop).allowsHitTesting(false)
            carousel.frame(height: carouselHeight)
            pageDots.frame(height: 44)
            sharePanel.frame(height: panelHeight)
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .task { await makeCards() }
        .onChange(of: isSheetOpen) { story.setPaused(isSheetOpen, for: .sheet) }
        .sheet(item: $imageShare, onDismiss: nil) { p in
            ImageShareSheet(payload: p) { finish($0, remove: p.url) }
        }
        .sheet(item: $videoShare) { p in
            VideoShareSheet(payload: p) { finish($0, remove: nil) }
        }
        .sheet(item: $messageShare) { p in
            MessageShareSheet(payload: p) { messageShare = nil }.ignoresSafeArea()
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK") {}
        }
    }

    // MARK: - Cards

    private func makeCards() async {
        do {
            var made = try await story.stillCards().map { Card(id: $0.id, item: .picture($0.picture)) }
            let clips = story.media!.cardClips, moves = !clips.isEmpty && !story.still
            let persona = personaPicture()
            made.append(Card(id: Self.personaID, item: moves ? .persona(persona) : .picture(persona)))
            if !clips.isEmpty { made.append(Card(id: "Your year", item: .yearVideo)) }
            cards = made
            selected = Self.personaID
            if moves { await makePersonaVideo(clips) }
        } catch {
            print("WrappedShareScreen: \(error)")
            notice = "Your cards couldn't be made."
        }
    }

    private func makePersonaVideo(_ clips: [WrappedClip]) async {
        do {
            let card = personaPicture(hasHoles: true).cgImage!
            personaVideo = .ready(try await story.makeVideo { try await WrappedPersonaVideo.make(card: card, clips: clips) })
        } catch {
            print("WrappedShareScreen: persona video: \(error)")
            personaVideo = .failed
        }
    }

    /// The persona card as a picture of 1080 x 1920.
    private func personaPicture(hasHoles: Bool = false) -> UIImage {
        let card = ZStack {
            Image(decorative: story.personaBackground()!, scale: 1).resizable()
            WrappedPersonaCard(year: story.year, line: story.line, clips: story.media!.cardClips, time: nil, hasHoles: hasHoles)
        }
        .compositingGroup()
        .frame(width: WrappedPersonaCard.size.width, height: WrappedPersonaCard.size.width * 16 / 9)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 1080 / WrappedPersonaCard.size.width
        renderer.isOpaque = !hasHoles
        return renderer.uiImage!
    }

    @ViewBuilder private var carousel: some View {
        if cards.isEmpty {
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 16) {
                    ForEach(cards) { card in
                        face(card)
                            .frame(width: cardWidth, height: cardHeight)
                            .clipShape(RoundedRectangle(cornerRadius: 26))
                            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.white.opacity(0.25), lineWidth: 2) }
                            .scrollTransition(axis: .horizontal) { view, phase in
                                view.scaleEffect(phase.isIdentity ? 1 : 0.95).opacity(phase.isIdentity ? 1 : 0.5)
                            }
                            .accessibilityElement()
                            .accessibilityLabel(card.id)
                            .accessibilityAddTraits(.isImage)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, (layout.size.width - cardWidth) / 2, for: .scrollContent)
            .scrollPosition(id: $selected, anchor: .center)
        }
    }

    @ViewBuilder private func face(_ card: Card) -> some View {
        switch card.item {
        case .picture(let picture):
            Image(uiImage: picture).resizable()
        case .persona(let picture):
            Image(uiImage: picture).resizable()
                .overlay { if case .ready(let url) = personaVideo { WrappedLoopingVideo(url: url) } }
        case .yearVideo:
            WrappedYearCard(state: story.yearVideo)
        }
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(cards) { card in
                Circle().fill(.white.opacity(card.id == selected ? 1 : 0.35)).frame(width: 8, height: 8)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - Share to

    private var sharePanel: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
        return VStack(alignment: .leading, spacing: 14) {
            Text("SHARE TO")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color(white: 0.17))
                .padding(.leading, 20)
                .accessibilityAddTraits(.isHeader)
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 22) {
                    button("Save to\nPhoto", action: save) {
                        Image(systemName: "square.and.arrow.down").font(.system(size: 25, weight: .semibold))
                    }
                    button("Instagram\nStory", action: instagram) { logo("InstagramShareIcon") }
                    // These two can't be opened directly with a picture, so they go through the share sheet.
                    button("Instagram\nMessages", action: shareSheet) { logo("InstagramShareIcon") }
                    button("WhatsApp", action: shareSheet) { logo("WhatsAppShareIcon") }
                    button("Messages", action: messages) { logo("MessagesShareIcon") }
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            .disabled(cards.isEmpty || isSaving)
        }
        .padding(.top, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white, in: shape)
        // the bottom edge falls off the screen
        .overlay { shape.stroke(.black, lineWidth: 2).padding(.bottom, -3) }
        .environment(\.colorScheme, .light)
    }

    private func button(_ title: String, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                icon().frame(width: 48, height: 48)
                Text(title).font(.system(size: 12)).multilineTextAlignment(.center)
            }
            .foregroundStyle(Color(white: 0.27))
            .frame(width: 68)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title.replacingOccurrences(of: "\n", with: " "))
    }

    private func logo(_ name: String) -> some View {
        Image(name).renderingMode(.original).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private enum Shared {
        case picture(UIImage), video(URL)
    }

    /// What's in the middle now. nil (with a notice) when its video isn't there.
    private func current() -> Shared? {
        guard let card = cards.first(where: { $0.id == selected }) else { return nil }
        if case .picture(let picture) = card.item { return .picture(picture) }
        switch card.item == .yearVideo ? story.yearVideo : personaVideo {
        case .ready(let url): return .video(url)
        case .making: notice = "Your video is still being made. Try again in a moment."
        case .failed: notice = "Your video couldn't be made."
        }
        return nil
    }

    private func save() {
        guard let item = current() else { return }
        isSaving = true
        Task {
            do {
                switch item {
                case .picture(let picture): try await PhotoLibrarySaver.saveImage(picture)
                case .video(let url): try await PhotoLibrarySaver.saveVideo(at: url)
                }
                notice = "Saved to Photos"
            } catch {
                notice = error.localizedDescription
            }
            isSaving = false
        }
    }

    private func instagram() {
        guard let item = current() else { return }
        switch InstagramStorySharer.availability {
        case .missingAppID: notice = "Instagram Stories is not configured in this build."
        case .instagramUnavailable: notice = "Install Instagram to share this to Stories."
        case .ready:
            let opened = switch item {
            case .picture(let picture): InstagramStorySharer.shareImage(picture)
            case .video(let url): InstagramStorySharer.shareVideo(url: url)
            }
            if !opened { notice = "Instagram couldn't be opened." }
        }
    }

    private func messages() {
        guard let item = current() else { return }
        guard MFMessageComposeViewController.canSendText(), MFMessageComposeViewController.canSendAttachments() else {
            notice = "Messages is not available on this device."
            return
        }
        messageShare = switch item {
        case .picture(let picture): MessageSharePayload(content: .image(picture), title: "")
        case .video(let url): MessageSharePayload(content: .video(url), title: "")
        }
    }

    private func shareSheet() {
        guard let item = current() else { return }
        let title = "My \(YearWrapped.year) Wrapped"
        switch item {
        case .video(let url):
            videoShare = VideoSharePayload(url: url, title: title)
        case .picture(let picture):
            do {
                imageShare = ImageSharePayload(image: picture, url: try WrapStorage.writeTemporarySharePNG(picture.pngData()!), title: title)
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    private func finish(_ error: Error?, remove file: URL?) {
        imageShare = nil
        videoShare = nil
        if let file { try? FileManager.default.removeItem(at: file) }
        if let error { notice = error.localizedDescription }
    }
}

/// The year timelapse, or what's going on with it.
struct WrappedYearCard: View {
    let state: WrappedStory.Video

    var body: some View {
        ZStack {
            Color(white: 0.08)
            switch state {
            case .making:
                ProgressView("Putting your year together").tint(.white)
            case .ready(let url):
                WrappedLoopingVideo(url: url).id(url)
            case .failed:
                Text("Your timelapse couldn't be made").font(.system(size: 16, weight: .semibold))
            }
        }
        .foregroundStyle(.white)
    }
}
