import AVFoundation
import WebRTCAEC3

final class AudioIO {
    var onMicrophone: (Data, Float) -> Void = { _, _ in }
    var onRawLevel: (Float) -> Void = { _ in }
    var onOutputLevel: (Float) -> Void = { _ in }
    var onPlaybackFinished: () -> Void = {}
    var onError: (Error) -> Void = { _ in }
    let listenOnly: Bool

    init(listenOnly: Bool = false) {
        self.listenOnly = listenOnly
        echo = listenOnly ? nil : EchoRemover()
    }

    private let echo: EchoRemover?
    private var engine = AVAudioEngine()
    private var player = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private let speechFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var queued = 0
    private(set) var paused = false
    private(set) var scheduledFrames = 0
    private(set) var playedFrames = 0
    private var generation = 0
    private var running = false
    private var active = false
    private var configured = false
    private var configurationWatch: NSObjectProtocol?
    private var restartTask: Task<Void, Never>?
    private(set) var deviceChanges = 0
    var isRunning: Bool { running }
    var isRestarting: Bool { restartTask != nil }
    var restartDelay: UInt64 = 500_000_000
    var engineStarter: ((AVAudioEngine) throws -> Void)?

    static let speechLevel: Float = 0.15
    static let voiceLevel: Float = 0.06

