import Foundation
import CoreML
import Accelerate
import os

private let localTranscriptionLog = OSLog(subsystem: "com.nick8cyber.omniflow", category: "LocalTranscription")

/// Abstraction over the three CoreML models of GigaAM-v4 E2E RNN-T so greedy
/// decoding and stride-safe tensor access are unit-testable without model weights.
protocol GigaAMCoreMLBackend: AnyObject {
    /// Encoder: `features` `[1, 64, 2999]` Float32 + `length` `[1]` Int32
    /// -> `encoded` `[1, 768, 750]` + `encoded_len` `[1]`.
    func encode(features: MLMultiArray, length: MLMultiArray) throws
        -> (encoded: MLMultiArray, encodedLength: Int)

    /// DecoderStep: `token` `[1, 1]` Int32, `h_in` / `c_in` `[1, 1, 320]` Float32
    /// -> `dec_out` `[1, 320]`, `h_out`, `c_out`.
    func decoderStep(token: Int32, hIn: MLMultiArray, cIn: MLMultiArray) throws
        -> (decOut: MLMultiArray, hOut: MLMultiArray, cOut: MLMultiArray)

    /// JointStep: `enc_t` `[1, 768]`, `dec_t` `[1, 320]` Float32 -> `logits` `[1, 1025]`.
    func joint(encT: MLMultiArray, decT: MLMultiArray) throws -> MLMultiArray
}

/// Live CoreML backend loading compiled `GigaAMv4{Encoder,DecoderStep,JointStep}.mlmodelc`.
final class LiveGigaAMCoreMLBackend: GigaAMCoreMLBackend {
    private let encoderModel: MLModel
    private let decoderModel: MLModel
    private let jointModel: MLModel

    init(compiledDirectory: URL, computeMode: GigaAMComputeMode) throws {
        guard GigaAMModelCatalog.isRuntimeSupported else {
            throw TranscriptionError.localModelInvalid(GigaAMModelCatalog.unsupportedRuntimeMessage)
        }
        let fm = FileManager.default
        let urls = GigaAMModelCatalog.compiledModelNames.map {
            compiledDirectory.appendingPathComponent("\($0).mlmodelc", isDirectory: true)
        }
        for url in urls {
            guard fm.fileExists(atPath: url.path) else {
                throw TranscriptionError.localModelNotInstalled
            }
        }

        let encoderConfig = MLModelConfiguration()
        encoderConfig.computeUnits = computeMode.encoderComputeUnits

        let headConfig = MLModelConfiguration()
        headConfig.computeUnits = computeMode.headComputeUnits

        do {
            self.encoderModel = try MLModel(contentsOf: urls[0], configuration: encoderConfig)
            self.decoderModel = try MLModel(contentsOf: urls[1], configuration: headConfig)
            self.jointModel = try MLModel(contentsOf: urls[2], configuration: headConfig)
        } catch {
            throw TranscriptionError.localModelInvalid("failed to load compiled CoreML model")
        }
    }

