import AudioMasterKit
import AVFoundation
import MediaPlayer
import SwiftUI

/// Makes the phone's volume buttons control the amp while the app is on screen.
@MainActor
final class VolumeButtons {
    var onPress: (Int) -> Void = { _ in }
    /// iOS hides its own volume display while this is on screen, and its slider is the only way to put the phone's volume back.
    let systemVolume = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))

    private var isWanted = false
    private var isPaused = false
    private var original: Float?
    private var reader: VolumeButtonReader?
    private var watch: NSKeyValueObservation?
    private var run = 0

    func use(_ wanted: Bool) {
        isWanted = wanted
        update()
    }

    /// Voice search needs the phone's audio to itself.
    func pause(_ paused: Bool) {
        isPaused = paused
        update()
    }

    private func update() {
        let shouldRun = isWanted && !isPaused
        if shouldRun, watch == nil, original == nil { start() } else if !shouldRun { stop() }
    }

    private func start() {
        run += 1
        let mine = run
        original = AVAudioSession.sharedInstance().outputVolume
        Task {
            // Volume changes are only reported while the app's audio is active. This kind doesn't interrupt anything playing on the phone.
            await Self.activate()
            guard mine == run else { return }
            let session = AVAudioSession.sharedInstance()
            original = session.outputVolume
            reader = VolumeButtonReader(phoneVolume: session.outputVolume)
            watch = session.observe(\.outputVolume, options: .new) { [weak self] _, change in
                guard let volume = change.newValue else { return }
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(volume) } }
            }
            goBack()
            #if targetEnvironment(simulator)
            // Simulators have no volume buttons, so a test can ask for one press.
            if UserDefaults.standard.bool(forKey: "pretendVolumePress") {
                try? await Task.sleep(for: .seconds(3))
                if mine == run { onPress(1) }
            }
            #endif
        }
    }

    private func stop() {
        run += 1
        watch = nil
        reader = nil
        if let original { slider?.value = original }
        original = nil
    }

    @concurrent nonisolated private static func activate() async {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.ambient, options: .mixWithOthers)
        try? session.setActive(true)
    }

    private func changed(_ volume: Float) {
        guard watch != nil, let press = reader?.read(volume), press != 0 else { return }
        onPress(press)
        goBack()
    }

    private func goBack() {
        guard let slider, let resting = reader?.resting else { return }
        reader?.willGoBack()
        slider.value = resting
    }

    private var slider: UISlider? { systemVolume.subviews.lazy.compactMap { $0 as? UISlider }.first }
}

/// Keeps the hidden system volume control on screen.
struct SystemVolume: UIViewRepresentable {
    let buttons: VolumeButtons
    func makeUIView(context: Context) -> MPVolumeView {
        let view = buttons.systemVolume
        view.alpha = 0.0001 // Hiding it completely would bring back the iOS volume display.
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }
    func updateUIView(_ view: MPVolumeView, context: Context) {}
}

/// Shown for a moment after a volume button is pressed on a tab without the volume slider.
struct VolumePill: View {
    let volume: Int
    let isMuted: Bool
    var body: some View {
        Label(isMuted ? "Volume \(volume), muted" : "Volume \(volume)", systemImage: isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .font(.headline.monospacedDigit())
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: .capsule)
            .shadow(color: .black.opacity(0.15), radius: 10, y: 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("volumePill")
    }
}
