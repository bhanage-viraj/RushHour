// Views/Wrapped/WrappedStoryScreen.swift

import MetalKit
import SwiftUI

struct WrappedStoryScreen: View {
    /// Once they've seen their persona, the banner shows the real hours.
    static let seenKey = "wrapped2026Seen"

    @StateObject private var story: WrappedStory
    @AppStorage(Self.seenKey) private var seen = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isTyping: Bool
    @State private var phoneIsUp = false

    init(year: YearWrapped) {
        _story = StateObject(wrappedValue: WrappedStory(year: year, still: UIAccessibility.isReduceMotionEnabled || UIAccessibility.isVoiceOverRunning))
    }

    var body: some View {
        GeometryReader { proxy in
            let safe = proxy.safeAreaInsets
            let layout = WrappedLayout(size: CGSize(width: proxy.size.width, height: proxy.size.height + safe.top + safe.bottom), safeTop: max(safe.top, proxy.containerCornerInsets.topLeading.height), safeBottom: safe.bottom)
            ZStack(alignment: .top) {
                Color.black
                WrappedRideView(story: story)
                    .contentShape(Rectangle())
                    .gesture(tapOrHold(width: layout.size.width))
                    .accessibilityElement()
                    .accessibilityLabel(story.spoken)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityAction(named: "Next") { story.next() }
                    .accessibilityAction(named: "Back") { story.back() }
                sceneLayer(layout)
                topBar.padding(.top, layout.safeTop)
            }
            .frame(width: layout.size.width, height: layout.size.height, alignment: .top)
            .ignoresSafeArea()
            .onAppear { story.layout = layout }
            .onChange(of: layout.size) { story.layout = layout }
        }
        .ignoresSafeArea(.keyboard)
        .background(.black)
        .preferredColorScheme(.dark)
        .task { await story.load() }
        .onDisappear { story.close() }
        .onChange(of: scenePhase) { _, phase in story.setPaused(phase != .active, for: .background) }
        .onChange(of: story.scene) { _, scene in
            if [.persona, .year, .share].contains(scene) {
                seen = true
                WrappedNotification.cancel()
            }
            isTyping = false
            if ![.phone, .newYear].contains(scene) { phoneIsUp = false }
            if UIAccessibility.isVoiceOverRunning { UIAccessibility.post(notification: .screenChanged, argument: nil) }
        }
        .alert("Something went wrong", isPresented: .constant(story.problem != nil)) {
            Button("Close") { dismiss() }
        } message: {
            Text(story.problem ?? "")
        }
    }

    /// A short tap goes on, or back on the left side. Holding pauses.
    private func tapOrHold(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { if $0.translation == .zero { story.press() } }
            .onEnded { end in
                guard story.release() else { return }
                if isTyping {
                    isTyping = false
                } else if end.startLocation.x < width / 3 {
                    story.back()
                } else {
                    story.next()
                }
            }
    }

