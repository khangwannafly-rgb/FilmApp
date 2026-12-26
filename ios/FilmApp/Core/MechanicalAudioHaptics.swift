import AVFoundation
import CoreHaptics
import Foundation
import UIKit

// =============================================================================
// Original Procedural Mechanical Audio & CoreHaptics Engine
// Complies with Hard Rule #5: 100% original mathematically synthesized PCM audio
// (zero copyrighted brand audio files, zero third-party sound licenses needed).
// =============================================================================

public enum MechanicalSoundType: String, CaseIterable {
    case apertureClick
    case shutterDialDetent
    case isoDialDetent
    case windLeverRatchet
    case slrMirrorShutter
    case pnsLeafShutter
    case pnsMotorAdvance
    case rewindCrankTick
    case backLatchOpen
    case backLatchClose
    case selfTimerBeep
    case flashChargeWhine
    case lensCapToggle
    case focusSnapTick
    case lensReleaseClick
    case lensTwistMount
    case filterThreadScrew
    case horizonLevelSnap
}

public final class MechanicalAudioHaptics {
    public static let shared = MechanicalAudioHaptics()

    private let audioQueue = DispatchQueue(label: "com.khang.filmapp.audio.engine", qos: .userInteractive)
    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var buffers: [MechanicalSoundType: AVAudioPCMBuffer] = [:]
    private var hapticEngine: CHHapticEngine?
    private var isAudioReady = false
    private let sampleRate: Double = 44100.0

    public var isSoundEnabled: Bool = true
    public var isHapticsEnabled: Bool = true

    private init() {
        setupHaptics()
        // Synthesize procedural PCM audio buffers off the main thread for instant cold start
        audioQueue.async { [weak self] in
            self?.setupAudioOnQueue()
        }
    }

    private func setupHaptics() {
        guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
        do {
            let engine = try CHHapticEngine()
            engine.resetHandler = { [weak self] in
                try? self?.hapticEngine?.start()
            }
            try engine.start()
            self.hapticEngine = engine
        } catch {
            AppLogger.shared.warn("Haptics", "CoreHaptics unavailable: \(error.localizedDescription)")
        }
    }

