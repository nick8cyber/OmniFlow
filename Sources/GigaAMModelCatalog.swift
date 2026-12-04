import Foundation
import CoreML

/// One file inside the pinned Hugging Face CoreML export of GigaAM-v4 E2E RNN-T.
struct GigaAMArtifactFile: Equatable {
    let relativePath: String
    let byteCount: Int64
    let sha256: String

    var remoteURL: URL {
        URL(string: relativePath, relativeTo: GigaAMModelCatalog.baseDownloadURL)?.absoluteURL
            ?? GigaAMModelCatalog.baseDownloadURL.appendingPathComponent(relativePath)
    }
}

/// Constants, pinned Hugging Face manifest, and model routing for the on-device
/// GigaAM-v4 E2E RNN-T CoreML pipeline (ADR-0012).
enum GigaAMModelCatalog {
    static let modelID = "gigaam-v4-e2e-rnnt"
    static let revision = "4501b92b55f6a6d22adc2bbd3f58491b999e0d32"
    static let baseDownloadURL = URL(
        string: "https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/\(revision)/"
    )!

    /// All 11 artifacts of the pinned revision, verified against the Hugging Face
    /// API (spec 22 §4a.2). Order matches `install_receipt.json`.
    static let artifacts: [GigaAMArtifactFile] = [
        GigaAMArtifactFile(
            relativePath: "model_info.json",
            byteCount: 1252,
            sha256: "0d50456641f456c447b8923a02113ebe737c3914744a1946fc8ecb2a1b9ce854"
        ),
        GigaAMArtifactFile(
            relativePath: "tokens.json",
            byteCount: 9038,
            sha256: "378b4f20614bff4a70560d1b2b434a78a4d2e38dca24b4a80d8765149acf061d"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4Encoder.mlpackage/Manifest.json",
            byteCount: 617,
            sha256: "0630272118ee26be7fcdc12f25ee31ad03b9ed736fccef2ace635fb176894a00"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            byteCount: 1_192_895,
            sha256: "8a7ccad1d408d7bd0abf1cb33ea4230cb42e5907792f63e1a82f87f5f2dcc695"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            byteCount: 474_624_576,
            sha256: "4b603bf7fd65eb51f271b4104afcf6345ec6f3c46fc559cb4551a9cd4e9fd6f8"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4DecoderStep.mlpackage/Manifest.json",
            byteCount: 617,
            sha256: "17318ef018cd07c2f0e3846df372cb71ffb26428e3900a011372ab292b843395"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            byteCount: 4952,
            sha256: "6c38066ce00c07e8f7b09204b62dfd0a7a377d59d1c98b8a8bba3791951c9e4b"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            byteCount: 4_594_240,
            sha256: "b31da45fb56c79e1b9cb2d39ff63ef907e8eb8d554f21f5506e9bf8ed8f24b46"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4JointStep.mlpackage/Manifest.json",
            byteCount: 617,
            sha256: "1ae2246d802402d8edff4c3e9c0afe697f3b8e24c54d1c90287ecd7bd84c1cf0"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/model.mlmodel",
            byteCount: 2133,
            sha256: "37ba1347756fa1c3f248b8eb8490ac05f7b07b1c3852aa4d5ba6d859867054a2"
        ),
        GigaAMArtifactFile(
            relativePath: "GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            byteCount: 2_711_808,
            sha256: "504e10d0822ad73a34702686a08dca7851a3cced785a986521377a12042846dd"
        ),
    ]

    static let totalByteCount: Int64 = 483_142_745
    static let compiledModelNames = ["GigaAMv4Encoder", "GigaAMv4DecoderStep", "GigaAMv4JointStep"]

    // Mel front-end (spec 10 §8.3)
    static let sampleRate = 16_000
    static let nFFT = 320
    static let nFreqs = 161
    static let winLength = 320
    static let hopLength = 160
    static let melBins = 64
    static let maxWindowSamples = 480_000
    static let maxMelFrames = 2999

    // Long-recording silence-valley chunking (spec 10 §8.2)
    static let silenceSearchOffset = 400_000
    static let silenceWindowSamples = 1600
    static let silenceHopSamples = 800

    // RNN-T greedy decoder (spec 10 §8.5)
    static let maxEncodedFrames = 750
    static let blankID = 1024
    static let vocabSize = 1024
    static let numClasses = 1025
    static let predHidden = 320
    static let encHidden = 768
    static let maxSymbolsPerStep = 10

    // Runtime
    static let idleUnloadSeconds: TimeInterval = 300
    static let minimumTimeoutSeconds: TimeInterval = 60

    // CoreML8 (specificationVersion = 9) weights require macOS 15.0+ at runtime,
    // while the app itself stays targeting macOS 13.0 for cloud providers (ADR-0012).
    static let minimumMacOSMajorVersion = 15
    static let unsupportedRuntimeMessage = "On-device GigaAM-v4 requires macOS 15 or newer."
    static let unsupportedRuntimeHint = "Requires macOS 15 or later"

    static func isRuntimeSupported(osMajorVersion: Int) -> Bool {
        osMajorVersion >= minimumMacOSMajorVersion
    }

    static var isRuntimeSupported: Bool {
        if #available(macOS 15.0, *) {
            return true
        } else {
            return false
        }
    }

    static func handlesModel(_ model: String) -> Bool {
        model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == modelID
    }
}

/// CoreML compute profile for the on-device GigaAM-v4 encoder.
/// DecoderStep and JointStep always stay on CPU so FP16 rounding in the
/// transducer head cannot flip borderline tokens.
enum GigaAMComputeMode: String, CaseIterable, Identifiable {
    case cpuExact
    case neuralEngine

    static let storageKey = "gigaam_compute_mode"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cpuExact: return "CPU (exact)"
        case .neuralEngine: return "Neural Engine (faster)"
        }
    }

    var encoderComputeUnits: MLComputeUnits {
        switch self {
        case .cpuExact: return .cpuOnly
        case .neuralEngine: return .cpuAndNeuralEngine
        }
    }

    var headComputeUnits: MLComputeUnits { .cpuOnly }
}
