import AVFoundation
import Foundation
import Observation

@Observable
@MainActor
final class AudioSessionController: NSObject {
    private(set) var isPlaying = false
    var onPlaybackFinished: (() -> Void)?

    private var player: AVAudioPlayer?

    func play(url: URL, label: String) {
        if isPlaying { stop() }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)
            DebugLog.shared.log("AudioSession: active → playing \(label)")

            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            p.play()
            player = p
            isPlaying = true
        } catch {
            DebugLog.shared.log("AudioSession: play failed — \(error.localizedDescription)")
            deactivate()
        }
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        deactivate()
        DebugLog.shared.log("AudioSession: stopped")
    }

    private func deactivate() {
        do {
            try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            DebugLog.shared.log("AudioSession: deactivated → restoring others")
        } catch {
            DebugLog.shared.log("AudioSession: deactivate error — \(error.localizedDescription)")
        }
    }
}

extension AudioSessionController: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.player = nil
            self.isPlaying = false
            DebugLog.shared.log("AudioSession: finished (ok=\(flag))")
            self.deactivate()
            self.onPlaybackFinished?()
        }
    }

    nonisolated func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: (any Error)?) {
        let msg = error?.localizedDescription ?? "unknown decode error"
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.player = nil
            self.isPlaying = false
            DebugLog.shared.log("AudioSession: decode error — \(msg)")
            self.deactivate()
            self.onPlaybackFinished?()
        }
    }
}
