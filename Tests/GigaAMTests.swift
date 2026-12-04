import Foundation
import CoreML
import CryptoKit

// Deterministic tests for the on-device GigaAM-v4 E2E RNN-T CoreML pipeline
// (spec 10 §8, spec 22 §4a, spec 32 §12b, ADR-0012): no network access, no
// 483 MB weights, no real user audio.
enum GigaAMTests {
    static func run() {
        testMelFrameCount()
        testFeaturesShapeAndPadding()
        testPeriodicHannWindow()
        testHTKMelFilterBank()
        testLogClampUsesNaturalLog()
        testSilenceValleyChunking()
        testTokenizerDecode()
        testGreedyDecodeBlankAndMultiSymbol()
        testGreedyDecodeCapsSymbolsPerStep()
        testStrideSafeTensorAccess()
        testArtifactManifestMatchesRevision()
        testChecksumRejectsOneByteCorruptionBeforeCompile()
        testOnDeviceProviderRouting()
        testLocalTranscriptionServiceContract()
        testRuntimeSupportRequiresMacOS15()
        testOnDeviceNoneIsolatesLLMCredentials()
        testLoadSamples16kMonoPCM16WAV()
        testLoadSamplesResamples48kStereoPCM16WAV()
    }

    // MARK: - 1. Mel frame count