    private func setupAudioOnQueue() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, options: [.mixWithOthers])
            try session.setActive(true)
        } catch {
            AppLogger.shared.warn("Audio", "AVAudioSession setup warning: \(error.localizedDescription)")
        }

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        audioEngine.attach(playerNode)
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: format)

        for sound in MechanicalSoundType.allCases {
            buffers[sound] = synthesizeBuffer(for: sound, format: format)
        }

        do {
            try audioEngine.start()
            isAudioReady = true
        } catch {
            AppLogger.shared.warn("Audio", "AVAudioEngine start warning: \(error.localizedDescription)")
        }
    }

    public func play(_ sound: MechanicalSoundType) {
        if isHapticsEnabled {
            triggerHaptic(for: sound)
        }
        guard isSoundEnabled else { return }
        audioQueue.async { [weak self] in
            guard let self = self, self.isAudioReady, let buffer = self.buffers[sound] else { return }
            if !self.audioEngine.isRunning {
                try? self.audioEngine.start()
            }
            self.playerNode.scheduleBuffer(buffer, at: nil, options: [], completionHandler: nil)
            if !self.playerNode.isPlaying {
                self.playerNode.play()
            }
        }
    }

    // MARK: - Custom CoreHaptics Patterns

    private func triggerHaptic(for sound: MechanicalSoundType) {
        guard let engine = hapticEngine else {
            let style: UIImpactFeedbackGenerator.FeedbackStyle = (sound == .slrMirrorShutter) ? .heavy : .light
            DispatchQueue.main.async {
                UIImpactFeedbackGenerator(style: style).impactOccurred()
            }
            return
        }

        var events: [CHHapticEvent] = []
        switch sound {
        case .apertureClick:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.45),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.85)
            ], relativeTime: 0))
        case .shutterDialDetent, .isoDialDetent:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.60),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90)
            ], relativeTime: 0))
        case .windLeverRatchet:
            for i in 0..<4 {
                events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                    CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.35 + Float(i) * 0.12),
                    CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.75)
                ], relativeTime: Double(i) * 0.04))
            }
        case .slrMirrorShutter:
            // Two-stage mirror slap + curtain close thump
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 1.0),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.65)
            ], relativeTime: 0.0))
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.72),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.45)
            ], relativeTime: 0.055))
        case .pnsLeafShutter:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.95)
            ], relativeTime: 0))
        case .pnsMotorAdvance:
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.38),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.35)
            ], relativeTime: 0.02, duration: 0.32))
        case .rewindCrankTick:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.30),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.60)
            ], relativeTime: 0))
        case .backLatchOpen, .backLatchClose:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.85),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.80)
            ], relativeTime: 0))
        case .selfTimerBeep, .flashChargeWhine, .lensCapToggle:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.25),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.50)
            ], relativeTime: 0))
        case .focusSnapTick:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.32),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.95)
            ], relativeTime: 0))
        case .lensReleaseClick:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.72),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90)
            ], relativeTime: 0))
        case .lensTwistMount:
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.30),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.55)
            ], relativeTime: 0.0, duration: 0.14))
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.95),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.95)
            ], relativeTime: 0.16))
        case .filterThreadScrew:
            events.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.22),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.78)
            ], relativeTime: 0.0, duration: 0.10))
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.55),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.90)
            ], relativeTime: 0.11))
        case .horizonLevelSnap:
            events.append(CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.24),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.95)
            ], relativeTime: 0))
        }

        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: 0)
        } catch {
            // Ignore transient haptic background errors
        }
    }

    // MARK: - Procedural Mechanical PCM Synthesis (100% Original Audio)

    private func synthesizeBuffer(for sound: MechanicalSoundType, format: AVAudioFormat) -> AVAudioPCMBuffer {
        let duration: Double
        switch sound {
        case .apertureClick, .shutterDialDetent, .isoDialDetent, .rewindCrankTick, .lensCapToggle, .focusSnapTick, .lensReleaseClick, .horizonLevelSnap:
            duration = 0.045
        case .filterThreadScrew:
            duration = 0.16
        case .lensTwistMount:
            duration = 0.24
        case .pnsLeafShutter:
            duration = 0.06
        case .slrMirrorShutter:
            duration = 0.16
        case .windLeverRatchet:
            duration = 0.24
        case .pnsMotorAdvance:
            duration = 0.42
        case .backLatchOpen, .backLatchClose:
            duration = 0.11
        case .selfTimerBeep:
            duration = 0.09
        case .flashChargeWhine:
            duration = 0.45
        }

        let count = AVAudioFrameCount(duration * sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count)!
        buffer.frameLength = count
        guard let ch = buffer.floatChannelData?[0] else { return buffer }

        var rng: UInt64 = 0x5EED_CAFE_1337
        func nextNoise() -> Float {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let bits = UInt32((rng >> 33) & 0xFFFF_FFFF)
            return (Float(bits) / Float(UInt32.max)) * 2.0 - 1.0
        }

        for i in 0..<Int(count) {
            let t = Double(i) / sampleRate
            var sample: Float = 0.0

            switch sound {
            case .apertureClick:
                let env = Float(exp(-t * 210.0))
                sample = env * (0.55 * sin(Float(2.0 * .pi * 2400.0 * t)) + 0.45 * nextNoise()) * 0.35
            case .shutterDialDetent, .isoDialDetent:
                let freq = (sound == .shutterDialDetent) ? 1850.0 : 1450.0
                let env = Float(exp(-t * 170.0))
                sample = env * (0.60 * sin(Float(2.0 * .pi * freq * t)) + 0.40 * nextNoise()) * 0.42
            case .rewindCrankTick, .lensCapToggle:
                let env = Float(exp(-t * 190.0))
                sample = env * (0.5 * sin(Float(2.0 * .pi * 920.0 * t)) + 0.5 * nextNoise()) * 0.28
            case .pnsLeafShutter:
                let env = Float(exp(-t * 130.0))
                sample = env * (0.4 * sin(Float(2.0 * .pi * 3100.0 * t)) + 0.6 * nextNoise()) * 0.38
            case .slrMirrorShutter:
                // Mirror up thud (0ms) + focal-plane curtain zip (22ms) + mirror return slap (62ms)
                let e1 = Float(exp(-t * 85.0))
                let mirrorUp = e1 * (0.65 * sin(Float(2.0 * .pi * 210.0 * t)) + 0.35 * nextNoise())
                let t2 = max(0.0, t - 0.022)
                let curtain = (t >= 0.022) ? Float(exp(-t2 * 140.0)) * nextNoise() * 0.45 : 0.0
                let t3 = max(0.0, t - 0.062)
                let mirrorDown = (t >= 0.062) ? Float(exp(-t3 * 95.0)) * (0.55 * sin(Float(2.0 * .pi * 290.0 * t3)) + 0.45 * nextNoise()) * 0.7 : 0.0
                sample = (mirrorUp + curtain + mirrorDown) * 0.65
            case .windLeverRatchet:
                // 5 crisp brass gear teeth clicks across lever throw
                var acc: Float = 0.0
                for k in 0..<5 {
                    let tk = t - Double(k) * 0.042
                    if tk >= 0 {
                        acc += Float(exp(-tk * 220.0)) * (0.5 * sin(Float(2.0 * .pi * (1600.0 + Double(k) * 140.0) * tk)) + 0.5 * nextNoise())
                    }
                }
                sample = acc * 0.36
            case .pnsMotorAdvance:
                // Classic 90s DC film transport motor whir with ramp-up & brake
                let env = Float(min(1.0, t / 0.03) * min(1.0, max(0.0, (duration - t) / 0.05)))
                let freq = 220.0 + 75.0 * min(1.0, t / 0.12)
                let buzz = sin(Float(2.0 * .pi * freq * t)) + 0.45 * sin(Float(2.0 * .pi * freq * 2.0 * t)) + 0.25 * nextNoise()
                sample = env * buzz * 0.24
            case .backLatchOpen, .backLatchClose:
                let baseFreq = (sound == .backLatchOpen) ? 680.0 : 440.0
                let env = Float(exp(-t * 65.0))
                sample = env * (0.65 * sin(Float(2.0 * .pi * baseFreq * t)) + 0.35 * nextNoise()) * 0.50
            case .selfTimerBeep:
                let env = Float(min(1.0, t / 0.005) * exp(-t * 16.0))
                sample = env * sin(Float(2.0 * .pi * 2200.0 * t)) * 0.30
            case .flashChargeWhine:
                // Rising xenon flash capacitor charging pitch (2.2kHz -> 7.8kHz)
                let frac = t / duration
                let f = 2200.0 + 5600.0 * (1.0 - exp(-frac * 3.2))
                let env = Float(min(1.0, t / 0.04) * max(0.0, 1.0 - frac * 0.85))
                sample = env * sin(Float(2.0 * .pi * f * t)) * 0.12
            case .focusSnapTick:
                let env = Float(exp(-t * 260.0))
                sample = env * sin(Float(2.0 * .pi * 2900.0 * t)) * 0.16
            case .lensReleaseClick:
                let env = Float(exp(-t * 150.0))
                sample = env * (0.65 * sin(Float(2.0 * .pi * 1320.0 * t)) + 0.35 * nextNoise()) * 0.45
            case .lensTwistMount:
                // Smooth metal bayonet twist glide (0..150ms) + crisp locking pin snap (160ms)
                let slide = (t < 0.15) ? Float(sin(t / 0.15 * .pi)) * nextNoise() * 0.12 : 0.0
                let tl = max(0.0, t - 0.16)
                let lockPin = (t >= 0.16) ? Float(exp(-tl * 160.0)) * (0.7 * sin(Float(2.0 * .pi * 1780.0 * tl)) + 0.3 * nextNoise()) * 0.58 : 0.0
                sample = slide + lockPin
            case .filterThreadScrew:
                // Fine anodized aluminum filter-ring threading + subtle seating click
                let thread = (t < 0.105) ? Float(sin(t / 0.105 * .pi)) * (0.55 * sin(Float(2.0 * .pi * 3400.0 * t)) + 0.45 * nextNoise()) * 0.14 : 0.0
                let ts = max(0.0, t - 0.11)
                let seat = (t >= 0.11) ? Float(exp(-ts * 210.0)) * (0.65 * sin(Float(2.0 * .pi * 2650.0 * ts)) + 0.35 * nextNoise()) * 0.34 : 0.0
                sample = thread + seat
            case .horizonLevelSnap:
                let env = Float(exp(-t * 320.0))
                sample = env * sin(Float(2.0 * .pi * 3200.0 * t)) * 0.10
            }

            ch[i] = max(-0.95, min(0.95, sample))
        }
        return buffer
    }
}
