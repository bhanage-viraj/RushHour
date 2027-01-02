// Views/Wrapped/WrappedCards.swift
// The logo scene, the phone, and the persona card.

import AVFoundation
import SwiftUI

extension WrappedPersona {
    var line: String {
        switch self {
        case .uTurn: "You take a detour, then find your way back"
        case .nightRider: "When the city sleeps, your engine starts"
        case .longHauler: "Once you start, you go the distance"
        case .coneStopper: "You close the road and get to work"
        }
    }

    var image: ImageResource {
        switch self {
        case .uTurn: .wrappedPersonaUTurn
        case .nightRider: .wrappedPersonaHeadlight
        case .longHauler: .wrappedPersonaTruck
        case .coneStopper: .wrappedPersonaCone
        }
    }

    var colours: [SIMD3<Float>] {
        switch self {
        case .uTurn: [SIMD3(0.09, 0.5, 0.95), SIMD3(0.03, 0.22, 0.95), SIMD3(0.4, 0.75, 1)]
        case .nightRider: [SIMD3(1, 0.62, 0.05), SIMD3(0.88, 0.12, 0.2), SIMD3(0.1, 0.45, 0.95)]
        case .longHauler: [SIMD3(0.05, 0.8, 0.24), SIMD3(0.09, 0.5, 0.9), SIMD3(1, 0.7, 0.05)]
        case .coneStopper: [SIMD3(1, 0.25, 0.03), SIMD3(0.88, 0.1, 0.16), SIMD3(1, 0.65, 0.05)]
        }
    }
}

// MARK: - Logo

/// The logo pops up and six icons fly out from behind it, then everything bounces along.
struct WrappedLogoScene: View {
    let story: WrappedStory

    private struct Icon {
        let name: String
        let x, y, size: CGFloat
        let glow: Color
        let tilt: Double
    }

    private static let icons = [
        Icon(name: "backpack", x: 199, y: 176, size: 84, glow: Color(red: 1, green: 0.13, blue: 0.21), tilt: -0.12),
        Icon(name: "laptop", x: 332, y: 238, size: 98, glow: Color(red: 0.09, green: 0.5, blue: 0.9), tilt: 0.22),
        Icon(name: "arm", x: 336, y: 736, size: 116, glow: Color(red: 1, green: 0.7, blue: 0), tilt: 0.1),
        Icon(name: "books", x: 203, y: 622, size: 88, glow: Color(red: 0.05, green: 0.8, blue: 0.24), tilt: -0.1),
        Icon(name: "globe", x: 78, y: 760, size: 106, glow: Color(red: 0.09, green: 0.5, blue: 0.9), tilt: -0.18),
        Icon(name: "money", x: 70, y: 268, size: 84, glow: Color(red: 1, green: 0.7, blue: 0), tilt: -0.2)
    ]

    var body: some View {
        TimelineView(.animation(paused: story.still)) { _ in
            let t = story.still ? 3 : story.sceneTime
            ZStack {
                ZStack {
                    ForEach(Self.icons.indices, id: \.self) { i in icon(Self.icons[i], i, t - 0.5) }
                }
                .frame(width: 402, height: 874)
                .mask(scanLines)

                let k = (t - 0.2) / 0.7
                Image(.wrappedLogo)
                    .resizable()
                    .frame(width: 345, height: 190)
                    .rotationEffect(.degrees(WrappedMotion.keys(max(k, 0), [(0, -8), (0.42, 3), (0.64, -1.5), (1, 0)])), anchor: UnitPoint(x: 0.5, y: 0.6))
                    .scaleEffect(k <= 0 ? 0.001 : WrappedMotion.keys(k, [(0, 0), (0.42, 1.16), (0.64, 0.94), (0.83, 1.03), (1, 1)]), anchor: UnitPoint(x: 0.5, y: 0.6))
                    .position(x: 202.5, y: 417.5)
            }
        }
        .frame(width: 402, height: 874)
    }

