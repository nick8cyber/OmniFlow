# OmniFlow — Контракты для имплементации (спека 01)

Интерфейсный договор: для каждого публичного типа/протокола/структуры/enum всех модулей —
точное имя Swift, поля с типами, сигнатуры методов и инициализаторов. Параллельные
имплементаторы собираются по этому файлу без рассогласований. Поведение — в
`00-architecture.md`; здесь только контракты и соглашения.

Модификаторы доступа указаны, где они нетривиальны (внутренний уровень `internal` по
умолчанию не помечается). `public` стоит только там, где он есть в оригинале
(`ModelConfiguration.swift`).

---

## 1. Соглашения

### 1.1 Именование и стиль

- Единый target: все файлы в одной модуле, без namespace-префиксов; типы верхнего уровня
  с глобальными именами (коллизии недопустимы).
- Сервисные singleton: `static let shared` (`NetworkMonitor`, `UpdateManager`,
  `VocabularyNotificationManager`, `LLMCooldownManager`).
- Акторы: `LLMCooldownManager` — `actor`; `AppState` — `final class … @unchecked Sendable`;
  сервисы — `final class`; чистая логика — `enum` без кейсов (functions namespace) или
  `struct`.
- Логирование: `os_log` c приватными константами
  `private let <name>Log = OSLog(subsystem: "com.nick8cyber.omniflow", category: "...")`.
  Категории: `"Recording"` (AppState, AudioRecorder), `"Transcription"`
  (TranscriptionService, TranscriptTextCore), `"RealtimeTranscription"`,
  `"GeminiLiveTranscription"`, `"Shortcuts"`, `"LocalTranscription"` `[new]` (GigaAM-v4:
  только статичные сообщения, размеры и длительности, без текста и путей).
  Рядом с `os_log` допустим `print` для
  history-store диагностики.
- Ошибки: `enum … : LocalizedError` c `errorDescription` (тексты — в 00-architecture).
- UserDefaults-ключи — магические строки в коде; их полный реестр в 00-architecture §2.2.

### 1.2 Структура каталогов

```
Sources/
  App.swift                          # @main OmniFlowApp, MenuBarLabel, StampedMenuBarIcon
  AppDelegate.swift
  AppName.swift
  AppSettingsDefaults.swift          # дефолты, пиннятые тестами (спека 00 §2.2)
  AppState.swift                     # оркестратор (+ приватные хелпер-типы)
  AppState+AddVocabularyButton.swift
  LiveTranscriptAccumulator.swift    # аккумулятор Live-транскрипта (спека 10 §6.7)
  SemanticVersion.swift              # semver-парсер (спека 31 §2)
  SpeechHeuristics.swift             # гейт пустой записи (спека 10 §7.3)
  Notification+VoiceToText.swift     # Notification.Name.showSetup/.showSettings
  MenuBarView.swift
  Settings/                # окно настроек, файл на вкладку
    SettingsWindow.swift GeneralTab.swift DictationTab.swift ProviderTab.swift
    ProcessingTab.swift MacrosTab.swift HistoryTab.swift DebugTab.swift
    SettingsShared.swift
  UITheme.swift                      # UI-кит: карточки/строки/баннеры/плитки
  AIProvider.swift                   # развилка провайдера (спека 10 §1.1)
  SetupView.swift
  ModelDropdownView.swift
  ModelListService.swift
  OverlayTextFit.swift
  PasteGate.swift                    # гейт верификации цели перед Cmd+V (ADR-0009)
  ShortcutComponents.swift
  RecordingOverlay.swift
  SetupTestHotkeyHarness.swift
  AudioRecorder.swift
  LiveAudioLevelNormalizer.swift
  SystemAudioStatus.swift
  TranscriptionService.swift
  TranscriptTextCore.swift
  GeminiTranscription.swift
  GeminiLiveTranscription.swift
  GeminiLiveTranscriptionService.swift
  GigaAMLiveTranscriptionService.swift # [new] локальное live-превью 16 kHz PCM16 (спека 10 §8.8, ADR-0013)
  GigaAMModelCatalog.swift           # [new] каталог/манифест/константы GigaAM-v4 (спека 10 §8, 22 §4a)
  GigaAMMelExtractor.swift           # [new] WAV → log-mel [1, 64, 2999] (спека 10 §8.3)
  GigaAMTokenizer.swift              # [new] tokens.json → текст (спека 10 §8.6)
  GigaAMTranscriber.swift            # [new] CoreML-бэкенд, жадный RNN-T, runtime-actor (спека 10 §8.4–8.7)
  GigaAMModelManager.swift           # [new] скачивание + SHA-256 + компиляция (спека 22 §4a)
  RealtimeTranscriptionService.swift
  RealtimeTranscriptBackend.swift
  PostProcessingService.swift
  AppContextService.swift
  LLMAPITransport.swift
  LLMCooldownManager.swift
  ModelConfiguration.swift
  PipelineHistoryItem.swift
  PipelineHistoryStore.swift
  ShortcutBinding.swift              # CommandModeStyle/ManualModifier + NSEvent-маппинг
  HotkeyManager.swift
  GlobalShortcutBackend.swift
  LocalShortcutCaptureBackend.swift
  ModifierKeyEventState.swift
  ShortcutCore/
    ShortcutModels.swift
    ShortcutMatcher.swift
    DictationShortcutSessionController.swift
    ShortcutValidation.swift
  KeychainStorage.swift
  NetworkMonitor.swift
  UpdateManager.swift
  VocabularyNotificationManager.swift
  TestCaseExporter.swift
  PasteboardPolicy.swift             # локальная политика pasteboard / Handoff (спека 00 §4.9)
Tests/                               # свой мини-раннер, НЕ XCTest
  TestMain.swift                     # @main OmniFlowTests — вызывает .run() каждого набора
  TestSupport.swift
  AIProviderTests.swift
  AppContextServiceTests.swift
  AppSettingsDefaultsTests.swift
  GeminiLiveTranscriptionTests.swift
  GeminiTranscriptionTests.swift
  GigaAMLiveTranscriptionTests.swift # [new] детерминированные тесты локального live-превью GigaAM (спека 32 §12c)
  GigaAMTests.swift                  # [new] детерминированные тесты GigaAM без сети и весов (спека 32 §12b)
  LLMCooldownManagerTests.swift
  LiveAudioLevelNormalizerTests.swift
  LiveFinishDecisionTests.swift
  LiveTranscriptAccumulatorTests.swift
  ModelConfigurationTests.swift
  ModelListServiceTests.swift
  OverlayTextFitterTests.swift
  PasteGateTests.swift
  PasteboardPolicyTests.swift
  PostProcessingFallbackTests.swift
  SemanticVersionTests.swift
  ShortcutCoreTests.swift
  SpeechHeuristicsTests.swift
  TranscriptTextCoreTests.swift
  TranscriptionServiceTests.swift
Info.plist
Makefile                             # сборка .app через swiftc, цели: all/check/test/dmg/...
Resources/                           # AppIcon(.icns), dmg-background
```

- Приложение собирается `swiftc` напрямую (Makefile, `macOS 13.0` target, опционально
  universal arm64+x86_64); без Package.swift — тестовый раннер собирается из
  `TEST_PRODUCTION_SOURCES` (чистые модули) + `Tests/`.
- Dev-сборка: CFBundleName = `"OmniFlow Dev"`; `AppBuild.isDevBundle` проверяет именно
  CFBundleName.

---

## 2. AppState и его файлы

### 2.1 Поддерживающие типы (объявлены в `AppState.swift`)

```swift
struct VoiceMacro: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var command: String
    var payload: String
}

/// Развилка провайдера (Sources/AIProvider.swift, спека 10 §1.1, ADR-0006/0012)
enum AIProvider: String, CaseIterable, Identifiable {
    case gemini, openAICompatible
    case onDevice                    // [new] rawValue "onDevice"
    var title: String                // onDevice [new]: "On-Device (GigaAM-v4)"
    var subtitle: String             // onDevice [new]: "Local Russian & English speech recognition on Mac — no API key required"
    var sfSymbol: String             // onDevice [new]: "waveform.and.mic"
    func skipsLLMCleanup(geminiTranscriptionMode: GeminiTranscriptionMode,
                         onDeviceLLMBackend: OnDeviceLLMBackend) -> Bool
                                     // параметр onDeviceLLMBackend [new] — БЕЗ значения
                                     // по умолчанию: компилятор обязан заставить обновить
                                     // все вызовы (Sources/AppState.swift:1383, 1613, 1640,
                                     // 2722 → onDeviceLLMBackend: onDeviceLLMBackend;
                                     // Tests/AIProviderTests.swift → явное значение);
                                     // true у .gemini + smart ИЛИ .onDevice + .none
    func hasLLMBackend(onDeviceLLMBackend: OnDeviceLLMBackend) -> Bool   // [new]
                                     // false только у .onDevice + .none
    func effectiveLLMProvider(onDeviceLLMBackend: OnDeviceLLMBackend) -> AIProvider?   // [new]
                                     // .onDevice + .none → nil; .onDevice + гибрид →
                                     // onDeviceLLMBackend.llmProvider (.gemini | .openAICompatible);
                                     // .gemini / .openAICompatible → self. Никакого фолбэка
                                     // на .openAICompatible при .none. Инвариант:
                                     // (effectiveLLMProvider(...) != nil) == hasLLMBackend(...)
    static let defaultLLMBaseURL: String    // [new] = "https://api.groq.com/openai/v1";
                                     // AppState.defaultAPIBaseURL = AIProvider.defaultLLMBaseURL
    static func resolveLLMBaseURL(provider: AIProvider?, apiBaseURL: String) -> String   // [new]
                                     // provider == nil или .onDevice → "" (даже при непустом
                                     // apiBaseURL); .gemini + пустой trimmed base →
                                     // geminiValidationBaseURL; пустой → defaultLLMBaseURL;
                                     // иначе trimmed apiBaseURL
    static func resolveLLMAPIKey(provider: AIProvider?, apiBaseURL: String,
                                 apiKey: String, transcriptionAPIKey: String) -> String   // [new]
                                     // provider == nil или .onDevice → "" (даже при
                                     // сохранённых groq_api_key / transcription_api_key);
                                     // .gemini + пустой base → trimmed transcriptionAPIKey,
                                     // если непуст, иначе apiKey; иначе apiKey
                                     // Оба хелпера — чистые (без AppKit/UserDefaults), живут
                                     // в Sources/AIProvider.swift (TEST_PRODUCTION_SOURCES) и
                                     // покрываются GigaAMTests № 16 (спека 32 §12b)
    static let onDeviceBatchModel: String   // [new] = GigaAMModelCatalog.modelID = "gigaam-v4-e2e-rnnt"
    static func migrate(stored: String?, transcriptionModel: String) -> AIProvider
                                     // stored "onDevice" → .onDevice [new]; nil + GigaAM-модель → .onDevice [new]
    static func adjustedBatchModel(current: String, provider: AIProvider) -> String
                                     // .onDevice [new] → onDeviceBatchModel; GigaAM-модель при уходе с .onDevice
                                     // → geminiBatchModel / openAIBatchModel
    static func adjustedLLMModel(current: String, provider: AIProvider, fallback: String) -> String
                                     // .onDevice [new] → current без изменений
    static func adjustedLiveModel(current: String, provider: AIProvider) -> String
                                     // .onDevice [new] → "" (стриминг не используется)
}

/// Опциональный LLM-бэкенд локального режима (Sources/AIProvider.swift, ADR-0012)
enum OnDeviceLLMBackend: String, CaseIterable, Identifiable {   // [new]
    case none, gemini, openAICompatible
    static let storageKey = "on_device_llm_backend"
    var id: String { rawValue }
    var title: String                // "None (100% on-device)" | "Google Gemini" | "Groq / OpenAI-compatible"
    var llmProvider: AIProvider? { get }   // [new] none → nil, gemini → .gemini, openAICompatible → .openAICompatible
}
// В опциональном контексте писать `OnDeviceLLMBackend.none` явно: сравнение
// `OnDeviceLLMBackend?` с голым `.none` даёт предупреждение, а сборка идёт с
// -warnings-as-errors.

struct PrecomputedMacro {
    let original: VoiceMacro
    let normalizedCommand: String
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, dictation, provider, processing, macros, runLog, debug
    var id: String { rawValue }
    static var visibleCases: [SettingsTab]   // без .debug вне dev-бандла
    var title: String    // "General" | "Dictation" | "AI Provider" | "Processing" |
                         // "Macros" | "History" | "Debug"
    var icon: String     // "gearshape" | "waveform" | "cpu" | "sparkles" |
                         // "music.mic" | "clock.arrow.circlepath" | "wrench.and.screwdriver"
}

enum AppBuild {
    static var isDevBundle: Bool   // CFBundleName == "OmniFlow Dev"
}

// Sources/AppSettingsDefaults.swift (Foundation-only, покрывается тестами):
enum AppSettingsDefaults {
    static let commandModeEnabled = false
    static let commandModeManualModifierRawValue = "option"
    static let onDeviceLivePreviewEnabled = true   // [new] ADR-0013; дефолт "on_device_live_preview_enabled"
}

// Sources/PasteboardPolicy.swift (Foundation-only, покрывается тестами):
enum PasteboardPolicy {
    static let remoteClipboardTypeRawValues: [String]
    static let lazyPromiseTypeRawValues: [String]
    static let transientMarkerTypeRawValues: [String]
    static func isRemoteClipboard(typeRawValues: [String]) -> Bool
    static func shouldSnapshotClipboard(preserveClipboard: Bool,
                                        pasteboardTypeRawValues: [String],
                                        itemTypeRawValues: [String]) -> Bool
    static func shouldSkipSnapshotType(_ rawValue: String) -> Bool
}

// private в AppState.swift, контракт для имплементатора:
private struct PreservedPasteboardEntry {          // type + одно из значений
    let type: NSPasteboard.PasteboardType
    let value: Value                               // enum Value { string(String) |
                                                   //   propertyList(Any) | data(Data) }
}
private struct PreservedPasteboardItem {
    init(item: NSPasteboardItem)                   // пропускает PasteboardPolicy.shouldSkipSnapshotType
    func makePasteboardItem() -> NSPasteboardItem
}
private struct PreservedPasteboardSnapshot {
    init?(pasteboard: NSPasteboard)                // nil для remote clipboard или promise-only содержимого
    func restore(to pasteboard: NSPasteboard)      // prepareForNewContents(with: .currentHostOnly) + writeObjects
}
private struct PendingClipboardRestore {
    let snapshot: PreservedPasteboardSnapshot
    let expectedChangeCount: Int
    let writtenTranscript: String
}
private struct TranscriptCommandParsingResult {
    let transcript: String
    let shouldPressEnterAfterPaste: Bool
}
private enum CommandInvocation: String { case automatic, manual }
private enum SessionIntent { case dictation; case command(invocation: CommandInvocation,
    selectedText: String) }                        // + isCommandMode, persistedIntent,
                                                   // persistedSelectedText, isManualCommand,
                                                   // static fromPersisted(intent:selectedText:)
```