    func encode(features: MLMultiArray, length: MLMultiArray) throws -> (encoded: MLMultiArray, encodedLength: Int) {
        let provider: MLDictionaryFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: [
                "features": MLFeatureValue(multiArray: features),
                "length": MLFeatureValue(multiArray: length),
            ])
        } catch {
            throw TranscriptionError.localInferenceFailed("failed to construct encoder input")
        }

        let output: MLFeatureProvider
        do {
            output = try encoderModel.prediction(from: provider)
        } catch {
            throw TranscriptionError.localInferenceFailed("encoder prediction failed")
        }

        guard let encoded = output.featureValue(for: "encoded")?.multiArrayValue,
              let encodedLenArray = output.featureValue(for: "encoded_len")?.multiArrayValue else {
            throw TranscriptionError.localInferenceFailed("unexpected encoded output")
        }
        guard encoded.shape.count == 3,
              encoded.shape[0].intValue == 1,
              encoded.shape[1].intValue == GigaAMModelCatalog.encHidden,
              encoded.shape[2].intValue >= 1 else {
            throw TranscriptionError.localInferenceFailed("unexpected encoded output shape")
        }
        let encodedLength = try Self.scalarInt(from: encodedLenArray)
        return (encoded, encodedLength)
    }

    func decoderStep(token: Int32, hIn: MLMultiArray, cIn: MLMultiArray) throws
        -> (decOut: MLMultiArray, hOut: MLMultiArray, cOut: MLMultiArray) {
        let tokenArray: MLMultiArray
        do {
            tokenArray = try MLMultiArray(shape: [1, 1], dataType: .int32)
        } catch {
            throw TranscriptionError.localInferenceFailed("could not allocate token tensor")
        }
        tokenArray.dataPointer.assumingMemoryBound(to: Int32.self)[0] = token

        let provider: MLDictionaryFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: [
                "token": MLFeatureValue(multiArray: tokenArray),
                "h_in": MLFeatureValue(multiArray: hIn),
                "c_in": MLFeatureValue(multiArray: cIn),
            ])
        } catch {
            throw TranscriptionError.localInferenceFailed("failed to construct decoder input")
        }

        let output: MLFeatureProvider
        do {
            output = try decoderModel.prediction(from: provider)
        } catch {
            throw TranscriptionError.localInferenceFailed("decoder prediction failed")
        }

        guard let decOut = output.featureValue(for: "dec_out")?.multiArrayValue,
              let hOut = output.featureValue(for: "h_out")?.multiArrayValue,
              let cOut = output.featureValue(for: "c_out")?.multiArrayValue else {
            throw TranscriptionError.localInferenceFailed("unexpected decoder output")
        }
        guard decOut.shape.count == 2,
              decOut.shape[0].intValue == 1,
              decOut.shape[1].intValue == GigaAMModelCatalog.predHidden,
              hOut.shape.count == 3,
              hOut.shape[0].intValue == 1,
              hOut.shape[1].intValue == 1,
              hOut.shape[2].intValue == GigaAMModelCatalog.predHidden,
              cOut.shape.count == 3,
              cOut.shape[0].intValue == 1,
              cOut.shape[1].intValue == 1,
              cOut.shape[2].intValue == GigaAMModelCatalog.predHidden else {
            throw TranscriptionError.localInferenceFailed("unexpected decoder output shape")
        }
        return (decOut, hOut, cOut)
    }

    func joint(encT: MLMultiArray, decT: MLMultiArray) throws -> MLMultiArray {
        let provider: MLDictionaryFeatureProvider
        do {
            provider = try MLDictionaryFeatureProvider(dictionary: [
                "enc_t": MLFeatureValue(multiArray: encT),
                "dec_t": MLFeatureValue(multiArray: decT),
            ])
        } catch {
            throw TranscriptionError.localInferenceFailed("failed to construct joint input")
        }

        let output: MLFeatureProvider
        do {
            output = try jointModel.prediction(from: provider)
        } catch {
            throw TranscriptionError.localInferenceFailed("joint prediction failed")
        }

        guard let logits = output.featureValue(for: "logits")?.multiArrayValue,
              logits.shape.count == 2,
              logits.shape[0].intValue == 1,
              logits.shape[1].intValue == GigaAMModelCatalog.numClasses else {
            throw TranscriptionError.localInferenceFailed("unexpected logits output")
        }
        return logits
    }

    private static func scalarInt(from array: MLMultiArray) throws -> Int {
        guard array.count >= 1 else {
            throw TranscriptionError.localInferenceFailed("unexpected encoded_len output")
        }
        switch array.dataType {
        case .int32:
            return Int(array.dataPointer.assumingMemoryBound(to: Int32.self)[0])
        case .float32:
            return Int(array.dataPointer.assumingMemoryBound(to: Float.self)[0].rounded())
        case .double:
            return Int(array.dataPointer.assumingMemoryBound(to: Double.self)[0].rounded())
        case .float16:
            return Int(GigaAMTranscriber.halfBitsToFloat(
                array.dataPointer.assumingMemoryBound(to: UInt16.self)[0]
            ).rounded())
        default:
            throw TranscriptionError.localInferenceFailed("unexpected encoded_len dataType")
        }
    }
}

/// Stride-safe tensor helpers and greedy RNN-T decoding loop (spec 10 §8.4–8.6).
enum GigaAMTranscriber {
    static func validEncodedFrames(melFrames: Int, encodedLength: Int) -> Int {
        let clampedMel = max(0, melFrames)
        let expected = ((clampedMel + 1) / 2 + 1) / 2
        return max(0, min(GigaAMModelCatalog.maxEncodedFrames, encodedLength, expected))
    }

