import Foundation

/// Deterministic unit tests for local on-device GigaAM-v4 live preview
/// (ADR-0013, spec 10 §2, §8.7–8.8, spec 32 §12c). Runs completely offline
/// without downloading the 483 MB CoreML model weights.
enum GigaAMLiveTranscriptionTests {
    static func run() {
        testBackendContractsAndDefaults()
        testAppendPCM16DecodingAndGuards()
        testSingleFlightCoalescingDropsIntermediateChunks()
        testSilenceFilterRunsOnceAfterSpeechThenSkips()
        testPartialUpdatesStabilizedOnMainQueue()
        testWindowRolloverOver30Seconds()
        testCooperativeCancellationAndCommitReturnsEmpty()
        testRuntimeTranscribeSamplesMissingModel()
    }

    // MARK: - 1. Backend contracts & defaults

    private static func testBackendContractsAndDefaults() {
        expectEqual(AppSettingsDefaults.onDeviceLivePreviewEnabled, true,
                    "onDeviceLivePreviewEnabled default must be true")

        let gigaService = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            sampleTranscriber: { _, _ in "" }
        )
        expectEqual(gigaService.preferredInputSampleRate, 16_000,
                    "GigaAM live preview expects 16 kHz PCM16")
        expectEqual(gigaService.providesFinalTranscript, false,
                    "GigaAM live preview never provides the authoritative final transcript")

        let geminiService = GeminiLiveTranscriptionService(
            config: .init(
                baseURL: "https://example.invalid",
                apiKey: "synthetic-key",
                model: "gemini-2.5-flash-native-audio-preview-12-2025",
                customVocabulary: "",
                sampleRate: 24_000
            )
        )
        expectEqual(geminiService.preferredInputSampleRate, 24_000,
                    "Gemini Live inherits 24 kHz default sample rate")
        expectEqual(geminiService.providesFinalTranscript, true,
                    "Gemini Live inherits providesFinalTranscript == true")