    @ViewBuilder private func icon(_ icon: Icon, _ i: Int, _ s: Double) -> some View {
        let k = s - Double(i) * 0.05
        if k > 0 {
            let go = WrappedMotion.keys(k, [(0, 0), (0.5, 1.1), (0.72, 0.965), (0.88, 1.012), (1, 1)])
            let beat = beat(k - 1.1 - Double(i) * 0.07)
            let size = icon.size * WrappedMotion.keys(k, [(0, 0.08), (0.5, 1.28), (0.72, 0.88), (0.88, 1.05), (1, 1)]) * (1 + 0.15 * beat)
            let out = 1 - WrappedMotion.keys(k, [(0, 0), (1, 1)])
            let turn = 0.42 * sin(s * 1.1 + Double(i) * 1.3) * min(k, 1) + out * .pi * 3
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [icon.glow.opacity(0.8), icon.glow.opacity(0.4), icon.glow.opacity(0)], center: .center, startRadius: 0, endRadius: size * 1.05))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .opacity(0.5 + 0.5 * beat)
                Image("WrappedIcon-\(icon.name)")
                    .resizable()
                    .frame(width: size * 1.16, height: size * 1.16)
                    .rotation3DEffect(.radians(turn), axis: (0, 1, 0), perspective: 0)
                    .rotationEffect(.radians(icon.tilt + out * (i.isMultiple(of: 2) ? -3 : 3)))
            }
            .position(x: 201 + (icon.x - 201) * go, y: 440 + (icon.y - 440) * go)
        }
    }

    /// Two quick bumps every 1.7 seconds, like a horn.
    private func beat(_ t: Double) -> Double {
        guard t > 0, !story.still else { return 0 }
        let b = t.truncatingRemainder(dividingBy: 1.7) / 1.7
        return sin(min(max(b / 0.16, 0), 1) * .pi) + 0.7 * sin(min(max((b - 0.17) / 0.17, 0), 1) * .pi)
    }

    private var scanLines: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black.opacity(0.82)))
            for y in stride(from: 1.6, to: size.height, by: 4.4) { c.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 2.8)), with: .color(.black)) }
        }
    }
}

// MARK: - Phone

/// An iPhone that slides up over the ride and asks for the line on the cards.
struct WrappedPhone: View {
    @Binding var line: String
    var isTyping: FocusState<Bool>.Binding
    let send: () -> Void

