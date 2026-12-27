import AVFoundation
import Observation
import Speech

/// Turns one spoken phrase into text, stopping by itself after a short silence.
@MainActor @Observable
final class VoiceSearch {
    private(set) var isListening = false
    /// From the tap until the microphone is released.
    var isActive: Bool { isStarting || isListening }
    private(set) var text = ""
    var problem: String?

    private var isStarting = false
    @ObservationIgnored private var recorder: SpeechRecorder?
    @ObservationIgnored private var silence: Task<Void, Never>?
    @ObservationIgnored private var onFinish: ((String) -> Void)?

    func start(onFinish: @escaping (String) -> Void) async {
        guard !isListening, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        problem = nil
        guard await SpeechRecorder.askPermission() else {
            problem = "Allow Microphone and Speech Recognition for AudioMaster in the iPhone's Settings app to search by voice."
            return
        }
        text = ""
        self.onFinish = onFinish
        let recorder = SpeechRecorder()
        do {
            let phrases = try await recorder.start()
            self.recorder = recorder
            isListening = true
            waitForSilence(.seconds(6))
            Task {
                for await phrase in phrases {
                    guard isListening else { break }
                    text = phrase
                    waitForSilence(.milliseconds(1500))
                }
                if isListening { finish() }
            }
        } catch {
            await recorder.abandon()
            problem = "Couldn't start listening. Try again, or type instead."
        }
    }

    /// Stops listening and hands over whatever was heard.
    func finish() {
        let heard = text
        let callback = onFinish
        cancel()
        if heard.isEmpty { problem = "Didn't catch that. Try again, or type instead." } else { callback?(heard) }
    }

    func cancel() {
        guard isListening else { return }
        isListening = false
        silence?.cancel()
        recorder?.stop()
        recorder = nil
        onFinish = nil
    }

    private func waitForSilence(_ time: Duration) {
        silence?.cancel()
        silence = Task {
            try? await Task.sleep(for: time)
            if !Task.isCancelled, isListening { finish() }
        }
    }
}

/// The audio side. Kept off the main actor because iOS calls back on its own audio threads.
/// Used by one caller at a time: started once, then stopped once.
private final class SpeechRecorder: @unchecked Sendable {
    private var engine: AVAudioEngine?
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private var task: SFSpeechRecognitionTask?

    nonisolated static func askPermission() async -> Bool {
        let speech = await withCheckedContinuation { (c: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    nonisolated init() {}

    /// Opening the microphone can take a moment, so this never runs on the main thread.
    @concurrent nonisolated func start() async throws -> AsyncStream<String> {
        #if targetEnvironment(simulator)
        throw CocoaError(.featureUnsupported) // The simulator can crash inside iOS when no microphone is available.
        #else
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { throw CocoaError(.featureUnsupported) }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        request.shouldReportPartialResults = true
        request.taskHint = .search
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
        let request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
        let (phrases, sink) = AsyncStream<String>.makeStream()
        task = recognizer.recognitionTask(with: request) { result, error in
            if let result { sink.yield(result.bestTranscription.formattedString) }
            if error != nil || result?.isFinal == true { sink.finish() }
        }
        return phrases
        #endif
    }

    @concurrent nonisolated func abandon() async { stop() }

    nonisolated func stop() {
        if let engine, engine.isRunning {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        request.endAudio()
        task?.cancel()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