### 2.2 `final class AppState: ObservableObject, @unchecked Sendable`

Полный список @Published и приватных полей — 00-architecture §2.3. Здесь — публичная
поверхность (методы в порядке объявления):

```swift
final class AppState: ObservableObject, @unchecked Sendable {
    // MARK: Init / lifecycle
    init()
    func startHotkeyMonitoring()
    func stopHotkeyMonitoring()
    func suspendHotkeyMonitoringForShortcutCapture()
    func resumeHotkeyMonitoringAfterShortcutCapture()

    // MARK: Константы
    let maxPipelineHistoryCount: Int                     // 20
    static let defaultContextScreenshotMaxDimension: Int // 1024
    static let contextScreenshotDimensionOptions: [Int]  // [1024, 768, 640, 512]
    static let defaultTranscriptionModel: String         // "whisper-large-v3"
    static let transcriptionLanguageOptions: [(code: String, name: String)] // 31 пара
    static let defaultPostProcessingModel: String        // "openai/gpt-oss-20b"
    static let defaultPostProcessingFallbackModel: String // "qwen/qwen3.6-27b"
    static let defaultContextModel: String               // "qwen/qwen3.6-27b"
    static let defaultAPIBaseURL: String                 // "https://api.groq.com/openai/v1"

    // MARK: Фабрики сервисов
    static func makeAppContextService(apiKey: String, baseURL: String,
        customContextPrompt: String, contextModel: String,
        contextScreenshotMaxDimension: Int) -> AppContextService
    func makeAppContextService() -> AppContextService
    func makeTranscriptionService() throws -> TranscriptionService
                                     // передаёт geminiTranscriptionMode и gigaAMComputeMode [new]

    // MARK: Провайдер и локальная модель (ADR-0006/0012/0013)
    @Published var aiProvider: AIProvider                  // "ai_provider"
    @Published var onDeviceLLMBackend: OnDeviceLLMBackend  // [new] "on_device_llm_backend", дефолт .none
    @Published var gigaAMComputeMode: GigaAMComputeMode    // [new] "gigaam_compute_mode", дефолт .cpuExact
    @Published var onDeviceLivePreviewEnabled: Bool        // [new] "on_device_live_preview_enabled", дефолт AppSettingsDefaults.onDeviceLivePreviewEnabled (true)
    let gigaAMModelManager: GigaAMModelManager             // [new] состояние установки весов
    var hasLLMBackend: Bool { get }                        // [new] = aiProvider.hasLLMBackend(onDeviceLLMBackend:)
    func setAIProvider(_ provider: AIProvider)             // уход с .onDevice → GigaAMModelRuntime.shared.unload() [new]
    func refreshAvailableModels()                          // .onDevice + .none → [] без сети [new]
    var resolvedLLMBaseURL: String { get }
                                     // = AIProvider.resolveLLMBaseURL(provider:
                                     //   aiProvider.effectiveLLMProvider(onDeviceLLMBackend:), …) [new];
                                     // .onDevice + .none → ""
    var resolvedLLMAPIKey: String { get }   // [new] без private: читает тест System Prompt
                                     // (ProcessingTab.runTest(), спека 30 §6.5) вместо сырого apiKey
                                     // = AIProvider.resolveLLMAPIKey(provider:
                                     //   aiProvider.effectiveLLMProvider(onDeviceLLMBackend:), …) [new];
                                     // .onDevice + .none → "" даже при сохранённом groq_api_key
    static func resolveLLMBaseURL(provider: AIProvider?, apiBaseURL: String) -> String
    static func resolveLLMAPIKey(provider: AIProvider?, apiBaseURL: String,
        apiKey: String, transcriptionAPIKey: String) -> String
                                     // параметр provider стал AIProvider? [new]; тела — делегация
                                     // в AIProvider.resolveLLMBaseURL / resolveLLMAPIKey (§2.1).
                                     // Все вызовы (включая init для contextService) передают
                                     // provider = effectiveLLMProvider(onDeviceLLMBackend:);
                                     // приватный effectiveLLMProvider с фолбэком
                                     // `?? .openAICompatible` запрещён
    static func formattedTranscriptionError(_ error: Error) -> String
                                     // локальные ошибки — как есть, до эвристик [new]

    // MARK: История
    func clearPipelineHistory()
    func deleteHistoryEntry(id: UUID)
    func retryTranscription(item: PipelineHistoryItem)

    // MARK: Разрешения
    func startAccessibilityPolling()
    func stopAccessibilityPolling()
    func openAccessibilitySettings()
    func openMicrophoneSettings()
    func requestMicrophoneAccess(completion: @escaping (Bool) -> Void)
    func hasScreenCapturePermission() -> Bool
    func requestScreenCapturePermission()
    func openScreenCaptureSettings()
    func showMicrophonePermissionAlert()
    func showAccessibilityAlert()

    // MARK: Launch at login
    func refreshLaunchAtLoginStatus()

    // MARK: Микрофоны
    func refreshAvailableMicrophones()

    // MARK: Шорткаты / command mode
    var usesFnShortcut: Bool { get }
    var hasEnabledHoldShortcut: Bool { get }
    var hasEnabledToggleShortcut: Bool { get }
    var shortcutStatusText: String { get }
    var shortcutStartDelayMilliseconds: Int { get }
    func savedCustomShortcut(for role: ShortcutRole) -> ShortcutBinding?
    var commandModeManualModifierValidationMessage: String? { get }
    @discardableResult func setCommandModeEnabled(_ enabled: Bool) -> String?
    @discardableResult func setCommandModeStyle(_ style: CommandModeStyle) -> String?
    @discardableResult func setCommandModeManualModifier(_ modifier: CommandModeManualModifier) -> String?
    @discardableResult func setShortcut(_ binding: ShortcutBinding, for role: ShortcutRole) -> String?

    // MARK: Сессия диктовки
    func toggleRecording()
    func copyLastTranscriptToPasteboard()

    // MARK: Звук
    func playAlertSound(named name: String)

    // MARK: Аудио-файлы и flag-файл
    struct SavedAudioFile { let fileName: String; let fileURL: URL }
    static func audioStorageDirectory() -> URL
    static func recordingStateFlagURL() -> URL
    static func writeRecordingStateFlag(_ recording: Bool)
    static func saveAudioFile(from tempURL: URL) -> SavedAudioFile?

    // MARK: Парсинг press-enter / промпты (static, тестируемые)
    static func resolvedSystemPrompt(_ customSystemPrompt: String) -> String

    // MARK: Debug
    func toggleDebugOverlay()
    @MainActor func showDebugUpdateAvailableOverlay()
}
```

Сигнатура приватного (но обязательного к воспроизведению) конвейера:

```swift
private func processTranscript(_ rawTranscript: String, intent: SessionIntent,
    context: AppContext, postProcessingService: PostProcessingService,
    customVocabulary: String, customSystemPrompt: String,
    outputLanguage: String = "", preserveExactWording: Bool, skipsLLMCleanup: Bool)
    async -> (finalTranscript: String, outcome: TranscriptProcessingOutcome, prompt: String)

private static func sessionNeedsLLMContext(intent: SessionIntent,
    preserveExactWording: Bool, skipsLLMCleanup: Bool, outputLanguage: String,
    hasLLMBackend: Bool) -> Bool     // параметр hasLLMBackend [new]: false → false

private static func resolveRawTranscript(realtimeService: (any RealtimeTranscriptBackend)?,
    fileService: TranscriptionService, fileURL: URL, peakAudioLevel: Float) async throws -> String
                                     // если !realtimeService.providesFinalTranscript → cancel() и сразу fileService.transcribe [new]

private static func parseTranscriptCommands(from transcript: String,
    pressEnterCommandEnabled: Bool) -> TranscriptCommandParsingResult

private static func statusMessage(for outcome: TranscriptProcessingOutcome,
    parsedTranscript: TranscriptCommandParsingResult, isRetry: Bool = false) -> String

static func formattedTranscriptionError(_ error: Error) -> String   // см. §2.2
private static func urlErrorCode(in error: Error) -> URLError.Code?   // глубина 8
private func formattedRecordingStartError(_ error: Error) -> String
```

`private enum TranscriptProcessingOutcome` с кейсами
`skippedEmptyRawTranscript`, `voiceMacro(command: String)`, `postProcessingSucceeded`,
`postProcessingFailedFallback`, `postProcessingSkippedCooldown`, `builtInProviderCleanup`,
`preservedExactWording`,
`preservedExactWordingTranslated`, `preservedExactWordingTranslationFailedFallback`,
`commandModeSucceeded(invocation: CommandInvocation)`,
`commandModeFailedFallback(invocation: CommandInvocation)` и методом
`func statusMessage(isRetry: Bool = false) -> String`.