    private static func testMelFrameCount() {
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 0), 0)
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 319), 0)
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 320), 1)
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 32_000), 199)
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 480_000), 2999)
        expectEqual(GigaAMMelExtractor.melFrameCount(sampleCount: 960_000), 2999)
    }

    // MARK: - 2. Features shape, padding, and short-input guard

    private static func testFeaturesShapeAndPadding() {
        let sine = makeSineSamples(count: 32_000, frequency: 440, amplitude: 0.5)
        let mel: GigaAMMelFeatures
        do {
            mel = try GigaAMMelExtractor.features(for: sine[...])
        } catch {
            fatalError("features(for:) unexpectedly threw: \(error)")
        }
        expectEqual(mel.melFrames, 199)
        expectEqual(mel.features.shape.map { $0.intValue }, [1, 64, 2999])
        expectEqual(mel.features.dataType, .float32)
        expectEqual(mel.length.shape.map { $0.intValue }, [1])
        expectEqual(mel.length.dataType, .int32)
        expectEqual(mel.length.dataPointer.assumingMemoryBound(to: Int32.self)[0], Int32(199))

        for m in 0..<64 {
            for t in 0..<199 {
                let value = try! GigaAMTranscriber.float(at: [0, m, t], in: mel.features)
                expect(value.isFinite, "mel feature at [0, \(m), \(t)] must be finite")
            }
            for t in 199..<2999 {
                let value = try! GigaAMTranscriber.float(at: [0, m, t], in: mel.features)
                expectEqual(value, Float(0), "padded tail must be zero at [0, \(m), \(t)]")
            }
        }

        // Input shorter than one 320-sample window must return "" without invoking CoreML.
        let shortSamples = makeSineSamples(count: 300, frequency: 440, amplitude: 0.5)
        let mock = MockGigaAMBackend()
        let tokenizer = makeSyntheticTokenizer()
        let result = try! GigaAMTranscriber.transcribe(samples: shortSamples,
                                                       backend: mock,
                                                       tokenizer: tokenizer)
        expectEqual(result, "")
        expectEqual(mock.encodeCalls, 0, "short audio must not call encoder")
        expectEqual(mock.decoderCalls, 0, "short audio must not call decoder")
        expectEqual(mock.jointCalls, 0, "short audio must not call joint")
    }

    // MARK: - 3. Periodic Hann window

    private static func testPeriodicHannWindow() {
        let window = GigaAMMelExtractor.periodicHannWindow()
        expectEqual(window.count, 320)
        expectApproximatelyEqual(Double(window[0]), 0.0, accuracy: 1e-6)
        expectApproximatelyEqual(Double(window[160]), 1.0, accuracy: 1e-6)
        expectApproximatelyEqual(Double(window[80]), 0.5, accuracy: 1e-6)
        for n in 1..<160 {
            expectApproximatelyEqual(Double(window[n]), Double(window[320 - n]), accuracy: 1e-6,
                                     "periodic Hann symmetry at n=\(n)")
        }
    }

    // MARK: - 4. 64 HTK mel filter bank

    private static func testHTKMelFilterBank() {
        let fb = GigaAMMelExtractor.htkMelFilterBank()
        let nFreqs = GigaAMModelCatalog.nFreqs
        let melBins = GigaAMModelCatalog.melBins
        expectEqual(fb.count, nFreqs * melBins)

        for value in fb {
            expect(value >= 0 && value <= 1, "filter coefficient must be in [0, 1], got \(value)")
        }

        for j in 0..<melBins {
            expectEqual(fb[0 * melBins + j], Float(0), "DC bin must be zero for filter \(j)")
            var maxVal: Float = 0
            for k in 0..<nFreqs {
                maxVal = max(maxVal, fb[k * melBins + j])
            }
            expect(maxVal > 0, "filter \(j) must have a non-zero coefficient")
        }

        // Nyquist boundary: HTK round-trip yields ~5.498e-15 in Float, never exact 0.
        expect(abs(fb[160 * melBins + 63]) < 1e-6, "FB[160, 63] must be near zero")

        // Peak of each filter j must sit in one of the two bins bracketing center freq f_{j+1}.
        let maxMel = GigaAMMelExtractor.hzToMelHTK(8000.0)
        for j in 0..<melBins {
            let centerHz = GigaAMMelExtractor.melToHzHTK(maxMel * Double(j + 1) / 65.0)
            let exactBin = centerHz * 160.0 / 8000.0
            let lowBin = Int(floor(exactBin))
            let highBin = Int(ceil(exactBin))
            var bestK = 0
            var bestVal: Float = -1
            for k in 0..<nFreqs {
                let v = fb[k * melBins + j]
                if v > bestVal {
                    bestVal = v
                    bestK = k
                }
            }
            expect(bestK == lowBin || bestK == highBin,
                   "filter \(j) peak bin \(bestK) must be \(lowBin) or \(highBin)")
        }

        expectApproximatelyEqual(
            GigaAMMelExtractor.hzToMelHTK(700.0),
            2595.0 * log10(2.0),
            accuracy: 1e-9,
            "HTK mel formula at 700 Hz"
        )
    }

    // MARK: - 5. Natural log and clamp

    private static func testLogClampUsesNaturalLog() {
        let zeros = [Float](repeating: 0, count: 32_000)
        let zeroMel = GigaAMMelExtractor.logMelSpectrogram(zeros[...])
        expectEqual(zeroMel.count, 199 * 64)
        let expectedFloor = logf(1e-9)
        for v in zeroMel {
            expectApproximatelyEqual(Double(v), Double(expectedFloor), accuracy: 1e-5,
                                     "silence must clamp to ln(1e-9)")
        }

        let sine = makeSineSamples(count: 32_000, frequency: 440, amplitude: 0.5)
        let sineMel = GigaAMMelExtractor.logMelSpectrogram(sine[...])
        let maxCeiling = logf(1e9)
        var hasAboveFloor = false
        for v in sineMel {
            expect(v.isFinite, "log-mel values must be finite")
            expect(v <= maxCeiling, "log-mel must not exceed ln(1e9)")
            if v > expectedFloor + 0.1 {
                hasAboveFloor = true
            }
        }
        expect(hasAboveFloor, "440 Hz sine must exceed noise floor in mel bins")
    }

    // MARK: - 6. Silence-valley chunking

    private static func testSilenceValleyChunking() {
        let exact30s = [Float](repeating: 0.1, count: 480_000)
        expectEqual(GigaAMMelExtractor.chunkRanges(for: exact30s), [0..<480_000])

        // 1,000,000 deterministic LCG noise samples with a silent valley at 440_000..<443_200.
        var samples = [Float](repeating: 0, count: 1_000_000)
        var state: UInt64 = 0x1234_5678_9ABC_DEF0
        for i in 0..<samples.count {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let norm = Float(Double(state >> 33) / Double(UInt32.max)) * 2.0 - 1.0
            samples[i] = norm * 0.5
        }
        for i in 440_000..<443_200 {
            samples[i] = 0
        }

        let ranges = GigaAMMelExtractor.chunkRanges(for: samples)
        expect(ranges.count >= 3, "1M samples must split into at least 3 chunks")
        expectEqual(ranges[0].lowerBound, 0)
        expectEqual(ranges[0].upperBound, 440_800,
                    "first cut must land at center of earliest fully silent window (440_000 + 800)")
        var cursor = 0
        for range in ranges {
            expectEqual(range.lowerBound, cursor, "chunks must be contiguous")
            expect(range.count <= GigaAMModelCatalog.maxWindowSamples,
                   "every chunk must fit inside 480_000 samples")
            cursor = range.upperBound
        }
        expectEqual(cursor, samples.count, "chunks must cover the entire buffer")

        // Verify chunk transcripts join with a single space.
        let mock = MockGigaAMBackend()
        mock.encodedLengthOverride = 1
        var chunkIndex = 0
        mock.jointProvider = { _, _, stepIndex in
            // Emit token 1 on chunk 0, token 4 on chunk 1, blank on chunk 2+.
            if stepIndex == 0 {
                let token: Int
                switch chunkIndex {
                case 0: token = 1
                case 1: token = 4
                default: token = GigaAMModelCatalog.blankID
                }
                return makeLogitsArray(bestIndex: token)
            }
            return makeLogitsArray(bestIndex: GigaAMModelCatalog.blankID)
        }
        mock.onEncode = { chunkIndex = mock.encodeCalls - 1 }

        let tokenizer = makeSyntheticTokenizer()
        let joined = try! GigaAMTranscriber.transcribe(samples: samples,
                                                       backend: mock,
                                                       tokenizer: tokenizer)
        expectEqual(mock.encodeCalls, ranges.count)
        expectEqual(joined, "При мир", "non-empty chunk transcripts must join with a single space")
    }

    // MARK: - 7. Tokenizer decode and validation

    private static func testTokenizerDecode() {
        let tokenizer = makeSyntheticTokenizer()
        let decoded = tokenizer.decode([1, 2, 3, 0, 4, 1024, -1])
        expectEqual(decoded, "Привет, мир")

        let invalidPieces = Array(tokenizer.pieces.prefix(1023))
        do {
            _ = try GigaAMTokenizer(pieces: invalidPieces)
            expect(false, "tokenizer with 1023 pieces must throw localModelInvalid")
        } catch let error as TranscriptionError {
            if case .localModelInvalid = error {
                // expected
            } else {
                expect(false, "expected localModelInvalid, got \(error)")
            }
        } catch {
            expect(false, "expected TranscriptionError.localModelInvalid, got \(error)")
        }
    }

    // MARK: - 8. Greedy RNN-T blank & multi-symbol step

    private static func testGreedyDecodeBlankAndMultiSymbol() {
        expectEqual(GigaAMTranscriber.validEncodedFrames(melFrames: 199, encodedLength: 750), 50)

        let sine = makeSineSamples(count: 32_000, frequency: 440, amplitude: 0.5)
        let features = try! GigaAMMelExtractor.features(for: sine[...])
        let mock = MockGigaAMBackend()
        mock.encodedLengthOverride = 750
        mock.jointProvider = { frameIndex, _, stepIndex in
            if frameIndex == 0 {
                switch stepIndex {
                case 0: return makeLogitsArray(bestIndex: 7)
                case 1: return makeLogitsArray(bestIndex: 9)
                default: return makeLogitsArray(bestIndex: GigaAMModelCatalog.blankID)
                }
            }
            return makeLogitsArray(bestIndex: GigaAMModelCatalog.blankID)
        }

        let tokens = try! GigaAMTranscriber.greedyDecode(features: features, backend: mock)
        expectEqual(tokens, [7, 9])
        expectEqual(mock.encodeCalls, 1)
        expectEqual(mock.decoderCalls, 3, "initial blank + 2 emitted tokens (blanks do not call decoder)")
        expectEqual(mock.decoderTokens, [Int32(1024), 7, 9])
        expectEqual(mock.jointCalls, 3 + 49, "3 calls on t=0 + 1 blank on each of remaining 49 frames")

        // Verify initial h_in/c_in are zero and subsequent steps receive previous h_out/c_out.
        expectEqual(mock.recordedHInFirstValues.count, 3)
        expectEqual(mock.recordedCInFirstValues.count, 3)
        expectEqual(mock.recordedHInFirstValues[0], Float(0), "initial h_in must be zero")
        expectEqual(mock.recordedCInFirstValues[0], Float(0), "initial c_in must be zero")
        expectEqual(mock.recordedHInFirstValues[1], mock.recordedHOutFirstValues[0],
                    "step 1 h_in must equal step 0 h_out")
        expectEqual(mock.recordedCInFirstValues[1], mock.recordedCOutFirstValues[0],
                    "step 1 c_in must equal step 0 c_out")
        expectEqual(mock.recordedHInFirstValues[2], mock.recordedHOutFirstValues[1],
                    "step 2 h_in must equal step 1 h_out")
        expectEqual(mock.recordedCInFirstValues[2], mock.recordedCOutFirstValues[1],
                    "step 2 c_in must equal step 1 c_out")
    }

    // MARK: - 9. Greedy RNN-T maxSymbolsPerStep cap and encodedLength bounds

    private static func testGreedyDecodeCapsSymbolsPerStep() {
        let sine = makeSineSamples(count: 32_000, frequency: 440, amplitude: 0.5)
        let features = try! GigaAMMelExtractor.features(for: sine[...])

        // Joint always emits token 5 -> capped at 10 per frame over 3 encoded frames = 30 tokens.
        let mock = MockGigaAMBackend()
        mock.encodedLengthOverride = 3
        mock.jointProvider = { _, _, _ in makeLogitsArray(bestIndex: 5) }

        let tokens = try! GigaAMTranscriber.greedyDecode(features: features, backend: mock)
        expectEqual(tokens.count, 30)
        expectEqual(tokens, Array(repeating: 5, count: 30))
        expectEqual(mock.decoderCalls, 1 + 30)
        expectEqual(mock.jointCalls, 30)

        // encodedLength smaller than formula takes the minimum.
        expectEqual(GigaAMTranscriber.validEncodedFrames(melFrames: 199, encodedLength: 12), 12)

        // encodedLength == 0 yields empty tokens with zero joint calls.
        let zeroMock = MockGigaAMBackend()
        zeroMock.encodedLengthOverride = 0
        zeroMock.jointProvider = { _, _, _ in makeLogitsArray(bestIndex: 5) }
        let emptyTokens = try! GigaAMTranscriber.greedyDecode(features: features, backend: zeroMock)
        expectEqual(emptyTokens, [])
        expectEqual(zeroMock.jointCalls, 0)
    }

    // MARK: - 10. Stride-safe MLMultiArray access

    private static func testStrideSafeTensorAccess() {
        let encHidden = GigaAMModelCatalog.encHidden
        let maxEncodedFrames = GigaAMModelCatalog.maxEncodedFrames
        let totalCount = encHidden * maxEncodedFrames

        // Allocate transposed [1, 768, 750] with strides [576_000, 1, 768].
        let rawEncoded = UnsafeMutablePointer<Float>.allocate(capacity: totalCount)
        for t in 0..<maxEncodedFrames {
            for c in 0..<encHidden {
                rawEncoded[c * 1 + t * encHidden] = Float(c + 1000 * t)
            }
        }
        let stridedEncoded = try! MLMultiArray(
            dataPointer: rawEncoded,
            shape: [1, NSNumber(value: encHidden), NSNumber(value: maxEncodedFrames)],
            dataType: .float32,
            strides: [NSNumber(value: totalCount), 1, NSNumber(value: encHidden)],
            deallocator: { ptr in ptr.deallocate() }
        )

        let sine = makeSineSamples(count: 32_000, frequency: 440, amplitude: 0.5)
        let features = try! GigaAMMelExtractor.features(for: sine[...])

        let mock = MockGigaAMBackend()
        mock.customEncodedArray = stridedEncoded
        mock.encodedLengthOverride = 3
        var capturedEncTValues: [[Float]] = []
        mock.jointProvider = { _, encT, _ in
            var row: [Float] = []
            row.reserveCapacity(encHidden)
            for c in 0..<encHidden {
                row.append(try! GigaAMTranscriber.float(at: [0, c], in: encT))
            }
            capturedEncTValues.append(row)
            return makeLogitsArray(bestIndex: GigaAMModelCatalog.blankID)
        }

        _ = try! GigaAMTranscriber.greedyDecode(features: features, backend: mock)
        expectEqual(capturedEncTValues.count, 3)
        for t in 0..<3 {
            for c in [0, 1, 383, 767] {
                expectEqual(capturedEncTValues[t][c], Float(c + 1000 * t),
                            "enc_t must honor non-contiguous strides at t=\(t), c=\(c)")
            }
        }

        // Non-contiguous logits [1, 1025] with strides [2050, 2].
        let numClasses = GigaAMModelCatalog.numClasses
        let rawLogits = UnsafeMutablePointer<Float>.allocate(capacity: numClasses * 2)
        for i in 0..<(numClasses * 2) {
            rawLogits[i] = -10.0
        }
        rawLogits[77 * 2] = 4.25
        // Place a larger sentinel in an unindexed odd slot to ensure stride 2 is respected.
        rawLogits[77 * 2 + 1] = 999.0
        let stridedLogits = try! MLMultiArray(
            dataPointer: rawLogits,
            shape: [1, NSNumber(value: numClasses)],
            dataType: .float32,
            strides: [NSNumber(value: numClasses * 2), 2],
            deallocator: { ptr in ptr.deallocate() }
        )
        expectEqual(try! GigaAMTranscriber.argmax(logits: stridedLogits), 77)

        // Tie must return the smaller index.
        rawLogits[12 * 2] = 4.25
        expectEqual(try! GigaAMTranscriber.argmax(logits: stridedLogits), 12,
                    "argmax tie must return the smaller index")

        // Non-standard strided features read via float(at:in:).
        let rawFeat = UnsafeMutablePointer<Float>.allocate(capacity: 2 * 3 * 2)
        for i in 0..<(2 * 3 * 2) { rawFeat[i] = -1.0 }
        rawFeat[1 * 6 + 2 * 2] = 3.5
        let stridedFeat = try! MLMultiArray(
            dataPointer: rawFeat,
            shape: [1, 2, 3],
            dataType: .float32,
            strides: [12, 6, 2],
            deallocator: { ptr in ptr.deallocate() }
        )
        expectEqual(try! GigaAMTranscriber.float(at: [0, 1, 2], in: stridedFeat), Float(3.5))
    }

    // MARK: - 11. Artifact manifest integrity

    private static func testArtifactManifestMatchesRevision() {
        let artifacts = GigaAMModelCatalog.artifacts
        expectEqual(artifacts.count, 11)
        expectEqual(GigaAMModelCatalog.revision, "4501b92b55f6a6d22adc2bbd3f58491b999e0d32")
        expectEqual(GigaAMModelCatalog.totalByteCount, Int64(483_142_745))

        let sumBytes = artifacts.reduce(Int64(0)) { $0 + $1.byteCount }
        expectEqual(sumBytes, GigaAMModelCatalog.totalByteCount)

        let hexChars = CharacterSet(charactersIn: "0123456789abcdef")
        var seenPaths = Set<String>()
        for artifact in artifacts {
            expect(seenPaths.insert(artifact.relativePath).inserted,
                   "duplicate relativePath: \(artifact.relativePath)")
            expectEqual(artifact.sha256.count, 64, "SHA-256 must be 64 hex chars for \(artifact.relativePath)")
            expect(artifact.sha256.unicodeScalars.allSatisfy { hexChars.contains($0) },
                   "SHA-256 must be lowercase hex for \(artifact.relativePath)")
            let expectedURL = "https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/\(GigaAMModelCatalog.revision)/\(artifact.relativePath)"
            expectEqual(artifact.remoteURL.absoluteString, expectedURL)
        }

        // Verify key verified rows (#5 encoder weights and #7 decoder model).
        expectEqual(artifacts[4].relativePath,
                    "GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin")
        expectEqual(artifacts[4].byteCount, Int64(474_624_576))
        expectEqual(artifacts[4].sha256,
                    "4b603bf7fd65eb51f271b4104afcf6345ec6f3c46fc559cb4551a9cd4e9fd6f8")

        expectEqual(artifacts[6].relativePath,
                    "GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/model.mlmodel")
        expectEqual(artifacts[6].byteCount, Int64(4952))
        expectEqual(artifacts[6].sha256,
                    "6c38066ce00c07e8f7b09204b62dfd0a7a377d59d1c98b8a8bba3791951c9e4b")
    }

    // MARK: - 12. SHA-256 verification before compileModel

    private static func testChecksumRejectsOneByteCorruptionBeforeCompile() {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory.appendingPathComponent("omniflow-gigaam-test-\(UUID().uuidString)",
                                                                 isDirectory: true)
        defer { try? fm.removeItem(at: rootDir) }

        let syntheticPayloads: [(String, Data)] = [
            ("model_info.json", Data("{\"synthetic\":true}".utf8)),
            ("tokens.json", Data("[\"synthetic\"]".utf8)),
            ("GigaAMv4Encoder.mlpackage/Manifest.json", Data("encoder-manifest-synthetic".utf8)),
            ("GigaAMv4DecoderStep.mlpackage/Manifest.json", Data("decoder-manifest-synthetic".utf8)),
            ("GigaAMv4JointStep.mlpackage/Manifest.json", Data("joint-manifest-synthetic".utf8)),
        ]

        func populateStaging(_ staging: URL) -> [GigaAMArtifactFile] {
            var list: [GigaAMArtifactFile] = []
            for (path, data) in syntheticPayloads {
                let url = staging.appendingPathComponent(path)
                try! fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try! data.write(to: url)
                let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                list.append(GigaAMArtifactFile(relativePath: path, byteCount: Int64(data.count), sha256: digest))
            }
            return list
        }

        // Case A: valid staging -> verifyArtifact passes, compileModel runs 3 times.
        let okStaging = rootDir.appendingPathComponent("ok-staging", isDirectory: true)
        let okModel = rootDir.appendingPathComponent("ok-model", isDirectory: true)
        let artifacts = populateStaging(okStaging)
        for artifact in artifacts {
            try! GigaAMModelManager.verifyArtifact(artifact,
                                                   at: okStaging.appendingPathComponent(artifact.relativePath))
        }
        var compileCalls = 0
        try! GigaAMModelManager.installVerifiedArtifacts(
            stagingDirectory: okStaging,
            modelDirectory: okModel,
            artifacts: artifacts
        ) { packageURL in
            compileCalls += 1
            let compiled = rootDir.appendingPathComponent("tmp-compiled-\(compileCalls)-\(packageURL.lastPathComponent)",
                                                          isDirectory: true)
            try fm.createDirectory(at: compiled, withIntermediateDirectories: true)
            return compiled
        }
        expectEqual(compileCalls, 3, "valid install must compile all 3 packages")
        expect(fm.fileExists(atPath: okModel.appendingPathComponent("Compiled/GigaAMv4Encoder.mlmodelc").path),
               "compiled encoder must exist")
        expect(fm.fileExists(atPath: okModel.appendingPathComponent("tokens.json").path),
               "tokens.json must be copied")
        expect(fm.fileExists(atPath: okModel.appendingPathComponent("model_info.json").path),
               "model_info.json must be copied")

        // Case B: 1-byte flip in the last artifact -> fails BEFORE compileModel, Compiled/ not created.
        let flippedStaging = rootDir.appendingPathComponent("flipped-staging", isDirectory: true)
        let flippedModel = rootDir.appendingPathComponent("flipped-model", isDirectory: true)
        let flippedArtifacts = populateStaging(flippedStaging)
        let targetURL = flippedStaging.appendingPathComponent(flippedArtifacts.last!.relativePath)
        var corrupted = try! Data(contentsOf: targetURL)
        corrupted[0] ^= 0x01
        try! corrupted.write(to: targetURL)

        var flippedCompileCalls = 0
        do {
            try GigaAMModelManager.installVerifiedArtifacts(
                stagingDirectory: flippedStaging,
                modelDirectory: flippedModel,
                artifacts: flippedArtifacts
            ) { _ in
                flippedCompileCalls += 1
                return rootDir
            }
            expect(false, "1-byte corruption must throw localModelInvalid")
        } catch let error as TranscriptionError {
            if case .localModelInvalid = error {
                // expected
            } else {
                expect(false, "expected localModelInvalid, got \(error)")
            }
        } catch {
            expect(false, "expected TranscriptionError.localModelInvalid, got \(error)")
        }
        expectEqual(flippedCompileCalls, 0, "compileModel must not be called when checksum fails")
        expect(!fm.fileExists(atPath: flippedModel.appendingPathComponent("Compiled").path),
               "Compiled/ must not be created when checksum fails")

        // Case C: 1-byte truncation -> fails BEFORE compileModel, Compiled/ not created.
        let truncatedStaging = rootDir.appendingPathComponent("truncated-staging", isDirectory: true)
        let truncatedModel = rootDir.appendingPathComponent("truncated-model", isDirectory: true)
        let truncatedArtifacts = populateStaging(truncatedStaging)
        let truncURL = truncatedStaging.appendingPathComponent(truncatedArtifacts[2].relativePath)
        var truncated = try! Data(contentsOf: truncURL)
        truncated.removeLast()
        try! truncated.write(to: truncURL)

        var truncatedCompileCalls = 0
        do {
            try GigaAMModelManager.installVerifiedArtifacts(
                stagingDirectory: truncatedStaging,
                modelDirectory: truncatedModel,
                artifacts: truncatedArtifacts
            ) { _ in
                truncatedCompileCalls += 1
                return rootDir
            }
            expect(false, "1-byte truncation must throw localModelInvalid")
        } catch let error as TranscriptionError {
            if case .localModelInvalid = error {
                // expected
            } else {
                expect(false, "expected localModelInvalid, got \(error)")
            }
        } catch {
            expect(false, "expected TranscriptionError.localModelInvalid, got \(error)")
        }
        expectEqual(truncatedCompileCalls, 0, "compileModel must not be called when size check fails")
        expect(!fm.fileExists(atPath: truncatedModel.appendingPathComponent("Compiled").path),
               "Compiled/ must not be created when size check fails")
    }

    // MARK: - 13. On-device provider routing

    private static func testOnDeviceProviderRouting() {
        expectEqual(AIProvider.onDevice.rawValue, "onDevice")
        expectEqual(AIProvider.onDevice.title, "On-Device (GigaAM-v4)")
        expectEqual(AIProvider.onDevice.sfSymbol, "waveform.and.mic")
        expectEqual(AIProvider.onDeviceBatchModel, "gigaam-v4-e2e-rnnt")

        expectEqual(AIProvider.migrate(stored: "onDevice", transcriptionModel: "whisper-large-v3"),
                    .onDevice)
        expectEqual(AIProvider.migrate(stored: nil, transcriptionModel: "gigaam-v4-e2e-rnnt"),
                    .onDevice)

        expectEqual(AIProvider.adjustedBatchModel(current: "whisper-large-v3", provider: .onDevice),
                    "gigaam-v4-e2e-rnnt")
        expectEqual(AIProvider.adjustedBatchModel(current: "gigaam-v4-e2e-rnnt", provider: .openAICompatible),
                    "whisper-large-v3")
        expectEqual(AIProvider.adjustedBatchModel(current: "gigaam-v4-e2e-rnnt", provider: .gemini),
                    "gemini-3.5-transcribe")
        expectEqual(AIProvider.adjustedLiveModel(current: "gemini-3.5-transcribe-live", provider: .onDevice),
                    "")

        expect(AIProvider.onDevice.skipsLLMCleanup(geminiTranscriptionMode: .smart,
                                                  onDeviceLLMBackend: .none),
               "onDevice + none must skip LLM cleanup")
        expect(!AIProvider.onDevice.skipsLLMCleanup(geminiTranscriptionMode: .smart,
                                                   onDeviceLLMBackend: .gemini),
               "onDevice + gemini backend must run LLM cleanup")
        expect(!AIProvider.onDevice.skipsLLMCleanup(geminiTranscriptionMode: .smart,
                                                   onDeviceLLMBackend: .openAICompatible),
               "onDevice + openAICompatible backend must run LLM cleanup")

        expect(!AIProvider.onDevice.hasLLMBackend(onDeviceLLMBackend: .none),
               "onDevice + none has no LLM backend")
        expect(AIProvider.onDevice.hasLLMBackend(onDeviceLLMBackend: .gemini),
               "onDevice + gemini has an LLM backend")
        expect(AIProvider.onDevice.hasLLMBackend(onDeviceLLMBackend: .openAICompatible),
               "onDevice + openAICompatible has an LLM backend")
        expect(AIProvider.gemini.hasLLMBackend(onDeviceLLMBackend: .none),
               "gemini always has an LLM backend")
        expect(AIProvider.openAICompatible.hasLLMBackend(onDeviceLLMBackend: .none),
               "openAICompatible always has an LLM backend")

        expectEqual(OnDeviceLLMBackend.none.llmProvider, nil)
        expectEqual(OnDeviceLLMBackend.gemini.llmProvider, .gemini)
        expectEqual(OnDeviceLLMBackend.openAICompatible.llmProvider, .openAICompatible)
        expectEqual(OnDeviceLLMBackend.storageKey, "on_device_llm_backend")

        expectEqual(GigaAMComputeMode.storageKey, "gigaam_compute_mode")
        expectEqual(GigaAMComputeMode.cpuExact.encoderComputeUnits, .cpuOnly)
        expectEqual(GigaAMComputeMode.cpuExact.headComputeUnits, .cpuOnly)
        expectEqual(GigaAMComputeMode.neuralEngine.encoderComputeUnits, .cpuAndNeuralEngine)
        expectEqual(GigaAMComputeMode.neuralEngine.headComputeUnits, .cpuOnly)

        expect(GigaAMModelCatalog.handlesModel("  GigaAM-V4-E2E-RNNT "),
               "handlesModel must trim and match case-insensitively")
        expect(!GigaAMModelCatalog.handlesModel("whisper-large-v3"),
               "handlesModel must reject non-GigaAM models")
        expect(ModelConfiguration.transcriptionModels.contains("gigaam-v4-e2e-rnnt"),
               "ModelConfiguration.transcriptionModels must list gigaam-v4-e2e-rnnt")
    }

    // MARK: - 14. Local TranscriptionService contract & error wording

    private static func testLocalTranscriptionServiceContract() {
        // Empty apiKey and baseURL must succeed for GigaAM, and fail for cloud models.
        _ = try! TranscriptionService(apiKey: "", baseURL: "", transcriptionModel: "gigaam-v4-e2e-rnnt")
        expectThrows(try TranscriptionService(apiKey: "", baseURL: "", transcriptionModel: "whisper-large-v3"),
                     "empty baseURL must throw invalidBaseURL for cloud models")

        expectEqual(TranscriptionService.transcriptionAttempts(forModel: "gigaam-v4-e2e-rnnt"), 1)
        expectEqual(TranscriptionService.transcriptionAttempts(forModel: "whisper-large-v3"), 3)

        expectEqual(TranscriptionService.effectiveTimeoutSeconds(forModel: "gigaam-v4-e2e-rnnt", configuredSeconds: 20), 60)
        expectEqual(TranscriptionService.effectiveTimeoutSeconds(forModel: "gigaam-v4-e2e-rnnt", configuredSeconds: 90), 90)
        expectEqual(TranscriptionService.effectiveTimeoutSeconds(forModel: "whisper-large-v3", configuredSeconds: 20), 20)

        // Single attempt with empty result must invoke operation once and throw emptyTranscript.
        let semaphore = DispatchSemaphore(value: 0)
        var calls = 0
        var caughtEmpty = false
        Task.detached {
            do {
                _ = try await TranscriptionService.transcribeWithRetries(attempts: 1) {
                    calls += 1
                    return ""
                }
            } catch TranscriptionError.emptyTranscript {
                caughtEmpty = true
            } catch {
                // unexpected
            }
            semaphore.signal()
        }
        semaphore.wait()
        expectEqual(calls, 1, "local model attempts == 1 must not retry empty transcript")
        expect(caughtEmpty, "empty result on single attempt must throw emptyTranscript")

        let localErrors: [TranscriptionError] = [
            .localModelNotInstalled,
            .localModelInvalid("synthetic invalid"),
            .localInferenceFailed("synthetic failure"),
        ]
        for err in localErrors {
            expect(!TranscriptionService.isRetryableTranscriptionError(err),
                   "local error must not be retryable: \(err)")
            expect(err.isLocalModelError, "local error must report isLocalModelError == true")
        }
        expect(!TranscriptionError.emptyTranscript.isLocalModelError,
               "emptyTranscript is not a local model error")
        expect(!TranscriptionError.transcriptionTimedOut(20).isLocalModelError,
               "transcriptionTimedOut is not a local model error")
        expect(!TranscriptionError.httpStatus(500, "err").isLocalModelError,
               "httpStatus is not a local model error")

        // Local timeout must be a non-retryable localInferenceFailed error, not transcriptionTimedOut.
        let localTimeout = TranscriptionService.timeoutError(forModel: "gigaam-v4-e2e-rnnt", timeoutSeconds: 60)
        expect(localTimeout.isLocalModelError, "local timeout must be a local model error")
        expect(!TranscriptionService.isRetryableTranscriptionError(localTimeout),
               "local timeout must not be retryable")
        if case .localInferenceFailed(let msg) = localTimeout {
            expectEqual(msg, "Transcription timed out — try again.")
        } else {
            expect(false, "expected localInferenceFailed for local timeout, got \(localTimeout)")
        }

        let cloudTimeout = TranscriptionService.timeoutError(forModel: "whisper-large-v3", timeoutSeconds: 20)
        expect(!cloudTimeout.isLocalModelError, "cloud timeout must not be a local model error")
        if case .transcriptionTimedOut(let seconds) = cloudTimeout {
            expectEqual(seconds, 20)
        } else {
            expect(false, "expected transcriptionTimedOut for cloud timeout, got \(cloudTimeout)")
        }

        // Network-heuristic guard: no local error message may contain offline/network triggers;
        // "timed out" is permitted only in the local timeout error.
        let forbiddenNetworkPhrases = [
            "offline", "network", "internet connection", "not connected", "cannot find host",
        ]
        for err in localErrors + [localTimeout] {
            let desc = err.localizedDescription.lowercased()
            for phrase in forbiddenNetworkPhrases {
                expect(!desc.contains(phrase),
                       "local error must not contain network heuristic trigger '\(phrase)': \(desc)")
            }
        }
        for err in localErrors {
            let desc = err.localizedDescription.lowercased()
            expect(!desc.contains("timed out") && !desc.contains("timeout"),
                   "non-timeout local error must not contain timeout phrase: \(desc)")
        }
    }

    // MARK: - 15. Runtime macOS 15.0+ gate for CoreML8 weights

    private static func testRuntimeSupportRequiresMacOS15() {
        expectEqual(GigaAMModelCatalog.minimumMacOSMajorVersion, 15)
        expect(!GigaAMModelCatalog.isRuntimeSupported(osMajorVersion: 13),
               "macOS 13 must not be marked runtime-supported for CoreML8 weights")
        expect(!GigaAMModelCatalog.isRuntimeSupported(osMajorVersion: 14),
               "macOS 14 must not be marked runtime-supported for CoreML8 weights")
        expect(GigaAMModelCatalog.isRuntimeSupported(osMajorVersion: 15),
               "macOS 15 must be marked runtime-supported")
        expect(GigaAMModelCatalog.isRuntimeSupported(osMajorVersion: 26),
               "macOS 26 must be marked runtime-supported")

        expectEqual(GigaAMModelCatalog.unsupportedRuntimeMessage,
                    "On-device GigaAM-v4 requires macOS 15 or newer.")
        let lowerMsg = GigaAMModelCatalog.unsupportedRuntimeMessage.lowercased()
        expect(!lowerMsg.contains("offline") && !lowerMsg.contains("network"),
               "unsupportedRuntimeMessage must not contain offline/network triggers")
        expectEqual(GigaAMModelCatalog.unsupportedRuntimeHint, "Requires macOS 15 or later")
    }

    // MARK: - 16. On-device + none isolates LLM URL and credentials

    private static func testOnDeviceNoneIsolatesLLMCredentials() {
        expectEqual(AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .none), nil)
        expectEqual(AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .gemini), .gemini)
        expectEqual(AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .openAICompatible),
                    .openAICompatible)

        for backend in OnDeviceLLMBackend.allCases {
            expectEqual(AIProvider.gemini.effectiveLLMProvider(onDeviceLLMBackend: backend), .gemini)
            expectEqual(AIProvider.openAICompatible.effectiveLLMProvider(onDeviceLLMBackend: backend),
                        .openAICompatible)
        }

        for provider in AIProvider.allCases {
            for backend in OnDeviceLLMBackend.allCases {
                let effective = provider.effectiveLLMProvider(onDeviceLLMBackend: backend)
                expectEqual(effective != nil,
                            provider.hasLLMBackend(onDeviceLLMBackend: backend),
                            "effectiveLLMProvider != nil must match hasLLMBackend for \(provider)/\(backend)")
            }
        }

        let syntheticMainKey = "synthetic-main-key"
        let syntheticTranscriptionKey = "synthetic-transcription-key"
        let customBaseURL = "https://llm.example.invalid/v1"

        // nil and .onDevice must always isolate stored credentials and custom URLs.
        let inactiveProviders: [AIProvider?] = [
            nil,
            .onDevice,
            AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .none),
        ]
        for inactive in inactiveProviders {
            expectEqual(AIProvider.resolveLLMBaseURL(provider: inactive, apiBaseURL: customBaseURL), "")
            expectEqual(AIProvider.resolveLLMBaseURL(provider: inactive, apiBaseURL: ""), "")
            expectEqual(AIProvider.resolveLLMAPIKey(provider: inactive,
                                                    apiBaseURL: customBaseURL,
                                                    apiKey: syntheticMainKey,
                                                    transcriptionAPIKey: syntheticTranscriptionKey),
                        "")
            expectEqual(AIProvider.resolveLLMAPIKey(provider: inactive,
                                                    apiBaseURL: "",
                                                    apiKey: syntheticMainKey,
                                                    transcriptionAPIKey: syntheticTranscriptionKey),
                        "")
        }

        // Hybrid & cloud routing remains intact.
        expectEqual(AIProvider.resolveLLMBaseURL(provider: .gemini, apiBaseURL: ""),
                    AIProvider.geminiValidationBaseURL)
        expectEqual(AIProvider.resolveLLMAPIKey(provider: .gemini,
                                                apiBaseURL: "",
                                                apiKey: syntheticMainKey,
                                                transcriptionAPIKey: syntheticTranscriptionKey),
                    syntheticTranscriptionKey)
        expectEqual(AIProvider.resolveLLMAPIKey(provider: .gemini,
                                                apiBaseURL: "",
                                                apiKey: syntheticMainKey,
                                                transcriptionAPIKey: ""),
                    syntheticMainKey)
        expectEqual(AIProvider.resolveLLMBaseURL(provider: .openAICompatible, apiBaseURL: ""),
                    AIProvider.defaultLLMBaseURL)
        expectEqual(AIProvider.resolveLLMBaseURL(provider: .openAICompatible,
                                                 apiBaseURL: " \(customBaseURL) "),
                    customBaseURL)
        expectEqual(AIProvider.resolveLLMAPIKey(provider: .openAICompatible,
                                                apiBaseURL: customBaseURL,
                                                apiKey: syntheticMainKey,
                                                transcriptionAPIKey: syntheticTranscriptionKey),
                    syntheticMainKey)
        expectEqual(AIProvider.resolveLLMAPIKey(provider: .openAICompatible,
                                                apiBaseURL: "",
                                                apiKey: syntheticMainKey,
                                                transcriptionAPIKey: syntheticTranscriptionKey),
                    syntheticMainKey)
    }

    // MARK: - 17. loadSamples(from:) 16 kHz mono PCM16 WAV (fast path EOF regression)

    private static func testLoadSamples16kMonoPCM16WAV() {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory.appendingPathComponent("omniflow-gigaam-wav-mono-\(UUID().uuidString)",
                                                                 isDirectory: true)
        try! fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        // Shorter than one 65_536-frame chunk.
        let shortURL = rootDir.appendingPathComponent("short_16k_mono.wav")
        try! writeSyntheticPCM16WAV(to: shortURL, sampleRate: 16_000, channels: 1, frameCount: 24_000)
        let shortSamples: [Float]
        do {
            shortSamples = try GigaAMMelExtractor.loadSamples(from: shortURL)
        } catch {
            fatalError("loadSamples(from:) unexpectedly threw for 24_000-frame 16 kHz mono WAV: \(error)")
        }
        expectEqual(shortSamples.count, 24_000, "short 16 kHz mono WAV must return exact sample count")
        var shortPeak: Float = 0
        for sample in shortSamples {
            expect(sample.isFinite && sample >= -1.0 && sample <= 1.0,
                   "short mono sample must be finite in [-1, 1], got \(sample)")
            shortPeak = max(shortPeak, abs(sample))
        }
        expect(shortPeak > 0.4, "short mono WAV must preserve synthetic sine amplitude")

        // Longer than one 65_536-frame chunk.
        let longURL = rootDir.appendingPathComponent("long_16k_mono.wav")
        try! writeSyntheticPCM16WAV(to: longURL, sampleRate: 16_000, channels: 1, frameCount: 70_000)
        let longSamples: [Float]
        do {
            longSamples = try GigaAMMelExtractor.loadSamples(from: longURL)
        } catch {
            fatalError("loadSamples(from:) unexpectedly threw for 70_000-frame 16 kHz mono WAV: \(error)")
        }
        expectEqual(longSamples.count, 70_000, "multi-chunk 16 kHz mono WAV must return exact sample count")
        var longPeak: Float = 0
        for sample in longSamples {
            expect(sample.isFinite && sample >= -1.0 && sample <= 1.0,
                   "long mono sample must be finite in [-1, 1], got \(sample)")
            longPeak = max(longPeak, abs(sample))
        }
        expect(longPeak > 0.4, "multi-chunk mono WAV must preserve synthetic sine amplitude")
    }

    // MARK: - 18. loadSamples(from:) 48 kHz stereo PCM16 WAV (AVAudioConverter EOF regression)

    private static func testLoadSamplesResamples48kStereoPCM16WAV() {
        let fm = FileManager.default
        let rootDir = fm.temporaryDirectory.appendingPathComponent("omniflow-gigaam-wav-stereo-\(UUID().uuidString)",
                                                                 isDirectory: true)
        try! fm.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: rootDir) }

        // Single input chunk (48_000 frames @ 48 kHz = 1.0 s -> ~16_000 samples @ 16 kHz).
        let stereoURL = rootDir.appendingPathComponent("48k_stereo_1s.wav")
        try! writeSyntheticPCM16WAV(to: stereoURL, sampleRate: 48_000, channels: 2, frameCount: 48_000)
        let samples: [Float]
        do {
            samples = try GigaAMMelExtractor.loadSamples(from: stereoURL)
        } catch {
            fatalError("loadSamples(from:) unexpectedly threw for 48 kHz stereo WAV: \(error)")
        }
        expect(abs(samples.count - 16_000) <= 512,
               "48 kHz 1 s stereo WAV must resample to ~16_000 samples, got \(samples.count)")
        var peak: Float = 0
        for sample in samples {
            expect(sample.isFinite, "resampled sample must be finite, got \(sample)")
            peak = max(peak, abs(sample))
        }
        expect(peak > 0.2, "resampled 48 kHz stereo WAV must preserve synthetic sine signal")

        // Multi-chunk input (72_000 frames > 65_536 @ 48 kHz = 1.5 s -> ~24_000 samples @ 16 kHz).
        let longStereoURL = rootDir.appendingPathComponent("48k_stereo_1_5s.wav")
        try! writeSyntheticPCM16WAV(to: longStereoURL, sampleRate: 48_000, channels: 2, frameCount: 72_000)
        let longSamples: [Float]
        do {
            longSamples = try GigaAMMelExtractor.loadSamples(from: longStereoURL)
        } catch {
            fatalError("loadSamples(from:) unexpectedly threw for 72_000-frame 48 kHz stereo WAV: \(error)")
        }
        expect(abs(longSamples.count - 24_000) <= 512,
               "48 kHz 1.5 s stereo WAV must resample to ~24_000 samples, got \(longSamples.count)")
        var longPeak: Float = 0
        for sample in longSamples {
            expect(sample.isFinite, "multi-chunk resampled sample must be finite, got \(sample)")
            longPeak = max(longPeak, abs(sample))
        }
        expect(longPeak > 0.2, "multi-chunk resampled stereo WAV must preserve synthetic sine signal")
    }

    // MARK: - Helpers & Mock backend

    private static func writeSyntheticPCM16WAV(
        to url: URL,
        sampleRate: Int,
        channels: Int,
        frameCount: Int
    ) throws {
        let bitsPerSample = 16
        let bytesPerSample = bitsPerSample / 8
        let blockAlign = channels * bytesPerSample
        let byteRate = sampleRate * blockAlign
        let dataSize = frameCount * blockAlign
        let chunkSize = 36 + dataSize

        var data = Data(capacity: 44 + dataSize)
        func appendASCII(_ text: String) {
            data.append(contentsOf: text.utf8)
        }
        func appendLE<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { data.append(contentsOf: $0) }
        }

        appendASCII("RIFF")
        appendLE(UInt32(chunkSize))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendLE(UInt32(16))
        appendLE(UInt16(1))
        appendLE(UInt16(channels))
        appendLE(UInt32(sampleRate))
        appendLE(UInt32(byteRate))
        appendLE(UInt16(blockAlign))
        appendLE(UInt16(bitsPerSample))
        appendASCII("data")
        appendLE(UInt32(dataSize))

        let sr = Double(sampleRate)
        for frame in 0..<frameCount {
            let phase = 2.0 * Double.pi * 440.0 * Double(frame) / sr
            let sample = Int16((0.5 * sin(phase) * Double(Int16.max)).rounded())
            for _ in 0..<channels {
                appendLE(sample)
            }
        }
        try data.write(to: url)
    }

    private static func makeSineSamples(count: Int, frequency: Double, amplitude: Float) -> [Float] {
        let sr = Double(GigaAMModelCatalog.sampleRate)
        return (0..<count).map { i in
            amplitude * Float(sin(2.0 * Double.pi * frequency * Double(i) / sr))
        }
    }

    private static func makeSyntheticTokenizer() -> GigaAMTokenizer {
        var pieces = [String](repeating: "", count: GigaAMModelCatalog.vocabSize)
        pieces[0] = "<unk>"
        pieces[1] = "\u{2581}При"
        pieces[2] = "вет"
        pieces[3] = ","
        pieces[4] = "\u{2581}мир"
        for i in 5..<GigaAMModelCatalog.vocabSize {
            pieces[i] = "\u{2581}x\(i)"
        }
        return try! GigaAMTokenizer(pieces: pieces)
    }

    private static func makeLogitsArray(bestIndex: Int) -> MLMultiArray {
        let array = try! MLMultiArray(shape: [1, NSNumber(value: GigaAMModelCatalog.numClasses)],
                                      dataType: .float32)
        let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
        let stride = array.strides[1].intValue
        for i in 0..<GigaAMModelCatalog.numClasses {
            ptr[i * stride] = -5.0
        }
        ptr[bestIndex * stride] = 10.0
        return array
    }

    private final class MockGigaAMBackend: GigaAMCoreMLBackend {
        var encodeCalls = 0
        var decoderCalls = 0
        var jointCalls = 0
        var decoderTokens: [Int32] = []
        var recordedHInFirstValues: [Float] = []
        var recordedCInFirstValues: [Float] = []
        var recordedHOutFirstValues: [Float] = []
        var recordedCOutFirstValues: [Float] = []
        var encodedLengthOverride: Int?
        var customEncodedArray: MLMultiArray?
        var onEncode: (() -> Void)?
        var jointProvider: ((Int, MLMultiArray, Int) -> MLMultiArray)?

        private var currentFrameIndex = -1
        private var currentStepIndex = 0
        private var lastEncTIdentity: ObjectIdentifier?

        func encode(features: MLMultiArray, length: MLMultiArray) throws
            -> (encoded: MLMultiArray, encodedLength: Int) {
            encodeCalls += 1
            currentFrameIndex = -1
            currentStepIndex = 0
            lastEncTIdentity = nil
            onEncode?()

            let encoded: MLMultiArray
            if let custom = customEncodedArray {
                encoded = custom
            } else {
                encoded = try MLMultiArray(
                    shape: [1, NSNumber(value: GigaAMModelCatalog.encHidden), NSNumber(value: GigaAMModelCatalog.maxEncodedFrames)],
                    dataType: .float32
                )
            }
            let melFrames = Int(length.dataPointer.assumingMemoryBound(to: Int32.self)[0])
            let defaultLen = ((melFrames + 1) / 2 + 1) / 2
            return (encoded, encodedLengthOverride ?? defaultLen)
        }

        func decoderStep(token: Int32, hIn: MLMultiArray, cIn: MLMultiArray) throws
            -> (decOut: MLMultiArray, hOut: MLMultiArray, cOut: MLMultiArray) {
            decoderCalls += 1
            decoderTokens.append(token)
            recordedHInFirstValues.append(try GigaAMTranscriber.float(at: [0, 0, 0], in: hIn))
            recordedCInFirstValues.append(try GigaAMTranscriber.float(at: [0, 0, 0], in: cIn))

            let decOut = try MLMultiArray(shape: [1, NSNumber(value: GigaAMModelCatalog.predHidden)],
                                          dataType: .float32)
            let hOut = try MLMultiArray(shape: [1, 1, NSNumber(value: GigaAMModelCatalog.predHidden)],
                                        dataType: .float32)
            let cOut = try MLMultiArray(shape: [1, 1, NSNumber(value: GigaAMModelCatalog.predHidden)],
                                        dataType: .float32)

            let markerH = Float(decoderCalls) * 10.0 + 1.0
            let markerC = Float(decoderCalls) * 10.0 + 2.0
            hOut.dataPointer.assumingMemoryBound(to: Float.self)[0] = markerH
            cOut.dataPointer.assumingMemoryBound(to: Float.self)[0] = markerC
            recordedHOutFirstValues.append(markerH)
            recordedCOutFirstValues.append(markerC)
            return (decOut, hOut, cOut)
        }

        func joint(encT: MLMultiArray, decT: MLMultiArray) throws -> MLMultiArray {
            jointCalls += 1
            let identity = ObjectIdentifier(encT)
            if identity != lastEncTIdentity {
                lastEncTIdentity = identity
                currentFrameIndex += 1
                currentStepIndex = 0
            } else {
                currentStepIndex += 1
            }
            if let provider = jointProvider {
                return provider(currentFrameIndex, encT, currentStepIndex)
            }
            return makeLogitsArray(bestIndex: GigaAMModelCatalog.blankID)
        }
    }
}