    private static let battery = Color(red: 1, green: 0.23, blue: 0.19)

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("23:59").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text("3")
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 26, height: 13)
                    .background(Self.battery, in: RoundedRectangle(cornerRadius: 4))
                    .overlay(alignment: .trailing) { Capsule().fill(Self.battery).frame(width: 2, height: 5).offset(x: 3) }
            }
            .overlay { Capsule().fill(.black).frame(width: 100, height: 30) }
            .padding(.leading, 36)
            .padding(.trailing, 28)
            .padding(.top, 16)
            .accessibilityHidden(true)

            VStack(spacing: 0) {
                Text("What do you").frame(height: 31.4)
                Text("always say?").frame(height: 31.4)
            }
            .font(.custom("SpecialGothicExpandedOne-Regular", fixedSize: 28))
            .accessibilityHidden(true)   // the text field says it too
            .padding(.top, 40)
            .padding(.bottom, 22)

            HStack(spacing: 10) {
                TextField("", text: $line, prompt: Text(WrappedStory.defaultLine).foregroundStyle(.gray))
                    .font(.custom("SpecialGothicExpandedOne-Regular", fixedSize: 20))
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(.black)
                    .tint(Color(red: 0.09, green: 0.5, blue: 0.9))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .focused(isTyping)
                    .onSubmit(send)
                    .onChange(of: line) { _, new in
                        if new.count > 30 { line = String(new.prefix(30)) }
                    }
                    .accessibilityLabel("What do you always say?")
                Button(action: send) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 46, height: 46)
                        .background(Color(red: 0.09, green: 0.5, blue: 0.9), in: Circle())
                }
                .accessibilityLabel("Send")
            }
            .padding(.leading, 18)
            .padding([.vertical, .trailing], 10)
            .background {
                RoundedRectangle(cornerRadius: 33).fill(.black).offset(y: 5)
                RoundedRectangle(cornerRadius: 33).fill(.white)
                RoundedRectangle(cornerRadius: 33).strokeBorder(.black, lineWidth: 2.5)
            }
            .padding(.horizontal, 16)

            HStack {
                Text("Make it yours")
                Spacer()
                Text("\(line.count) of 30").monospacedDigit()
            }
            .font(.system(size: 15, weight: .semibold))
            .padding(.horizontal, 26)
            .padding(.top, 18)

            Spacer()
        }
        .foregroundStyle(.white)
        .frame(width: 336, height: 754)
        .background {
            Color("CanvasBlue").overlay { Image("PatternBackground").resizable().scaledToFill() }
        }
        .clipShape(RoundedRectangle(cornerRadius: 49))
        .padding(11)
        .background {
            RoundedRectangle(cornerRadius: 60).fill(.black)
            RoundedRectangle(cornerRadius: 60).strokeBorder(Color(red: 0.43, green: 0.45, blue: 0.5), lineWidth: 4)
            RoundedRectangle(cornerRadius: 60).strokeBorder(Color(red: 0.79, green: 0.81, blue: 0.85), lineWidth: 1.5)
        }
        .overlay(alignment: .topLeading) {
            sideButton(height: 54).offset(x: -3, y: 152)
            sideButton(height: 54).offset(x: -3, y: 218)
        }
        .overlay(alignment: .topTrailing) { sideButton(height: 86).offset(x: 3, y: 180) }
        .shadow(color: .black.opacity(0.6), radius: 30, y: -8)
        .shadow(color: Color(red: 0.09, green: 0.5, blue: 0.9).opacity(0.5), radius: 30)
    }

    private func sideButton(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(LinearGradient(colors: [Color(red: 0.6, green: 0.63, blue: 0.68), Color(red: 0.36, green: 0.38, blue: 0.43)], startPoint: .top, endPoint: .bottom))
            .frame(width: 3, height: height)
    }
}

// MARK: - Persona card

/// Laid out on 402 x 715, the same 9:16 shape as the shared picture.
struct WrappedPersonaCard: View {
    static let size = CGSize(width: 402, height: 715)

    let year: YearWrapped
    let line: String
    let clips: [WrappedClip]
    /// nil = standing still
    var time: Double?
    /// Leaves the videos out, so they can play behind the card in the shared video.
    var hasHoles = false

    /// Where the videos go. One or two keep their shape and stay in the middle.
    static func spots(_ count: Int) -> [CGRect] {
        let w = 310.0 / 3, left = 201 - (Double(count) * (w + 10) - 10) / 2
        return (0..<count).map { CGRect(x: left + Double($0) * (w + 10), y: 512, width: w, height: 186) }
    }