Расширение `AppState+AddVocabularyButton.swift`:

```swift
@MainActor extension AppState {
    @discardableResult func pasteWordToVocabulary() -> String?
}
```

---

## 3. Аудио

### 3.1 `AudioRecorder.swift`

```swift
struct AudioDevice: Identifiable {
    let id: String       // = uid
    let uid: String
    let name: String
    static func availableInputDevices() -> [AudioDevice]   // отсортировано по имени
}

enum AudioRecorderError: LocalizedError {
    case invalidInputFormat(String)
    case missingInputDevice
    case noAudioBuffersReceived
    case failedToCreateCaptureInput(String)
    case failedToStartCaptureSession(String)
    case failedToBeginFileRecording(String)
    var errorDescription: String? { get }
}

final class LockedConverterCache {
    func reset()
    /// Переиспользует кэшированный конвертер ТОЛЬКО при совпадении И inputFormat, И outputFormat [new]:
    /// `converter.inputFormat == sourceFormat && converter.outputFormat == target`
    func get(matching sourceFormat: AVAudioFormat, target: AVAudioFormat) -> AVAudioConverter?
}

final class AudioRecorder: NSObject, ObservableObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    @Published var isRecording: Bool
    @Published var audioLevel: Float                  // 0…1, нормализованный, main queue
    var onRecordingReady: (() -> Void)?               // первый не-тихий буфер, main
    var onRecordingFailure: ((Error) -> Void)?        // ровно один раз, main
    var onPCM16Samples: ((Data) -> Void)?             // PCM16 LE mono (16 kHz или 24 kHz по setPCM16SampleRate), sample-очередь
    static let realtimeSampleRate: Int                // 24_000
    // приватно:
    // private let pcm16SampleRateLock = OSAllocatedUnfairLock<Int>(initialState: AudioRecorder.realtimeSampleRate)  // [new]
    // private let pcm16Format16k: AVAudioFormat      // [new] Int16, 16_000 Hz, mono, interleaved

    override init()
    func setPCM16SampleRate(_ sampleRate: Int)        // [new] при sampleRate > 0 обновляет частоту и при изменении сбрасывает pcm16ConverterCache
    func startRecording(deviceUID: String? = nil) throws
    func stopRecording(completion: @escaping (URL?) -> Void)   // URL=nil если нет данных/ошибка
    func cancelRecording()
    func cleanup()                                    // удалить temp-файл
}
```

### 3.2 `LiveAudioLevelNormalizer.swift`

```swift
struct LiveAudioLevelNormalizer {
    init()                                            // noiseFloorDB=-55, peakCeilingDB=-37, displayLevel=0
    mutating func reset()
    mutating func normalizedLevel(forRMS rms: Float) -> Float   // 0…1
}
```

### 3.3 `SystemAudioStatus.swift`

```swift
enum SystemAudioStatus {
    static func isDefaultOutputMuted() -> Bool
    @discardableResult static func setDefaultOutputMuted(_ muted: Bool) -> Bool
    static func defaultOutputVolume() -> Float?
}
```

---

## 4. Транскрипция

### 4.1 `TranscriptionService.swift`

```swift
class TranscriptionService {
    init(apiKey: String,
         baseURL: String = "https://api.groq.com/openai/v1",
         transcriptionModel: String = "whisper-large-v3",
         language: String? = nil,
         customVocabulary: String = "",
         geminiTranscriptionMode: GeminiTranscriptionMode = .smart,
         gigaAMComputeMode: GigaAMComputeMode = .cpuExact) throws
                                     // параметр gigaAMComputeMode [new];
                                     // throws invalidBaseURL — кроме GigaAM-модели [new]:
                                     // при GigaAMModelCatalog.handlesModel(model) baseURL/apiKey не проверяются
    func transcribe(fileURL: URL) async throws -> String
    static let transcriptionAttempts: Int                                  // 3
    static func transcriptionAttempts(forModel model: String) -> Int       // [new] GigaAM → 1, иначе 3
    static func effectiveTimeoutSeconds(forModel model: String,
                                        configuredSeconds: TimeInterval) -> TimeInterval
                                     // [new] GigaAM → max(configured, 60), иначе configured
    static func timeoutError(forModel model: String,
                             timeoutSeconds: TimeInterval) -> TranscriptionError
                                     // [new] GigaAM → .localInferenceFailed("Transcription timed out — try again."),
                                     // иначе .transcriptionTimedOut(timeoutSeconds)
    static func transcribeWithRetries(attempts: Int = transcriptionAttempts,
        operation: () async throws -> String) async throws -> String
    static func isRetryableTranscriptionError(_ error: Error) -> Bool      // локальные ошибки → false [new]
    static func responseFormat(forModel model: String) -> String
    static func validateAPIKey(_ key: String,
        baseURL: String = "https://api.groq.com/openai/v1") async -> ValidateOutcome
    static func validateOutcome(forHTTPStatus status: Int, host: String?) -> ValidateOutcome
    static func friendlyHTTPMessage(status: Int, host: String?) -> String
}

/// Результат валидации ключа (аудит B, P1-2): различает отвергнутый ключ
/// (HTTP 401/403) и недоступного провайдера (сеть/таймаут/429/5xx).
enum ValidateOutcome: Equatable {
    case valid
    case invalidKey
    case unavailable(String)   // user-facing detail
}

enum TranscriptionError: LocalizedError {
    case invalidBaseURL(String)
    case uploadFailed(String)
    case submissionFailed(String)
    case transcriptionFailed(String)
    case transcriptionTimedOut(TimeInterval)
    case pollFailed(String)
    case audioPreparationFailed(String)
    case emptyTranscript        // «The provider returned an empty transcript.» — пустой вывод; transient для retry
    case httpStatus(Int, String)// статус + сообщение; retry-политика видит код: ≥500 — transient, 429/4xx — fail fast
    case localModelNotInstalled          // [new] веса GigaAM-v4 не установлены; non-retryable
    case localModelInvalid(String)       // [new] битые/чужие артефакты, tokens.json ≠ 1024; non-retryable
    case localInferenceFailed(String)    // [new] ошибка CoreML-инференса/формы тензора; non-retryable
    var errorDescription: String? { get }
    var isLocalModelError: Bool { get }  // [new] true только для трёх локальных кейсов
}
```

Тексты локальных ошибок — спека 10 §3.9 (без слов `"offline"` / `"network"`);
`AppState.formattedTranscriptionError` возвращает их без подмены (00 §2.10)
по признаку `isLocalModelError` `[new]` — чистая часть контракта, проверяемая
тестами без AppKit (`AppState.swift` в тестовую компоновку не входит).
Таймаут локальной модели — тоже локальная ошибка
(`timeoutError(forModel:timeoutSeconds:)` `[new]`), поэтому `NetworkMonitor.isOnline`
для неё не читается и она не превращается в `"No internet — check connection"`.

Контракт retry-политики (спека 10 §3.3): **обе** HTTP-ветки (`processBatchResponse`
и `transcribeWithGemini`) обязаны бросать `.httpStatus` — статус, зашитый в строку
(`.submissionFailed`/`.transcriptionFailed`), невидим классификатору и приводит к
ретраю 429 против того же поминутного токен-лимита (провайдер unmetered, лимит
20k токенов/мин).

### 4.2 `TranscriptTextCore.swift`

```swift
enum TranscriptionResponseParsingError: Error, Equatable { case invalidResponse }

enum TranscriptionResponseParser {
    static func parse(_ data: Data) throws -> String   // JSON text | plain text fallback
    // приватно: hallucinationPhrases: Set<String>, hallucinationNoSpeechThreshold = 0.1
}

enum TranscriptOutputSanitizer {
    static func verbatimTranslation(_ value: String) -> String
    static func postProcessedTranscript(_ value: String) -> String  // кавычки + "EMPTY"→""
    static func commandModeTranscript(_ value: String) -> String    // только trim
    static func appearsToHaveExecutedInstruction(rawTranscript: String,
        cleanedTranscript: String, outputLanguage: String) -> Bool
}
```

### 4.3 `GeminiTranscription.swift`

```swift
enum GeminiTranscription {
    static let defaultBaseURL: String                  // "https://generativelanguage.googleapis.com/v1beta"
    static func handlesModel(_ model: String) -> Bool  // gemini-*transcribe*, не "-live"
    static func resolvedBaseURL(from configuredBaseURL: String) -> String
    static func endpoint(baseURL: URL) -> URL          // + "/interactions"
    static func requestBody(model: String, audioData: Data, mimeType: String,
        customVocabulary: String) throws -> Data
    static func vocabularyTerms(from rawVocabulary: String) -> [String]  // дедуп + ≤1000
    static func failureMessage(fromResponse data: Data, fallback: String) -> String
    static func transcript(fromResponse data: Data) throws -> String
}
```

### 4.4 `RealtimeTranscriptBackend.swift`

```swift
protocol RealtimeTranscriptBackend: AnyObject {
    var onPartialUpdate: ((String) -> Void)? { get set }   // main queue
    var preferredInputSampleRate: Int { get }              // [new] 24_000 (облако) | 16_000 (GigaAM)
    var providesFinalTranscript: Bool { get }              // [new] true (облако) | false (GigaAM: финал из WAV)
    func start() throws
    func appendPCM16(_ data: Data)                         // 16-bit LE mono PCM @ preferredInputSampleRate
    func commitAndAwaitFinal() async throws -> String
    func cancel()
}

extension RealtimeTranscriptBackend {                      // [new] обратные дефолты для облачных сервисов
    /// Литерал 24_000 (совпадает с AudioRecorder.realtimeSampleRate): файл входит в
    /// TEST_PRODUCTION_SOURCES, а AudioRecorder.swift — нет.
    var preferredInputSampleRate: Int { 24_000 }
    var providesFinalTranscript: Bool { true }
}
```

### 4.5 `RealtimeTranscriptionService.swift`

```swift
enum RealtimeTranscriptionError: LocalizedError {
    case invalidBaseURL(String)
    case notConnected
    case serverError(code: String, message: String)
    case closedBeforeFinal
    var errorDescription: String? { get }
}

final class RealtimeTranscriptionService: RealtimeTranscriptBackend {
    struct Configuration {
        let baseURL: String
        let apiKey: String
        let model: String
        let language: String?
    }
    init(config: Configuration, session: URLSession = .shared)
    // protocol methods: start/appendPCM16/commitAndAwaitFinal/cancel
    static func deriveWebSocketURL(baseURL: String, model: String,
        language: String?) -> URL?
}
```

### 4.6 `GeminiLiveTranscription.swift`

```swift
enum GeminiLiveTranscription {
    struct ServerFrame {
        var transcript: String?
        var isComplete: Bool
        var errorMessage: String?
        var isSetupComplete: Bool
    }
    static let defaultBaseURL: String                  // "wss://generativelanguage.googleapis.com"
    static func handlesModel(_ model: String) -> Bool  // gemini-*…-transcribe-live
    static func socketURL(baseURL: String) -> URL?
    static func setupMessage(model: String, customVocabulary: String) throws -> String
    static func audioMessage(pcm16: Data, sampleRate: Int) throws -> String
    static func audioStreamEndMessage() throws -> String
    static func normalizedModelPath(_ model: String) -> String   // "models/<name>"
    static func parseServerFrame(_ text: String) -> ServerFrame
}
```

### 4.7 `GeminiLiveTranscriptionService.swift`

```swift
final class GeminiLiveTranscriptionService: RealtimeTranscriptBackend {
    struct Configuration {
        let baseURL: String
        let apiKey: String
        let model: String
        let customVocabulary: String
        let sampleRate: Int                            // AudioRecorder.realtimeSampleRate
    }
    init(config: Configuration, session: URLSession = .shared)
    // protocol methods
}
```