    static func level(of pcm: Data) -> Float {
        let count = pcm.count / 2
        guard count > 0 else { return 0 }
        let energy = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).reduce(Float(0)) { total, sample in
                let value = Float(Int16(littleEndian: sample)) / 32768
                return total + value * value
            }
        }
        return min(1, (energy / Float(count)).squareRoot() * 6)
    }

    static func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func start() throws {
        restartTask?.cancel()
        restartTask = nil
        guard !running else { return }
        active = true
        do {
            try startEngine()
        } catch {
            active = false
            throw error
        }
    }

    private func startEngine() throws {
        guard !running else { return }
        do {
            if !configured {
                try configure()
                configured = true
                configurationWatch = NotificationCenter.default.addObserver(
                    forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
                ) { [weak self] _ in self?.deviceChanged() }
            }
            if let engineStarter {
                try engineStarter(engine)
            } else {
                try engine.start()
            }
        } catch {
            rebuild()
            throw error
        }
        running = true
    }

    @MainActor
    func startWhenReady() async throws {
        for attempt in 1... {
            try Task.checkCancellation()
            do {
                try start()
                return
            } catch where attempt < 4 {
                Log.write("audio: microphone not ready (attempt \(attempt)): \(error.localizedDescription)")
                try await Task.sleep(nanoseconds: restartDelay)
            }
        }
    }

    func simulateDeviceChange() {
        NotificationCenter.default.post(name: .AVAudioEngineConfigurationChange, object: engine)
    }

    private func deviceChanged() {
        deviceChanges += 1
        Log.write("audio: audio device changed; setting up again")
        let shouldRun = active
        let wasPlaying = queued > 0
        restartTask?.cancel()
        restartTask = nil
        running = false
        flush()
        rebuild()
        if wasPlaying { onPlaybackFinished() }
        guard shouldRun, active else { return }
        do {
            try startEngine()
        } catch {
            Log.write("audio: restart after device change failed (attempt 1): \(error.localizedDescription)")
            restartTask = Task { @MainActor [weak self] in
                await self?.retryRestart()
            }
        }
    }

    @MainActor
    private func retryRestart() async {
        for attempt in 2...4 {
            do { try await Task.sleep(nanoseconds: restartDelay) } catch { return }
            guard !Task.isCancelled, active, !running else { return }
            do {
                try startEngine()
                restartTask = nil
                Log.write("audio: microphone recovered after device change (attempt \(attempt))")
                return
            } catch {
                Log.write("audio: restart after device change failed (attempt \(attempt)): \(error.localizedDescription)")
                if attempt == 4 {
                    restartTask = nil
                    active = false
                    onError(error)
                }
            }
        }
    }

    private func rebuild() {
        engine.stop()
        if configured { engine.inputNode.removeTap(onBus: 0) }
        if let configurationWatch { NotificationCenter.default.removeObserver(configurationWatch) }
        configurationWatch = nil
        engine = AVAudioEngine()
        player = AVAudioPlayerNode()
        configured = false
    }

    private func configure() throws {
        let input = engine.inputNode
        let hardwareFormat = input.inputFormat(forBus: 0)
        let captureFormat = input.outputFormat(forBus: 0)
        let outputFormat = engine.outputNode.inputFormat(forBus: 0)
        let microphone = AVCaptureDevice.default(for: .audio)?.localizedName ?? "unknown"
        Log.write("audio: microphone \(microphone) \(hardwareFormat.sampleRate) Hz x\(hardwareFormat.channelCount) (tap \(captureFormat.sampleRate) Hz x\(captureFormat.channelCount)), output \(outputFormat.sampleRate) Hz x\(outputFormat.channelCount), echo cancelling \(echo != nil)")
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0,
              captureFormat.sampleRate > 0, captureFormat.channelCount > 0 else {
            throw FridayError("Friday can't use the microphone \(microphone): it reports no usable audio format. Pick another input in System Settings > Sound.")
        }
        guard AVAudioConverter(from: captureFormat, to: speechFormat) != nil else {
            throw FridayError("Friday can't use the microphone \(microphone) at \(Int(captureFormat.sampleRate)) Hz x\(captureFormat.channelCount). Pick another input in System Settings > Sound.")
        }

        if !listenOnly {
            engine.attach(player)
            engine.connect(player, to: engine.mainMixerNode, format: playbackFormat)
            if outputFormat.sampleRate > 0, outputFormat.channelCount > 0 {
                let plainOutput = AVAudioFormat(standardFormatWithSampleRate: outputFormat.sampleRate, channels: outputFormat.channelCount)
                engine.connect(engine.mainMixerNode, to: engine.outputNode, format: plainOutput)
            }
        }

        // format nil: tap whatever the microphone delivers. A fixed format that disagrees with the
        // device (a 44.1 kHz USB mic next to 48 kHz speakers) raises an Objective-C exception Swift cannot catch.
        let toSpeech = Resampler(to: speechFormat)
        input.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, time in
            guard let self else { return }
            var samples = toSpeech(buffer)
            if let echo = self.echo {
                if !samples.isEmpty {
                    let energy = samples.reduce(Float(0)) { $0 + $1 * $1 } / Float(samples.count)
                    self.onRawLevel(min(1, energy.squareRoot() * 6))
                }
                samples = echo.clean(samples, at: time)
            }
            guard !samples.isEmpty else { return }
            let pcm = AudioIO.pcm16(samples)
            self.onMicrophone(pcm, AudioIO.level(of: pcm))
        }

        if !listenOnly {
            let toReference = Resampler(to: speechFormat)
            player.installTap(onBus: 0, bufferSize: 1024, format: playbackFormat) { [weak self] buffer, time in
                guard let self, let samples = buffer.floatChannelData?[0] else { return }
                let count = Int(buffer.frameLength)
                guard count > 0 else { return }
                var energy: Float = 0
                for index in 0..<count { energy += samples[index] * samples[index] }
                self.onOutputLevel(min(1, (energy / Float(count)).squareRoot() * 5))
                self.echo?.played(toReference(buffer), at: time)
            }
        }

        engine.prepare()
    }

    private static func pcm16(_ samples: [Float]) -> Data {
        var pcm = Data(count: samples.count * 2)
        pcm.withUnsafeMutableBytes { raw in
            let target = raw.bindMemory(to: Int16.self)
            for (index, sample) in samples.enumerated() {
                target[index] = Int16(max(-1, min(1, sample)) * 32767).littleEndian
            }
        }
        return pcm
    }

    func stop() {
        restartTask?.cancel()
        restartTask = nil
        active = false
        let wasActive = running || configured
        running = false
        guard wasActive else { return }
        flush()
        rebuild()
    }

    var isPlaying: Bool { queued > 0 }

    func play(_ pcm: Data) {
        let count = pcm.count / 2
        guard running, count > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: playbackFormat, frameCapacity: AVAudioFrameCount(count)),
              let target = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(count)
        pcm.withUnsafeBytes { raw in
            let source = raw.bindMemory(to: Int16.self)
            for index in 0..<count { target[index] = Float(Int16(littleEndian: source[index])) / 32768 }
        }
        queued += 1
        scheduledFrames += count
        let scheduledIn = generation
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, scheduledIn == self.generation else { return }
                self.queued -= 1
                self.playedFrames += count
                if self.queued == 0 { self.onPlaybackFinished() }
            }
        }
        if !paused, !player.isPlaying { player.play() }
    }

    func pause() {
        paused = true
        player.pause()
    }

    func resume() {
        paused = false
        if queued > 0, !player.isPlaying { player.play() }
    }

    func flush() {
        generation += 1
        queued = 0
        paused = false
        playedFrames = scheduledFrames
        player.stop()
        echo?.forget()
    }

    @MainActor
    static func selftest() async -> Bool {
        let formatError = NSError(domain: "com.apple.coreaudio.avfaudio", code: -10868)
        func awaitSignal(_ timeoutSeconds: Double, register: (@escaping () -> Void) -> Void) async -> Bool {
            await withCheckedContinuation { continuation in
                var done = false
                let finish: (Bool) -> Void = { ok in
                    guard !done else { return }
                    done = true
                    continuation.resume(returning: ok)
                }
                register { DispatchQueue.main.async { finish(true) } }
                DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSeconds) { finish(false) }
            }
        }

        // 1. Transient -10868 on device change rebuilds a fresh engine each time and recovers on retry.
        let recovering = AudioIO(listenOnly: true)
        recovering.restartDelay = 10_000_000
        var engines: [ObjectIdentifier] = []
        var attempts = 0
        var unexpectedError = false
        recovering.onError = { _ in unexpectedError = true }
        let recovered = await awaitSignal(2) { signal in
            recovering.engineStarter = { engine in
                engines.append(ObjectIdentifier(engine))
                attempts += 1
                if attempts == 2 || attempts == 3 { throw formatError }
                if attempts == 4 { signal() }
            }
            do { try recovering.start() } catch { return }
            recovering.simulateDeviceChange()
        }
        let recoveryOK = recovered && attempts == 4 && Set(engines).count == 4
            && recovering.isRunning && !recovering.isRestarting && !unexpectedError && recovering.deviceChanges == 1
        recovering.stop()

        // 2. Permanent failure exhausts all 4 restart attempts and reports onError.
        let failing = AudioIO(listenOnly: true)
        failing.restartDelay = 10_000_000
        var failAttempts = 0
        var reportedCode = 0
        let failed = await awaitSignal(2) { signal in
            failing.onError = { error in
                reportedCode = (error as NSError).code
                signal()
            }
            failing.engineStarter = { _ in
                failAttempts += 1
                if failAttempts >= 2 { throw formatError }
            }
            do { try failing.start() } catch { return }
            failing.simulateDeviceChange()
        }
        let failureOK = failed && failAttempts == 5 && reportedCode == -10868
            && !failing.isRunning && !failing.isRestarting
        failing.stop()

        // 3. stop() during retry backoff cancels the pending restart.
        let cancelled = AudioIO(listenOnly: true)
        cancelled.restartDelay = 500_000_000
        var cancelAttempts = 0
        var cancelErrored = false
        cancelled.onError = { _ in cancelErrored = true }
        cancelled.engineStarter = { _ in
            cancelAttempts += 1
            if cancelAttempts >= 2 { throw formatError }
        }
        var cancelOK = false
        if (try? cancelled.start()) != nil {
            cancelled.simulateDeviceChange()
            let wasRetrying = cancelled.isRestarting
            cancelled.stop()
            cancelOK = wasRetrying && !cancelled.isRestarting && !cancelled.isRunning && !cancelErrored && cancelAttempts == 2
        }

        print("audio-recovery: recovery=\(recoveryOK) (attempts=\(attempts), uniqueEngines=\(Set(engines).count)), permanentFailure=\(failureOK) (attempts=\(failAttempts), code=\(reportedCode)), cancelOnStop=\(cancelOK)")
        return recoveryOK && failureOK && cancelOK
    }
}

