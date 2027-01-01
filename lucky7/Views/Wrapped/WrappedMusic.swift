// Views/Wrapped/WrappedMusic.swift

import AVFoundation

/// The song. When the countdown starts it jumps ahead, so the drop lands exactly on GO.
final class WrappedMusic {
    private static let drop = 19.2

    /// Two players, the second one already waiting at its spot. Jumping inside one player stalls the ride for a moment.
    private let opening, countdown: AVAudioPlayer
    private let countdownStart: TimeInterval
    private var current: AVAudioPlayer
    private var volume: Float = 0.8

    var isOn = true {
        didSet { fade() }
    }

    init(secondsFromReadyToGo: TimeInterval) throws {
        let url = try RideRenderer.file("wrapped_song", "mp3")
        opening = try AVAudioPlayer(contentsOf: url)
        countdown = try AVAudioPlayer(contentsOf: url)
        countdownStart = Self.drop - secondsFromReadyToGo
        current = opening
        for p in [opening, countdown] {
            p.numberOfLoops = -1
            p.volume = 0
        }
        // .playback, so it also plays with the ring switch on silent. There's a sound button on every screen.
        try AVAudioSession.sharedInstance().setCategory(.playback)
        try AVAudioSession.sharedInstance().setActive(true)
        opening.prepareToPlay()
        cue()
    }

    func playOpening() { play(opening, from: 0) }
    func playCountdown() { play(countdown, from: countdownStart) }

    func setSoft(_ soft: Bool) {
        volume = soft ? 0.3 : 0.8
        fade()
    }

    func pause() { current.pause() }
    func resume() { current.play() }

    func stop() throws {
        opening.stop()
        countdown.stop()
        try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func play(_ player: AVAudioPlayer, from start: TimeInterval) {
        let old = current
        current = player
        if old !== player { old.setVolume(0, fadeDuration: 0.3) }
        if abs(player.currentTime - start) > 0.01 { player.currentTime = start }
        player.play()
        fade()
        if old !== player {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [self] in
                guard current !== old else { return }
                old.pause()
                if old === countdown { cue() }
            }
        }
    }

    private func cue() {
        countdown.currentTime = countdownStart
        countdown.prepareToPlay()
    }

    private func fade() { current.setVolume(isOn ? volume : 0, fadeDuration: 0.25) }
}
