@main
struct OmniFlowTests {
    static func main() {
        OverlayTextFitterTests.run()
        PasteGateTests.run()
        PasteboardPolicyTests.run()
        AIProviderTests.run()
        AppContextServiceTests.run()
        AppSettingsDefaultsTests.run()
        GeminiLiveTranscriptionTests.run()
        GeminiTranscriptionTests.run()
        GigaAMLiveTranscriptionTests.run()
        GigaAMTests.run()
        LiveAudioLevelNormalizerTests.run()
        LiveFinishDecisionTests.run()
        LiveTranscriptAccumulatorTests.run()
        ModelConfigurationTests.run()
        ModelListServiceTests.run()
        PostProcessingFallbackTests.run()
        ShortcutCoreTests.run()
        SemanticVersionTests.run()
        SpeechHeuristicsTests.run()
        LLMCooldownManagerTests.run()
        TranscriptionServiceTests.run()
        TranscriptTextCoreTests.run()
        print("OmniFlowTests passed")
    }
}