final class Resampler {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) {
        self.format = format
    }

    func callAsFunction(_ buffer: AVAudioPCMBuffer) -> [Float] {
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            if buffer.format.channelCount > 1 { converter?.channelMap = [0] }
        }
        guard let converter, buffer.format.sampleRate > 0 else { return [] }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 64
        guard let converted = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return [] }
        var supplied = false
        converter.convert(to: converted, error: nil) { _, status in
            if supplied {
                status.pointee = .noDataNow
                return nil
            }
            supplied = true
            status.pointee = .haveData
            return buffer
        }
        guard let samples = converted.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: samples, count: Int(converted.frameLength)))
    }
}

// Friday's own voice, as played, is the reference: the canceller removes it from the microphone.
// Both taps share the host clock. Each stream is placed on it from its first timestamp and then by
// counting samples (the resampler's chunk sizes jitter), re-placed only when it jumps, as after a
// restart; each microphone chunk is paired with the reference from the same moment.
private final class EchoRemover: @unchecked Sendable {
    private struct Timeline {
        var next: Int64?

        mutating func place(_ count: Int, at stamp: Int64) -> Int64 {
            if let next, abs(next - stamp) < 1600 {
                self.next = next + Int64(count)
                return next
            }
            next = stamp + Int64(count)
            return stamp
        }
    }