### 4.8 Локальная модель GigaAM-v4 (`Sources/GigaAM*.swift`) `[new]`

Все шесть файлов `[new]` (включая `Sources/GigaAMLiveTranscriptionService.swift` `[new]`,
ADR-0013) входят в `TEST_PRODUCTION_SOURCES` (спека 33 §1) и не
импортируют AppKit/SwiftUI. Поведение — спека 10 §8, хранилище — спека 22 §4a.

```swift
// Sources/GigaAMModelCatalog.swift [new] — import Foundation, CoreML
struct GigaAMArtifactFile: Equatable {                       // [new]
    let relativePath: String   // путь внутри ревизии, напр. "GigaAMv4Encoder.mlpackage/Manifest.json"
    let byteCount: Int64       // точный размер
    let sha256: String         // 64 hex, нижний регистр
    var remoteURL: URL { get } // GigaAMModelCatalog.baseDownloadURL + relativePath
}

enum GigaAMModelCatalog {                                    // [new]
    static let modelID = "gigaam-v4-e2e-rnnt"
    static let revision = "4501b92b55f6a6d22adc2bbd3f58491b999e0d32"
    static let baseDownloadURL: URL   // https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/<revision>/
    static let artifacts: [GigaAMArtifactFile]   // ровно 11, порядок и значения — спека 22 §4a
    static let totalByteCount: Int64 = 483_142_745
    static let compiledModelNames = ["GigaAMv4Encoder", "GigaAMv4DecoderStep", "GigaAMv4JointStep"]
    // mel front-end (спека 10 §8.3)
    static let sampleRate = 16_000
    static let nFFT = 320
    static let nFreqs = 161
    static let winLength = 320
    static let hopLength = 160
    static let melBins = 64
    static let maxWindowSamples = 480_000
    static let maxMelFrames = 2999
    // нарезка (спека 10 §8.2)
    static let silenceSearchOffset = 400_000
    static let silenceWindowSamples = 1600
    static let silenceHopSamples = 800
    // RNN-T (спека 10 §8.5)
    static let maxEncodedFrames = 750
    static let blankID = 1024
    static let vocabSize = 1024
    static let numClasses = 1025
    static let predHidden = 320
    static let encHidden = 768
    static let maxSymbolsPerStep = 10
    // runtime
    static let idleUnloadSeconds: TimeInterval = 300
    static let minimumTimeoutSeconds: TimeInterval = 60
    // веса ревизии — CoreML8 (specificationVersion = 9): runtime только macOS 15.0+,
    // сборка приложения остаётся macosx13.0 (спека 33 §2.1, ADR-0012)
    static let minimumMacOSMajorVersion = 15                  // [new]
    static func isRuntimeSupported(osMajorVersion: Int) -> Bool   // [new] osMajorVersion >= minimumMacOSMajorVersion
    static var isRuntimeSupported: Bool { get }               // [new]
                                     // if #available(macOS 15.0, *) { return true } else { return false }
    static let unsupportedRuntimeMessage = "On-device GigaAM-v4 requires macOS 15 or newer."   // [new]
                                     // текст отказа (менеджер → .failed, рантайм → localModelInvalid)
    static let unsupportedRuntimeHint = "Requires macOS 15 or later"   // [new] подпись неактивной плитки (спека 30)
    static func handlesModel(_ model: String) -> Bool   // trim + caseInsensitive == modelID
}

enum GigaAMComputeMode: String, CaseIterable, Identifiable {  // [new]
    case cpuExact, neuralEngine
    static let storageKey = "gigaam_compute_mode"
    var id: String { rawValue }
    var title: String                        // "CPU (exact)" | "Neural Engine (faster)"
    var encoderComputeUnits: MLComputeUnits  // .cpuOnly | .cpuAndNeuralEngine
    var headComputeUnits: MLComputeUnits     // всегда .cpuOnly (DecoderStep + JointStep)
}

// Sources/GigaAMMelExtractor.swift [new] — import Foundation, AVFoundation, Accelerate, CoreML
struct GigaAMMelFeatures {                   // [new]
    let features: MLMultiArray               // Float32 [1, 64, 2999]; хвост melFrames..<2999 = 0
    let length: MLMultiArray                 // Int32 [1] = melFrames
    let melFrames: Int                       // 0...2999
}

enum GigaAMMelExtractor {                    // [new]
    static func loadSamples(from fileURL: URL) throws -> [Float]
                                     // 16 kHz mono Float32 [-1, 1); ошибка → TranscriptionError.audioPreparationFailed
    static func chunkRanges(for samples: [Float]) -> [Range<Int>]
                                     // count ≤ 480_000 → [0..<count]; иначе silence valley
    static func melFrameCount(sampleCount: Int) -> Int
                                     // < 320 → 0; иначе min(2999, (count - 320) / 160 + 1)
    static func periodicHannWindow() -> [Float]                            // 320 отсчётов
    static func hzToMelHTK(_ hz: Double) -> Double                         // [new] 2595 · log10(1 + hz / 700)
    static func melToHzHTK(_ mel: Double) -> Double                        // [new] 700 · (10^(mel / 2595) − 1)
    static func htkMelFilterBank() -> [Float]                              // 161 × 64, row-major
    static func logMelSpectrogram(_ samples: ArraySlice<Float>) -> [Float] // melFrames × 64, row-major
    static func features(for samples: ArraySlice<Float>) throws -> GigaAMMelFeatures
}

// Sources/GigaAMTokenizer.swift [new] — import Foundation
struct GigaAMTokenizer {                     // [new]
    let pieces: [String]                     // ровно 1024
    init(pieces: [String]) throws            // count != 1024 → TranscriptionError.localModelInvalid
    init(contentsOf url: URL) throws         // JSON-массив строк; ошибка → localModelInvalid
    func decode(_ tokenIDs: [Int]) -> String
}

// Sources/GigaAMTranscriber.swift [new] — import Foundation, CoreML, Accelerate
protocol GigaAMCoreMLBackend: AnyObject {    // [new]
    /// Encoder: `features` [1, 64, 2999] Float32 + `length` [1] Int32
    /// → `encoded` [1, 768, 750] + `encoded_len` [1].
    func encode(features: MLMultiArray, length: MLMultiArray) throws
        -> (encoded: MLMultiArray, encodedLength: Int)
    /// DecoderStep: `token` [1, 1] Int32, `h_in` / `c_in` [1, 1, 320] Float32
    /// → `dec_out` [1, 320], `h_out`, `c_out`.
    func decoderStep(token: Int32, hIn: MLMultiArray, cIn: MLMultiArray) throws
        -> (decOut: MLMultiArray, hOut: MLMultiArray, cOut: MLMultiArray)
    /// JointStep: `enc_t` [1, 768], `dec_t` [1, 320] Float32 → `logits` [1, 1025].
    func joint(encT: MLMultiArray, decT: MLMultiArray) throws -> MLMultiArray
}

final class LiveGigaAMCoreMLBackend: GigaAMCoreMLBackend {   // [new]
    init(compiledDirectory: URL, computeMode: GigaAMComputeMode) throws
                                     // [new] первой строкой: !GigaAMModelCatalog.isRuntimeSupported →
                                     // localModelInvalid(unsupportedRuntimeMessage);
                                     // 3 × MLModel(contentsOf:configuration:) из Compiled/*.mlmodelc;
                                     // нет каталога → localModelNotInstalled, ошибка загрузки → localModelInvalid
}

enum GigaAMTranscriber {                     // [new]
    static func validEncodedFrames(melFrames: Int, encodedLength: Int) -> Int
                                     // max(0, min(750, encodedLength, ((melFrames + 1) / 2 + 1) / 2))
    static func greedyDecode(features: GigaAMMelFeatures,
                             backend: GigaAMCoreMLBackend) throws -> [Int]
    static func transcribe(samples: [Float], backend: GigaAMCoreMLBackend,
                           tokenizer: GigaAMTokenizer) throws -> String
    static func float(at indices: [Int], in array: MLMultiArray) throws -> Float   // строго по strides
    static func argmax(logits: MLMultiArray) throws -> Int                        // ничья → меньший индекс
}

actor GigaAMModelRuntime {                   // [new]
    static let shared: GigaAMModelRuntime
    init(modelDirectory: URL = GigaAMModelManager.defaultModelDirectory(),
         idleUnloadSeconds: TimeInterval = GigaAMModelCatalog.idleUnloadSeconds)
    func prewarmIfNeeded(computeMode: GigaAMComputeMode) async
                                     // !isRuntimeSupported → молча return [new]
    func transcribe(fileURL: URL, computeMode: GigaAMComputeMode) async throws -> String
                                     // [new] !isRuntimeSupported → localModelInvalid(unsupportedRuntimeMessage)
                                     // до загрузки; таймер простоя отменяется в НАЧАЛЕ вызова
                                     // и перепланируется в defer (спека 10 §8.7)
    func transcribeSamples(_ samples: [Float], computeMode: GigaAMComputeMode) async throws -> String
                                     // [new] ADR-0013: инференс по 16 kHz Float32 буферу для live-превью;
                                     // activeTranscriptions += 1, отмена/перепланировка 300s idle-unload,
                                     // ensureLoaded(computeMode:) ДО второго try Task.checkCancellation()
                                     // (прогрев ANE кэшируется даже при ранней отмене превью)
    func unload()
    private var idleTimerGeneration: UInt64  // [new] инкремент на входе в transcribe (прошлый sleep-таймер
                                     // устаревает и отменяется); таймер выгружает только при совпадении
    private var activeTranscriptions: Int    // [new] += 1 на входе в transcribe, -= 1 в defer;
                                     // новый 300-секундный таймер в defer только при == 0 (спека 10 §8.7)
}

// Sources/GigaAMModelManager.swift [new] — import Foundation, Combine, CoreML, CryptoKit
enum GigaAMModelState: Equatable {           // [new]
    case notInstalled
    case downloading(progress: Double)       // 0...1 по байтам от totalByteCount
    case verifying
    case compiling
    case ready
    case failed(String)                      // user-facing, без путей и секретов
}

final class GigaAMModelManager: ObservableObject {   // [new]
    @Published private(set) var state: GigaAMModelState   // публикуется на main queue
    init(modelDirectory: URL = GigaAMModelManager.defaultModelDirectory())
    static func defaultModelDirectory() -> URL   // <Application Support>/<AppName>/Models/gigaam-v4-e2e-rnnt/
    func refreshState()
    func startDownload()             // [new] !GigaAMModelCatalog.isRuntimeSupported → сразу
                                     // .failed(unsupportedRuntimeMessage) без сетевого запроса;
                                     // новое downloadGeneration; игнор во время deleteModel (спека 22 §4a)
    func cancelDownload()            // [new] инкремент downloadGeneration
    func deleteModel()               // [new] первой строкой guard !isDeleting else { return } (двойное
                                     // нажатие Delete); сериализован с startDownload (спека 22 §4a.5)
    private var downloadGeneration: UInt64   // [new] финальное состояние и очистка задач
                                     // пишутся только при совпадении поколения
    @Published private(set) var isDeleting: Bool   // [new] true на время deleteModel(); startDownload()
                                     // в этот момент не стартует; UI отключает Download/Delete
    static func verifyArtifact(_ artifact: GigaAMArtifactFile, at fileURL: URL) throws
                                     // размер + SHA-256; расхождение → localModelInvalid
    static func installVerifiedArtifacts(stagingDirectory: URL, modelDirectory: URL,
                                         artifacts: [GigaAMArtifactFile],
                                         compileModel: (URL) throws -> URL) throws
                                     // verifyArtifact для ВСЕХ artifacts до первого compileModel
}

// Sources/GigaAMLiveTranscriptionService.swift [new] — import Foundation, Accelerate, os
final class GigaAMLiveTranscriptionService: RealtimeTranscriptBackend, @unchecked Sendable {   // [new]
    typealias SampleTranscriber = @Sendable ([Float], GigaAMComputeMode) async throws -> String   // [new]

    struct TimingConfiguration: Equatable, Sendable {        // [new]
        let pollInterval: TimeInterval                       // 0.08
        let minInitialSamples: Int                           // 8_000 (0.50 с @ 16 kHz)
        let minStepSamples: Int                              // 4_800 (0.30 с @ 16 kHz)
        let minCooldownSeconds: TimeInterval                 // 0.35
        let maxCooldownSeconds: TimeInterval                 // 1.20
        let silenceRMSThreshold: Float                       // 0.008 (-42 dBFS)
        let minSpeechOnsetFrames: Int                        // [new] 8 (160 мс при minInitialSamples = 8_000)
        static let `default`: TimingConfiguration
        init(pollInterval: TimeInterval = 0.08,
             minInitialSamples: Int = 8_000,
             minStepSamples: Int = 4_800,
             minCooldownSeconds: TimeInterval = 0.35,
             maxCooldownSeconds: TimeInterval = 1.20,
             silenceRMSThreshold: Float = 0.008,
             minSpeechOnsetFrames: Int? = nil)               // [new] nil → max(1, min(8, (minInitialSamples / 320) / 2))
    }

    var onPartialUpdate: ((String) -> Void)?                 // main queue, непустые уникальные строки
    var preferredInputSampleRate: Int { GigaAMModelCatalog.sampleRate }   // 16_000
    var providesFinalTranscript: Bool { false }              // финал всегда из WAV

    init(computeMode: GigaAMComputeMode,
         timing: TimingConfiguration = .default,
         sampleTranscriber: @escaping SampleTranscriber = { samples, mode in
             try await GigaAMModelRuntime.shared.transcribeSamples(samples, computeMode: mode)
         })

    func start() throws                                      // запускает single-flight runLoop()
    func appendPCM16(_ data: Data)                           // Int16 LE → Float32 [-1.0, 1.0); <2 B и нечётный хвост отбрасываются
    func commitAndAwaitFinal() async throws -> String        // cancel() и возврат ""
    func cancel()                                            // идемпотентно: стоп цикла, очистка буфера, запрет поздних onPartialUpdate
}
```