        let openAIService = RealtimeTranscriptionService(
            config: .init(
                baseURL: "https://example.invalid/v1",
                apiKey: "synthetic-key",
                model: "gpt-4o-transcribe",
                language: nil
            )
        )
        expectEqual(openAIService.preferredInputSampleRate, 24_000,
                    "OpenAI Realtime inherits 24 kHz default sample rate")
        expectEqual(openAIService.providesFinalTranscript, true,
                    "OpenAI Realtime inherits providesFinalTranscript == true")
    }

    // MARK: - 2. appendPCM16 decoding & guards

    private static func testAppendPCM16DecodingAndGuards() {
        let state = LockedBox<[[Float]]>([])
        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 320,
            minStepSamples: 320,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.02,
            silenceRMSThreshold: 0.002
        )

        let service = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { samples, _ in
                state.withLock { $0.append(samples) }
                return "decoded"
            }
        )

        // Calls before start() must be silently ignored.
        service.appendPCM16(makePCM16Data(repeating: 12_000, count: 640))

        do {
            try service.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }

        // Empty data and 1-byte chunks must be silently ignored.
        service.appendPCM16(Data())
        service.appendPCM16(Data([0x7F]))

        // Build exact boundary Int16 LE values + 320 loud samples + 1 trailing odd byte.
        var int16Samples: [Int16] = [-32768, 0, 16384, 32767]
        int16Samples.append(contentsOf: Array(repeating: Int16(8000), count: 320))
        var chunk = makePCM16Data(int16Samples)
        chunk.append(0xAB) // odd trailing byte must be dropped safely
        service.appendPCM16(chunk)

        let receivedFirst = waitUntil(timeout: 2.0) {
            state.withLock { !$0.isEmpty }
        }
        expect(receivedFirst, "sampleTranscriber should be invoked once valid PCM16 arrives")

        let captured = state.withLock { $0[0] }
        expectEqual(captured.count, 324,
                    "pre-start data, empty/1-byte chunks, and odd trailing byte must be ignored")
        expectApproximatelyEqual(Double(captured[0]), -1.0, accuracy: 1e-6, "-32768 maps to -1.0")
        expectApproximatelyEqual(Double(captured[1]), 0.0, accuracy: 1e-6, "0 maps to 0.0")
        expectApproximatelyEqual(Double(captured[2]), 0.5, accuracy: 1e-6, "16384 maps to 0.5")
        expectApproximatelyEqual(Double(captured[3]), 32767.0 / 32768.0, accuracy: 1e-6,
                                 "32767 maps to 32767/32768")
        for sample in captured {
            expect(sample >= -1.0 && sample < 1.0,
                   "decoded Float32 sample \(sample) must lie in [-1.0, 1.0)")
        }

        service.cancel()
        let countAfterCancel = state.withLock { $0.count }
        service.appendPCM16(makePCM16Data(repeating: 12_000, count: 1600))
        pumpMainRunLoop(for: 0.04)
        expectEqual(state.withLock { $0.count }, countAfterCancel,
                    "appendPCM16 after cancel() must not trigger further transcription")
    }

    // MARK: - 3. Single-flight coalescing (drop-while-busy)

    private static func testSingleFlightCoalescingDropsIntermediateChunks() {
        struct Tracker {
            var activeCalls = 0
            var maxConcurrentCalls = 0
            var callSampleCounts: [Int] = []
        }

        let tracker = LockedBox(Tracker())
        let enteredFirstCall = DispatchSemaphore(value: 0)
        let releaseFirstCall = LockedBox(false)

        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 1_600,
            minStepSamples: 1_600,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.02,
            silenceRMSThreshold: 0.002
        )

        let service = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { samples, _ in
                let callIndex = tracker.withLock { state -> Int in
                    state.activeCalls += 1
                    state.maxConcurrentCalls = max(state.maxConcurrentCalls, state.activeCalls)
                    state.callSampleCounts.append(samples.count)
                    return state.callSampleCounts.count
                }
                defer {
                    tracker.withLock { $0.activeCalls -= 1 }
                }
                if callIndex == 1 {
                    enteredFirstCall.signal()
                    for _ in 0..<400 {
                        if releaseFirstCall.withLock({ $0 }) || Task.isCancelled {
                            break
                        }
                        try? await Task.sleep(nanoseconds: 5_000_000)
                    }
                }
                return "call-\(callIndex)"
            }
        )

        do {
            try service.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }
        defer { service.cancel() }

        // Trigger initial slow call.
        service.appendPCM16(makePCM16Data(repeating: 6_000, count: 1_600))
        expectEqual(enteredFirstCall.wait(timeout: .now() + 2.0), .success,
                    "first transcriber call should start promptly")

        // Feed 5 chunks while the first call is blocked.
        for _ in 0..<5 {
            service.appendPCM16(makePCM16Data(repeating: 6_000, count: 1_600))
        }
        pumpMainRunLoop(for: 0.03)
        expectEqual(tracker.withLock { $0.callSampleCounts.count }, 1,
                    "no concurrent calls may start while a run is in flight")

        // Release the first call and wait for the single coalesced catch-up run.
        releaseFirstCall.withLock { $0 = true }
        let caughtUp = waitUntil(timeout: 2.0) {
            tracker.withLock { $0.callSampleCounts.count >= 2 }
        }
        expect(caughtUp, "one catch-up run should execute after slow run finishes")

        pumpMainRunLoop(for: 0.06)
        let finalState = tracker.withLock { $0 }
        expectEqual(finalState.maxConcurrentCalls, 1,
                    "single-flight invariant: maxConcurrentCalls must be 1")
        expectEqual(finalState.callSampleCounts.count, 2,
                    "intermediate chunks during slow call must coalesce into at most one catch-up run")
        expectEqual(finalState.callSampleCounts[0], 1_600,
                    "first call receives initial 1_600 samples")
        expectEqual(finalState.callSampleCounts[1], 9_600,
                    "coalesced catch-up call receives full accumulated 9_600 samples")
    }

    // MARK: - 4. Silence filter (one settling run, then 0 calls, including long silent rollover)

    private static func testSilenceFilterRunsOnceAfterSpeechThenSkips() {
        struct Tracker {
            var callCounts: [Int] = []
        }

        let tracker = LockedBox(Tracker())
        let emitted = LockedBox<[String]>([])

        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 1_600,
            minStepSamples: 1_600,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.02,
            silenceRMSThreshold: 0.002
        )

        let service = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { samples, _ in
                let index = tracker.withLock { state -> Int in
                    state.callCounts.append(samples.count)
                    return state.callCounts.count
                }
                if index <= 2 {
                    return "speech one"
                }
                return "speech two"
            }
        )
        service.onPartialUpdate = { text in
            emitted.withLock { $0.append(text) }
        }

        do {
            try service.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }
        defer { service.cancel() }

        // 1. Speech chunk triggers call #1.
        service.appendPCM16(makePCM16Data(repeating: 8_000, count: 1_600))
        expect(waitUntil(timeout: 2.0) { tracker.withLock { $0.callCounts.count == 1 } },
               "loud speech chunk should trigger call #1")

        // 2. First silent chunk triggers exactly one settling run (call #2).
        service.appendPCM16(makePCM16Data(repeating: 0, count: 1_600))
        expect(waitUntil(timeout: 2.0) { tracker.withLock { $0.callCounts.count == 2 } },
               "first silent chunk after speech should trigger one settling run")

        // 3. Subsequent silent chunks must trigger 0 calls.
        for _ in 0..<6 {
            service.appendPCM16(makePCM16Data(repeating: 0, count: 1_600))
        }
        pumpMainRunLoop(for: 0.08)
        expectEqual(tracker.withLock { $0.callCounts.count }, 2,
                    "continued silence after settling must not call sampleTranscriber")

        // 4. Long silent pause (> 480_000 samples) must rollover active window without calling CoreML.
        service.appendPCM16(makePCM16Data(repeating: 0, count: 500_000))
        pumpMainRunLoop(for: 0.08)
        expectEqual(tracker.withLock { $0.callCounts.count }, 2,
                    "long silent rollover (> 480_000 samples) must still execute 0 CoreML calls")

        // 5. New speech wakes decoding, receives bounded window <= 480_000, and preserves committed prefix.
        service.appendPCM16(makePCM16Data(repeating: 8_000, count: 1_600))
        expect(waitUntil(timeout: 2.0) { tracker.withLock { $0.callCounts.count == 3 } },
               "new speech after silence must wake sampleTranscriber")

        let counts = tracker.withLock { $0.callCounts }
        expect(counts[2] <= GigaAMModelCatalog.maxWindowSamples,
               "active window after silent rollover must stay <= 480_000 (got \(counts[2]))")

        expect(waitUntil(timeout: 2.0) { emitted.withLock { $0.last == "speech one speech two" } },
               "pre-silence text must stay committed across silent rollover and join with new speech")
    }

    // MARK: - 5. Stabilized onPartialUpdate on main queue

    private static func testPartialUpdatesStabilizedOnMainQueue() {
        let script = ["hello", "hello", "", "   \n  ", "hello world"]
        let callIndexBox = LockedBox(0)
        let updates = LockedBox<[(text: String, isMain: Bool)]>([])

        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 1_600,
            minStepSamples: 1_600,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.01,
            silenceRMSThreshold: 0.002
        )

        let service = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { _, _ in
                let idx = callIndexBox.withLock { current -> Int in
                    let value = current
                    current += 1
                    return value
                }
                return idx < script.count ? script[idx] : "hello world"
            }
        )

        service.onPartialUpdate = { text in
            updates.withLock { $0.append((text, Thread.isMainThread)) }
        }

        do {
            try service.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }
        defer { service.cancel() }

        for step in 1...script.count {
            service.appendPCM16(makePCM16Data(repeating: 7_000, count: 1_600))
            let completed = waitUntil(timeout: 2.0) {
                callIndexBox.withLock { $0 >= step }
            }
            expect(completed, "step \(step) should invoke sampleTranscriber")
            pumpMainRunLoop(for: 0.015)
        }

        pumpMainRunLoop(for: 0.03)
        let recorded = updates.withLock { $0 }
        expectEqual(recorded.map(\.text), ["hello", "hello world"],
                    "duplicate, empty, and whitespace-only updates must be suppressed without clearing preview")
        for item in recorded {
            expect(item.isMain, "onPartialUpdate must always be delivered on the main thread")
        }
    }

    // MARK: - 6. Window rollover > 480_000 samples (> 30 s)

    private static func testWindowRolloverOver30Seconds() {
        let callCounts = LockedBox<[Int]>([])
        let emitted = LockedBox<[String]>([])

        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 1_600,
            minStepSamples: 1_600,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.02,
            silenceRMSThreshold: 0.002
        )

        let service = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { samples, _ in
                callCounts.withLock { $0.append(samples.count) }
                if samples.count >= GigaAMModelCatalog.silenceSearchOffset {
                    return "first segment"
                }
                return "second segment"
            }
        )
        service.onPartialUpdate = { text in
            emitted.withLock { $0.append(text) }
        }

        do {
            try service.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }
        defer { service.cancel() }

        // 500_000 samples (> 30 s): loud 0..<420_000, silence valley 420_000..<440_000, loud 440_000..<500_000.
        var waveform = [Int16](repeating: 8_000, count: 500_000)
        for i in 420_000..<440_000 {
            waveform[i] = 0
        }
        service.appendPCM16(makePCM16Data(waveform))

        let combinedPublished = waitUntil(timeout: 2.0) {
            emitted.withLock { $0.last == "first segment second segment" }
        }
        expect(combinedPublished,
               "rollover should commit prefix and immediately decode remainder into joined text")

        let counts = callCounts.withLock { $0 }
        expect(counts.count >= 2, "rollover should decode prefix and remainder")
        for count in counts {
            expect(count <= GigaAMModelCatalog.maxWindowSamples,
                   "every CoreML call must stay <= 480_000 samples (got \(count))")
        }
        let cut = counts[0]
        expect(cut >= 420_000 && cut <= 440_000,
               "silence-valley cut (\(cut)) must land inside the quiet region 420_000...440_000")
        expectEqual(counts[1], 500_000 - cut,
                    "remainder decoded immediately after rollover must equal total - cut")

        // Additional speech chunk stays bounded within <= 480_000.
        service.appendPCM16(makePCM16Data(repeating: 8_000, count: 1_600))
        expect(waitUntil(timeout: 2.0) { callCounts.withLock { $0.count >= 3 } },
               "post-rollover chunk should decode normally")
        let nextCount = callCounts.withLock { $0[2] }
        expectEqual(nextCount, 500_000 - cut + 1_600,
                    "post-rollover active window should only contain remainder + new chunk")
        expect(nextCount <= GigaAMModelCatalog.maxWindowSamples,
               "post-rollover window must remain <= 480_000")
    }

    // MARK: - 7. Cooperative cancellation & commitAndAwaitFinal returns ""

    private static func testCooperativeCancellationAndCommitReturnsEmpty() {
        let timing = GigaAMLiveTranscriptionService.TimingConfiguration(
            pollInterval: 0.005,
            minInitialSamples: 1_600,
            minStepSamples: 1_600,
            minCooldownSeconds: 0.005,
            maxCooldownSeconds: 0.02,
            silenceRMSThreshold: 0.002
        )

        // Part A: cancel() interrupts in-flight transcriber and suppresses late onPartialUpdate.
        let enteredA = DispatchSemaphore(value: 0)
        let observedCancelA = LockedBox(false)
        let lateUpdatesA = LockedBox<[String]>([])

        let serviceA = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { _, _ in
                enteredA.signal()
                for _ in 0..<200 {
                    if Task.isCancelled {
                        observedCancelA.withLock { $0 = true }
                        throw CancellationError()
                    }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                return "should never emit"
            }
        )
        serviceA.onPartialUpdate = { text in
            lateUpdatesA.withLock { $0.append(text) }
        }

        do {
            try serviceA.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }

        serviceA.appendPCM16(makePCM16Data(repeating: 8_000, count: 1_600))
        expectEqual(enteredA.wait(timeout: .now() + 2.0), .success,
                    "transcriber should enter in-flight state before cancel()")

        serviceA.cancel()
        serviceA.cancel() // idempotency check

        expect(waitUntil(timeout: 2.0) { observedCancelA.withLock { $0 } },
               "in-flight sampleTranscriber must observe Task.isCancelled == true after cancel()")
        pumpMainRunLoop(for: 0.05)
        expectEqual(lateUpdatesA.withLock { $0 }.count, 0,
                    "no late onPartialUpdate callbacks may fire after cancel()")

        // Part B: commitAndAwaitFinal() cancels in-flight work and returns "".
        let enteredB = DispatchSemaphore(value: 0)
        let observedCancelB = LockedBox(false)
        let lateUpdatesB = LockedBox<[String]>([])

        let serviceB = GigaAMLiveTranscriptionService(
            computeMode: .cpuExact,
            timing: timing,
            sampleTranscriber: { _, _ in
                enteredB.signal()
                for _ in 0..<200 {
                    if Task.isCancelled {
                        observedCancelB.withLock { $0 = true }
                        throw CancellationError()
                    }
                    try? await Task.sleep(nanoseconds: 5_000_000)
                }
                return "late text"
            }
        )
        serviceB.onPartialUpdate = { text in
            lateUpdatesB.withLock { $0.append(text) }
        }

        do {
            try serviceB.start()
        } catch {
            expect(false, "start() should not throw: \(error)")
        }

        serviceB.appendPCM16(makePCM16Data(repeating: 8_000, count: 1_600))
        expectEqual(enteredB.wait(timeout: .now() + 2.0), .success,
                    "transcriber should enter in-flight state before commitAndAwaitFinal()")

        let commitResult = LockedBox<String?>(nil)
        let commitDone = DispatchSemaphore(value: 0)
        Task.detached {
            let text = (try? await serviceB.commitAndAwaitFinal()) ?? "unexpected-error"
            commitResult.withLock { $0 = text }
            commitDone.signal()
        }

        expectEqual(commitDone.wait(timeout: .now() + 2.0), .success,
                    "commitAndAwaitFinal() must return promptly")
        expectEqual(commitResult.withLock { $0 }, "",
                    "commitAndAwaitFinal() on GigaAMLiveTranscriptionService must return empty string")
        expect(waitUntil(timeout: 2.0) { observedCancelB.withLock { $0 } },
               "commitAndAwaitFinal() must cancel in-flight transcriber")
        pumpMainRunLoop(for: 0.05)
        expectEqual(lateUpdatesB.withLock { $0 }.count, 0,
                    "no late onPartialUpdate callbacks may fire after commitAndAwaitFinal()")
    }

    // MARK: - 8. GigaAMModelRuntime.transcribeSamples on empty directory

    private static func testRuntimeTranscribeSamplesMissingModel() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("omniflow-gigaam-live-test-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        } catch {
            expect(false, "could not create temporary directory: \(error)")
        }
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let runtime = GigaAMModelRuntime(modelDirectory: tempDir)
        let samples = [Float](repeating: 0.1, count: 1_600)
        let caughtError = LockedBox<Error?>(nil)
        let done = DispatchSemaphore(value: 0)

        Task.detached {
            do {
                _ = try await runtime.transcribeSamples(samples, computeMode: .cpuExact)
            } catch {
                caughtError.withLock { $0 = error }
            }
            done.signal()
        }

        expectEqual(done.wait(timeout: .now() + 2.0), .success,
                    "transcribeSamples must finish promptly on missing model")

        guard let error = caughtError.withLock({ $0 }) as? TranscriptionError else {
            expect(false, "expected TranscriptionError from transcribeSamples on empty directory")
            return
        }

        if GigaAMModelCatalog.isRuntimeSupported {
            if case .localModelNotInstalled = error {
                // Expected on macOS 15+.
            } else {
                expect(false, "expected .localModelNotInstalled on macOS 15+, got \(error)")
            }
        } else {
            if case .localModelInvalid(let message) = error {
                expectEqual(message, GigaAMModelCatalog.unsupportedRuntimeMessage,
                            "macOS < 15 must report unsupportedRuntimeMessage")
            } else {
                expect(false, "expected .localModelInvalid on macOS < 15, got \(error)")
            }
        }
    }

    // MARK: - Helpers

    private final class LockedBox<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T

        init(_ value: T) {
            self.value = value
        }

        func withLock<R>(_ body: (inout T) -> R) -> R {
            lock.lock()
            defer { lock.unlock() }
            return body(&value)
        }
    }

    private static func makePCM16Data(_ samples: [Int16]) -> Data {
        var data = Data(capacity: samples.count * 2)
        for sample in samples {
            var le = sample.littleEndian
            withUnsafeBytes(of: &le) { bytes in
                data.append(contentsOf: bytes)
            }
        }
        return data
    }

    private static func makePCM16Data(repeating sample: Int16, count: Int) -> Data {
        var data = Data(count: count * 2)
        let le = sample.littleEndian
        let low = UInt8(truncatingIfNeeded: le)
        let high = UInt8(truncatingIfNeeded: le >> 8)
        data.withUnsafeMutableBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            for i in 0..<count {
                base[i * 2] = low
                base[i * 2 + 1] = high
            }
        }
        return data
    }

    private static func waitUntil(timeout: TimeInterval, condition: () -> Bool) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            if condition() {
                return true
            }
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
        return condition()
    }

    private static func pumpMainRunLoop(for duration: TimeInterval) {
        let deadline = CFAbsoluteTimeGetCurrent() + duration
        while CFAbsoluteTimeGetCurrent() < deadline {
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
        }
    }
}
