// Views/Wrapped/WrappedStory.swift
// Runs the story: which scene is on, what the ride shows, the titles, the music and the controls.

import AVFoundation
import Combine
import SwiftUI

enum WrappedScene: Equatable {
    case logo, intro, start, ready, countdown, hours, sessions, train, longest, red, green, phone, newYear, persona, year, share

    /// Name in wrapped_track.json. nil for scenes without the ride.
    var segment: String? {
        switch self {
        case .intro: "intro"
        case .start: "start"
        case .ready: "ready"
        case .countdown: "count"
        case .hours: "hours"
        case .sessions: "sessions"
        case .train: "train"
        case .longest: "longest"
        case .red: "red"
        case .green: "green"
        case .phone: "phone"
        case .newYear: "y2027"
        case .logo, .persona, .year, .share: nil
        }
    }

    /// Stays until the person does something.
    var waits: Bool { [.start, .phone, .persona, .year, .share].contains(self) }
}

final class WrappedStory: ObservableObject {
    static let defaultLine = "one more prompt.."
    private static let logoSeconds = 5.2

    private struct Words {
        let texture: MTLTexture
        let rect: CGRect
        let delay: Double
        /// The first intro title makes room for the second one.
        let leavesEarly: Bool
    }

    let year: YearWrapped
    @Published private(set) var scene: WrappedScene = .logo
    @Published private(set) var media: WrappedMedia?
    @Published private(set) var isLoaded = false
    @Published private(set) var problem: String?
    @Published private(set) var yearVideo: Video = .making
    @Published var line = defaultLine
    @Published var soundOn = true {
        didSet { music?.isOn = soundOn }
    }

    enum Pause { case background, call, sheet }

    enum Video: Equatable {
        case making, ready(URL), failed
    }

    /// Seconds since this scene started. Not published, it changes on every frame.
    private(set) var sceneTime = 0.0
    private(set) var clock = 0.0
    private(set) var renderer: RideRenderer?

    /// One still picture per scene, tap to continue. For Reduce Motion, and for VoiceOver so nothing moves on while it's reading.
    let still: Bool
    /// Set by the screen, so the titles above the cards line up with them.
    var layout = WrappedLayout(size: RideRenderer.canvas, safeTop: 62, safeBottom: 34) {
        didSet { words = makeWords(scene, maxWidth: layout.titleWidth) }
    }

