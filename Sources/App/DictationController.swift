import AppKit
import AVFoundation
import Observation
import SwiftData
import SwiftUI

/// Runs a dictation from the shortcut to the inserted text.
@MainActor @Observable
final class DictationController {
    enum Phase: Equatable {
        case idle
        /// The microphone is opening.
        case starting
        case recording(since: Date)
        case transcribing
        case inserted
        case copied
        case failed(String)

        var isCapturing: Bool {
            switch self {
            case .starting, .recording: true
            default: false
            }
        }
    }

    private(set) var phase = Phase.idle
    private(set) var liveText = ""
    /// The latest loudness values from 0 to 1, oldest first.
    private(set) var levels = [Double](repeating: 0, count: DictationController.levelCount)
    private(set) var lastText: String?
    nonisolated static let levelCount = 28

    private let settings: AppSettings
    private let models: ModelManager
    private let recorder = AudioRecorder()
    private let inserter = TextInserter()
    @ObservationIgnored private(set) var monitor: HotkeyMonitor!

    /// Opens the window on the page that fixes a problem.
    @ObservationIgnored var onNeedsSetup: () -> Void = {}

    private var live: LiveTranscriber?
    private var liveTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var finishTask: Task<Void, Never>?
    private var hideTask: Task<Void, Never>?
    /// Goes up with every dictation, so the end of one can't disturb the next.
    private var dictationID = 0
    /// The text is saved and on its way into the other app, so a new dictation may begin.
    private var isInserting = false
    /// Audio whose transcription failed, kept in memory for another try.
    private var unfinished: [Float]?
    var canRetry: Bool { unfinished != nil && phase == .idle }

    init(settings: AppSettings, models: ModelManager) {
        self.settings = settings
        self.models = models
        monitor = HotkeyMonitor(hotkey: settings.hotkey, mode: settings.activation) { [weak self] action in
            Task { @MainActor in self?.perform(action) }
        }
    }

    func perform(_ action: HotkeyAction) {
        switch action {
        case .start: start()
        case .stop: stop()
        // The shortcut can only cancel a recording. A finished one is already being written out.
        case .cancel: if phase.isCapturing { cancel() }
        }
    }

    func toggle() { phase.isCapturing ? stop() : start() }

    // MARK: Start

    func start() {
        guard !phase.isCapturing else { return }
        guard phase != .transcribing || isInserting else {
            monitor.isRecording = false
            return NSSound.beep()
        }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            monitor.isRecording = false
            return requestMicrophone()
        }
        guard models.selected != nil else {
            monitor.isRecording = false
            finish(.failed("Download a model first"))
            return onNeedsSetup()
        }
        dictationID += 1
        hideTask?.cancel()
        models.cancelUnload()
        unfinished = nil
        isInserting = false
        liveText = ""
        levels = .init(repeating: 0, count: Self.levelCount)
        phase = .starting
        monitor.isRecording = true

