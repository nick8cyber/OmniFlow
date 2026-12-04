import Foundation
import AVFoundation
import Accelerate
import CoreML

/// Encoder inputs packed for `GigaAMv4Encoder`: `features` `[1, 64, 2999]`
/// (Float32, zero-padded after `melFrames`) and `length` `[1]` (Int32).
struct GigaAMMelFeatures {
    let features: MLMultiArray
    let length: MLMultiArray
    let melFrames: Int
}

/// Audio loader, silence-valley chunker, and log-mel front-end matching
/// `salute-developers/GigaAM/gigaam/preprocess.py` (spec 10 §8.1–8.3).
enum GigaAMMelExtractor {
    private static let dftCosBasis: [Float] = makeDFTBasis(useCosine: true)
    private static let dftSinBasis: [Float] = makeDFTBasis(useCosine: false)
    private static let cachedFilterBank: [Float] = htkMelFilterBank()

    static func loadSamples(from fileURL: URL) throws -> [Float] {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: fileURL)
        } catch {
            throw TranscriptionError.audioPreparationFailed("Could not open audio file.")
        }

        let processingFormat = audioFile.processingFormat
        let targetRate = Double(GigaAMModelCatalog.sampleRate)
        let chunkFrames: AVAudioFrameCount = 65_536

        if Int(processingFormat.sampleRate.rounded()) == GigaAMModelCatalog.sampleRate,
           processingFormat.channelCount == 1,
           processingFormat.commonFormat == .pcmFormatFloat32 {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: chunkFrames) else {
                throw TranscriptionError.audioPreparationFailed("Could not allocate audio read buffer.")
            }
            var samples: [Float] = []
            samples.reserveCapacity(max(0, Int(audioFile.length)))
            while audioFile.framePosition < audioFile.length {
                let remaining = audioFile.length - audioFile.framePosition
                let toRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkFrames), remaining))
                if toRead == 0 { break }
                do {
                    try audioFile.read(into: buffer, frameCount: toRead)
                } catch {
                    throw TranscriptionError.audioPreparationFailed("Could not read audio frames.")
                }
                let frameCount = Int(buffer.frameLength)
                if frameCount == 0 { break }
                guard let channelData = buffer.floatChannelData else {
                    throw TranscriptionError.audioPreparationFailed("Audio buffer has no float channel data.")
                }
                samples.append(contentsOf: UnsafeBufferPointer(start: channelData[0], count: frameCount))
            }
            return samples
        }

        guard let targetFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: targetRate,
            channels: 1,
            interleaved: false
        ), let converter = AVAudioConverter(from: processingFormat, to: targetFormat) else {
            throw TranscriptionError.audioPreparationFailed("Could not configure 16 kHz mono audio converter.")
        }

        guard let inputBuffer = AVAudioPCMBuffer(pcmFormat: processingFormat, frameCapacity: chunkFrames),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: chunkFrames) else {
            throw TranscriptionError.audioPreparationFailed("Could not allocate audio conversion buffers.")
        }

        var samples: [Float] = []
        let estimatedFrames = Int(Double(audioFile.length) * (targetRate / max(1, processingFormat.sampleRate))) + 1024
        samples.reserveCapacity(max(0, estimatedFrames))

        var reachedEOF = false
        var readFailed = false
        while true {
            outputBuffer.frameLength = 0
            var convertError: NSError?
            let status = converter.convert(to: outputBuffer, error: &convertError) { _, outStatus in
                if reachedEOF {
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let remaining = audioFile.length - audioFile.framePosition
                if remaining <= 0 {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                let toRead = AVAudioFrameCount(min(AVAudioFramePosition(chunkFrames), remaining))
                do {
                    try audioFile.read(into: inputBuffer, frameCount: toRead)
                } catch {
                    readFailed = true
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                if inputBuffer.frameLength == 0 {
                    reachedEOF = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
                outStatus.pointee = .haveData
                return inputBuffer
            }
            if readFailed || status == .error || convertError != nil {
                throw TranscriptionError.audioPreparationFailed("Could not convert audio to 16 kHz mono.")
            }
            let frameCount = Int(outputBuffer.frameLength)
            if frameCount > 0, let channelData = outputBuffer.floatChannelData {
                samples.append(contentsOf: UnsafeBufferPointer(start: channelData[0], count: frameCount))
            }
            if status == .endOfStream {
                break
            }
        }
        return samples
    }

    static func chunkRanges(for samples: [Float]) -> [Range<Int>] {
        let maxWindow = GigaAMModelCatalog.maxWindowSamples
        if samples.count <= maxWindow {
            return [0..<samples.count]
        }

        let searchOffset = GigaAMModelCatalog.silenceSearchOffset
        let windowSize = GigaAMModelCatalog.silenceWindowSamples
        let hop = GigaAMModelCatalog.silenceHopSamples

        var ranges: [Range<Int>] = []
        var chunkStart = 0

        samples.withUnsafeBufferPointer { buffer in
            guard let base = buffer.baseAddress else { return }
            while chunkStart < samples.count {
                if samples.count - chunkStart <= maxWindow {
                    ranges.append(chunkStart..<samples.count)
                    break
                }
                let firstWindow = chunkStart + searchOffset
                let lastWindow = chunkStart + maxWindow - windowSize
                var bestWindowStart = firstWindow
                var bestEnergy = Float.greatestFiniteMagnitude

                var windowStart = firstWindow
                while windowStart <= lastWindow {
                    var energy: Float = 0
                    vDSP_measqv(base + windowStart, 1, &energy, vDSP_Length(windowSize))
                    if energy < bestEnergy {
                        bestEnergy = energy
                        bestWindowStart = windowStart
                    }
                    windowStart += hop
                }

                let cut = bestWindowStart + (windowSize / 2)
                ranges.append(chunkStart..<cut)
                chunkStart = cut
            }
        }
        return ranges
    }

    static func melFrameCount(sampleCount: Int) -> Int {
        guard sampleCount >= GigaAMModelCatalog.winLength else { return 0 }
        return min(
            GigaAMModelCatalog.maxMelFrames,
            (sampleCount - GigaAMModelCatalog.winLength) / GigaAMModelCatalog.hopLength + 1
        )
    }

    static func periodicHannWindow() -> [Float] {
        let winLength = GigaAMModelCatalog.winLength
        return (0..<winLength).map { n in
            Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(n) / Double(winLength))))
        }
    }

    static func hzToMelHTK(_ hz: Double) -> Double {
        2595.0 * log10(1.0 + hz / 700.0)
    }

    static func melToHzHTK(_ mel: Double) -> Double {
        700.0 * (pow(10.0, mel / 2595.0) - 1.0)
    }

    static func htkMelFilterBank() -> [Float] {
        let nFreqs = GigaAMModelCatalog.nFreqs
        let melBins = GigaAMModelCatalog.melBins
        let nyquist = Double(GigaAMModelCatalog.sampleRate) / 2.0

        let maxMel = hzToMelHTK(nyquist)
        let pointCount = melBins + 2
        let melPoints = (0..<pointCount).map { i in
            melToHzHTK(maxMel * Double(i) / Double(pointCount - 1))
        }

        let freqDenom = Double(nFreqs - 1)
        var filterBank = [Float](repeating: 0, count: nFreqs * melBins)
        for k in 0..<nFreqs {
            let freq = nyquist * Double(k) / freqDenom
            let rowOffset = k * melBins
            for j in 0..<melBins {
                let left = melPoints[j]
                let center = melPoints[j + 1]
                let right = melPoints[j + 2]
                let upSlope = (freq - left) / (center - left)
                let downSlope = (right - freq) / (right - center)
                filterBank[rowOffset + j] = Float(max(0.0, min(upSlope, downSlope)))
            }
        }
        return filterBank
    }

    static func logMelSpectrogram(_ samples: ArraySlice<Float>) -> [Float] {
        let melFrames = melFrameCount(sampleCount: samples.count)
        guard melFrames > 0 else { return [] }

        let winLength = GigaAMModelCatalog.winLength
        let hopLength = GigaAMModelCatalog.hopLength
        let nFreqs = GigaAMModelCatalog.nFreqs
        let melBins = GigaAMModelCatalog.melBins

        var frames = [Float](repeating: 0, count: melFrames * winLength)
        samples.withUnsafeBufferPointer { srcBuffer in
            guard let srcBase = srcBuffer.baseAddress else { return }
            frames.withUnsafeMutableBufferPointer { dstBuffer in
                guard let dstBase = dstBuffer.baseAddress else { return }
                for t in 0..<melFrames {
                    dstBase.advanced(by: t * winLength)
                        .initialize(from: srcBase.advanced(by: t * hopLength), count: winLength)
                }
            }
        }

        var re = [Float](repeating: 0, count: melFrames * nFreqs)
        var im = [Float](repeating: 0, count: melFrames * nFreqs)
        vDSP_mmul(
            frames, 1,
            dftCosBasis, 1,
            &re, 1,
            vDSP_Length(melFrames),
            vDSP_Length(nFreqs),
            vDSP_Length(winLength)
        )
        vDSP_mmul(
            frames, 1,
            dftSinBasis, 1,
            &im, 1,
            vDSP_Length(melFrames),
            vDSP_Length(nFreqs),
            vDSP_Length(winLength)
        )

        let powerCount = melFrames * nFreqs
        var reSq = [Float](repeating: 0, count: powerCount)
        var imSq = [Float](repeating: 0, count: powerCount)
        var power = [Float](repeating: 0, count: powerCount)
        vDSP_vsq(re, 1, &reSq, 1, vDSP_Length(powerCount))
        vDSP_vsq(im, 1, &imSq, 1, vDSP_Length(powerCount))
        vDSP_vadd(reSq, 1, imSq, 1, &power, 1, vDSP_Length(powerCount))

        var mel = [Float](repeating: 0, count: melFrames * melBins)
        vDSP_mmul(
            power, 1,
            cachedFilterBank, 1,
            &mel, 1,
            vDSP_Length(melFrames),
            vDSP_Length(melBins),
            vDSP_Length(nFreqs)
        )

        let clampMin: Float = 1e-9
        let clampMax: Float = 1e9
        for i in 0..<mel.count {
            let clamped = min(max(mel[i], clampMin), clampMax)
            mel[i] = logf(clamped)
        }
        return mel
    }

    static func features(for samples: ArraySlice<Float>) throws -> GigaAMMelFeatures {
        let melFrames = melFrameCount(sampleCount: samples.count)
        let melBins = GigaAMModelCatalog.melBins
        let maxMelFrames = GigaAMModelCatalog.maxMelFrames

        let featuresArray: MLMultiArray
        let lengthArray: MLMultiArray
        do {
            featuresArray = try MLMultiArray(
                shape: [1, NSNumber(value: melBins), NSNumber(value: maxMelFrames)],
                dataType: .float32
            )
            lengthArray = try MLMultiArray(shape: [1], dataType: .int32)
        } catch {
            throw TranscriptionError.localInferenceFailed("could not allocate mel feature tensors")
        }

        let lengthPtr = lengthArray.dataPointer.assumingMemoryBound(to: Int32.self)
        lengthPtr[0] = Int32(melFrames)

        let strideM = featuresArray.strides[1].intValue
        let strideT = featuresArray.strides[2].intValue
        let featPtr = featuresArray.dataPointer.assumingMemoryBound(to: Float.self)

        if melFrames > 0 {
            let logMel = logMelSpectrogram(samples)
            for t in 0..<melFrames {
                let rowOffset = t * melBins
                for m in 0..<melBins {
                    featPtr[m * strideM + t * strideT] = logMel[rowOffset + m]
                }
            }
        }
        if melFrames < maxMelFrames {
            for m in 0..<melBins {
                let baseM = m * strideM
                for t in melFrames..<maxMelFrames {
                    featPtr[baseM + t * strideT] = 0
                }
            }
        }

        return GigaAMMelFeatures(features: featuresArray, length: lengthArray, melFrames: melFrames)
    }

    private static func makeDFTBasis(useCosine: Bool) -> [Float] {
        let nFFT = GigaAMModelCatalog.nFFT
        let nFreqs = GigaAMModelCatalog.nFreqs
        var matrix = [Float](repeating: 0, count: nFFT * nFreqs)
        let twoPiOverN = 2.0 * Double.pi / Double(nFFT)
        for n in 0..<nFFT {
            let window = 0.5 * (1.0 - cos(twoPiOverN * Double(n)))
            let rowOffset = n * nFreqs
            for k in 0..<nFreqs {
                let angle = twoPiOverN * Double(k * n)
                let basis = useCosine ? (window * cos(angle)) : (-window * sin(angle))
                matrix[rowOffset + k] = Float(basis)
            }
        }
        return matrix
    }
}