    private var scenes: [WrappedScene]
    private let player = AVPlayer()
    private let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ])
    private var music: WrappedMusic?
    private var videoTexture: MTLTexture?
    private var frame = 0
    private var seeks = 0            // seeks still under way
    private var sinceCut = 9.0
    private var scrim: Float = 0
    private var last: CFTimeInterval = 0
    private var holdStart: CFTimeInterval?
    private var wasHeld = false
    private var pauses: Set<Pause> = []
    private var words: [Words] = []
    private var ghosts: [RidePicture.Title] = []
    private var ghostStart: CFTimeInterval = 0
    private var shownTitles: [RidePicture.Title] = []
    private var slices: [URL] = []
    private var bakedLine: String?
    private var longestLine: String?
    private var timesAway = 0
    private var yearTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init(year: YearWrapped, still: Bool) {
        self.year = year
        self.still = still
        scenes = [.logo, .intro, .start, .ready, .countdown, .hours, .sessions, .train, .longest]
        if year.comebacks > 0 { scenes += [.red, .green] }
        scenes += [.phone, .newYear, .persona, .year, .share]
    }

    // MARK: - Start and stop

    func load() async {
        WrappedYearVideo.cleanUp()   // in case the app was killed last time
        do {
            let renderer = try await Task.detached { try RideRenderer() }.value
            guard !Task.isCancelled else { return }   // closed while loading, don't start the song
            let item = AVPlayerItem(url: try RideRenderer.file("wrapped_ride", "mp4"))
            item.add(output)
            player.replaceCurrentItem(with: item)
            player.actionAtItemEnd = .pause
            player.automaticallyWaitsToMinimizeStalling = false
            let track = renderer.track
            let music = try WrappedMusic(secondsFromReadyToGo: Double(252 - track.segments["ready"]![0]) / Double(track.fps))
            music.isOn = soundOn
            self.music = music
            self.renderer = renderer
            observeInterruptions()
            isLoaded = true
            enter(.logo, flowing: false)
            let media = await WrappedMedia.load(year, renderer: renderer)
            guard !Task.isCancelled else { return }
            self.media = media
            if media.clips.isEmpty { scenes.removeAll { $0 == .year } }   // no videos, no timelapse
            longestLine = await WrappedLongestLine.make(from: media.longest)
        } catch {
            print("WrappedStory: \(error)")
            problem = "Your Wrapped couldn't open. Close it and try again."
        }
    }

    func close() {
        isLoaded = false   // no more ticks, the next scene would look for the video that's gone
        ScreenWakeLock.release()
        yearTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        observers.forEach(NotificationCenter.default.removeObserver)
        do { try music?.stop() } catch { print("WrappedStory: audio session: \(error)") }
        WrappedYearVideo.cleanUp()
    }

    /// Stands still as long as there is at least one reason to.
    func setPaused(_ paused: Bool, for reason: Pause) {
        if reason == .background, paused { timesAway += 1 }
        let was = pauses.isEmpty
        if paused { pauses.insert(reason) } else { pauses.remove(reason) }
        // iOS doesn't always say when a call is over. Being back in the app is enough.
        if reason == .background, !paused { pauses.remove(.call) }
        guard pauses.isEmpty != was else { return }
        holdStart = nil
        last = CACurrentMediaTime()
        if pauses.isEmpty {
            music?.resume()
        } else {
            player.pause()
            music?.pause()
        }
    }

    private func observeInterruptions() {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
                MainActor.assumeIsolated { self?.setPaused(began, for: .call) }
            },
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
                // Headphones came out: don't suddenly play out loud.
                let unplugged = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                MainActor.assumeIsolated { if unplugged { self?.soundOn = false } }
            }
        ]
    }

    // MARK: - Controls

    /// The ride needs the person's videos from the first billboard on.
    var canStart: Bool { media != nil }

    func next() { go(1, flowing: scene == .start) }
    func back() { go(-1, flowing: false) }

    func press() { holdStart = CACurrentMediaTime() }

    /// Returns true when it was a tap and not a hold.
    func release() -> Bool {
        guard let start = holdStart else { return false }
        holdStart = nil
        return CACurrentMediaTime() - start < 0.23
    }

    private var isHeld: Bool {
        guard let holdStart, !scene.waits else { return false }
        return CACurrentMediaTime() - holdStart > 0.23
    }

    private func go(_ step: Int, flowing: Bool) {
        let i = scenes.firstIndex(of: scene)! + step
        guard scenes.indices.contains(i), scene != .start || step < 0 || canStart else { return }
        enter(scenes[i], flowing: flowing)
    }

    private func enter(_ new: WrappedScene, flowing: Bool) {
        let old = scene
        scene = new
        sceneTime = 0
        // nobody touches the screen during the ride, so it would dim and lock
        ScreenWakeLock.setActive(!new.waits)
        if let track = renderer?.track, let name = new.segment {
            let f = track.segments[name]!
            let stops = new == .intro || new == .start ? track.segments["start"]![1] : new == .phone ? f[1] : nil
            // stop in the middle of the last frame, so it stays on screen
            player.currentItem!.forwardPlaybackEndTime = stops.map(time) ?? .invalid
            if still {
                seek(new.waits ? f[1] : f[0] + Int(Double(f[1] - f[0]) * (new == .intro ? 0.95 : 0.6)))
            } else if !(flowing && frame + 1 >= f[0] && frame <= f[1]) {
                seek(f[0])
            }
        } else {
            player.pause()
            sinceCut = 0
        }

        // Tapped ahead: the old title is gone before the new one comes.
        ghosts = flowing || still ? [] : shownTitles.filter { $0.alpha > 0.05 }
        ghostStart = CACurrentMediaTime()
        words = makeWords(new, maxWidth: layout.titleWidth)
        shownTitles = []

        if new == .logo { music?.playOpening() }
        if new == .ready, old != .ready { music?.playCountdown() }
        music?.setSoft(new == .red || new == .phone)
        if new == .phone { cutSlices() }
        if new == .newYear, old == .phone {
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { line = Self.defaultLine }
            makeYearVideo()
        }
    }

    /// Middle of the frame, so rounding can never land on the one before it.
    private func time(_ frame: Int) -> CMTime { CMTime(value: CMTimeValue(frame * 2 + 1), timescale: CMTimeScale(renderer!.track.fps * 2)) }

    private func seek(_ target: Int) {
        player.pause()
        frame = target
        seeks += 1
        sinceCut = 0
        player.seek(to: time(target), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { self?.seeks -= 1 }
        }
    }

    // MARK: - Every screen refresh

    /// What to draw now. nil while there's nothing to show yet.
    func tick() -> (RidePicture, MTLTexture?, RideContent?)? {
        guard let renderer, isLoaded else { return nil }
        let now = CACurrentMediaTime(), dt = min(0.05, now - last)
        last = now
        if isHeld != wasHeld {
            wasHeld = isHeld
            // the song waits too, or the drop would miss GO
            if isHeld { music?.pause() } else if pauses.isEmpty { music?.resume() }
        }
        if pauses.isEmpty {
            clock += dt
            if let name = scene.segment {
                advanceRide(renderer.track.segments[name]!, dt)
            } else if !isHeld {
                sceneTime += dt
                sinceCut += dt
                if scene == .logo, !still, sceneTime >= Self.logoSeconds { next() }
            }
        }
        let onRide = scene.segment != nil
        if onRide, videoTexture == nil { return nil }
        let wanted: Float = [.intro, .start, .train, .longest].contains(scene) ? 1 : [.hours, .sessions].contains(scene) ? 0.15 : 0
        scrim += (wanted - scrim) * (still ? 1 : 0.12)
        shownTitles = titlesNow()
        var picture = RidePicture(background: background, time: still ? 3 : clock, scrim: onRide ? scrim : 0, titles: shownTitles + ghostsNow(now))
        picture.dim = (still ? 1 : smooth(sinceCut / 0.22)) * (scene == .intro ? 0.95 : scene == .phone ? 0.92 : 1)
        return (picture, videoTexture, media?.content)
    }

    private func advanceRide(_ f: [Int], _ dt: Double) {
        let isPlaying = player.rate > 0, host = CACurrentMediaTime()
        if seeks == 0 {
            let t = output.itemTime(forHostTime: host)
            var shown = CMTime.zero
            if output.hasNewPixelBuffer(forItemTime: t), let buffer = output.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: &shown) {
                videoTexture = renderer!.texture(buffer)
                frame = Int(shown.seconds * Double(renderer!.track.fps) + 0.01)
            }
            sinceCut += dt
        }
        guard !still else {
            sceneTime += dt
            return
        }
        if isHeld {
            if isPlaying { player.pause() }
            return
        }
        sceneTime += dt
        guard seeks == 0 else { return }
        if !scene.waits, frame >= f[1] {
            go(1, flowing: true)
        } else if !isPlaying, frame < f[1] {
            player.play()
        }
    }

    private var background: RidePicture.Background {
        let blue = SIMD3<Float>(0.09, 0.5, 0.95), deep = SIMD3<Float>(0.04, 0.2, 0.7), t = still ? 3 : sceneTime
        switch scene {
        case .logo:
            let s = t - 0.5
            let strength = s < 0 ? 0.12 * smooth(t * 3) : Float(WrappedMotion.keys(s / 1.2, [(0, 0.2), (0.3, 1.35), (1, 0.85)]))
            return .dots(colours: [SIMD3(0.1, 0.5, 1), SIMD3(0.04, 0.24, 0.95), SIMD3(0.17, 0.62, 1)], middle: CGPoint(x: 201, y: 440), strength: strength, navy: 1)
        case .persona:
            return .dots(colours: year.persona.colours, middle: CGPoint(x: 201, y: 290), strength: 0.95, navy: 0)
        case .year, .share:
            return .dots(colours: [blue, deep, blue], middle: CGPoint(x: 201, y: 420), strength: 0.3, navy: 0)
        case .phone:
            return .ride(frame: frame, lift: still ? 0.4 : 0.4 * smooth((t - 0.8) / 0.8), bloom: 0.85)
        case .newYear:
            return .ride(frame: frame, lift: still ? 0 : 0.4 * (1 - smooth(t / 0.8)), bloom: 0.42)
        case .countdown:
            return .ride(frame: frame, lift: 0, bloom: 0.35)
        default:
            return .ride(frame: frame, lift: 0, bloom: 0.85)
        }
    }

    // MARK: - Progress bar

    /// Ready and the countdown share one step.
    private var steps: [[WrappedScene]] {
        scenes.reduce(into: []) { steps, s in
            if s == .countdown { steps[steps.count - 1].append(s) } else { steps.append([s]) }
        }
    }

    /// How full every step is, 0 to 1.
    var progress: [Double] {
        let steps = steps, now = steps.firstIndex { $0.contains(scene) }!
        return steps.indices.map { i in
            guard i == now else { return i < now ? 1 : 0 }
            var part = 1.0
            if !scene.waits, !still {
                if let name = scene.segment, let f = renderer?.track.segments[name] {
                    part = Double(frame - f[0]) / Double(f[1] - f[0])
                } else {
                    part = sceneTime / Self.logoSeconds
                }
            }
            return (Double(steps[i].firstIndex(of: scene)!) + min(max(part, 0), 1)) / Double(steps[i].count)
        }
    }

    // MARK: - Titles

    private struct Line {
        let lines: [String]
        let top, size: CGFloat
        var delay = 0.0
        var brand = true
        var leavesEarly = false
    }

    private func text(_ scene: WrappedScene) -> [Line] {
        switch scene {
        case .intro:
            [Line(lines: ["2026 was a long ride"], top: 260, size: 34, leavesEarly: true),
             Line(lines: ["You locked in", "and kept going"], top: 260, size: 34, delay: 2.9)]
        case .start:
            [Line(lines: ["Let's see how", "far you've come"], top: 260, size: 34)]
        case .hours:
            [Line(lines: ["In 2026,", "you spent"], top: 290, size: 30, delay: 0.1)]
        case .sessions:
            [Line(lines: year.sessions.count == 1 ? ["And you", "showed up"] : ["And you kept", "showing up"], top: 290, size: 30, delay: 0.3)]
        case .train:
            [Line(lines: ["\(year.favouriteDay) was your day"], top: 187, size: 25, delay: 1.5)]
        case .longest:
            [Line(lines: ["Your longest road:", TimeFormatter.shortDuration(year.longestSession.focusDuration())], top: 213, size: 26, delay: 0.95),
             Line(lines: longestStory, top: 608, size: 18, delay: 1.4, brand: false)]
        case .red:
            [Line(lines: [year.comebacks == 1 ? "You took a break" : "You took breaks"], top: 516, size: 36, delay: 0.9)]
        case .green:
            [Line(lines: ["And you", "came back"] + (year.comebacks == 1 ? [] : ["\(year.comebacks) times"]), top: 456, size: 36, delay: 0.6)]
        case .newYear:
            [Line(lines: ["New year, full tank"], top: 338, size: 26, delay: 1.9),
             Line(lines: ["Keep going"], top: 374, size: 26, delay: 2.9)]
        case .year:
            [Line(lines: ["And this was your year"], top: layout.canvasY(layout.titleTop), size: 22)]
        case .share:
            [Line(lines: ["Take your ride with you"], top: layout.canvasY(layout.titleTop + 10), size: 22)]
        case .logo, .ready, .countdown, .phone, .persona:
            []
        }
    }

    private var longestStory: [String] {
        let s = year.longestSession
        func wrap(_ text: String, _ maxLines: Int) -> [String] {
            WrapTextLayout.lines(for: text, font: .systemFont(ofSize: 18, weight: .semibold), maxWidth: 346, maxLines: maxLines, truncatesOverflow: true).lines
        }
        if let longestLine { return wrap(longestLine, 3) }
        let date = s.startTime.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB")).day().month(.wide))
        return wrap(s.title, 2) + ["\(date), \(TimeFormatter.shortDuration(s.focusDuration())) of showing up"]
    }

    /// `maxWidth` is smaller on a narrow iPad window, where the sides of the ride are cut off.
    private func makeWords(_ scene: WrappedScene, maxWidth: CGFloat) -> [Words] {
        guard let renderer else { return [] }
        return text(scene).filter { !(still && $0.leavesEarly) }.map { l in
            let t = RideText.title(l.lines, top: l.top, size: l.size, maxWidth: maxWidth, brandFont: l.brand)
            return Words(texture: renderer.texture([t.picture], array: false), rect: t.rect, delay: l.delay, leavesEarly: l.leavesEarly)
        }
    }

    private func titlesNow() -> [RidePicture.Title] {
        guard !still else { return words.map { .init(texture: $0.texture, rect: $0.rect, alpha: 1) } }
        // Text drifts up and fades just before the scene ends.
        var stay = 1.0
        if !scene.waits, let name = scene.segment {
            let end = scene == .longest ? 874 : renderer!.track.segments[name]![1] - 2
            stay = Double(smooth(Double(end - frame) / 24 / 0.42))
        }
        let wait = ghosts.isEmpty ? 0 : 0.2
        return words.map { w in
            let k = WrappedMotion.pop((sceneTime - w.delay - wait) / 0.6)
            var alpha = min(max(k, 0), 1) * stay, scale = (0.94 + 0.06 * k) * (1 - 0.04 * (1 - stay)), dy = 22 * (1 - k) - 22 * (1 - stay)
            if w.leavesEarly {
                let out = pow(min(max((sceneTime - 2.5) / 0.35, 0), 1), 2)
                alpha *= 1 - out
                dy -= 18 * out
            }
            if w.delay + wait > sceneTime { alpha = 0 }
            if alpha <= 0 { scale = 1 }
            let r = w.rect
            return .init(texture: w.texture, rect: CGRect(x: r.midX - r.width * scale / 2, y: r.midY + dy - r.height * scale / 2, width: r.width * scale, height: r.height * scale), alpha: Float(alpha))
        }
    }

    private func ghostsNow(_ now: CFTimeInterval) -> [RidePicture.Title] {
        let left = 1 - (now - ghostStart) / 0.16
        guard left > 0 else { return [] }
        return ghosts.map { .init(texture: $0.texture, rect: $0.rect.offsetBy(dx: 0, dy: -22 * (1 - left)), alpha: $0.alpha * Float(left)) }
    }

    private func smooth(_ x: Double) -> Float { let k = Float(min(max(x, 0), 1)); return k * k * (3 - 2 * k) }

    /// What VoiceOver reads for each scene.
    var spoken: String {
        switch scene {
        case .logo: "2026 Wrapped"
        case .ready: "Fuel 100%"
        case .countdown: "3, 2, 1, go"
        case .hours: "In 2026, you spent \(TimeFormatter.longDuration(year.focusSeconds)) focusing"
        case .sessions: year.sessions.count == 1 ? "And you showed up once, and it counts" : "And you kept showing up \(year.sessions.count) times this year"
        case .newYear: "2027. New year, full tank. Keep going"
        case .phone: "What do you always say?"
        case .persona: "\(year.persona.rawValue). \(year.persona.line). \(year.hours). \(line)"
        default: text(scene).flatMap(\.lines).joined(separator: " ")
        }
    }

    // MARK: - Year timelapse

    /// iOS stops making a video when you leave the app, so it starts over when you're back.
    func makeVideo<Result>(_ make: () async throws -> Result) async throws -> Result {
        while true {
            let before = timesAway
            do {
                return try await make()
            } catch where timesAway != before {
                while pauses.contains(.background) { try await Task.sleep(for: .seconds(0.2)) }
            }
        }
    }

    /// Starts on the phone scene, where the ride stands still, so making videos can't slow it down.
    private func cutSlices() {
        guard yearTask == nil, let clips = media?.clips, !clips.isEmpty else { return }
        yearTask = Task {
            do {
                slices = try await makeVideo { try await WrappedYearVideo.slices(from: clips) }
            } catch {
                print("WrappedStory: year timelapse: \(error)")
                yearVideo = .failed
            }
        }
    }

    /// Their line is written on the video, so it's put together again when they change it.
    private func makeYearVideo() {
        guard bakedLine != line, let cutting = yearTask else { return }
        bakedLine = line
        if case .ready(let old) = yearVideo { try? FileManager.default.removeItem(at: old) }
        yearVideo = .making
        yearTask = Task { [line] in
            await cutting.value
            guard !Task.isCancelled else { return }
            guard !slices.isEmpty else {
                yearVideo = .failed
                return
            }
            do {
                yearVideo = .ready(try await makeVideo { try await WrappedYearVideo.stitch(slices, hours: year.hours, line: line) })
            } catch {
                print("WrappedStory: year timelapse: \(error)")
                yearVideo = .failed
            }
        }
    }

    // MARK: - Still cards

    struct StillCard: Identifiable {
        let id: String
        let picture: UIImage
    }

    /// The same scenes as pictures of 1080 x 1920, with the logo on top.
    func stillCards() async throws -> [StillCard] {
        guard let renderer, let content = media?.content else { return [] }
        // seconds into the scene and where the picture starts on the canvas, same as the prototype
        var cards: [(scene: WrappedScene, label: String, seconds: Double, top: Double)] = [(.hours, "Your hours", 3.1, 130), (.sessions, "Your sessions", 3.1, 130),
                                                                                            (.train, "Your day", 2.6, 76), (.longest, "Your longest road", 4, 92)]
        if year.comebacks > 0 { cards.append((.green, "Your comebacks", 4.2, 112)) }
        cards.append((.newYear, "2027", 5.4, 96))

        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: try RideRenderer.file("wrapped_ride", "mp4")))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        var made: [StillCard] = []
        for card in cards {
            let f = renderer.track.segments[card.scene.segment!]![0] + Int(card.seconds * 24)
            let video = renderer.texture([try await generator.image(at: time(f)).image], array: false)
            var picture = RidePicture(background: .ride(frame: f, lift: 0, bloom: card.scene == .newYear ? 0.42 : 0.85), time: card.seconds + 3)
            picture.scrim = [.train, .longest].contains(card.scene) ? 1 : [.hours, .sessions].contains(card.scene) ? 0.15 : 0
            picture.titles = makeWords(card.scene, maxWidth: 374).map { .init(texture: $0.texture, rect: $0.rect, alpha: 1) }
            let image = renderer.still(picture, video: video, content: content, top: card.top)
            made.append(StillCard(id: card.label, picture: Self.withLogo(image)))
        }
        return made
    }

    /// The light burst behind the persona card.
    func personaBackground() -> CGImage? {
        let picture = RidePicture(background: .dots(colours: year.persona.colours, middle: CGPoint(x: 201, y: 290), strength: 0.95, navy: 0), time: 3.1)
        return renderer?.still(picture, video: nil, content: nil, top: 86)
    }

    private static func withLogo(_ image: CGImage) -> UIImage {
        let size = CGSize(width: 1080, height: 1920), k: CGFloat = 1080 / 402, logo = UIImage(resource: .wrappedRushHour)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            logo.draw(in: CGRect(x: 159 * k, y: 28 * k, width: 84 * k, height: 84 * k * logo.size.height / logo.size.width))
        }
    }
}

