import AVFoundation
import os

struct Microphone: Hashable, Identifiable, Sendable {
    let id: String
    let name: String

    static func available() -> [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices.map { Microphone(id: $0.uniqueID, name: $0.localizedName) }
    }
}

enum RecorderError: LocalizedError {
    case noMicrophone
    case cannotOpen(String)

    var errorDescription: String? {
        switch self {
        case .noMicrophone: "No microphone found"
        case let .cannotOpen(name): "“\(name)” can't be used right now"
        }
    }
}

/// Records 16 kHz mono audio. It uses a capture session because that converts every device's
/// format itself and survives devices coming and going, which an audio engine tap doesn't.
final class AudioRecorder: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: Sendable {
        /// Sound is arriving: from here on nothing the user says is lost.
        case listening
        /// Loudness in dB, about 30 times a second.
        case level(Float)
        /// Recording can't go on. What was recorded so far is still there.
        case failed(String)
    }

    private struct State {
        /// Tells recordings apart, so work left over from an old one can't touch a new one.
        var id = 0
        var samples: [Float] = []
        var isListening = false
        var meterStart = 0
        /// When the newest sample was captured, on the host clock.
        var end = CMTime.invalid
        /// The clock the sample times are on.
        var clock: CMClock?
        var continuation: AsyncStream<Event>.Continuation?
        /// Interruptions since sound last arrived.
        var restarts = 0
        /// When sound last arrived.
        var lastArrival: ContinuousClock.Instant?
    }

    /// Opening a device blocks, and the capture session drops audio while its delegate's queue
    /// is blocked, so the two need separate queues.
    private let sessionQueue = DispatchQueue(label: "SiliconSpeech.recorder.session", qos: .userInteractive)
    private let sampleQueue = DispatchQueue(label: "SiliconSpeech.recorder.samples", qos: .userInteractive)
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let logger = Logger(subsystem: "SiliconSpeech", category: "Recorder")
    /// Only touched on `sessionQueue`.
    private var session: AVCaptureSession?
    private var observers: [NSObjectProtocol] = []

    /// Starts a new recording. An unavailable device falls back to the system's default one.
    func start(deviceID: String?) -> AsyncStream<Event> {
        let (stream, continuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .bufferingNewest(64))
        let id = state.withLock { state in
            state.continuation?.finish()
            state = State(id: state.id + 1, continuation: continuation)
            return state.id
        }
        sessionQueue.async { [self] in open(deviceID: deviceID, for: id) }
        return stream
    }

    /// Recorded samples from `index` on.
    func samples(from index: Int = 0) -> [Float] {
        state.withLock { index < $0.samples.count ? Array($0.samples[index...]) : [] }
    }

    var duration: TimeInterval {
        state.withLock { Double($0.samples.count) / Double(SpeechSegmenter.sampleRate) }
    }

    /// Stops once everything said until now has arrived. Sound takes a moment from the
    /// microphone to here, much longer over Bluetooth than from the built-in one.
    func stop() async {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let id = state.withLock { $0.id }
        for _ in 0 ..< 50 {
            let isDone = state.withLock { $0.id != id || $0.end.isValid && $0.end >= now }
            if isDone || Task.isCancelled { break }
            try? await Task.sleep(for: .milliseconds(10))
        }
        close(id)
    }

    /// Stops at once and throws the audio away.
    func cancel() {
        let id = state.withLock { state in
            state.samples = []
            return state.id
        }
        close(id)
    }

    private func close(_ id: Int) {
        let isCurrent = state.withLock { state in
            guard state.id == id else { return false }
            state.continuation?.finish()
            state.continuation = nil
            return true
        }
        guard isCurrent else { return }
        sessionQueue.async { [self] in
            if state.withLock({ $0.id == id }) { tearDown() }
        }
    }

    private func isRunning(_ id: Int) -> Bool { state.withLock { $0.id == id && $0.continuation != nil } }

    // MARK: Session, on `sessionQueue`

    private func open(deviceID: String?, for id: Int) {
        guard isRunning(id) else { return }
        tearDown()
        let chosen = deviceID.flatMap(AVCaptureDevice.init(uniqueID:)).flatMap { $0.isConnected ? $0 : nil }
        guard let device = chosen ?? AVCaptureDevice.default(for: .audio) else {
            return retry(for: id, after: .noMicrophone)
        }
        let session = AVCaptureSession()
        let output = AVCaptureAudioDataOutput()
        output.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: SpeechSegmenter.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ]
        output.setSampleBufferDelegate(self, queue: sampleQueue)
        guard let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else {
            return retry(for: id, after: .cannotOpen(device.localizedName))
        }
        session.addInput(input)
        session.addOutput(output)

        let center = NotificationCenter.default
        let sessionID = ObjectIdentifier(session)
        let interrupted: @Sendable (Notification) -> Void = { [weak self] _ in
            guard let self else { return }
            sessionQueue.async {
                // One unplugged device can cause both notifications.
                guard let current = self.session, ObjectIdentifier(current) == sessionID else { return }
                self.tearDown()
                self.retry(for: id, after: .noMicrophone)
            }
        }
        observers = [
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil, using: interrupted),
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil, using: interrupted),
        ]
        self.session = session
        let clock = session.synchronizationClock
        state.withLockUnchecked { $0.clock = clock }
        state.withLock { $0.lastArrival = nil }
        session.startRunning()
        watch(session, for: id, since: .now)
    }

    /// A device can go silent without any notification, for example after sleep or when
    /// headphones switch to a phone. Bluetooth takes its time before the first sound.
    private func watch(_ session: AVCaptureSession, for id: Int, since opened: ContinuousClock.Instant) {
        let sessionID = ObjectIdentifier(session)
        sessionQueue.asyncAfter(deadline: .now() + 1) { [self] in
            guard isRunning(id), let current = self.session, ObjectIdentifier(current) == sessionID else { return }
            let last = state.withLock { $0.lastArrival }
            let isStalled = last.map { .now - $0 > .seconds(2) } ?? (.now - opened > .seconds(5))
            guard isStalled else { return watch(current, for: id, since: opened) }
            tearDown()
            retry(for: id, after: .noMicrophone)
        }
    }

    /// Goes on with the default device when the microphone went away in the middle of a
    /// dictation. macOS needs a moment to pick a new default, so this tries a few times.
    private func retry(for id: Int, after error: RecorderError) {
        guard isRunning(id) else { return }
        let attempt = state.withLock { state in
            state.restarts += 1
            return state.restarts
        }
        logger.notice("Microphone unavailable, attempt \(attempt): \(error.localizedDescription)")
        guard attempt <= 5 else {
            tearDown()
            _ = state.withLock { $0.id == id ? $0.continuation : nil }?.yield(.failed(error.localizedDescription))
            return
        }
        sessionQueue.asyncAfter(deadline: .now() + 0.25) { [self] in open(deviceID: nil, for: id) }
    }

    private func tearDown() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        session?.stopRunning()
        session = nil
    }

    // MARK: Samples, on `sampleQueue`

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        let count = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
        guard count > 0 else { return }
        let new = [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
            let status = CMBlockBufferCopyDataBytes(
                block, atOffset: 0, dataLength: count * MemoryLayout<Float>.size, destination: buffer.baseAddress!)
            initialized = status == noErr ? count : 0
        }
        let end = CMSampleBufferGetPresentationTimeStamp(sampleBuffer) + CMSampleBufferGetDuration(sampleBuffer)
        let (events, continuation) = state.withLock { state -> ([Event], AsyncStream<Event>.Continuation?) in
            guard state.continuation != nil else { return ([], nil) }
            var events: [Event] = []
            state.samples += new
            state.end = state.clock.map { CMSyncConvertTime(end, from: $0, to: CMClockGetHostTimeClock()) } ?? .invalid
            state.restarts = 0
            state.lastArrival = .now
            if !state.isListening {
                state.isListening = true
                events.append(.listening)
            }
            let window = SpeechSegmenter.sampleRate / 30
            while state.samples.count - state.meterStart >= window {
                let next = state.meterStart + window
                events.append(.level(SpeechSegmenter.decibels(state.samples[state.meterStart ..< next])))
                state.meterStart = next
            }
            return (events, state.continuation)
        }
        events.forEach { continuation?.yield($0) }
    }
}