    var body: some View {
        let sway = time.map { sin($0 * 1.2) } ?? 0
        ZStack {
            Image(.wrappedRushHour)
                .resizable()
                .scaledToFit()
                .frame(width: 84)
                .position(x: 201, y: 52)
            Image(year.persona.image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 230, maxHeight: 194)
                .shadow(color: glow, radius: 23)
                .rotationEffect(.radians(sway * 0.025))
                .position(x: 201, y: 194.5 + sway * 2)
            Text(year.persona.line)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .position(x: 201, y: 376)
            plate
            WrappedSticker(text: year.persona.rawValue, baseline: 350, size: 40, maxWidth: 340, edge: 11)
            WrappedSticker(text: year.hours, baseline: plateTop - 3, size: 56, maxWidth: 310, edge: 13)
            let spots = Self.spots(clips.count)
            ForEach(clips.indices, id: \.self) { i in
                video(clips[i])
                    .frame(width: spots[i].width, height: spots[i].height)
                    .overlay { RoundedRectangle(cornerRadius: 16).stroke(.white, lineWidth: 4) }
                    .position(x: spots[i].midX, y: spots[i].midY)
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }

    @ViewBuilder private func video(_ clip: WrappedClip) -> some View {
        if hasHoles {
            RoundedRectangle(cornerRadius: 16).fill(.black).blendMode(.destinationOut)
        } else {
            // the picture is there until the video starts, and stays when nothing should move
            Color.clear
                .overlay { Image(decorative: clip.pictures[4], scale: 1).resizable().scaledToFill() }
                .overlay { if time != nil { WrappedLoopingVideo(url: clip.url, angle: clip.angle) } }
                .clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private var plateTop: CGFloat { clips.isEmpty ? 510 : 446 }
    private var glow: Color {
        let c = year.persona.colours[0]
        return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
    }

    private var plate: some View {
        Text(line.uppercased())
            .font(.custom("SpecialGothicExpandedOne-Regular", fixedSize: 19))
            .lineLimit(1)
            .minimumScaleFactor(0.3)
            .foregroundStyle(.white)
            .frame(width: 304)
            .frame(width: 336, height: 50)
            .background {
                LinearGradient(stops: [.init(color: Color(red: 0.85, green: 0.016, blue: 0.016), location: 0), .init(color: Color(red: 0.91, green: 0.576, blue: 0.047), location: 0.52),
                                       .init(color: Color(red: 0.094, green: 0.659, blue: 0.165), location: 1)], startPoint: .leading, endPoint: .trailing)
                Canvas { c, size in
                    for y in stride(from: 2.0, to: size.height, by: 4) {
                        for x in stride(from: 2.0, to: size.width, by: 4) { c.fill(Path(ellipseIn: CGRect(x: x - 0.95, y: y - 0.95, width: 1.9, height: 1.9)), with: .color(.black.opacity(0.18))) }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).stroke(.white, lineWidth: 5) }
            .position(x: 201, y: plateTop + 25)
    }
}

/// Its own view, so the letters aren't drawn again on every frame of the card.
private struct WrappedSticker: View {
    let text: String
    let baseline: CGFloat
    let size: CGFloat
    let maxWidth: CGFloat
    let edge: CGFloat

    var body: some View {
        Image(uiImage: RideText.sticker(text, size: size, maxWidth: maxWidth, edge: edge))
            .position(x: 201, y: baseline - RideText.brand(size).capHeight / 2)
    }
}

/// A video, over and over, without sound. Fills the space it gets.
struct WrappedLoopingVideo: UIViewRepresentable {
    let url: URL
    /// For the older videos that were saved sideways.
    var angle: CGFloat = 0

    final class PlayerView: UIView {
        let player = AVQueuePlayer()
        private let video: AVPlayerLayer
        private let looper: AVPlayerLooper
        private let isTurned: Bool

        init(url: URL, angle: CGFloat) {
            video = AVPlayerLayer(player: player)
            looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
            isTurned = angle != 0
            super.init(frame: .zero)
            player.isMuted = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            video.videoGravity = .resizeAspectFill
            video.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            layer.addSublayer(video)
            clipsToBounds = true
            // iOS pauses videos when you leave the app and doesn't start them again
            NotificationCenter.default.addObserver(self, selector: #selector(play), name: UIApplication.didBecomeActiveNotification, object: nil)
            play()
        }

        required init?(coder: NSCoder) { fatalError("not used from a storyboard") }

        @objc private func play() { player.play() }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.bounds.size = isTurned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
            video.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
    }

    func makeUIView(context: Context) -> PlayerView { PlayerView(url: url, angle: angle) }
    func updateUIView(_ view: PlayerView, context: Context) {}
    static func dismantleUIView(_ view: PlayerView, coordinator: ()) { view.player.pause() }
}