    private let canceller: EchoCanceller
    private let lock = NSLock()
    private var reference: [Float] = []
    private var referenceStart: Int64 = 0
    private var played = Timeline()
    private var heard = Timeline()
    private var failed = false
    private var untimed = false
    private static let rate = 16000.0
    private static let referenceLimit = 16000

    init?() {
        do { canceller = try EchoCanceller(sampleRate: Int(Self.rate)) } catch {
            Log.write("audio: echo cancelling unavailable: \(error)")
            return nil
        }
    }

    private func stamp(_ time: AVAudioTime) -> Int64? {
        guard time.isHostTimeValid else {
            if !untimed {
                untimed = true
                Log.write("audio: a tap gave no host time; echo cancelling is off")
            }
            return nil
        }
        return Int64((AVAudioTime.seconds(forHostTime: time.hostTime) * Self.rate).rounded())
    }

    func played(_ samples: [Float], at time: AVAudioTime) {
        guard let stamp = stamp(time) else { return }
        lock.withLock {
            let start = played.place(samples.count, at: stamp)
            if reference.isEmpty || start < referenceStart {
                reference = []
                referenceStart = start
            }
            let offset = Int(start - referenceStart)
            if offset > reference.count {
                reference.append(contentsOf: repeatElement(0, count: offset - reference.count))
            } else {
                reference.removeLast(reference.count - offset)
            }
            reference.append(contentsOf: samples)
            if reference.count > Self.referenceLimit {
                let dropped = reference.count - Self.referenceLimit
                reference.removeFirst(dropped)
                referenceStart += Int64(dropped)
            }
        }
    }

    func forget() {
        lock.withLock { reference.removeAll() }
    }

    func clean(_ microphone: [Float], at time: AVAudioTime) -> [Float] {
        guard let stamp = stamp(time) else { return microphone }
        let start = heard.place(microphone.count, at: stamp)
        let paired: [Float] = lock.withLock {
            let first = Int(start - referenceStart)
            return (0..<microphone.count).map { index in
                let at = first + index
                return at >= 0 && at < reference.count ? reference[at] : 0
            }
        }
        do {
            return try canceller.process(microphone: microphone, reference: paired)
        } catch {
            if !failed {
                failed = true
                Log.write("audio: echo cancelling failed (\(error)); passing the microphone through")
            }
            return microphone
        }
    }
}