---

## 5. Пост-обработка, контекст, LLM-инфраструктура

### 5.1 `PostProcessingService.swift`

```swift
enum PostProcessingError: LocalizedError {
    case requestFailed(Int, String)
    case rateLimited(model: String, retryAfter: TimeInterval)
    case invalidResponse(String)
    case invalidInput(String)
    case emptyOutput
    case requestTimedOut(TimeInterval)
    case suspectedInstructionExecution
    var errorDescription: String? { get }
}

struct PostProcessingResult {
    let transcript: String
    let prompt: String
}

final class PostProcessingService {
    static let defaultSystemPrompt: String        // длинный текст (00-architecture §4.4)
    static let defaultSystemPromptDate: String    // "2026-05-13"
    static let commandModeSystemPrompt: String

    init(apiKey: String,
         baseURL: String = "https://api.groq.com/openai/v1",
         preferredModel: String = "",
         preferredFallbackModel: String = "",
         instructionExecutionGuardEnabled: Bool = true)

    func postProcess(transcript: String, context: AppContext, customVocabulary: String,
        customSystemPrompt: String = "", outputLanguage: String = "")
        async throws -> PostProcessingResult

    func translateVerbatim(transcript: String, targetLanguage: String)
        async throws -> PostProcessingResult

    func commandTransform(selectedText: String, voiceCommand: String, context: AppContext,
        customVocabulary: String, outputLanguage: String = "")
        async throws -> PostProcessingResult

    static func applyOutputLanguage(_ prompt: String, language: String) -> String
    static func verbatimTranslationSystemPrompt(targetLanguage: String) -> String
}
```

### 5.2 `AppContextService.swift`

```swift
struct AppSelectionSnapshot {
    let appName: String?
    let bundleIdentifier: String?
    let windowTitle: String?
    let selectedText: String?
}

struct AppContext {
    let appName: String?
    let bundleIdentifier: String?
    let windowTitle: String?
    let selectedText: String?
    let currentActivity: String
    let contextSystemPrompt: String?
    let contextPrompt: String?
    let screenshotDataURL: String?
    let screenshotMimeType: String?
    let screenshotError: String?
    var contextSummary: String { get }     // == currentActivity
}

final class AppContextService {
    static let defaultContextModel: String           // "qwen/qwen3.6-27b"
    static let defaultContextPrompt: String          // двух предложений, текст в 00-arch
    static let defaultContextPromptDate: String      // "2026-02-24"
    static let defaultScreenshotMaxDimension: CGFloat // 1024

    init(apiKey: String,
         baseURL: String = "https://api.groq.com/openai/v1",
         customContextPrompt: String = "",
         contextModel: String = AppContextService.defaultContextModel,
         screenshotMaxDimension: CGFloat = AppContextService.defaultScreenshotMaxDimension)

    func collectSelectionSnapshot() -> AppSelectionSnapshot
    func collectContext() async -> AppContext
    static func activitySummary(from rawContent: String, model: String) -> String?
}
```

### 5.3 `LLMAPITransport.swift`

```swift
enum LLMAPITransport {
    static func data(for request: URLRequest) async throws -> (Data, URLResponse)
    static func upload(for request: URLRequest, from bodyData: Data)
        async throws -> (Data, URLResponse)
}
```

### 5.4 `LLMCooldownManager.swift`

```swift
actor LLMCooldownManager {
    static let shared = LLMCooldownManager()
    func isInCooldown(_ model: String) -> Bool
    func setCooldown(_ model: String, retryAfterSeconds: TimeInterval, persist: Bool = false)
    func effectivePrimary(_ primary: String, fallback: String?) -> String?
    nonisolated static func udKey(for model: String) -> String
    // "llm_cooldown_expiry_\(model)"
    nonisolated static func rateLimitCooldown(from httpResponse: HTTPURLResponse)
        -> (seconds: TimeInterval, isDaily: Bool)
}
```

### 5.5 `ModelConfiguration.swift` (public!)

```swift
public struct ModelConfig {
    public let maxCompletionTokens: Int?
    public let reasoningEffort: String?
    public let includeReasoning: Bool?
    public let shouldStripThinkTags: Bool
}

public struct ModelConfiguration {
    public static let llmModels: [String]
    // ["openai/gpt-oss-20b", "openai/gpt-oss-120b", "openai/gpt-oss-safeguard-20b",
    //  "qwen/qwen3.6-27b", "groq/compound", "groq/compound-mini"]
    public static let visionModels: [String]          // ["qwen/qwen3.6-27b"]
    public static let transcriptionModels: [String]
    // ["whisper-large-v3", "whisper-large-v3-turbo", "gemini-3.5-transcribe",
    //  "gigaam-v4-e2e-rnnt"]   // последний элемент [new], ADR-0012
    public static func config(for model: String) -> ModelConfig
    public static func stripThinkTags(_ text: String) -> String
}
```

`config(for:)` — таблица (после нормализации lowercase/trim и алиасов без провайдера
`qwen3-32b→qwen/qwen3-32b`, `qwen3.6-27b`, `gpt-oss-20b/120b/safeguard-20b` → с
`openai/`):

