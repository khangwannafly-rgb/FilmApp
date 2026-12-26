import AVFoundation
import MediaPlayer
import QuartzCore
import SwiftUI
import UIKit

// =============================================================================
// App-Store-Safe Hardware Volume Button Shutter Listener
// Uses AVAudioSession.outputVolume KVO + hidden MPVolumeView slider reset so
// pressing iPhone Volume Up or Volume Down fires the mechanical shutter cleanly,
// and immediately detaches on disappear so system media volume stays untouched.
// =============================================================================

public final class VolumeShutterCoordinator: NSObject {
    public var onShutterPressed: (() -> Void)?
    private var observation: NSKeyValueObservation?
    private weak var volumeSlider: UISlider?
    private var isResettingVolume: Bool = false
    private var isActive: Bool = false
    private var lastTriggerTime: TimeInterval = 0
    private var baselineVolume: Float = 0.5

    public func attach(volumeView: MPVolumeView) {
        for sub in volumeView.subviews {
            if let slider = sub as? UISlider {
                volumeSlider = slider
                break
            }
        }
    }

    public func setActive(_ active: Bool) {
        // Avoid activating AVAudioSession / MPVolumeView KVO during headless XCTest Simulator launches
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return }
        if active == isActive { return }
        isActive = active
        if active {
            startObserving()
        } else {
            stopObserving()
        }
    }

    private func startObserving() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: [.mixWithOthers])
        try? session.setActive(true)
        let current = session.outputVolume
        // Clamp baseline away from 0.0 / 1.0 edges so both Volume Up and Down produce a KVO delta
        let target = max(0.15, min(0.85, current))
        baselineVolume = target
        if abs(current - target) > 0.01 {
            resetSlider(to: target)
        }

        observation = session.observe(\.outputVolume, options: [.new, .old]) { [weak self] _, change in
            guard let self = self, self.isActive, !self.isResettingVolume else { return }
            guard let newVal = change.newValue, let oldVal = change.oldValue, abs(newVal - oldVal) > 0.001 else { return }
            let now = CACurrentMediaTime()
            if now - self.lastTriggerTime < 0.35 {
                self.resetSlider(to: self.baselineVolume)
                return
            }
            self.lastTriggerTime = now
            DispatchQueue.main.async {
                self.onShutterPressed?()
                self.resetSlider(to: self.baselineVolume)
            }
        }
    }

    private func stopObserving() {
        observation?.invalidate()
        observation = nil
    }

    private func resetSlider(to value: Float) {
        guard let slider = volumeSlider else { return }
        isResettingVolume = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            slider.setValue(value, animated: false)
            slider.sendActions(for: .touchUpInside)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                self?.isResettingVolume = false
            }
        }
    }

    deinit {
        stopObserving()
    }
}

public struct HardwareVolumeShutterListener: UIViewRepresentable {
    public let isEnabled: Bool
    public let onTrigger: () -> Void

    public init(isEnabled: Bool, onTrigger: @escaping () -> Void) {
        self.isEnabled = isEnabled
        self.onTrigger = onTrigger
    }

    public func makeCoordinator() -> VolumeShutterCoordinator {
        let coord = VolumeShutterCoordinator()
        coord.onShutterPressed = onTrigger
        return coord
    }

    public func makeUIView(context: Context) -> MPVolumeView {
        let view = MPVolumeView(frame: CGRect(x: -1000, y: -1000, width: 1, height: 1))
        view.alpha = 0.0001
        view.isUserInteractionEnabled = false
        context.coordinator.attach(volumeView: view)
        context.coordinator.onShutterPressed = onTrigger
        context.coordinator.setActive(isEnabled)
        return view
    }

    public func updateUIView(_ uiView: MPVolumeView, context: Context) {
        context.coordinator.onShutterPressed = onTrigger
        context.coordinator.setActive(isEnabled)
    }

    public static func dismantleUIView(_ uiView: MPVolumeView, coordinator: VolumeShutterCoordinator) {
        coordinator.setActive(false)
    }
}