    static func greedyDecode(features: GigaAMMelFeatures,
                             backend: GigaAMCoreMLBackend) throws -> [Int] {
        guard features.melFrames > 0 else { return [] }
        try Task.checkCancellation()

        let (encoded, encodedLength) = try backend.encode(features: features.features,
                                                          length: features.length)
        guard encoded.shape.count == 3,
              encoded.shape[0].intValue == 1,
              encoded.shape[1].intValue == GigaAMModelCatalog.encHidden else {
            throw TranscriptionError.localInferenceFailed("unexpected encoded output shape")
        }

        let validFrames = min(
            encoded.shape[2].intValue,
            validEncodedFrames(melFrames: features.melFrames, encodedLength: encodedLength)
        )
        guard validFrames > 0 else { return [] }

        let hZero = try makeZeroStateTensor()
        let cZero = try makeZeroStateTensor()

        var (decOut, hState, cState) = try backend.decoderStep(
            token: Int32(GigaAMModelCatalog.blankID),
            hIn: hZero,
            cIn: cZero
        )

        var tokens: [Int] = []
        let encHidden = GigaAMModelCatalog.encHidden
        let encodedStrideC = encoded.strides[1].intValue
        let encodedStrideT = encoded.strides[2].intValue

        for t in 0..<validFrames {
            try Task.checkCancellation()

            let encT = try extractEncoderFrame(
                from: encoded,
                frameIndex: t,
                encHidden: encHidden,
                strideC: encodedStrideC,
                strideT: encodedStrideT
            )

            for _ in 0..<GigaAMModelCatalog.maxSymbolsPerStep {
                let logits = try backend.joint(encT: encT, decT: decOut)
                let bestID = try argmax(logits: logits)
                if bestID == GigaAMModelCatalog.blankID {
                    break
                }
                guard bestID >= 0 && bestID < GigaAMModelCatalog.vocabSize else {
                    break
                }
                tokens.append(bestID)
                (decOut, hState, cState) = try backend.decoderStep(
                    token: Int32(bestID),
                    hIn: hState,
                    cIn: cState
                )
            }
        }
        return tokens
    }

    static func transcribe(samples: [Float],
                           backend: GigaAMCoreMLBackend,
                           tokenizer: GigaAMTokenizer) throws -> String {
        guard samples.count >= GigaAMModelCatalog.winLength else { return "" }
        let ranges = GigaAMMelExtractor.chunkRanges(for: samples)
        var transcripts: [String] = []
        for range in ranges {
            try Task.checkCancellation()
            let slice = samples[range]
            if GigaAMMelExtractor.melFrameCount(sampleCount: slice.count) == 0 {
                continue
            }
            let melFeatures = try GigaAMMelExtractor.features(for: slice)
            let tokenIDs = try greedyDecode(features: melFeatures, backend: backend)
            let pieceText = tokenizer.decode(tokenIDs).trimmingCharacters(in: .whitespacesAndNewlines)
            if !pieceText.isEmpty {
                transcripts.append(pieceText)
            }
        }
        return transcripts.joined(separator: " ")
    }

    static func float(at indices: [Int], in array: MLMultiArray) throws -> Float {
        let shape = array.shape
        guard indices.count == shape.count else {
            throw TranscriptionError.localInferenceFailed("unexpected tensor rank")
        }
        let strides = array.strides
        var offset = 0
        for dim in 0..<indices.count {
            let idx = indices[dim]
            guard idx >= 0 && idx < shape[dim].intValue else {
                throw TranscriptionError.localInferenceFailed("tensor index out of bounds")
            }
            offset += idx * strides[dim].intValue
        }
        return try readFloat(atLinearOffset: offset, in: array)
    }

    static func argmax(logits: MLMultiArray) throws -> Int {
        guard logits.shape.count == 2,
              logits.shape[0].intValue == 1,
              logits.shape[1].intValue == GigaAMModelCatalog.numClasses else {
            throw TranscriptionError.localInferenceFailed("unexpected logits output")
        }
        let count = GigaAMModelCatalog.numClasses
        let stride = logits.strides[1].intValue

        switch logits.dataType {
        case .float32:
            let ptr = logits.dataPointer.assumingMemoryBound(to: Float.self)
            var bestIndex = 0
            var bestValue = ptr[0]
            for i in 1..<count {
                let value = ptr[i * stride]
                if value > bestValue {
                    bestValue = value
                    bestIndex = i
                }
            }
            return bestIndex
        case .double:
            let ptr = logits.dataPointer.assumingMemoryBound(to: Double.self)
            var bestIndex = 0
            var bestValue = ptr[0]
            for i in 1..<count {
                let value = ptr[i * stride]
                if value > bestValue {
                    bestValue = value
                    bestIndex = i
                }
            }
            return bestIndex
        case .float16:
            let ptr = logits.dataPointer.assumingMemoryBound(to: UInt16.self)
            var bestIndex = 0
            var bestValue = halfBitsToFloat(ptr[0])
            for i in 1..<count {
                let value = halfBitsToFloat(ptr[i * stride])
                if value > bestValue {
                    bestValue = value
                    bestIndex = i
                }
            }
            return bestIndex
        default:
            throw TranscriptionError.localInferenceFailed("unexpected logits dataType")
        }
    }

