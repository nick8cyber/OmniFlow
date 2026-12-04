import Foundation
import Accelerate
import os

private let localTranscriptionLog = OSLog(subsystem: "com.nick8cyber.omniflow", category: "LocalTranscription")

/// Local single-flight live-preview backend for on-device GigaAM-v4 (ADR-0013, spec 10 §8.8).
///
/// Streams 16 kHz mono Int16 PCM directly from `AudioRecorder`, coalescing chunks while
/// CoreML is busy, skipping idle inference on silence, rolling over windows longer than
/// 30 seconds via silence-valley cuts, and delivering stabilized updates on the main queue.
/// Final transcription always comes from the recorded 16 kHz WAV file (`providesFinalTranscript == false`).
final class GigaAMLiveTranscriptionService: RealtimeTranscriptBackend, @unchecked Sendable {
    typealias SampleTranscriber = @Sendable ([Float], GigaAMComputeMode) async throws -> String

    struct TimingConfiguration: Equatable, Sendable {
        let pollInterval: TimeInterval
        let minInitialSamples: Int
        let minStepSamples: Int
        let minCooldownSeconds: TimeInterval
        let maxCooldownSeconds: TimeInterval
        let silenceRMSThreshold: Float

        static let `default` = TimingConfiguration()

        init(pollInterval: TimeInterval = 0.08,
             minInitialSamples: Int = 6_400,
             minStepSamples: Int = 4_800,
             minCooldownSeconds: TimeInterval = 0.35,
             maxCooldownSeconds: TimeInterval = 1.20,
             silenceRMSThreshold: Float = 0.002) {
            self.pollInterval = pollInterval
            self.minInitialSamples = minInitialSamples
            self.minStepSamples = minStepSamples
            self.minCooldownSeconds = minCooldownSeconds
            self.maxCooldownSeconds = maxCooldownSeconds
            self.silenceRMSThreshold = silenceRMSThreshold
        }
    }

    var preferredInputSampleRate: Int { GigaAMModelCatalog.sampleRate }
    var providesFinalTranscript: Bool { false }