/// Where things go on this screen. The ride fills it, so on a wider screen the top and bottom of the canvas are cut off.
struct WrappedLayout {
    let size: CGSize
    let safeTop, safeBottom: CGFloat

    var scale: CGFloat { max(size.width / RideRenderer.canvas.width, size.height / RideRenderer.canvas.height) }
    func screenY(_ canvasY: CGFloat) -> CGFloat { size.height / 2 + (canvasY - RideRenderer.canvas.height / 2) * scale }
    func canvasY(_ screenY: CGFloat) -> CGFloat { RideRenderer.canvas.height / 2 + (screenY - size.height / 2) / scale }

    var titleWidth: CGFloat { size.width / scale - 28 }

    var barBottom: CGFloat { safeTop + 47 }
    /// Titles that belong to a card, right under the buttons.
    var titleTop: CGFloat { barBottom + 12 }
    var cardTop: CGFloat { titleTop + 38 }
}

/// The prototype's animation curves.
enum WrappedMotion {
    /// Goes through the given points in time: fast into the first one, soft in and out of the others.
    static func keys(_ k: Double, _ points: [(at: Double, value: Double)]) -> Double {
        for i in 1..<points.count where k <= points[i].at {
            let a = points[i - 1], b = points[i]
            var u = min(max((k - a.at) / (b.at - a.at), 0), 1)
            u = i == 1 ? 1 - pow(1 - u, 3) : u * u * (3 - 2 * u)
            return a.value + (b.value - a.value) * u
        }
        return points.last!.value
    }

    /// Comes in a little too far and settles back.
    static func pop(_ k: Double) -> Double {
        UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.2, y: 1.3), endControlPoint: UnitPoint(x: 0.4, y: 1)).value(at: min(max(k, 0), 1))
    }
}