    fileprivate static func halfBitsToFloat(_ bits: UInt16) -> Float {
        // Convert IEEE-754 binary16 without Swift's Float16 (unavailable on x86_64 macOS).
        var halfValue = bits
        var floatValue: Float = 0
        withUnsafeMutablePointer(to: &halfValue) { srcPtr in
            withUnsafeMutablePointer(to: &floatValue) { dstPtr in
                var src = vImage_Buffer(data: srcPtr, height: 1, width: 1, rowBytes: 2)
                var dst = vImage_Buffer(data: dstPtr, height: 1, width: 1, rowBytes: 4)
                vImageConvert_Planar16FtoPlanarF(&src, &dst, vImage_Flags(kvImageNoFlags))
            }
        }
        return floatValue
    }

    private static func readFloat(atLinearOffset offset: Int, in array: MLMultiArray) throws -> Float {
        switch array.dataType {
        case .float32:
            return array.dataPointer.assumingMemoryBound(to: Float.self)[offset]
        case .double:
            return Float(array.dataPointer.assumingMemoryBound(to: Double.self)[offset])
        case .float16:
            return halfBitsToFloat(array.dataPointer.assumingMemoryBound(to: UInt16.self)[offset])
        default:
            throw TranscriptionError.localInferenceFailed("unexpected tensor dataType")
        }
    }

    private static func makeZeroStateTensor() throws -> MLMultiArray {
        let array: MLMultiArray
        do {
            array = try MLMultiArray(
                shape: [1, 1, NSNumber(value: GigaAMModelCatalog.predHidden)],
                dataType: .float32
            )
        } catch {
            throw TranscriptionError.localInferenceFailed("could not allocate decoder state tensor")
        }
        let stride = array.strides[2].intValue
        let ptr = array.dataPointer.assumingMemoryBound(to: Float.self)
        for i in 0..<GigaAMModelCatalog.predHidden {
            ptr[i * stride] = 0
        }
        return array
    }

    private static func extractEncoderFrame(from encoded: MLMultiArray,
                                            frameIndex t: Int,
                                            encHidden: Int,
                                            strideC: Int,
                                            strideT: Int) throws -> MLMultiArray {
        let encT: MLMultiArray
        do {
            encT = try MLMultiArray(shape: [1, NSNumber(value: encHidden)], dataType: .float32)
        } catch {
            throw TranscriptionError.localInferenceFailed("could not allocate encoder frame tensor")
        }
        let dstStride = encT.strides[1].intValue
        let dstPtr = encT.dataPointer.assumingMemoryBound(to: Float.self)
        let tOffset = t * strideT

        switch encoded.dataType {
        case .float32:
            let srcPtr = encoded.dataPointer.assumingMemoryBound(to: Float.self)
            for c in 0..<encHidden {
                dstPtr[c * dstStride] = srcPtr[c * strideC + tOffset]
            }
        case .double:
            let srcPtr = encoded.dataPointer.assumingMemoryBound(to: Double.self)
            for c in 0..<encHidden {
                dstPtr[c * dstStride] = Float(srcPtr[c * strideC + tOffset])
            }
        case .float16:
            let srcPtr = encoded.dataPointer.assumingMemoryBound(to: UInt16.self)
            for c in 0..<encHidden {
                dstPtr[c * dstStride] = halfBitsToFloat(srcPtr[c * strideC + tOffset])
            }
        default:
            throw TranscriptionError.localInferenceFailed("unexpected encoded dataType")
        }
        return encT
    }
}