    var onPartialUpdate: ((String) -> Void)? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return partialUpdateHandler
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            partialUpdateHandler = newValue
        }
    }

    private let computeMode: GigaAMComputeMode
    private let timing: TimingConfiguration
    private let sampleTranscriber: SampleTranscriber

    private let lock = NSLock()
    private var partialUpdateHandler: ((String) -> Void)?
    private var isStarted = false
    private var isStopped = false
    private var activeWindowSamples: [Float] = []
    private var totalReceivedSamples = 0
    private var workerTask: Task<Void, Never>?

    init(computeMode: GigaAMComputeMode,
         timing: TimingConfiguration = .default,
         sampleTranscriber: @escaping SampleTranscriber = { samples, mode in
             try await GigaAMModelRuntime.shared.transcribeSamples(samples, computeMode: mode)
         }) {
        self.computeMode = computeMode
        self.timing = timing
        self.sampleTranscriber = sampleTranscriber
    }

    deinit {
        cancel()
    }

    func start() throws {
        lock.lock()
        guard !isStarted, !isStopped else {
            lock.unlock()
            return
        }
        isStarted = true
        let task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await self.runLoop()
        }
        workerTask = task
        lock.unlock()
    }

    func appendPCM16(_ data: Data) {
        let sampleCount = data.count / 2
        guard sampleCount > 0 else { return }

        lock.lock()
        let active = isStarted && !isStopped
        lock.unlock()
        guard active else { return }

        var decoded = [Float](repeating: 0, count: sampleCount)
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            for i in 0..<sampleCount {
                let low = UInt16(base.load(fromByteOffset: i * 2, as: UInt8.self))
                let high = UInt16(base.load(fromByteOffset: i * 2 + 1, as: UInt8.self))
                let value = Int16(bitPattern: low | (high << 8))
                decoded[i] = Float(value) / 32768.0
            }
        }

        lock.lock()
        defer { lock.unlock() }
        guard isStarted, !isStopped else { return }
        activeWindowSamples.append(contentsOf: decoded)
        totalReceivedSamples += sampleCount
    }

    func commitAndAwaitFinal() async throws -> String {
        cancel()
        return ""
    }

    func cancel() {
        lock.lock()
        isStopped = true
        activeWindowSamples.removeAll(keepingCapacity: false)
        partialUpdateHandler = nil
        let task = workerTask
        workerTask = nil
        lock.unlock()
        task?.cancel()
    }

    // MARK: - Single-flight preview loop

    private func runLoop() async {
        let accumulator = LiveTranscriptAccumulator()
        var lastProcessedTotalSamples = 0
        var hasSeenSpeech = false
        var settledAfterSpeech = false
        var lastEmittedText = ""

        while !Task.isCancelled {
            let state = snapshotState()
            if state.stopped { break }

            let newSamplesCount = state.totalReceived - lastProcessedTotalSamples
            let needsRollover = state.samples.count > GigaAMModelCatalog.maxWindowSamples

            if !needsRollover {
                if state.totalReceived < timing.minInitialSamples || newSamplesCount < timing.minStepSamples {
                    await sleepSeconds(timing.pollInterval)
                    continue
                }
            }

            let tailCount = min(max(0, newSamplesCount), state.samples.count)
            let tailSlice = state.samples.suffix(tailCount)
            let tailRMS = Self.rms(of: tailSlice)
            let hasSpeechInTail = tailRMS >= timing.silenceRMSThreshold

            if !hasSpeechInTail {
                if !hasSeenSpeech || settledAfterSpeech {
                    // Enforce the 30-second window bound even across long silent pauses
                    // without invoking CoreML on silence.
                    if state.samples.count > GigaAMModelCatalog.maxWindowSamples {
                        var currentSamples = state.samples
                        while currentSamples.count > GigaAMModelCatalog.maxWindowSamples {
                            if Task.isCancelled || isCurrentlyStopped() { return }
                            guard let firstRange = GigaAMMelExtractor.chunkRanges(for: currentSamples).first,
                                  firstRange.upperBound > 0 else {
                                break
                            }
                            let cut = firstRange.upperBound
                            accumulator.endSegment()
                            let afterTrim = consumePrefixFromActiveWindow(cut)
                            if afterTrim.stopped { return }
                            currentSamples = afterTrim.remaining
                        }
                    }
                    lastProcessedTotalSamples = state.totalReceived
                    await sleepSeconds(timing.pollInterval)
                    continue
                }
            } else {
                hasSeenSpeech = true
                settledAfterSpeech = false
            }

            let runStart = CFAbsoluteTimeGetCurrent()
            var didInvokeTranscriber = false

            do {
                var workingSamples = state.samples
                var processedTotal = state.totalReceived

                while workingSamples.count > GigaAMModelCatalog.maxWindowSamples {
                    try Task.checkCancellation()
                    guard let firstRange = GigaAMMelExtractor.chunkRanges(for: workingSamples).first,
                          firstRange.upperBound > 0 else {
                        break
                    }
                    let cut = firstRange.upperBound
                    let prefix = Array(workingSamples[0..<cut])
                    didInvokeTranscriber = true
                    let prefixText = try await sampleTranscriber(prefix, computeMode)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    try Task.checkCancellation()
                    if isCurrentlyStopped() { return }

                    if !prefixText.isEmpty {
                        accumulator.feedFinal(prefixText)
                        accumulator.endSegment()
                        publishIfNeeded(accumulator.current(), lastEmittedText: &lastEmittedText)
                    } else {
                        accumulator.endSegment()
                    }

                    let afterTrim = consumePrefixFromActiveWindow(cut)
                    if afterTrim.stopped { return }
                    workingSamples = afterTrim.remaining
                    processedTotal = afterTrim.totalReceived
                }

                if workingSamples.count >= GigaAMModelCatalog.winLength {
                    try Task.checkCancellation()
                    didInvokeTranscriber = true
                    let currentText = try await sampleTranscriber(workingSamples, computeMode)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    try Task.checkCancellation()
                    if isCurrentlyStopped() { return }

                    if !currentText.isEmpty {
                        accumulator.feedInterim(currentText)
                        publishIfNeeded(accumulator.current(), lastEmittedText: &lastEmittedText)
                    }
                    lastProcessedTotalSamples = processedTotal
                } else {
                    lastProcessedTotalSamples = max(
                        lastProcessedTotalSamples,
                        processedTotal - workingSamples.count
                    )
                }

                if !hasSpeechInTail {
                    settledAfterSpeech = true
                }
            } catch is CancellationError {
                break
            } catch {
                os_log(.error, log: localTranscriptionLog,
                       "on-device live preview stopped due to transcription error")
                break
            }

            if didInvokeTranscriber {
                let elapsed = max(0, CFAbsoluteTimeGetCurrent() - runStart)
                let cooldown = min(max(elapsed, timing.minCooldownSeconds), timing.maxCooldownSeconds)
                await sleepSeconds(cooldown)
            } else {
                await sleepSeconds(timing.pollInterval)
            }
        }
    }

    private func snapshotState() -> (stopped: Bool, samples: [Float], totalReceived: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (isStopped, activeWindowSamples, totalReceivedSamples)
    }

    private func isCurrentlyStopped() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return isStopped
    }

    private func consumePrefixFromActiveWindow(_ count: Int)
        -> (stopped: Bool, remaining: [Float], totalReceived: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard !isStopped else { return (true, [], totalReceivedSamples) }
        let toRemove = min(count, activeWindowSamples.count)
        if toRemove > 0 {
            activeWindowSamples.removeFirst(toRemove)
        }
        return (false, activeWindowSamples, totalReceivedSamples)
    }

    private func publishIfNeeded(_ text: String, lastEmittedText: inout String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != lastEmittedText else { return }
        lastEmittedText = trimmed
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let stopped = self.isStopped
            let handler = self.partialUpdateHandler
            self.lock.unlock()
            guard !stopped else { return }
            handler?(trimmed)
        }
    }

    private func sleepSeconds(_ seconds: TimeInterval) async {
        guard seconds > 0, !Task.isCancelled else { return }
        let nanos = UInt64((seconds * 1_000_000_000).rounded())
        guard nanos > 0 else { return }
        try? await Task.sleep(nanoseconds: nanos)
    }

    private static func rms(of samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var value: Float = 0
        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            vDSP_rmsqv(base, 1, &value, vDSP_Length(buffer.count))
        }
        return value
    }
}
