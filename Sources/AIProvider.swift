import Foundation

/// Which API family the user's key belongs to. Drives which provider fields
/// the UI shows and whether the pipeline runs a separate LLM cleanup step:
/// Gemini returns polished text directly, so cleanup is built in.
enum AIProvider: String, CaseIterable, Identifiable {
    case gemini
    case openAICompatible
    case onDevice

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gemini: return "Google Gemini"
        case .openAICompatible: return "Groq / OpenAI-compatible"
        case .onDevice: return "On-Device (GigaAM-v4)"
        }
    }

    var subtitle: String {
        switch self {
        case .gemini:
            return "Transcription, live streaming and cleanup — one key for everything"
        case .openAICompatible:
            return "Whisper transcription plus a separate cleanup LLM"
        case .onDevice:
            return "Local Russian & English speech recognition on Mac — no API key required"
        }
    }

    var sfSymbol: String {
        switch self {
        case .gemini: return "sparkles"
        case .openAICompatible: return "cpu"
        case .onDevice: return "waveform.and.mic"
        }
    }

    /// True when the pipeline must not call the LLM cleanup endpoint because
    /// the transcription provider already returns final text. Gemini qualifies
    /// in smart mode (ADR-0010); on-device GigaAM-v4 E2E RNN-T qualifies when
    /// no optional LLM backend is selected (ADR-0012).
    func skipsLLMCleanup(geminiTranscriptionMode: GeminiTranscriptionMode,
                         onDeviceLLMBackend: OnDeviceLLMBackend) -> Bool {
        switch self {
        case .gemini:
            return geminiTranscriptionMode == .smart
        case .openAICompatible:
            return false
        case .onDevice:
            return onDeviceLLMBackend == .none
        }
    }

    /// False only for 100% on-device mode (`.onDevice` with no LLM backend).
    func hasLLMBackend(onDeviceLLMBackend: OnDeviceLLMBackend) -> Bool {
        !(self == .onDevice && onDeviceLLMBackend == .none)
    }

    /// Active LLM provider for cleanup, Edit Mode, translation, and context.
    /// Returns `nil` in 100% on-device mode (`.onDevice` + `.none`) so stored
    /// cloud credentials and URLs never fall back to `.openAICompatible`.
    func effectiveLLMProvider(onDeviceLLMBackend: OnDeviceLLMBackend) -> AIProvider? {
        switch self {
        case .onDevice:
            return onDeviceLLMBackend.llmProvider
        case .gemini, .openAICompatible:
            return self
        }
    }

    static let defaultLLMBaseURL = "https://api.groq.com/openai/v1"

    /// Resolves the LLM base URL for the active LLM provider. Returns `""` when
    /// no LLM provider is active (`nil` or `.onDevice`), even if a custom
    /// `apiBaseURL` is stored.
    static func resolveLLMBaseURL(provider: AIProvider?, apiBaseURL: String) -> String {
        guard let provider, provider != .onDevice else { return "" }
        let base = apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty, provider == .gemini {
            return geminiValidationBaseURL
        }
        return base.isEmpty ? defaultLLMBaseURL : base
    }

    /// Resolves the LLM API key for the active LLM provider. Returns `""` when
    /// no LLM provider is active (`nil` or `.onDevice`), even if cloud keys
    /// remain stored from an earlier provider choice.
    static func resolveLLMAPIKey(provider: AIProvider?,
                                 apiBaseURL: String,
                                 apiKey: String,
                                 transcriptionAPIKey: String) -> String {
        guard let provider, provider != .onDevice else { return "" }
        if provider == .gemini,
           apiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let transcriptionKey = transcriptionAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            return transcriptionKey.isEmpty ? apiKey : transcriptionKey
        }
        return apiKey
    }

    static let storageKey = "ai_provider"
    static let geminiBatchModel = "gemini-3.5-transcribe"
    static let geminiLiveModel = "gemini-3.5-transcribe-live"
    static let openAIBatchModel = "whisper-large-v3"
    static let onDeviceBatchModel = GigaAMModelCatalog.modelID

    /// Google's OpenAI-compatible endpoint, used only for API key validation:
    /// the transcription itself routes through the native Gemini API, which
    /// ignores the stored OpenAI-compatible base URL.
    static let geminiValidationBaseURL = "https://generativelanguage.googleapis.com/v1beta/openai"
    /// LLM for the Gemini provider's OpenAI-compatible paths (Edit Mode,
    /// verbatim translation). Vision-capable, so it also serves context.
    /// Free-tier friendly: Google deprecated the 2.x ids below and auto-routes
    /// gemini-2.5-flash requests to gemini-3.5-flash-lite from 2026-12-01.
    static let geminiLLMModel = "gemini-3.1-flash-lite"
    static let geminiContextModels = ["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemini-3.6-flash", "gemini-3.8-flash"]
    private static let deprecatedGeminiLLMModels: Set<String> = [
        "gemini-2.5-flash", "gemini-2.5-pro", "gemini-2.0-flash",
    ]

    /// First-run migration: an install without the stored key keeps whatever
    /// behaviour its transcription model implies (Gemini models already route
    /// to the Gemini API; GigaAM routes on-device).
    static func migrate(stored: String?, transcriptionModel: String) -> AIProvider {
        if stored == AIProvider.gemini.rawValue { return .gemini }
        if stored == AIProvider.openAICompatible.rawValue { return .openAICompatible }
        if stored == AIProvider.onDevice.rawValue { return .onDevice }
        if GigaAMModelCatalog.handlesModel(transcriptionModel) { return .onDevice }
        return transcriptionModel.lowercased().contains("gemini") ? .gemini : .openAICompatible
    }

    /// Keep the stored batch transcription model coherent when the user
    /// switches provider (a Whisper model id means nothing to the Gemini API
    /// and vice versa).
    static func adjustedBatchModel(current: String, provider: AIProvider) -> String {
        let isGeminiModel = current.lowercased().contains("gemini")
        let isGigaAMModel = GigaAMModelCatalog.handlesModel(current)
        switch provider {
        case .gemini:
            return isGeminiModel ? current : geminiBatchModel
        case .openAICompatible:
            return (isGeminiModel || isGigaAMModel) ? openAIBatchModel : current
        case .onDevice:
            return onDeviceBatchModel
        }
    }

    /// Edit Mode, verbatim translation and context inference run through the
    /// provider's OpenAI-compatible endpoint: a Groq model id means nothing to
    /// Gemini and vice versa.
    static func adjustedLLMModel(current: String, provider: AIProvider, fallback: String) -> String {
        let isGeminiModel = current.lowercased().contains("gemini")
        switch provider {
        case .gemini:
            return isGeminiModel && !deprecatedGeminiLLMModels.contains(current.lowercased())
                ? current : geminiLLMModel
        case .openAICompatible:
            return isGeminiModel ? fallback : current
        case .onDevice:
            return current
        }
    }

    /// Empty means "provider default" for OpenAI realtime, so a Gemini live
    /// model must not leak into the OpenAI-compatible configuration and an
    /// OpenAI realtime model must not leak into the Gemini one.
    static func adjustedLiveModel(current: String, provider: AIProvider) -> String {
        let isGeminiModel = current.lowercased().contains("gemini")
        switch provider {
        case .gemini:
            return isGeminiModel ? current : geminiLiveModel
        case .openAICompatible:
            return isGeminiModel ? "" : current
        case .onDevice:
            return ""
        }
    }
}