        let id = dictationID
        let events = recorder.start(deviceID: settings.microphoneID)
        eventTask = Task {
            for await event in events where id == dictationID { handle(event) }
        }
        let recorder = self.recorder
        let live = makeTranscriber(showsPreview: settings.showsPreview) { recorder.samples(from: $0) }
        self.live = live
        liveTask = Task { await live.run() }
        models.warmUp()
        inserter.prepare(method: settings.insertion)
    }

    private func makeTranscriber(showsPreview: Bool, samples: @escaping LiveTranscriber.Samples) -> LiveTranscriber {
        let models = self.models, id = dictationID
        let selected = settings.language, fallback = settings.shortClipLanguage
        let removesFillers = settings.removesFillers
        return LiveTranscriber(
            showsPreview: showsPreview, samples: samples,
            transcribe: { samples in
                let duration = Double(samples.count) / Double(SpeechSegmenter.sampleRate)
                let language = Languages.resolve(selected: selected, fallback: fallback, duration: duration)
                return try await models.transcribe(
                    samples, options: .init(language: language, mainLanguage: fallback, removesFillers: removesFillers)).text
            },
            onText: { [weak self] text in
                Task { @MainActor in
                    guard let self, self.phase.isCapturing, self.dictationID == id else { return }
                    self.liveText = text
                }
            })
    }

    private func handle(_ event: AudioRecorder.Event) {
        guard phase.isCapturing else { return }
        switch event {
        case .listening:
            guard phase == .starting else { return }
            phase = .recording(since: .now)
            play("Tink")
        case let .level(decibels):
            levels.removeFirst()
            levels.append(max(0, min(1, (Double(decibels) + 55) / 40)))
        case let .failed(message):
            // The microphone is gone, but what was said before that is still worth writing.
            if recorder.duration > 1 { return stop() }
            cancel()
            finish(.failed(message))
        }
    }

    // MARK: Stop

    func stop() {
        guard phase.isCapturing, let live, let liveTask else { return }
        monitor.isRecording = false
        phase = .transcribing
        liveText = ""
        play("Pop")
        let recorder = self.recorder
        transcribe(live, samples: { recorder.samples() }) {
            await live.beginFinishing()
            await recorder.stop()
            await liveTask.value
        }
    }

    /// Transcribes audio whose first attempt failed.
    func retry() {
        guard let samples = unfinished, phase == .idle else { return }
        dictationID += 1
        phase = .transcribing
        let live = makeTranscriber(showsPreview: false) { Array(samples.dropFirst($0)) }
        transcribe(live, samples: { samples }) {}
    }

    private func transcribe(_ live: LiveTranscriber, samples: @escaping @Sendable () -> [Float],
                            after preparation: @escaping @Sendable () async -> Void) {
        let id = dictationID
        let stopped = ContinuousClock.now
        let app = NSWorkspace.shared.frontmostApplication?.localizedName
        finishTask = Task {
            await preparation()
            do {
                let raw = try await live.finish()
                guard !Task.isCancelled, id == dictationID else { return }
                let duration = Double(samples().count) / Double(SpeechSegmenter.sampleRate)
                await deliver(raw, duration: duration, stopped: stopped, app: app, id: id)
            } catch {
                guard !Task.isCancelled, id == dictationID else { return }
                unfinished = samples()
                discard()
                finish(.failed("Couldn't transcribe. Retry from the menu."))
            }
            if id == dictationID { models.scheduleUnload() }
        }
    }

    private func deliver(_ raw: String, duration: TimeInterval, stopped: ContinuousClock.Instant, app: String?, id: Int) async {
        let text = TextProcessor.apply(settings.rules, to: raw)
        discard()
        unfinished = nil
        guard !text.isEmpty else { return finish(.failed("Nothing heard")) }
        lastText = text
        // Save before inserting, so the text survives whatever the other app does.
        if settings.savesHistory {
            let context = HistoryStore.container.mainContext
            context.insert(Dictation(
                text: text, duration: duration, delay: (ContinuousClock.now - stopped) / .seconds(1),
                modelName: ModelCatalog.displayName(settings.modelRepository), appName: app))
            try? context.save()
        }
        isInserting = true
        let outcome = await inserter.insert(settings.addsSpace ? text + " " : text, method: settings.insertion)
        guard id == dictationID else { return }
        isInserting = false
        switch outcome {
        case .inserted: finish(.inserted)
        case .copied: finish(.copied)
        case .missed: finish(.failed("No text field found"))
        }
    }

    /// Throws away the recording.
    func cancel() {
        guard phase.isCapturing else { return }
        dictationID += 1
        discard()
        phase = .idle
        models.scheduleUnload()
    }

    func copyLast() {
        if let lastText { inserter.copy(lastText) }
    }

    func copy(_ text: String) { inserter.copy(text) }

    // MARK: Helpers

    private func discard() {
        liveTask?.cancel()
        eventTask?.cancel()
        recorder.cancel()
        live = nil
        liveTask = nil
        eventTask = nil
        liveText = ""
        monitor.isRecording = false
    }

    /// Shows a result for a moment, then hides the pill.
    private func finish(_ result: Phase) {
        phase = result
        hideTask?.cancel()
        let delay: Duration = switch result {
        case .inserted: .milliseconds(700)
        case .copied: .seconds(2.5)
        default: .seconds(3)
        }
        hideTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            phase = .idle
        }
    }

    private func requestMicrophone() {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            Task { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        } else {
            finish(.failed("Microphone access is off"))
            onNeedsSetup()
        }
    }

    private func play(_ name: String) {
        guard settings.playsSounds, let sound = NSSound(named: name) else { return }
        sound.stop()
        sound.volume = 0.35
        sound.play()
    }
}