| model | maxCompletionTokens | reasoningEffort | includeReasoning | shouldStripThinkTags |
|---|---|---|---|---|
| openai/gpt-oss-20b | 4096 | "low" | false | false |
| openai/gpt-oss-120b | nil | nil | nil | false |
| openai/gpt-oss-safeguard-20b | nil | nil | nil | false |
| qwen/qwen3-32b | nil | nil | nil | true |
| qwen/qwen3.6-27b | nil | "none" | false | true |
| llama-3.1-8b-instant / llama-3.3-70b-versatile / meta-llama/* / allam-2-7b / canopylabs/* / groq/compound / groq/compound-mini / whisper-large-v3 / whisper-large-v3-turbo | nil | nil | nil | false |
| прочие (fallback) | nil | nil | nil | false |

---

## 6. Хоткеи

### 6.1 `ShortcutCore/ShortcutModels.swift`

```swift
struct ShortcutModifiers: OptionSet, Hashable, Codable {
    let rawValue: Int
    static let command  // 1<<0
    static let control  // 1<<1
    static let option   // 1<<2
    static let shift    // 1<<3
    static let function // 1<<4
    var orderedDisplayNames: [String] { get }
    // ["Cmd ⌘", "Ctrl ⌃", "Option ⌥", "Shift ⇧", "Fn 🌐"] в этом порядке
}

enum ShortcutBindingKind: String, Codable { case disabled, key, modifierKey }

enum RecordingTriggerMode: String, Codable {
    case hold, toggle
    var badgeTitle: String { get }   // "Hold" | "Tap"
}

enum ShortcutRole { case hold, toggle, copyAgain
    var title: String { get }        // "Hold to Talk" | "Tap to Toggle" | "Paste Again"
}

enum ShortcutEvent: Equatable {
    case holdActivated, holdDeactivated, toggleActivated, toggleDeactivated, copyAgainTriggered
}

struct ShortcutConfiguration: Equatable {
    let hold: ShortcutBinding
    let toggle: ShortcutBinding
    let copyAgain: ShortcutBinding
    let permittedAdditionalExactMatchModifiers: ShortcutModifiers
    init(hold: ShortcutBinding, toggle: ShortcutBinding,
         copyAgain: ShortcutBinding = .disabled,
         permittedAdditionalExactMatchModifiers: ShortcutModifiers = [])
    static let disabled: ShortcutConfiguration
}

enum ShortcutPreset: String, CaseIterable, Identifiable, Codable {
    case fnKey = "fn", rightOption = "rightOption", f5 = "f5"
    var title: String { get }        // "Fn 🌐" | "Right Option ⌥" | "F5"
    var binding: ShortcutBinding { get }
    // fnKey:       keyCode 63, keyDisplay "Fn",           kind .modifierKey
    // rightOption: keyCode 61, keyDisplay "Right Option", kind .modifierKey
    // f5:          keyCode 96, keyDisplay "F5",           kind .key
}

struct ShortcutBinding: Codable, Hashable, Identifiable, Equatable {
    let keyCode: UInt16
    let keyDisplay: String
    let modifiers: ShortcutModifiers
    let kind: ShortcutBindingKind
    let preset: ShortcutPreset?
    let exactModifierKeyCodes: Set<UInt16>?
    init(keyCode: UInt16, keyDisplay: String, modifiers: ShortcutModifiers,
         kind: ShortcutBindingKind, preset: ShortcutPreset?,
         exactModifierKeyCodes: Set<UInt16>? = nil)
    var id: String { get }
    // "\(kind.rawValue):\(keyCode):\(modifiers.rawValue):\(preset?.rawValue ?? "custom"):\(exactIDs)"
    var displayName: String { get }             // "Disabled" | modifiers + primary, join " + "
    var selectionTitle: String { get }
    var isCustom: Bool { get }
    var isDisabled: Bool { get }
    var specificityScore: Int { get }           // modifierDisplayNames.count
    var usesFnKey: Bool { get }                 // keyCode 63 или .function
    var requiresExactModifierMatch: Bool { get }
    func withAddedModifiers(_ extraModifiers: ShortcutModifiers) -> ShortcutBinding
    func normalizedForStorageMigration() -> ShortcutBinding
    func conflicts(with other: ShortcutBinding) -> Bool
    var modifierDisplayNames: [String] { get }

    static let disabled: ShortcutBinding        // keyCode 0, "Disabled", .disabled
    static let defaultHold: ShortcutBinding     // ShortcutPreset.fnKey.binding
    static let defaultToggle: ShortcutBinding   // defaultHold.withAddedModifiers(.command)
    static let modifierKeyCodes: Set<UInt16>    // [54,55,56,58,59,60,61,62,63]
    static func logicalModifier(forKeyCode: UInt16) -> ShortcutModifiers?
    // 54,55→.command; 59,62→.control; 58,61→.option; 56,60→.shift; 63→.function
    static func modifiers(for pressedModifierKeyCodes: Set<UInt16>) -> ShortcutModifiers
    static func canonicalModifierKeyCode(for keyCode: UInt16) -> UInt16
    // 54→55, 60→56, 61→58, 62→59, иначе сам
    static func exactModifierKeyCodes(for modifiers: ShortcutModifiers) -> Set<UInt16>
    // левые: cmd 55, ctrl 59, opt 58, shift 56, fn 63
    static func exactModifierKeyCodesPreservingSides(for modifiers: ShortcutModifiers) -> Set<UInt16>
    // обе стороны: cmd {54,55}, ctrl {59,62}, opt {58,61}, shift {56,60}, fn {63}
    static func matchingModifierKeyCodes(for modifiers: ShortcutModifiers) -> Set<UInt16>
    static func logicalModifierDisplayLabel(for keyCode: UInt16) -> String
    static func modifier(forKeyCode keyCode: UInt16) -> ShortcutModifiers?
    static func exactModifierDisplayLabel(for keyCode: UInt16) -> String?
    static func normalizedExactModifierKeyCodes(_ set: Set<UInt16>?) -> Set<UInt16>?
    static func orderedExactModifierKeyCodes(_ set: Set<UInt16>) -> [UInt16]
    static func exactModifierKeyCodesMatch(_ pressed: Set<UInt16>,
        exactModifierKeyCodes: Set<UInt16>,
        permittedAdditionalExactMatchModifiers: ShortcutModifiers = []) -> Bool
    static func modifierDisplayNames(for modifiers: ShortcutModifiers,
        exactModifierKeyCodes: Set<UInt16>?) -> [String]
}
```

### 6.2 `ShortcutBinding.swift`

```swift
enum CommandModeStyle: String, CaseIterable, Codable, Identifiable {
    case automatic, manual
    var title: String { get }        // "Automatic" | "Manual"
}

enum CommandModeManualModifier: String, CaseIterable, Codable, Identifiable {
    case command, control, option, shift
    var title: String { get }        // "Cmd ⌘" | "Ctrl ⌃" | "Option ⌥" | "Shift ⇧"
    var shortcutModifier: ShortcutModifiers { get }
}

extension ShortcutModifiers {
    init(eventFlags: NSEvent.ModifierFlags)          // только 5 логических модификаторов
}

extension ShortcutBinding {
    static func from(event: NSEvent, pressedModifierKeyCodes: Set<UInt16>) -> ShortcutBinding?
    static func fromModifierKeyCode(_ keyCode: UInt16,
        pressedModifierKeyCodes: Set<UInt16>, allowBareModifier: Bool = false) -> ShortcutBinding?
    static func displayLabel(for keyCode: UInt16, event: NSEvent? = nil) -> String
}
```

### 6.3 `ShortcutCore/ShortcutMatcher.swift`

```swift
enum ShortcutInputEvent: Equatable {
    case modifierChanged(keyCode: UInt16, isDown: Bool)
    case modifierSnapshot(Set<UInt16>)
    case keyChanged(keyCode: UInt16, isDown: Bool, isRepeat: Bool)
    case backendReset
}

enum ShortcutConsumeDecision: Equatable { case consume, passthrough }

struct ShortcutInputState: Equatable {
    var pressedKeyCodes: Set<UInt16>
    var pressedModifierKeyCodes: Set<UInt16>
    var holdIsActive: Bool
    var toggleIsActive: Bool
    var copyAgainIsActive: Bool
    init()                                        // все пустые/false
    var currentModifiers: ShortcutModifiers { get }
    func hasPressedShortcutInputs(configuration: ShortcutConfiguration) -> Bool
}

struct ShortcutMatchResult: Equatable {
    let state: ShortcutInputState
    let emittedEvents: [ShortcutEvent]
    let consumeDecision: ShortcutConsumeDecision
}

enum ShortcutMatcher {
    static func reduce(state: ShortcutInputState, event: ShortcutInputEvent,
        configuration: ShortcutConfiguration) -> ShortcutMatchResult
}
```

Порядок emittedEvents: активации по убыванию `specificityScore`, затем деактивации по
возрастанию; `copyAgainTriggered` — только leading edge.

### 6.4 `ShortcutCore/DictationShortcutSessionController.swift`

```swift
enum DictationShortcutAction: Equatable {
    case start(RecordingTriggerMode)
    case stop
    case switchedToToggle
}

final class DictationShortcutSessionController {
    private(set) var activeMode: RecordingTriggerMode?
    private(set) var toggleStopArmed: Bool
    init()
    func handle(event: ShortcutEvent, isTranscribing: Bool) -> DictationShortcutAction?
    func beginManual(mode: RecordingTriggerMode)
    func forceToggleMode()
    func reset()
}
```

### 6.4a `ShortcutCore/ShortcutValidation.swift`

```swift
enum ShortcutValidation {
    static func validateAssignment(_ binding: ShortcutBinding,
                                   for role: ShortcutRole,
                                   hold: ShortcutBinding,
                                   toggle: ShortcutBinding,
                                   copyAgain: ShortcutBinding,
                                   activeManualEditModeModifier: ShortcutModifiers?) -> String?
    static func manualEditModeModifierCollision(for modifier: ShortcutModifiers,
                                                hold: ShortcutBinding,
                                                toggle: ShortcutBinding,
                                                copyAgain: ShortcutBinding) -> String?
}
```

Проверка `Paste Again` против модификатора Edit Mode срабатывает только при непустом `activeManualEditModeModifier` (`isCommandModeEnabled && commandModeStyle == .manual`); обе функции проверяют полный набор `effectiveModifiers(for:)` (`binding.modifiers`, модификаторы из `exactModifierKeyCodes` и primary-модификатор для `.modifierKey`, включая голые пресеты с `modifiers: []`).

### 6.5 `HotkeyManager.swift`

```swift
final class HotkeyManager {
    init()
    var onShortcutEvent: ((ShortcutEvent) -> Void)?
    var onEscapeKeyPressed: (() -> Bool)?             // true = событие поглощено
    var currentPressedModifiers: ShortcutModifiers { get }
    var hasPressedShortcutInputs: Bool { get }
    func start(configuration: ShortcutConfiguration) throws
    func stop()
}
```

### 6.6 `GlobalShortcutBackend.swift`

```swift
enum GlobalShortcutBackendError: LocalizedError {
    case eventTapUnavailable
    case eventTapRunLoopSourceUnavailable
    var errorDescription: String? { get }
}

final class GlobalShortcutBackend {
    init()
    var onInputEvent: ((ShortcutInputEvent) -> ShortcutConsumeDecision)?
    var onEscapeKeyPressed: (() -> Bool)?
    func start() throws
    func stop()
}
```

### 6.7 `LocalShortcutCaptureBackend.swift`

```swift
final class LocalShortcutCaptureBackend {
    init()
    var onInputEvent: ((ShortcutInputEvent) -> Void)?
    var onKeyDownEvent: ((NSEvent) -> Void)?
    func start()
    func stop()
}
```

### 6.8 `ModifierKeyEventState.swift`

```swift
enum ModifierKeyEventState {
    static let fnKeyCode: UInt16                      // 63
    static func isKeyDown(for event: NSEvent) -> Bool?
    static func pressedModifierKeyCodes(for event: NSEvent,
        trustedFunctionKeyIsDown: Bool? = nil) -> Set<UInt16>
    static func currentFunctionKeyIsDown() -> Bool
}
```

### 6.9 `SetupTestHotkeyHarness.swift`

```swift
@MainActor final class SetupTestHotkeyHarness: ObservableObject {
    init()
    var isTranscribing: Bool                          // var, выставляется снаружи
    var onAction: ((DictationShortcutAction) -> Void)?
    func start(configuration: ShortcutConfiguration, startDelay: TimeInterval) throws
    func stop()
    func resetSession()
}
```

---

## 7. История и данные

### 7.1 `PipelineHistoryItem.swift`

```swift
enum PipelineHistoryItemIntent: String, Codable {
    case dictation
    case commandAutomatic = "command:automatic"
    case commandManual = "command:manual"
}

struct PipelineHistoryItem: Identifiable, Codable {
    let intent: PipelineHistoryItemIntent             // дефолт .dictation
    let selectedText: String?                         // nil
    let capturedSelection: String?                    // nil
    let id: UUID                                      // дефолт UUID()
    let timestamp: Date
    let rawTranscript: String
    let postProcessedTranscript: String
    let postProcessingPrompt: String?
    let systemPrompt: String?                         // nil
    let contextSummary: String
    let contextSystemPrompt: String?                  // nil
    let contextPrompt: String?                        // nil
    let contextScreenshotDataURL: String?
    let contextScreenshotStatus: String
    let postProcessingStatus: String
    let debugStatus: String
    let customVocabulary: String
    let audioFileName: String?                        // nil
    let contextAppName: String?                       // nil
    let contextBundleIdentifier: String?              // nil
    let contextWindowTitle: String?                   // nil

    init(intent: PipelineHistoryItemIntent = .dictation, selectedText: String? = nil,
         capturedSelection: String? = nil, id: UUID = UUID(), timestamp: Date,
         rawTranscript: String, postProcessedTranscript: String,
         postProcessingPrompt: String?, systemPrompt: String? = nil,
         contextSummary: String, contextSystemPrompt: String? = nil,
         contextPrompt: String? = nil, contextScreenshotDataURL: String?,
         contextScreenshotStatus: String, postProcessingStatus: String,
         debugStatus: String, customVocabulary: String, audioFileName: String? = nil,
         contextAppName: String? = nil, contextBundleIdentifier: String? = nil,
         contextWindowTitle: String? = nil)
}
```

### 7.2 `PipelineHistoryStore.swift`

```swift
final class PipelineHistoryStore {
    init()                                            // загрузка синхронная, фолбэк in-memory
    func loadAllHistory() -> [PipelineHistoryItem]    // timestamp desc
    func append(_ item: PipelineHistoryItem, maxCount: Int) throws -> [String]
    func update(_ item: PipelineHistoryItem) throws
    func delete(id: UUID) throws -> String?           // → audioFileName удалённой записи
    func clearAll() throws -> [String]
    func trim(to maxCount: Int) throws -> [String]
}

@objc(PipelineHistoryEntry)
final class PipelineHistoryEntry: NSManagedObject {
    @NSManaged var id: UUID
    @NSManaged var intent: String?
    @NSManaged var selectedText: String?
    @NSManaged var capturedSelection: String?
    @NSManaged var timestamp: Date?
    @NSManaged var rawTranscript: String?
    @NSManaged var postProcessedTranscript: String?
    @NSManaged var postProcessingPrompt: String?
    @NSManaged var systemPrompt: String?
    @NSManaged var contextSummary: String?
    @NSManaged var contextSystemPrompt: String?
    @NSManaged var contextPrompt: String?
    @NSManaged var contextScreenshotDataURL: String?
    @NSManaged var contextScreenshotStatus: String?
    @NSManaged var postProcessingStatus: String?
    @NSManaged var debugStatus: String?
    @NSManaged var customVocabulary: String?
    @NSManaged var audioFileName: String?
    @NSManaged var contextAppName: String?
    @NSManaged var contextBundleIdentifier: String?
    @NSManaged var contextWindowTitle: String?
}
```

Entity-схема (строится в `makeModel()`, entity name `PipelineHistoryEntry`):
`intent` String optional default `"dictation"`; `selectedText`, `capturedSelection`,
`postProcessingPrompt`, `systemPrompt`, `contextSystemPrompt`, `contextPrompt`,
`contextScreenshotDataURL`, `audioFileName`, `contextAppName`,
`contextBundleIdentifier`, `contextWindowTitle` — String optional; `id` UUID required;
`timestamp` Date required; `rawTranscript`, `postProcessedTranscript`, `contextSummary`,
`contextScreenshotStatus`, `postProcessingStatus`, `debugStatus`, `customVocabulary` —
String required.

### 7.3 `KeychainStorage.swift`

```swift
enum AppSettingsStorage {
    static func load(account: String) -> String?      // с миграцией из Keychain
    static func save(_ value: String, account: String)
    static func delete(account: String)
}
```

Файл: `~/Library/Application Support/<AppName>/.settings`, JSON `[String: String]`,
запись атомарная, права 0600. Ключ миграции: `"keychain_migration_done"`.
Keychain-миграция: kSecClassGenericPassword, service = `Bundle.main.bundleIdentifier ??
"com.nick8cyber.omniflow"`, account = ключ.

---

## 8. Сервисное

### 8.1 `NetworkMonitor.swift`

```swift
final class NetworkMonitor {
    static let shared = NetworkMonitor()
    private init()
    var isOnline: Bool { get }        // потокобезопасно, дефолт true
    func start()                      // idempotent
}
```

### 8.2 `UpdateManager.swift`

```swift
struct GitHubRelease: Decodable {
    let tagName: String            // "tag_name"
    let name: String?
    let body: String?
    let htmlUrl: String            // "html_url"
    let publishedAt: String        // "published_at"
    let assets: [GitHubReleaseAsset]
}

struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadUrl: String // "browser_download_url"
    let size: Int
}

struct SemanticVersion: Comparable, Equatable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]
    init?(_ value: String)         // допускает v-префикс и +build; prerelease-семантика semver
}

enum UpdateStatus: Equatable { case idle, downloading, installing, readyToRelaunch, error(String) }

@MainActor final class UpdateManager: ObservableObject {
    static let shared = UpdateManager()
    private init()
    @Published var updateAvailable: Bool
    @Published var latestRelease: GitHubRelease?
    @Published var latestReleaseVersion: String
    @Published var latestReleaseDate: String
    @Published var isChecking: Bool
    @Published var downloadProgress: Double?
    @Published var updateStatus: UpdateStatus
    @Published var lastCheckDate: Date?
    var autoCheckEnabled: Bool { get set }             // UserDefaults "updateAutoCheckEnabled", деф. true
    func startPeriodicChecks()
    func checkForUpdates(userInitiated: Bool) async
    func shouldShowPostTranscriptionReminder() -> Bool
    func markPostTranscriptionReminderShown()
    func showUpdateAlert()
    func showUpToDateAlert()
    func showReleaseNotes()
    func cancelDownload()
    func downloadAndInstall(release: GitHubRelease)
}
```

### 8.3 `VocabularyNotificationManager.swift`

```swift
@MainActor final class VocabularyNotificationManager: ObservableObject, @unchecked Sendable {
    static let shared = VocabularyNotificationManager()
    private init()
    @Published var showCheckmark: Bool
    func flashCheckmark()                              // 2 c
}
```

### 8.4 `TestCaseExporter.swift`

```swift
struct TestCaseExporter {
    enum ExportError: Error, LocalizedError {
        case tempDirectoryCreationFailed(underlying: Error?)
        case zipFailed(Int32)
        case screenshotDecodeFailed
        case missingAudioFile(String)
        var errorDescription: String? { get }
    }
    @MainActor static func exportWithSavePanel(item: PipelineHistoryItem, audioDirURL: URL)
}
```

### 8.5 `Notification+VoiceToText.swift`

```swift
extension Notification.Name {
    static let showSetup: Notification.Name
    static let showSettings: Notification.Name
}
```

### 8.6 `AppName.swift`

```swift
enum AppName {
    static let displayName: String   // CFBundleName ?? "OmniFlow"
}
```

---

## 9. UI-слой (имена и зависимости; доскональная верстка не контракт)

| Тип | Родитель/протокол | Зависимости | Назначение |
|---|---|---|---|
| `OmniFlowApp` | `App` | `AppDelegate` (адаптер), `@AppStorage("show_menu_bar_icon")` | `MenuBarExtra` |
| `MenuBarLabel` | `View` (@MainActor) | `@EnvironmentObject AppState`, `@ObservedObject VocabularyNotificationManager.shared` | label меню-бара |
| `StampedMenuBarIcon` | enum | — | `static let templateImage: NSImage` |
| `AppDelegate` | `NSObject, NSApplicationDelegate` | `AppState` | окна, lifecycle |
| `MenuBarView` | `View` | `@EnvironmentObject AppState`, `@ObservedObject UpdateManager.shared` | меню |
| `SettingsView` (Sources/Settings/SettingsWindow.swift) | `View` | `@EnvironmentObject AppState` | корень настроек; сайдбар + switch по `SettingsTab` |
| `GeneralSettingsView` | `View` | `@EnvironmentObject AppState`, `@ObservedObject UpdateManager.shared` | General: App/Updates/Permissions/Sound/About |
| `DictationSettingsView` | `View` | `@EnvironmentObject AppState` | Dictation: микрофон, шорткаты, оверлей, языки, Edit Mode, вставка |
| `AIProviderSettingsView` | `View` | `@EnvironmentObject AppState` | развилка провайдера + ключ + условные поля |
| `ProcessingSettingsView` | `View` | `@EnvironmentObject AppState` | cleanup/промпты/safety (OpenAI-compatible) + словарь + контекст |
| `VoiceMacrosSettingsView` / `VoiceMacroEditorView` | `View` | `@EnvironmentObject AppState` | макросы |
| `RunLogView` / `RunLogEntryView` / `PipelineStepView<Content: View>` | `View` | `@EnvironmentObject AppState` (первые два) | History (бывш. Run Log) |
| `AudioPlayerDelegate` / `AudioPlayerView` / `FlowLayout` | — | — | плеер/чипы History |
| `DebugSettingsView` | `View` | `@EnvironmentObject AppState` | debug-вкладка (dev only) |
| `ProviderSettingsFields` → `GeminiProviderFields` / `OpenAIProviderFields` / `OnDeviceProviderFields` `[new]` | `View` | `@EnvironmentObject AppState` | условные поля провайдера (Settings + Setup-шит); `.onDevice` → `OnDeviceProviderFields` |
| `OnDeviceProviderFields` `[new]` (SettingsShared.swift) | `View` | `@EnvironmentObject AppState`; `let showsModelDescription: Bool` | карточка локальной модели, профиль `gigaam_compute_mode`, пикер `on_device_llm_backend`, LLM-поля бэкенда (спека 30 §6.4) |
| `GigaAMModelCardContent` `[new]` (SettingsShared.swift) | `View` | `@ObservedObject var manager: GigaAMModelManager` | состояние установки «GigaAM-v4 (~483 MB)»: Download / прогресс + Cancel / Delete / Retry (Settings и Setup) |
| `MicrophoneOptionRow` / `PermissionStatusRow` / `CooldownWarningView` | `View` | — | общие строки/предупреждения |
| `SettingsCard` / `FormRow` / `InfoBanner` / `CopyButton` / `EmptyStateView` / `FnAdviceBanner` / `IconChip` (UITheme.swift) | `View` | — | UI-кит |
| `ProviderCard` / `ProviderCardPair` / `OverlayPreviewCard` / `BrandHeader` (UITheme.swift) | `View` | — | плитки провайдера (`ProviderCardPair` — вертикальный `VStack(spacing: 10)` на 3 провайдера, ADR-0012; на macOS < 15 плитка `.onDevice` `disabled` с подписью `"Requires macOS 15 or later"` `[new]`, спека 30 §6.3), превью оверлея, шапка бренда |
| `SetupView` | `View` | `@EnvironmentObject AppState`, `@StateObject SetupTestHotkeyHarness`; `init(onComplete: @escaping () -> Void)` | визард из 7 шагов |
| `SetupProviderSettingsSheet` | `View` (private) | — | лист настроек провайдера |
| `HowToRow` / `InlineTranscribingDots` | `View` | — | шаги визарда |
| `ModelDropdownView` | `View` | — | выбор LLM-модели |
| `DictationShortcutEditor` / `ShortcutRoleSection` | `View` | `@EnvironmentObject AppState` | редактор шорткатов |
| `ShortcutPresetRow` / `ShortcutCaptureRow` | `View` (private) | — | строки пресетов/захвата |
| `RecordingOverlayManager` | class (не ObservableObject) | `RecordingOverlayState` | публичный API ниже |
| `RecordingOverlayState` | `ObservableObject` | — | `@Published phase: OverlayPhase`, `audioLevel: Float`, `recordingTriggerMode: RecordingTriggerMode`, `isCommandMode: Bool`, `updateVersion: String`, `errorMessage: String?`, `toastID: UUID?` |
| `OverlayPhase` | enum | — | `initializing, recording, transcribing, feedback, updateAvailable` |
| `WingedRecordingView` | `View` | `@ObservedObject RecordingOverlayState` | wing-лейаут |
| `RecordingOverlayView` | `View` | `@ObservedObject RecordingOverlayState`; `init(state:onStopButtonPressed:onUpdateOverlayPressed:)` | pill-лейаут |
| `WaveformView` / `CompactWaveformView` | `View` | `let audioLevel: Float`, `var showsActivityPulse: Bool = false` | waveform 9/5 баров |
| `WaveformBar` / `CompactWaveformBar` | `View` | `let amplitude: CGFloat` | бар |
| `ProcessingWaveformView` / `CompactProcessingWaveformView` | `View` | — | анимация обработки |
| `ProcessingIndicatorView` / `CompactProcessingIndicatorView` | `View` | — | waveform → спиннер через 1 c |
| `InitializingDotsView` | `View` | — | 3 точки, таймер 0.5 c |
| `CommandModeIndicator` / `FailureIndicatorView` | `View` | — | pencil / красный X |
| `ErrorOverlayView` | `View` | `let message: String` | тост ошибки |
| `UpdateAvailableOverlayView` | `View` | `let onPress: () -> Void` | кнопка обновления |

`RecordingOverlayManager` (публичный контракт):

```swift
final class RecordingOverlayManager {
    init()
    var onStopButtonPressed: (() -> Void)?
    var onUpdateOverlayPressed: (() -> Void)?
    func showInitializing(mode: RecordingTriggerMode = .hold, isCommandMode: Bool = false)
    func showRecording(mode: RecordingTriggerMode = .hold, isCommandMode: Bool = false)
    func transitionToRecording(mode: RecordingTriggerMode = .hold, isCommandMode: Bool = false)
    func setRecordingTriggerMode(_ mode: RecordingTriggerMode, animated: Bool)
    func updateAudioLevel(_ level: Float)
    func showTranscribing()
    func showFailureIndicator()
    func showError(_ message: String)          // обрезка 90 + "…", автоскрытие 6 c
    func showUpdateAvailable(version: String)
    func dismiss()
}
```

---

## 10. Инварианты для параллельной сборки

1. Любой модуль, которому нужен AppContext/AppSelectionSnapshot/скриншот-конфиг, берёт их
   из `AppContextService.swift` — дублирование типов запрещено.
2. `SessionIntent`, `TranscriptProcessingOutcome`, `PendingClipboardRestore` и прочие
   pipeline-типы — private в `AppState.swift`; наружу торчат только
   `PipelineHistoryItemIntent` и строки статусов.
3. Протокол `RealtimeTranscriptBackend` — единственная точка стыка AppState↔realtime;
   новые провайдеры реализуют только его.
4. `ShortcutMatcher`, `DictationShortcutSessionController`, `TranscriptionResponseParser`,
   `TranscriptOutputSanitizer`, `ModelConfiguration`, `SemanticVersion`,
   `GeminiTranscription`, `GeminiLiveTranscription`, `LLMCooldownManager`,
   `LiveAudioLevelNormalizer` — детерминированная чистая логика, покрытая тестами из
   `Tests/` (мини-раннер, не XCTest).
5. Порядок аргументов init'ов и имён полей менять нельзя — на них завязаны Codable
   (ShortcutBinding, PipelineHistoryItem, VoiceMacro) и persisted JSON.
6. Все таймауты/задержки/константы — из таблицы 00-architecture §2.1; никаких новых
   «магических чисел».
7. `[new]` Локальная модель: все константы mel/RNN-T/манифеста живут только в
   `GigaAMModelCatalog` `[new]`; все чтения/записи `MLMultiArray` (`features`,
   `encoded`, `logits`, `h`, `c`) идут через `strides` (не предполагать
   C-contiguous); сетевой код GigaAM — только в `GigaAMModelManager` `[new]`
   (скачивание весов по кнопке), инференс сети не касается. Синтаксис
   обязан компилироваться для `arm64` и `x86_64`: Swift-тип `Float16` не
   используется (недоступен на x86_64 macOS), FP16-массивы читаются через
   `vImageConvert_Planar16FtoPlanarF` или `NSNumber`-сабскрипт `MLMultiArray`.

---

## 11. Чек-лист «что должно получиться в коде по этой спеке»

1. Все типы разделов 2–9 существуют с точными именами, полями и сигнатурами; имена
   Codable-полей (`ShortcutBinding`, `PipelineHistoryItem`, `VoiceMacro`, `GitHubRelease`,
   `SemanticVersion`) совместимы с сохранёнными JSON прежних версий.
2. Каталоги `Sources/` + `Sources/ShortcutCore/` + `Tests/` повторяют §1.2; тестовый
   раннер — `@main OmniFlowTests`, вызывающий `.run()` наборов, без XCTest-зависимости.
3. `AppState` экспонирует ровно публичную поверхность §2.2; приватный конвейер
   (`processTranscript`, `resolveRawTranscript`, `parseTranscriptCommands`,
   `statusMessage`, `formattedTranscriptionError`, `urlErrorCode`) воспроизведён.
4. `public`-модификаторы стоят только в `ModelConfiguration.swift`.
5. `RecordingOverlayManager` имеет ровно API §9; `OverlayPhase` — 5 кейсов из §9.
6. CoreData-схема `PipelineHistoryEntry` (21 атрибут, типы/optionality §7.2) создаётся
   программно, без .xcdatamodeld.
7. Singleton'ы (`NetworkMonitor`, `UpdateManager`, `VocabularyNotificationManager`,
   `LLMCooldownManager`) — `static let shared`, приватные init.
8. `LLMCooldownManager` — actor c `nonisolated static` хелперами (`udKey`,
   `rateLimitCooldown`), формат UserDefaults-ключа `llm_cooldown_expiry_<model>`.
9. `enum PostProcessingError` содержит все 7 кейсов §5.1 с ассоциированными типами.
10. Realtime-сервисы (облачная пара `RealtimeTranscriptionService` /
    `GeminiLiveTranscriptionService` + локальный `GigaAMLiveTranscriptionService` `[new]`)
    и протокол `RealtimeTranscriptBackend` (`preferredInputSampleRate` /
    `providesFinalTranscript` `[new]`) собраны по §4.4–4.8;
    Configuration-структуры — value types с полями из спеки.
11. `[new]` Шесть файлов `Sources/GigaAM*.swift` (включая `Sources/GigaAMLiveTranscriptionService.swift` `[new]`) и типы §4.8 существуют с точными
    именами; `AIProvider.onDevice`, `OnDeviceLLMBackend`, три локальных кейса
    `TranscriptionError` и четыре новых члена `AppState` (`onDeviceLLMBackend`, `gigaAMComputeMode`, `onDeviceLivePreviewEnabled` `[new]`, `gigaAMModelManager`) — по §2.1, §2.2, §4.1.
12. `[new]` LLM-изоляция: `AIProvider.effectiveLLMProvider(onDeviceLLMBackend:)` и
    чистые `AIProvider.resolveLLMBaseURL` / `resolveLLMAPIKey` возвращают `nil` / `""` /
    `""` при `.onDevice` + `.none`; в `AppState` нет фолбэка `?? .openAICompatible`.
13. `[new]` `GigaAMModelCatalog.isRuntimeSupported` (macOS 15.0+) проверяется до
    скачивания, компиляции и загрузки моделей; target сборки остаётся macOS 13.0.
14. `[new]` Локальное live-превью (ADR-0013): `RealtimeTranscriptBackend` имеет
    `preferredInputSampleRate` / `providesFinalTranscript` с дефолтами `24_000` / `true`,
    `GigaAMLiveTranscriptionService` возвращает `16_000` / `false`,
    `AudioRecorder.setPCM16SampleRate(_:)` и проверка `converter.outputFormat == target`
    в `LockedConverterCache.get(matching:target:)` реализованы по §3.1, а
    `AppSettingsDefaults.onDeviceLivePreviewEnabled == true` закреплён тестами.

---

## Новые сущности / New Entities

| Сущность | Файл | Раздел |
|---|---|---|
| `RealtimeTranscriptBackend.preferredInputSampleRate`, `RealtimeTranscriptBackend.providesFinalTranscript` (default extension `24_000` / `true`) `[new]` | `Sources/RealtimeTranscriptBackend.swift` | §4.4 |
| `Sources/GigaAMLiveTranscriptionService.swift`: `final class GigaAMLiveTranscriptionService`, `SampleTranscriber`, `TimingConfiguration` (включая `minSpeechOnsetFrames` и 7-аргументный `init(..., minSpeechOnsetFrames: Int? = nil)` `[new]`) `[new]` | `[new]` | §1.2, §4.8 |
| `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` `[new]` | `Sources/GigaAMTranscriber.swift` | §4.8 |
| `AudioRecorder.setPCM16SampleRate(_:)`, `pcm16SampleRateLock`, `pcm16Format16k`; проверка `converter.outputFormat == target` в `LockedConverterCache.get(matching:target:)` `[new]` | `Sources/AudioRecorder.swift` | §3.1 |
| `AppSettingsDefaults.onDeviceLivePreviewEnabled = true` `[new]` | `Sources/AppSettingsDefaults.swift` | §2.1 |
| `AppState.onDeviceLivePreviewEnabled: Bool` (`"on_device_live_preview_enabled"`) `[new]` | `Sources/AppState.swift` | §2.2 |
| `Tests/GigaAMLiveTranscriptionTests.swift`: `enum GigaAMLiveTranscriptionTests` `[new]` | `[new]` | §1.2 |
| `Sources/GigaAMModelCatalog.swift`: `enum GigaAMModelCatalog`, `struct GigaAMArtifactFile`, `enum GigaAMComputeMode` `[new]` | `[new]` | §1.2, §4.8 |
| `Sources/GigaAMMelExtractor.swift`: `enum GigaAMMelExtractor`, `struct GigaAMMelFeatures` `[new]` | `[new]` | §1.2, §4.8 |
| `static func GigaAMMelExtractor.hzToMelHTK(_ hz: Double) -> Double`, `static func GigaAMMelExtractor.melToHzHTK(_ mel: Double) -> Double` `[new]` | `Sources/GigaAMMelExtractor.swift` | §4.8 |
| `Sources/GigaAMTokenizer.swift`: `struct GigaAMTokenizer` `[new]` | `[new]` | §1.2, §4.8 |
| `Sources/GigaAMTranscriber.swift`: `protocol GigaAMCoreMLBackend`, `final class LiveGigaAMCoreMLBackend`, `enum GigaAMTranscriber`, `actor GigaAMModelRuntime` `[new]` | `[new]` | §1.2, §4.8 |
| `Sources/GigaAMModelManager.swift`: `final class GigaAMModelManager`, `enum GigaAMModelState` `[new]` | `[new]` | §1.2, §4.8 |
| `Tests/GigaAMTests.swift`: `enum GigaAMTests` `[new]` | `[new]` | §1.2 |
| `AIProvider.onDevice`, `AIProvider.onDeviceBatchModel`, `AIProvider.hasLLMBackend(onDeviceLLMBackend:)`, обязательный параметр `onDeviceLLMBackend` (без дефолта) у `skipsLLMCleanup` `[new]` | `Sources/AIProvider.swift` | §2.1 |
| `func AIProvider.effectiveLLMProvider(onDeviceLLMBackend:) -> AIProvider?` `[new]` | `Sources/AIProvider.swift` | §2.1, §2.2 |
| `static let AIProvider.defaultLLMBaseURL`, `static func AIProvider.resolveLLMBaseURL(provider: AIProvider?, apiBaseURL:)`, `static func AIProvider.resolveLLMAPIKey(provider: AIProvider?, apiBaseURL:apiKey:transcriptionAPIKey:)` (`nil`/`.onDevice` → `""`) `[new]` | `Sources/AIProvider.swift` | §2.1 |
| `AppState.hasLLMBackend`; параметр `provider: AIProvider?` у `AppState.resolveLLMBaseURL` / `resolveLLMAPIKey` (делегация в `AIProvider`) `[new]` | `Sources/AppState.swift` | §2.2 |
| `GigaAMModelCatalog.minimumMacOSMajorVersion`, `isRuntimeSupported(osMajorVersion:)`, `isRuntimeSupported`, `unsupportedRuntimeMessage`, `unsupportedRuntimeHint` `[new]` | `Sources/GigaAMModelCatalog.swift` | §4.8 |
| `GigaAMModelManager.downloadGeneration` (private), `@Published private(set) var GigaAMModelManager.isDeleting: Bool` (`guard !isDeleting else { return }` в начале `deleteModel()`) `[new]` | `Sources/GigaAMModelManager.swift` | §4.8 |
| `GigaAMModelRuntime`: `private var idleTimerGeneration: UInt64`, `private var activeTranscriptions: Int` `[new]` | `Sources/GigaAMTranscriber.swift` | §4.8 |
| `ProviderCard(isEnabled:disabledHint:)` `[new]` | `Sources/UITheme.swift` | §9 |
| `AppState.resolvedLLMAPIKey` без `private` (тест System Prompt в `ProcessingTab`) `[new]` | `Sources/AppState.swift` | §2.2 |
| `enum OnDeviceLLMBackend` (+ `storageKey`, `title`, `llmProvider`) `[new]` | `Sources/AIProvider.swift` | §2.1 |
| `AppState.onDeviceLLMBackend`, `AppState.gigaAMComputeMode`, `AppState.gigaAMModelManager`, параметр `hasLLMBackend` у `sessionNeedsLLMContext` `[new]` | `Sources/AppState.swift` | §2.2 |
| `TranscriptionError.localModelNotInstalled` / `.localModelInvalid(String)` / `.localInferenceFailed(String)`, `TranscriptionError.isLocalModelError` `[new]` | `Sources/TranscriptionService.swift` | §4.1 |
| `TranscriptionService.init(…, gigaAMComputeMode:)`, `transcriptionAttempts(forModel:)`, `effectiveTimeoutSeconds(forModel:configuredSeconds:)`, `timeoutError(forModel:timeoutSeconds:)` `[new]` | `Sources/TranscriptionService.swift` | §4.1 |
| `"gigaam-v4-e2e-rnnt"` в `ModelConfiguration.transcriptionModels` `[new]` | `Sources/ModelConfiguration.swift` | §5.5 |
| `struct OnDeviceProviderFields`, `struct GigaAMModelCardContent` `[new]` | `Sources/Settings/SettingsShared.swift` | §9 |
| os_log-категория `"LocalTranscription"` `[new]` | `Sources/GigaAM*.swift` | §1.1 |