/// Optional LLM backend for on-device mode (ADR-0012): speech is always
/// transcribed locally on Mac, while cleanup, Edit Mode, translation, and
/// context inference are either disabled (`none`) or routed to a chosen cloud LLM.
enum OnDeviceLLMBackend: String, CaseIterable, Identifiable {
    case none
    case gemini
    case openAICompatible

    static let storageKey = "on_device_llm_backend"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None (100% on-device)"
        case .gemini: return "Google Gemini"
        case .openAICompatible: return "Groq / OpenAI-compatible"
        }
    }

    var llmProvider: AIProvider? {
        switch self {
        case .none: return nil
        case .gemini: return .gemini
        case .openAICompatible: return .openAICompatible
        }
    }
}

/// The two transcription modes Gemini transcribe models accept on the wire
/// (ADR-0010). `smart` runs the provider's built-in cleanup and OmniFlow's
/// LLM cleanup stays off; `verbatim` returns literal speech (fillers,
/// repetitions, false starts) that OmniFlow's own cleanup then shapes —
/// that is the only "cleanup aggressiveness" dial the API exposes.
enum GeminiTranscriptionMode: String, CaseIterable, Identifiable {
    case smart
    case verbatim

    var id: String { rawValue }

    /// Live API (`inputAudioTranscription.mode`) wants uppercase.
    var liveWireValue: String { rawValue.uppercased() }
    /// Interactions batch API (`transcription_config.mode.type`) wants lowercase.
    var batchWireValue: String { rawValue }

    var title: String {
        switch self {
        case .smart: return "Smart"
        case .verbatim: return "Verbatim"
        }
    }
}
