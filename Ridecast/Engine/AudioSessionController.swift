import AVFoundation
import Foundation
import Observation

@Observable
@MainActor
final class AudioSessionController {
    private(set) var isPlaying = false
    var onPlaybackFinished: (() -> Void)?

    /// Makeup gain applied to narration so it sits clearly above ducked music.
    /// TTS speech has headroom, so a few dB is audible without clipping.
    private let boostDB: Float = 8.0

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let eq = AVAudioUnitEQ(numberOfBands: 0)
    private var connectedFormat: AVAudioFormat?

    init() {
        eq.globalGain = boostDB
        engine.attach(playerNode)
        engine.attach(eq)
    }

    func play(url: URL, label: String) {
        if isPlaying { stop() }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try session.setActive(true)

            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat

            // (Re)wire the graph for this file's format.
            if connectedFormat != format {
                engine.connect(playerNode, to: eq, format: format)
                engine.connect(eq, to: engine.mainMixerNode, format: format)
                connectedFormat = format
            }

            if !engine.isRunning {
                engine.prepare()
                try engine.start()
            }

            DebugLog.shared.log("AudioSession: active → playing \(label) (+\(Int(boostDB))dB)")
            isPlaying = true

            // .dataPlayedBack fires only after the audio has actually played OUT the
            // output — not when it's merely been read into the render pipeline. Without
            // this, the engine stops a beat early and clips the tail off every clip.
            playerNode.scheduleFile(file, at: nil, completionCallbackType: .dataPlayedBack) { [weak self] _ in
                Task { @MainActor in self?.handleFinished() }
            }
            playerNode.play()
        } catch {
            DebugLog.shared.log("AudioSession: play failed — \(error.localizedDescription)")
            isPlaying = false
            deactivate()
        }
    }

    func stop() {
        guard isPlaying else { return }
        playerNode.stop()
        engine.stop()
        isPlaying = false
        deactivate()
        DebugLog.shared.log("AudioSession: stopped")
    }

    private func handleFinished() {
        guard isPlaying else { return }
        playerNode.stop()
        engine.stop()
        isPlaying = false
        DebugLog.shared.log("AudioSession: finished")
        deactivate()
        onPlaybackFinished?()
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