    /// Comes up once the ride has moved out of the way, then opens the keyboard.
    private func movePhone() async {
        let isPhone = story.scene == .phone
        withAnimation(story.still ? nil : isPhone ? .timingCurve(0.2, 1.1, 0.4, 1, duration: 0.85).delay(0.8) : .timingCurve(0.5, 0, 0.8, 0.4, duration: 0.75)) { phoneIsUp = isPhone }
        guard isPhone, (try? await Task.sleep(for: .seconds(1.9))) != nil else { return }
        isTyping = true
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { story.soundOn.toggle() } label: {
                Image(systemName: story.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 47, height: 47)
                    .contentShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(story.soundOn ? "Turn music off" : "Turn music on")

            TimelineView(.animation(minimumInterval: 1 / 30)) { _ in
                HStack(spacing: 4) {
                    let progress = story.progress
                    ForEach(progress.indices, id: \.self) { i in
                        Capsule()
                            .fill(.white.opacity(0.27))
                            .overlay(alignment: .leading) {
                                GeometryReader { g in Capsule().fill(.white).frame(width: g.size.width * progress[i]) }
                            }
                            .clipShape(Capsule())
                    }
                }
                .frame(height: 4)
            }
            .accessibilityHidden(true)

            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 47, height: 47)
                    .contentShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel("Close")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 19)
    }

    @ViewBuilder private func sceneLayer(_ layout: WrappedLayout) -> some View {
        switch story.scene {
        case .logo:
            if story.isLoaded {
                WrappedLogoScene(story: story)
                    .scaleEffect(min(layout.scale, layout.size.width / 402))
                    .frame(width: layout.size.width, height: layout.size.height)
                    .allowsHitTesting(false)
            }
        case .start:
            startButton
                .scaleEffect(layout.scale)
                .position(x: layout.size.width / 2, y: layout.screenY(718))
        case .phone, .newYear:
            // still there in the first moments of 2027, sliding away
            WrappedPhone(line: $story.line, isTyping: $isTyping, send: story.next)
                .rotationEffect(.degrees(phoneIsUp ? 0 : story.scene == .phone ? 6 : 4))
                .scaleEffect(layout.size.width / 402, anchor: .top)
                // on a short screen it sits higher, so the keyboard doesn't cover the text field
                .offset(y: !phoneIsUp ? layout.size.height : layout.size.height < 750 ? layout.barBottom + 8 : layout.screenY(238))
                .allowsHitTesting(story.scene == .phone)
                .accessibilityHidden(story.scene != .phone)
                .task(id: story.scene) { await movePhone() }
        case .persona:
            if let media = story.media {
                let k = min(layout.size.width / 402, (layout.size.height - layout.barBottom - layout.safeBottom) / 700)
                WrappedCardEntrance(story: story) { time in
                    WrappedPersonaCard(year: story.year, line: story.line, clips: media.cardClips, time: time)
                }
                .scaleEffect(k, anchor: .top)
                .offset(y: layout.barBottom - 4)
                .allowsHitTesting(false)
            }
        case .year:
            let h = min(layout.size.height - layout.cardTop - layout.safeBottom - 12, (layout.size.width - 28) * 16 / 9)
            WrappedCardEntrance(story: story) { _ in
                WrappedYearCard(state: story.yearVideo)
                    .frame(width: h * 9 / 16, height: h)
                    .clipShape(RoundedRectangle(cornerRadius: 30))
            }
                .offset(y: layout.cardTop)
                .allowsHitTesting(false)
        case .share:
            WrappedShareScreen(story: story, layout: layout)
        default:
            EmptyView()
        }
    }

    /// One LED dot of 3 x 3 points: clear in the middle, dark in the corners.
    private static let ledDots: UIImage = {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        return UIGraphicsImageRenderer(size: CGSize(width: 3, height: 3), format: format).image { context in
            let dark = CGGradient(colorsSpace: nil, colors: [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.6).cgColor] as CFArray, locations: [0.38, 0.66])!
            let middle = CGPoint(x: 1.5, y: 1.5)
            context.cgContext.drawRadialGradient(dark, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: 1.5 * 2.0.squareRoot(), options: .drawsAfterEndLocation)
        }
    }()

    private var startButton: some View {
        Button { story.next() } label: {
            ZStack {
                Circle()
                    .fill(RadialGradient(stops: [.init(color: Color(red: 1, green: 0.29, blue: 0.31), location: 0), .init(color: Color(red: 0.88, green: 0.18, blue: 0.22), location: 0.45),
                                                 .init(color: Color(red: 0.56, green: 0.05, blue: 0.09), location: 0.88)], center: UnitPoint(x: 0.42, y: 0.34), startRadius: 0, endRadius: 62))
                if story.canStart {
                    Text("Start")
                        .font(.custom("SpecialGothicExpandedOne-Regular", fixedSize: 19))
                        .shadow(color: Color(red: 0.35, green: 0, blue: 0.03), radius: 2, y: 1)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .foregroundStyle(.white)
            .frame(width: 86, height: 86)
            .background { if !story.still { WrappedPulse() } }
            .overlay { Image(uiImage: Self.ledDots).resizable(resizingMode: .tile).frame(width: 110, height: 110).clipShape(Circle()) }
        }
        .disabled(!story.canStart)
        .overlay(alignment: .bottom) {
            if !story.canStart {
                Text("Warming up the engine")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 6)
                    .fixedSize()
                    .offset(y: 34)
            }
        }
        .accessibilityLabel(story.canStart ? "Start" : "Warming up the engine")
    }
}

/// The ring around the start button.
private struct WrappedPulse: View {
    @State private var out = false

    var body: some View {
        Circle()
            .stroke(Color(red: 1, green: 0.85, blue: 0.63), lineWidth: 2)
            .shadow(color: Color(red: 1, green: 0.29, blue: 0.23), radius: 13)
            .scaleEffect(out ? 1.5 : 0.9)
            .opacity(out ? 0 : 0.95)
            .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: out)
            .onAppear { out = true }
    }
}

/// Cards pop up from below. Gives the card the running time, or nil when nothing should move.
private struct WrappedCardEntrance<Card: View>: View {
    let story: WrappedStory
    @ViewBuilder let card: (Double?) -> Card

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: story.still)) { _ in
            let t = story.still ? 9 : story.sceneTime, k = WrappedMotion.keys(t / 0.7, [(0, 0.6), (0.6, 1.04), (1, 1)])
            card(story.still ? nil : t)
                .scaleEffect(k, anchor: .top)
                .offset(y: 330 * (1 - k))
                .opacity(min(t * 3, 1))
        }
    }
}

/// The picture behind everything, drawn with Metal.
struct WrappedRideView: UIViewRepresentable {
    let story: WrappedStory

    func makeCoordinator() -> Painter { Painter(story: story) }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 60
        // The LED dots are 3 points wide, 2x is sharp enough and saves the phone a lot of work.
        view.autoResizeDrawable = false
        view.backgroundColor = .black
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}

    final class Painter: NSObject, MTKViewDelegate {
        private let story: WrappedStory

        init(story: WrappedStory) { self.story = story }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            let size = CGSize(width: view.bounds.width * 2, height: view.bounds.height * 2)
            guard size.width > 0 else { return }
            if view.drawableSize != size { view.drawableSize = size }
            guard let (picture, video, content) = story.tick(), let drawable = view.currentDrawable else { return }
            story.renderer!.draw(picture, video: video, content: content, on: drawable, drawable.texture)
        }
    }
}
