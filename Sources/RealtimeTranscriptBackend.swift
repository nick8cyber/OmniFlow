import Foundation

protocol RealtimeTranscriptBackend: AnyObject {
    /// Partial transcript updates, delivered on the main queue.
    var onPartialUpdate: ((String) -> Void)? { get set }

    /// Sample rate (Hz) of 16-bit LE mono PCM expected by `appendPCM16(_:)`.
    var preferredInputSampleRate: Int { get }

    /// Whether `commitAndAwaitFinal()` returns the authoritative final transcript.
    /// `false` for preview-only local backends whose final comes from the WAV file.
    var providesFinalTranscript: Bool { get }

    func start() throws
    /// Append a chunk of 16-bit LE mono PCM at `preferredInputSampleRate`.
    /// Must silently ignore calls before start(), after cancel(), and empty data.
    func appendPCM16(_ data: Data)
    func commitAndAwaitFinal() async throws -> String
    /// Close the socket or stop the background loop and break any pending wait.
    /// Safe to call multiple times.
    func cancel()
}

extension RealtimeTranscriptBackend {
    /// Matches `AudioRecorder.realtimeSampleRate` without pulling `AudioRecorder.swift`
    /// into `TEST_PRODUCTION_SOURCES`.
    var preferredInputSampleRate: Int { 24_000 }
    var providesFinalTranscript: Bool { true }
}