/// Serializes access to loaded CoreML models, prewarms them when recording starts,
/// and unloads them after `idleUnloadSeconds` of inactivity to release memory.
actor GigaAMModelRuntime {
    static let shared = GigaAMModelRuntime()

    private let modelDirectory: URL
    private let idleUnloadSeconds: TimeInterval
    private var loadedBackend: LiveGigaAMCoreMLBackend?
    private var loadedTokenizer: GigaAMTokenizer?
    private var loadedComputeMode: GigaAMComputeMode?
    private var idleUnloadTask: Task<Void, Never>?
    private var idleTimerGeneration: UInt64 = 0
    private var activeTranscriptions: Int = 0

    init(modelDirectory: URL = GigaAMModelManager.defaultModelDirectory(),
         idleUnloadSeconds: TimeInterval = GigaAMModelCatalog.idleUnloadSeconds) {
        self.modelDirectory = modelDirectory
        self.idleUnloadSeconds = idleUnloadSeconds
    }

    func prewarmIfNeeded(computeMode: GigaAMComputeMode) async {
        guard GigaAMModelCatalog.isRuntimeSupported else { return }
        cancelIdleUnloadTimer()
        do {
            _ = try ensureLoaded(computeMode: computeMode)
            if activeTranscriptions == 0 {
                scheduleIdleUnload()
            }
            os_log(.info, log: localTranscriptionLog, "prewarmed on-device model")
        } catch {
            if activeTranscriptions == 0, loadedBackend != nil {
                scheduleIdleUnload()
            }
            os_log(.info, log: localTranscriptionLog, "skipped on-device model prewarm")
        }
    }

    func transcribe(fileURL: URL, computeMode: GigaAMComputeMode) async throws -> String {
        guard GigaAMModelCatalog.isRuntimeSupported else {
            throw TranscriptionError.localModelInvalid(GigaAMModelCatalog.unsupportedRuntimeMessage)
        }
        activeTranscriptions += 1
        cancelIdleUnloadTimer()
        defer {
            activeTranscriptions -= 1
            if activeTranscriptions == 0, loadedBackend != nil {
                scheduleIdleUnload()
            }
        }

        try Task.checkCancellation()
        let (backend, tokenizer) = try ensureLoaded(computeMode: computeMode)

        let samples = try GigaAMMelExtractor.loadSamples(from: fileURL)
        try Task.checkCancellation()

        let start = CFAbsoluteTimeGetCurrent()
        let transcript = try GigaAMTranscriber.transcribe(samples: samples,
                                                          backend: backend,
                                                          tokenizer: tokenizer)
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        os_log(.info, log: localTranscriptionLog,
               "on-device transcription finished in %{public}d ms (%{public}d samples)",
               elapsedMs, samples.count)
        return transcript
    }

    func transcribeSamples(_ samples: [Float], computeMode: GigaAMComputeMode) async throws -> String {
        guard GigaAMModelCatalog.isRuntimeSupported else {
            throw TranscriptionError.localModelInvalid(GigaAMModelCatalog.unsupportedRuntimeMessage)
        }
        activeTranscriptions += 1
        cancelIdleUnloadTimer()
        defer {
            activeTranscriptions -= 1
            if activeTranscriptions == 0, loadedBackend != nil {
                scheduleIdleUnload()
            }
        }

        try Task.checkCancellation()
        let (backend, tokenizer) = try ensureLoaded(computeMode: computeMode)
        try Task.checkCancellation()

        let start = CFAbsoluteTimeGetCurrent()
        let transcript = try GigaAMTranscriber.transcribe(samples: samples,
                                                          backend: backend,
                                                          tokenizer: tokenizer)
        let elapsedMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)
        os_log(.info, log: localTranscriptionLog,
               "on-device live preview finished in %{public}d ms (%{public}d samples)",
               elapsedMs, samples.count)
        return transcript
    }

    func unload() {
        cancelIdleUnloadTimer()
        loadedBackend = nil
        loadedTokenizer = nil
        loadedComputeMode = nil
    }

    private func ensureLoaded(computeMode: GigaAMComputeMode) throws
        -> (LiveGigaAMCoreMLBackend, GigaAMTokenizer) {
        if let backend = loadedBackend,
           let tokenizer = loadedTokenizer,
           loadedComputeMode == computeMode {
            return (backend, tokenizer)
        }

        unload()

        guard GigaAMModelManager.isInstalled(at: modelDirectory) else {
            throw TranscriptionError.localModelNotInstalled
        }

        let compiledDirectory = modelDirectory.appendingPathComponent("Compiled", isDirectory: true)
        let tokensURL = modelDirectory.appendingPathComponent("tokens.json")
        let backend = try LiveGigaAMCoreMLBackend(compiledDirectory: compiledDirectory,
                                                  computeMode: computeMode)
        let tokenizer = try GigaAMTokenizer(contentsOf: tokensURL)
        loadedBackend = backend
        loadedTokenizer = tokenizer
        loadedComputeMode = computeMode
        return (backend, tokenizer)
    }

    private func cancelIdleUnloadTimer() {
        idleTimerGeneration &+= 1
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    private func scheduleIdleUnload() {
        idleTimerGeneration &+= 1
        let expectedGeneration = idleTimerGeneration
        idleUnloadTask?.cancel()
        let delay = max(0, idleUnloadSeconds)
        idleUnloadTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            await self?.unloadIfIdle(generation: expectedGeneration)
        }
    }

    private func unloadIfIdle(generation: UInt64) {
        guard generation == idleTimerGeneration, activeTranscriptions == 0 else { return }
        unload()
    }
}
