using System.Text.Json;
using OmniFlow.Services;
using Xunit;

namespace OmniFlow.Tests;

/// <summary>
/// Wire-format tests for the Gemini Live (BidiGenerateContent) streaming client:
/// URL derivation, setup message, and realtime audio chunk shapes as verified
/// against the live service on 2026-10-26.
/// </summary>
public class LiveProtocolTests
{
    [Fact]
    public void WebSocketUrlReusesHostAndCarriesKeyAsQuery()
    {
        var url = LiveTranscriptionService.DeriveWebSocketUrl(
            "https://generativelanguage.googleapis.com/v1beta", "TESTKEY");
        Assert.Equal(
            "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent?key=TESTKEY",
            url);
    }

    [Fact]
    public void SetupMessagePinsModelAndEnablesInputTranscription()
    {
        var json = LiveTranscriptionService.BuildSetupMessage("gemini-3.5-transcribe-live", "ru", "smart");
        using var doc = JsonDocument.Parse(json);
        var setup = doc.RootElement.GetProperty("setup");
        Assert.Equal("models/gemini-3.5-transcribe-live", setup.GetProperty("model").GetString());
        Assert.True(setup.TryGetProperty("inputAudioTranscription", out var transcription));
        // ADR-0010: the transcription mode travels as an uppercase wire value in
        // the Live setup frame (SMART/VERBATIM), lowercase in the batch API.
        Assert.Equal("SMART", transcription.GetProperty("mode").GetString());
        // languageCodes is a BCP-47 array; a "language" string field makes the
        // server never answer setupComplete (verified against the live service).
        Assert.Equal("ru", transcription.GetProperty("languageCodes")[0].GetString());
    }

    [Fact]
    public void SetupMessageUppercasesVerbatimMode()
    {
        var json = LiveTranscriptionService.BuildSetupMessage("gemini-3.5-transcribe-live", "", "verbatim");
        using var doc = JsonDocument.Parse(json);
        var transcription = doc.RootElement.GetProperty("setup").GetProperty("inputAudioTranscription");
        Assert.Equal("VERBATIM", transcription.GetProperty("mode").GetString());
        Assert.False(transcription.TryGetProperty("languageCodes", out _));
    }

    [Fact]
    public void SetupMessageOmitsModeWhenUnset()
    {
        var json = LiveTranscriptionService.BuildSetupMessage("models/gemini-3.5-transcribe-live", "", null);
        using var doc = JsonDocument.Parse(json);
        var setup = doc.RootElement.GetProperty("setup");
        Assert.False(setup.GetProperty("inputAudioTranscription").TryGetProperty("mode", out _));
    }

    [Fact]
    public void SetupMessageOmitsLanguageWhenEmpty()
    {
        var json = LiveTranscriptionService.BuildSetupMessage("models/gemini-3.5-transcribe-live", "", "smart");
        using var doc = JsonDocument.Parse(json);
        var setup = doc.RootElement.GetProperty("setup");
        Assert.False(setup.GetProperty("inputAudioTranscription").TryGetProperty("languageCodes", out _));
    }

    [Fact]
    public void AudioChunkDeclaresSixteenKiloherzPcm()
    {
        var json = LiveTranscriptionService.BuildAudioMessage([1, 2, 3, 4]);
        using var doc = JsonDocument.Parse(json);
        var audio = doc.RootElement.GetProperty("realtimeInput").GetProperty("audio");
        Assert.Equal("audio/pcm;rate=16000", audio.GetProperty("mimeType").GetString());
        Assert.Equal("AQIDBA==", audio.GetProperty("data").GetString());
    }
}
