# Спецификация 10 — Транскрипция: провайдеры, протоколы, роутинг

Референс: OmniFlow, `Sources/TranscriptionService.swift`, `Sources/RealtimeTranscriptionService.swift`, `Sources/RealtimeTranscriptBackend.swift`, `Sources/GeminiTranscription.swift`, `Sources/GeminiLiveTranscription.swift`, `Sources/GeminiLiveTranscriptionService.swift`, `Sources/GigaAMLiveTranscriptionService.swift` `[new]`, `Sources/AppState.swift` (роутинг), `Sources/AudioRecorder.swift` (форматы аудио).

Все сетевые вызовы транскрипции идут через `LLMAPITransport` (см. `11-postprocessing.md`, раздел «LLMAPITransport»): ephemeral `URLSession` на каждый запрос, кэш выключен, таймауты синхронизированы с `URLRequest.timeoutInterval`.

---

## 1. Общая картина

Четыре сетевых транспорта транскрипции и один локальный `[new]`:

| Транспорт | Модели | Протокол |
|---|---|---|
| Батч OpenAI-совместимый (Groq/OpenAI) | `whisper-large-v3`, `whisper-large-v3-turbo`, `whisper-1`, любые не-Gemini | `POST {base}/audio/transcriptions`, multipart |
| Батч Gemini (Interactions API) | `gemini-*-transcribe*`, кроме `*-live` | `POST {base}/interactions`, JSON с inline base64-аудио |
| OpenAI Realtime WebSocket | модель из настройки `realtime_streaming_model` | WebSocket `wss://.../v1/realtime?intent=transcription` |
| Gemini Live WebSocket | `gemini-*-transcribe-live` | WebSocket BidiGenerateContent |
| Локальный GigaAM-v4 CoreML `[new]` | `gigaam-v4-e2e-rnnt` (`GigaAMModelCatalog.handlesModel` `[new]`) | без сети: локальное live-превью 16 кГц PCM16 во время записи (§8.8, ADR-0013) + авторитетный финал по WAV (§8.1–8.7) |

### 1.1. Развилка провайдера (`ai_provider`)

С 2026-11-03 провайдер — явная настройка `ai_provider` (`AIProvider`):
`gemini` или `openAICompatible`. Первичная миграция: по `transcription_model`
(содержит `gemini` → `gemini`). Влияет на:

- **UI**: поля вкладки AI Provider и состав вкладки Processing
  (cleanup/prompts/safety — только OpenAI-compatible);
- **валидацию ключа**: Gemini валидируется через OpenAI-совместимый эндпоинт
  Google `AIProvider.geminiValidationBaseURL`
  (`https://generativelanguage.googleapis.com/v1beta/openai`, Bearer);
- **пайплайн**: `AIProvider.skipsLLMCleanup(geminiTranscriptionMode:onDeviceLLMBackend:)` — у Gemini
  в режиме `smart` отдельный LLM-cleanup не запускается (см. спеку 11 §11,
  outcome `.builtInProviderCleanup`); при `verbatim` cleanup выполняется;
- **согласованность моделей при переключении**: `adjustedBatchModel` /
  `adjustedLiveModel` не оставляют Gemini-модель на OpenAI-эндпоинте и наоборот
  (live-модель при уходе с Gemini сбрасывается в пусто = «дефолт провайдера»).

С 2026-12-04 (ADR-0012) — третье значение `onDevice` `[new]` (`AIProvider.onDevice`):

- **транспорт**: `setAIProvider(.onDevice)` ставит `transcription_model =
  AIProvider.onDeviceBatchModel` (`"gigaam-v4-e2e-rnnt"`) `[new]`; распознавание идёт
  локально (§8), ключ и `baseURL` не нужны; облачный realtime WebSocket не стартует,
  но при `on_device_live_preview_enabled == true` (дефолт) работает локальное
  live-превью в оверлее (§7.2, §8.8, ADR-0013);
- **LLM-бэкенд**: `OnDeviceLLMBackend` `[new]` (`on_device_llm_backend`, дефолт `none`);
  `skipsLLMCleanup(geminiTranscriptionMode:onDeviceLLMBackend:)` → `true` при `none`
  (пунктуация и регистр встроены в E2E-модель), в гибриде — `false`;
- **валидация ключа**: при `none` не выполняется; в гибриде — как у выбранного
  бэкенда (Gemini → `geminiValidationBaseURL`, иначе `api_base_url`).

Локальный транспорт выбирается **по модели**: `GigaAMModelCatalog.handlesModel(_:)`
`[new]` (trim + регистронезависимое равенство `"gigaam-v4-e2e-rnnt"`) срабатывает в
любом режиме провайдера.

Аудио от `AudioRecorder`:
- **Файл для батч-загрузки**: нормализованный WAV, PCM16 mono, 16 000 Гц (`recordingTargetFormat`).
- **Realtime-поток**: PCM16 mono, частота задаётся активным `RealtimeTranscriptBackend.preferredInputSampleRate` `[new]` через `AudioRecorder.setPCM16SampleRate(_:)` `[new]`: **24 000 Гц** (`AudioRecorder.realtimeSampleRate = 24_000`) для облачных WebSocket и **16 000 Гц** (`GigaAMModelCatalog.sampleRate = 16_000`) напрямую из буфера WAV-ветки для `GigaAMLiveTranscriptionService` `[new]` (без второго вызова `AVAudioConverter`, спека 20 §3.2). Колбэк `onPCM16Samples: ((Data) -> Void)?` отдаёт чанки 16-bit little-endian PCM.

---

## 2. Протокол `RealtimeTranscriptBackend`

Файл `Sources/RealtimeTranscriptBackend.swift`. Точная сигнатура:

```swift
protocol RealtimeTranscriptBackend: AnyObject {
    /// Partial transcript updates, delivered on the main queue.
    var onPartialUpdate: ((String) -> Void)? { get set }

    /// Sample rate (Hz) of 16-bit LE mono PCM expected by `appendPCM16(_:)`.
    var preferredInputSampleRate: Int { get }   // [new]

    /// Whether `commitAndAwaitFinal()` returns the authoritative final transcript.
    /// `false` for preview-only local backends whose final comes from the WAV file.
    var providesFinalTranscript: Bool { get }   // [new]

    func start() throws
    func appendPCM16(_ data: Data)
    func commitAndAwaitFinal() async throws -> String
    func cancel()
}

extension RealtimeTranscriptBackend {           // [new]
    /// Литерал 24_000 (совпадает с AudioRecorder.realtimeSampleRate):
    /// RealtimeTranscriptBackend.swift входит в TEST_PRODUCTION_SOURCES, AudioRecorder.swift — нет.
    var preferredInputSampleRate: Int { 24_000 }
    var providesFinalTranscript: Bool { true }
}
```

Семантика контракта:
- `preferredInputSampleRate` `[new]` — требуемая частота входящего PCM16-потока (дефолт `24_000` для облачных сокетов; `16_000` для `GigaAMLiveTranscriptionService` `[new]`). `AppState.start(realtimeService:)` передаёт её в `audioRecorder.setPCM16SampleRate(_:)` до подписки `onPCM16Samples`.
- `providesFinalTranscript` `[new]` — признак того, что сервис возвращает авторитетный финал из `commitAndAwaitFinal()` (дефолт `true`). При `false` (`GigaAMLiveTranscriptionService`) `AppState.stopAndTranscribe()` отменяет сервис сразу при остановке записи (сохраняя последний `interimTranscript` в оверлее на время `.transcribing`), а `resolveRawTranscript` не ждёт 6-секундный `LiveFinishDecision` и идёт напрямую в батч по WAV.
- `start()` — открыть сокет / запустить фоновый цикл локального превью. Бросает синхронную ошибку (например, невалидный базовый URL).
- `appendPCM16(_:)` — принять чанк 16-bit LE PCM на частоте `preferredInputSampleRate`. Вызывающий (`AppState`) подписывает `audioRecorder.onPCM16Samples` на это. Реализация обязана молча игнорировать вызов до `start()`, после `cancel()`/`commitAndAwaitFinal()` и пустые данные.
- `commitAndAwaitFinal()` — сигнал конца диктовки; suspend до финального транскрипта (облачные сервисы: `CancellationError` при отмене, `serverError` при ошибке сервера, `closedBeforeFinal` если сокет закрылся без финала; `GigaAMLiveTranscriptionService` вызывает `cancel()` и возвращает `""`).
- `cancel()` — закрыть сокет / остановить фоновый цикл и оборвать ожидание. Должен быть идемпотентным («safe to call multiple times»).
- `onPartialUpdate` — промежуточный текст, доставляется на main queue.

Три реализации: `RealtimeTranscriptionService` (OpenAI-совместимый realtime, `24_000` / `true`), `GeminiLiveTranscriptionService` (Gemini Live API, `24_000` / `true`) и `GigaAMLiveTranscriptionService` `[new]` (локальное live-превью CoreML, `16_000` / `false`, §8.8).

Общие типы ошибок (объявлены в `RealtimeTranscriptionService.swift`, используются обеими реализациями):

```swift
enum RealtimeTranscriptionError: LocalizedError {
    case invalidBaseURL(String)                       // "Cannot derive a WebSocket URL from \(url)"
    case notConnected                                 // "Realtime transcription socket is not connected"
    case serverError(code: String, message: String)   // "Realtime server error [\(code)]: \(message)"
    case closedBeforeFinal                            // "Realtime socket closed before emitting the final transcript"
}
```

---

## 3. `TranscriptionService` — батч OpenAI/Groq

### 3.1. Инициализация и нормализация

```swift
init(
    apiKey: String,
    baseURL: String = "https://api.groq.com/openai/v1",
    transcriptionModel: String = "whisper-large-v3",
    language: String? = nil,
    customVocabulary: String = "",
    geminiTranscriptionMode: GeminiTranscriptionMode = .smart,
    gigaAMComputeMode: GigaAMComputeMode = .cpuExact   // [new]
) throws
```

Правила инициализации:
1. Модель: trim whitespace/newlines; пустая → `"whisper-large-v3"`.
1a. `[new]` Если `GigaAMModelCatalog.handlesModel(model)` — HTTP-настройки не
    используются: шаги 2–3 пропускаются, пустые или невалидные `baseURL` и
    `apiKey` не бросают `invalidBaseURL`; сохраняется `gigaAMComputeMode`.
2. Если `GeminiTranscription.handlesModel(model)` → базовый URL заменяется: `GeminiTranscription.resolvedBaseURL(from: baseURL)` (см. раздел 4.2). Иначе используется как есть. Это сознательная подмена: существующие инсталляции хранят Groq URL, Gemini-хост подставляется без ручного перебивания настройки.
3. `normalizedBaseURL(from:)` для итогового URL:
   - trim; пусто → `TranscriptionError.invalidBaseURL("Provider URL is empty.")`;
   - неразбирается как `URLComponents` → `"Provider URL is malformed."`;
   - scheme (lowercased) должен быть `http` или `https`, иначе `"Provider URL must use http or https."`;
   - host пуст → `"Provider URL must include a host."`;
   - path `"/"` заменяется на `""`; иначе у path срезаются хвостовые слэши регуляркой `"/+$"`.
4. `language`: trim; пустая строка → `nil`.
5. `customVocabulary` сохраняется как есть (используется только Gemini-путём).

### 3.2. Таймаут

```swift
private var transcriptionTimeoutSeconds: TimeInterval {
    let override = UserDefaults.standard.double(forKey: "transcription_timeout_seconds")
    return override > 0 ? override : 20
}
```
Дефолт — 20 секунд; override ключом `transcription_timeout_seconds` (только если > 0).

`[new]` Эффективный таймаут попытки —
`static func effectiveTimeoutSeconds(forModel:configuredSeconds:)`: для
GigaAM-модели `max(transcriptionTimeoutSeconds, GigaAMModelCatalog.minimumTimeoutSeconds)`
= `max(transcriptionTimeoutSeconds, 60)` (холодная загрузка моделей + инференс
длинной записи на CPU), для остальных — `transcriptionTimeoutSeconds` без изменений.
`transcribeAttempt(fileURL:)` берёт таймаут именно из этой функции.

### 3.3. Retry-политика (`transcribe(fileURL:)`)

`transcribe(fileURL:)` — retry-цикл (порт вин-версии, `ProviderRouter.TranscribeAttempts`):
`static let transcriptionAttempts = 3` (начальный запрос + два повтора). Каждый
попытка — отдельный вызов `transcribeAttempt(fileURL:)` со своей полной гонкой
таймаута (см. 3.3.1). Успех = непустой результат; пустой считается ошибкой
`.emptyTranscript` и ретраится. После исчерпания попыток бросается последняя
ошибка (`lastError ?? .emptyTranscript`).

```swift
static func transcribeWithRetries(attempts: Int = transcriptionAttempts,
                                  operation: () async throws -> String) async throws -> String
```

`[new]` Число попыток — `static func transcriptionAttempts(forModel:) -> Int`: GigaAM-модель
→ **1**, остальные → `transcriptionAttempts` (3). `transcribe(fileURL:)` вызывает
`transcribeWithRetries(attempts: Self.transcriptionAttempts(forModel: transcriptionModel))`.
Локальный инференс детерминирован: повтор на тех же данных даст тот же
результат, поэтому пустой результат `""` не повторяется — единственная попытка
завершается `.emptyTranscript` по общему правилу цикла.

Ретраятся только transient-ошибки — те, что повтор может починить
(`isRetryableTranscriptionError`, паритет `ProviderRouter.ShouldRetrySameProvider`):

| Класс | Кейсы | Ретрай? |
|---|---|---|
| Пустой вывод | `.emptyTranscript` | да |
| Таймаут | `.transcriptionTimedOut` | да |
| Битый ответ | `.pollFailed`, `.transcriptionFailed` | да |
| Транспорт | `.uploadFailed`, `.submissionFailed`, `URLError` | да |
| HTTP | `.httpStatus(status)` | только `status >= 500` |
| Детерминированные | `.httpStatus` 4xx/429 (rate limit ведает фолбэк-цепочка), `.invalidBaseURL`, `.audioPreparationFailed`, `CancellationError` | нет — fail fast, квота не жжётся |
| Локальные `[new]` | `.localModelNotInstalled`, `.localModelInvalid`, `.localInferenceFailed` | нет — `isRetryableTranscriptionError == false` |

Лог повтора — `os_log(.info, log: transcriptionLog, "transcription attempt %d failed with a transient error, retrying: …")`.
Основание (из вин-README): ручной повтор решал каждый transient-сбой — холодный
апстрим после простоя, уроненный pooled connection, обрезанный ответ.

### 3.3.1. Гонка с таймаутом (`transcribeAttempt(fileURL:)`)

Одна попытка оборачивается в `withTaskCancellationHandler` + `withCheckedThrowingContinuation` + класс `TranscriptionTimeoutRaceState` (NSLock + флаг `didFinish`):
- Запускаются две `Task`: загрузка (`transcribeAudio(fileURL:)`) и таймер `Task.sleep(timeoutSeconds)`.
- Кто первый вызвал `finish(_:)` — тот резюмит continuation; вторая задача отменяется.
- Отмена внешней задачи → `finish(.failure(CancellationError()))`.
- Если загрузка упала с `URLError.code == .timedOut`, ошибка переписывается в `TranscriptionError.transcriptionTimedOut(timeoutSeconds)`.
- `[new]` Ошибка таймаута (и срабатывание таймера, и перепись `URLError.timedOut`)
  строится через `static func timeoutError(forModel:timeoutSeconds:) -> TranscriptionError`
  `[new]`: для GigaAM-модели (`GigaAMModelCatalog.handlesModel`) →
  `TranscriptionError.localInferenceFailed("Transcription timed out — try again.")`,
  для остальных → `.transcriptionTimedOut(timeoutSeconds)` без изменений. Локальный
  таймаут — локальная ошибка (`isLocalModelError == true`): `AppState.formattedTranscriptionError`
  возвращает её текст на шаге 0 и **не обращается к `NetworkMonitor.isOnline`**,
  поэтому таймаут локальной модели без сети (`isOnline == false`) никогда не
  превращается в `"No internet — check connection"` (спека 00 §2.10, ADR-0012).

### 3.4. Роутинг внутри батча

```swift
private func transcribeAudio(fileURL: URL) async throws -> String {
    if GigaAMModelCatalog.handlesModel(transcriptionModel) {          // [new]
        return try await GigaAMModelRuntime.shared.transcribe(fileURL: fileURL,
                                                             computeMode: gigaAMComputeMode)
    }
    if GeminiTranscription.handlesModel(transcriptionModel) {
        return try await transcribeWithGemini(fileURL: fileURL)
    }
    return try await transcribeAudioWithURLSession(fileURL: fileURL)
}
```

### 3.5. Multipart-запрос (OpenAI/Groq)

- URL: `baseURL + "audio" + "transcriptions"` (`appendingPathComponent` дважды).
- Метод `POST`, `timeoutInterval = transcriptionTimeoutSeconds`.
- Заголовки:
  - `Authorization: Bearer {apiKey}`
  - `Content-Type: multipart/form-data; boundary={boundary}`, где `boundary = UUID().uuidString`.
- Тело строится `makeMultipartBody`. **Точный порядок частей** (каждая часть отделяется `--{boundary}\r\n`, значение заканчивается `\r\n`):

```
--{boundary}\r\n
Content-Disposition: form-data; name="model"\r\n
\r\n
{model}\r\n
--{boundary}\r\n
Content-Disposition: form-data; name="response_format"\r\n
\r\n
{responseFormat}\r\n
(опционально, только если language != nil && !language.isEmpty:)
--{boundary}\r\n
Content-Disposition: form-data; name="language"\r\n
\r\n
{language}\r\n
--{boundary}\r\n
Content-Disposition: form-data; name="file"; filename="{fileName}"\r\n
Content-Type: {audioContentType}\r\n
\r\n
{audioData — сырые байты}\r\n
--{boundary}--\r\n
```

- `fileName` = `fileURL.lastPathComponent`; `audioData` = `Data(contentsOf: fileURL)`.
- `customVocabulary` в multipart НЕ отправляется (это только Gemini/пост-обработка).

**Content-Type по расширению** (`audioContentType(for:)`):

| Расширение (lowercased) | Content-Type |
|---|---|
| `.wav` | `audio/wav` |
| `.mp3` | `audio/mpeg` |
| `.m4a` | `audio/mp4` |
| всё остальное | `audio/mp4` (дефолт) |

**Правило `response_format`** (`static func responseFormat(forModel:)`):

```swift
private static let modelsSupportingVerboseJSON: Set<String> = [
    "whisper-1",
    "whisper-large-v3",
    "whisper-large-v3-turbo"
]
```
Модель trim + lowercased; если входит в множество → `"verbose_json"`, иначе `"json"`. Обоснование: семейство `gpt-4o-transcribe` поддерживает только plain JSON; verbose_json нужен ради `segments[].no_speech_prob` для фильтра галлюцинаций.

### 3.6. Обработка ответа

- Ответ не `HTTPURLResponse` → `TranscriptionError.submissionFailed("No response from server")`.
- Статус != 200 → логируется тело ответа, бросается `TranscriptionError.httpStatus(status, friendlyHTTPMessage(status:host:))` (см. 3.8; статус обязателен — иначе 429/4xx ретраятся как «transient»).
- Статус 200 → `TranscriptionResponseParser.parse(data)` (см. `12-models-parsing.md`). Ошибка `TranscriptionResponseParsingError.invalidResponse` пробрасывается как `TranscriptionError.pollFailed("Invalid response")`.

### 3.7. Валидация ключа

```swift
static func validateAPIKey(_ key: String, baseURL: String) async -> ValidateOutcome
```
- trim ключа; пустой → `.invalidKey`.
- `GET {normalizedBaseURL}/models`, `request.timeoutInterval = 10` (ровно 10 секунд), заголовок `Authorization: Bearer {key}`.
- Результат: HTTP 200 → `.valid`; 401/403 → `.invalidKey`; любой другой статус или ошибка сети → `.unavailable(friendlyHTTPMessage)`.

### 3.8. `friendlyHTTPMessage(status:host:)` — дословно

```swift
static func friendlyHTTPMessage(status: Int, host: String?) -> String {
    let provider = host ?? "the provider"
    switch status {
    case 401:
        return "Invalid API key for \(provider). Open Settings to fix it."
    case 403:
        return "Key lacks permission for this endpoint at \(provider) (HTTP 403). Check the key's scopes."
    case 404:
        return "Endpoint not found at \(provider) (HTTP 404). Base URL is likely wrong for this provider."
    case 413:
        return "Audio file too large for \(provider) (HTTP 413). Try a shorter recording."
    case 400:
        return "Provider rejected the request (HTTP 400). Check your model name and Base URL in Settings."
    case 429:
        return "Rate limit reached at \(provider) (HTTP 429). Wait a moment and try again."
    case 500..<600:
        return "Provider error at \(provider) (HTTP \(status)). Try again in a moment."
    default:
        return "Request failed at \(provider) (HTTP \(status))."
    }
}
```

### 3.9. `TranscriptionError` — полный список кейсов

```swift
enum TranscriptionError: LocalizedError {
    case invalidBaseURL(String)              // "Invalid provider URL: \(msg)"
    case uploadFailed(String)                // "Upload failed: \(msg)"
    case submissionFailed(String)            // "Submission failed: \(msg)"
    case transcriptionFailed(String)         // "Transcription failed: \(msg)"
    case transcriptionTimedOut(TimeInterval) // "Transcription timed out after \(Int(seconds))s"
    case pollFailed(String)                  // "Polling failed: \(msg)"
    case audioPreparationFailed(String)      // "Audio preparation failed: \(msg)"
    case emptyTranscript                     // "The provider returned an empty transcript."
    case httpStatus(Int, String)             // сообщение = friendlyHTTPMessage(status:host:)
    case localModelNotInstalled              // [new] "The on-device GigaAM-v4 model is not installed. Download it in Settings → AI Provider."
    case localModelInvalid(String)           // [new] "On-device model files are invalid: \(msg). Delete and download the model again in Settings → AI Provider."
    case localInferenceFailed(String)        // [new] "On-device transcription failed: \(msg)"
    var isLocalModelError: Bool { get }      // [new] true только для трёх кейсов выше
}
```

`[new]` Локальные кейсы бросает только транспорт §8 и таймаут локальной
модели (§3.3.1, `timeoutError(forModel:timeoutSeconds:)` →
`.localInferenceFailed("Transcription timed out — try again.")`); `msg` — статичное
техническое описание (напр. `"unexpected encoder output shape"`) без путей,
текста и содержимого тензоров. В текстах нет слов `"offline"`, `"network"`,
`"internet connection"`, `"not connected"`, `"cannot find host"`; `"timed out"`
допустимо только в сообщении локального таймаута.
`AppState.formattedTranscriptionError` перехватывает локальные ошибки до
строковых эвристик и до обращения к `NetworkMonitor.isOnline` (спека 00 §2.10),
поэтому `"timed out"` в локальном тексте не ведёт к `"No internet — check connection"`.

`.httpStatus` бросается вместо `.submissionFailed` из `processBatchResponse` и из `transcribeWithGemini` (обе ветки обязаны нести статус — иначе 429/4xx ретраятся как «transient» и жгут поминутный rate-limit),
код статуса нужен для retry-классификации (§3.3). `.emptyTranscript` бросает
батч Gemini (`transcript(fromResponse:)`) при пустом тексте и сам retry-цикл
при исчерпании пустых ответов.

---

## 4. Батч Gemini — Interactions API (`GeminiTranscription`)

enum-namespace без состояния. Основание: Gemini Transcribe не говорит на OpenAI-протоколе `/audio/transcriptions`; Interactions API аутентифицируется `x-goog-api-key`, аудио — inline base64. Режим транскрипции — настройка `gemini_transcription_mode` (`GeminiTranscriptionMode`, ADR-0010): `smart` встраивает очистку (fillers, пунктуация) в саму транскрипцию — один запрос вместо двух (Whisper + cleanup); `verbatim` возвращает дословный текст, который дальше чистит собственный LLM-cleanup OmniFlow (спека 11).

### 4.1. Константы

```swift
static let defaultBaseURL = "https://generativelanguage.googleapis.com/v1beta"
private static let customVocabularyLimit = 1000
// Режим — параметр `mode: GeminiTranscriptionMode`; в провод идёт
// `mode.batchWireValue` (нижний регистр: "smart"/"verbatim").
```

### 4.2. Роутинг `handlesModel(_:)`

```swift
static func handlesModel(_ model: String) -> Bool {
    let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard normalized.hasPrefix("gemini-"), normalized.contains("transcribe") else { return false }
    return !normalized.hasSuffix("-live")
}
```
То есть: `gemini-3.5-transcribe` → true; `gemini-3.5-transcribe-live` → false (live идёт в сокет, раздел 6); `whisper-large-v3` → false.

### 4.3. Подмена не-Google хоста `resolvedBaseURL(from:)`

```swift
static func resolvedBaseURL(from configuredBaseURL: String) -> String {
    let trimmed = configuredBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let host = URLComponents(string: trimmed)?.host?.lowercased() else {
        return defaultBaseURL
    }
    let isGoogleHost = host == "generativelanguage.googleapis.com"
        || host.hasSuffix(".googleapis.com")
    return isGoogleHost ? trimmed : defaultBaseURL
}
```
Явно настроенный Google-хост сохраняется (вместе с path), любой другой хост (типично — Groq из дефолтных настроек) заменяется на `defaultBaseURL`. Неразбираемая строка → `defaultBaseURL`.

### 4.4. Endpoint

```swift
static func endpoint(baseURL: URL) -> URL {
    baseURL.appendingPathComponent("interactions")
}
// https://generativelanguage.googleapis.com/v1beta/interactions
```

### 4.5. Тело запроса

Провайдерские структуры и их `CodingKeys` (snake_case в проводе):

| struct | Ключ в JSON |
|---|---|
| `InteractionRequest { model, input, generationConfig }` | `model`, `input`, `generation_config` |
| `AudioInput { type, data, mimeType }` | `type`, `data`, `mime_type` |
| `GenerationConfig { transcriptionConfig }` | `transcription_config` |
| `TranscriptionConfig { mode, customVocabulary }` | `mode`, `custom_vocabulary` |
| `Mode { type }` | `type` |

`requestBody(model:audioData:mimeType:customVocabulary:mode:)` строит дословно такой JSON (`JSONEncoder`):

```json
{
  "model": "gemini-3.5-transcribe",
  "input": [
    {
      "type": "audio",
      "data": "<base64 аудио>",
      "mime_type": "audio/wav"
    }
  ],
  "generation_config": {
    "transcription_config": {
      "mode": {
        "type": "smart"
      },
      "custom_vocabulary": ["Kubernetes", "OmniFlow"]
    }
  }
}
```

Жёсткие правила:
- `mode.type` = `mode.batchWireValue` из настройки `gemini_transcription_mode` (`"smart"` по умолчанию, `"verbatim"` при выборе verbatim).
- `custom_vocabulary` — массив строк `vocabularyTerms(from:)`; **если список пуст — поле не отправляется вообще** (`nil` → ключ отсутствует в JSON).
- **`language_codes` НЕ передаются никогда.** Язык — всегда автодетект: пиннинг языка наблюдался как фактор, возвращающий smart mode к verbatim-выводу (отменяет очистку). Комментарий в коде фиксирует это как сознательное решение.

### 4.6. `customVocabulary` — разбор и лимит

```swift
static func vocabularyTerms(from rawVocabulary: String) -> [String] {
    let terms = rawVocabulary
        .split(whereSeparator: { $0 == "\n" || $0 == "," || $0 == ";" })
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }

    var seen = Set<String>()
    let deduplicated = terms.filter { seen.insert($0.lowercased()).inserted }
    return Array(deduplicated.prefix(customVocabularyLimit))
}
```
- Разделители: перевод строки, запятая, точка с запятой.
- Trim каждого терма, пустые выбрасываются.
- Дедупликация **по нижнему регистру** (первое написание сохраняется).
- Лимит **1000** терминов: берутся первые (`prefix(1000)`), остальные отбрасываются — вместо того чтобы валить весь запрос.
- Эта же функция переиспользуется Gemini Live (`setupMessage`) — оба этапа биасятся на идентичный список.

### 4.7. HTTP-вызов (`TranscriptionService.transcribeWithGemini`)

- `POST GeminiTranscription.endpoint(baseURL:)`, `timeoutInterval = transcriptionTimeoutSeconds`.
- Заголовки: `x-goog-api-key: {apiKey}` (НЕ Bearer), `Content-Type: application/json`.
- Тело — `requestBody(...)` c base64 файла и `mimeType = audioContentType(for: fileURL.lastPathComponent)` (та же таблица, что в 3.5).
- Вызов `LLMAPITransport.upload(for:from:)`.
- Ответ не HTTPURLResponse → `submissionFailed("No response from server")`.
- Статус != 200 → лог тела → `httpStatus(status, GeminiTranscription.failureMessage(fromResponse: data, fallback: friendlyHTTPMessage(status:host:)))`.
- Статус 200 → `GeminiTranscription.transcript(fromResponse: data)`.
- Прочие ошибки пробрасываются как есть (после лога domain/code/description).

### 4.8. Парсинг ответа `transcript(fromResponse:)`

Структуры декодирования: `InteractionResponse { status: String?, steps: [Step]? }`; `Step { type: String?, content: [Content]? }`; `Content { text: String? }`.

Алгоритм (порядок критичен):
1. **Проверка error-конверта до парсинга текста** — ошибки приходят с HTTP 200 в некоторых случаях:
   - Форма 1 — bare object (параметр/квота/биллинг): `{"error": {"message": "..."}}`;
   - Форма 2 — массив (auth-ошибки): `[{"error": {"message": "..."}}]` — берётся первый непустой `message`.
   - Есть сообщение → `throw TranscriptionError.transcriptionFailed(message)`.
2. Декодировать `InteractionResponse`; неудача → `transcriptionFailed("Unreadable Gemini transcription response.")`.
3. `status` присутствует и != `"completed"` → `transcriptionFailed("Gemini transcription \(status).")`.
4. Транскрипт: `(steps ?? []).filter { $0.type == nil || $0.type == "model_output" }.flatMap { $0.content ?? [] }.compactMap { $0.text }.joined()` → trim whitespace.
5. Пустой результат → `transcriptionFailed("Gemini returned an empty transcript.")`. Иначе вернуть.

Пример успешного ответа:

```json
{
  "status": "completed",
  "steps": [
    {
      "type": "model_output",
      "content": [{ "text": "Отредактированный чистый текст." }]
    }
  ]
}
```

`failureMessage(fromResponse:fallback:)` = сообщение из error-конверта, если непустое, иначе fallback (`friendlyHTTPMessage`).

---

## 5. OpenAI Realtime WebSocket (`RealtimeTranscriptionService`)

`final class RealtimeTranscriptionService: RealtimeTranscriptBackend`, `URLSessionWebSocketTask` поверх `URLSession.shared`.

### 5.1. Конфигурация

```swift
struct Configuration {
    let baseURL: String
    let apiKey: String
    let model: String
    let language: String?
}
```

### 5.2. Деривация URL `deriveWebSocketURL(baseURL:model:language:)`

```swift
static func deriveWebSocketURL(baseURL: String, model: String, language: String?) -> URL?
```
(`model`/`language` в деривации не участвуют — параметры оставлены для симметрии сигнатуры.)

1. trim; `URLComponents`; неразбираемо → `nil`.
2. Scheme: `http` → `ws`, `https` → `wss`, `ws`/`wss` — без изменений, остальное → `nil`.
3. Path: убрать один хвостовой `/`; если path заканчивается на `/v1` → добавить `/realtime`; иначе добавить `/v1/realtime`.
4. Query: если нет параметра `intent` → добавить `intent=transcription`.

Примеры:
- `https://api.openai.com/v1` → `wss://api.openai.com/v1/realtime?intent=transcription`
- `https://api.openai.com` → `wss://api.openai.com/v1/realtime?intent=transcription`
- `http://host/x` → `ws://host/x/v1/realtime?intent=transcription`

`start()` бросает `RealtimeTranscriptionError.invalidBaseURL(config.baseURL)`, если деривация вернула `nil`.

### 5.3. Подключение и `session.update`

`start()`:
1. `URLRequest(url: wsURL)`; если `apiKey` непустой — заголовок `Authorization: Bearer {apiKey}`.
2. `session.webSocketTask(with:)`, `task.resume()`, старт receive-loop.
3. Сразу отправить `session.update` (см. ниже).

Точное JSON-сообщение `session.update` (порядок ключей в `JSONSerialization` не гарантирован, структура — да):

```json
{
  "type": "session.update",
  "session": {
    "type": "transcription",
    "audio": {
      "input": {
        "format": {
          "type": "audio/pcm",
          "rate": 24000
        },
        "transcription": {
          "model": "{model}",
          "language": "{language}"
        },
        "turn_detection": null
      }
    }
  }
}
```

- `transcription` — словарь, собираемый динамически: `model` добавляется только если trim модели непуст; `language` — только если `language != nil && !language.isEmpty`.
- `turn_detection` — всегда `NSNull()` (ручной режим: сервер не делает VAD-коммит сам).

### 5.4. Поток аудио

`appendPCM16(_ data: Data)` — игнорирует пустые данные; иначе:

```json
{ "type": "input_audio_buffer.append", "audio": "<base64 PCM16 LE>" }
```

Частота согласуется вызывающим: в `session.update` объявлено 24 kHz mono — совпадает с `AudioRecorder.realtimeSampleRate`.

### 5.5. Коммит и ожидание финала

`commitAndAwaitFinal()`:
1. Нет task → `RealtimeTranscriptionError.notConnected`.
2. Под локом: если `commitSent` уже true — повторный коммит НЕ отправляется; иначе `commitSent = true`, `commitEventCount = serverEventCount`, `postCommitCompleted = false`, и отправляется:

```json
{ "type": "input_audio_buffer.commit" }
```

3. Suspension point (`withCheckedThrowingContinuation`). Немедленные исходы (без ожидания):
   - `terminalError` установлен → resume failure с ним;
   - `closed` → resume failure `closedBeforeFinal`;
   - `readyCommittedTranscriptLocked()` вернула текст → `closed = true`, resume success, сокет закрывается `.normalClosure`.
4. Иначе continuation сохраняется и взводится **финиш-таймаут 6 c** (`finalTimeoutTask`, 2026-11-04): протокол не гарантирует ответа — зависший, но открытый сокет без капа держал пайплайн до ручного Esc. По таймауту: `closed = true`, сокет `.normalClosure`, resume success с `""` → пайплайн уходит в батч-фолбэк по WAV. Гонка с реальным финалом безопасна: оба пути возобновляют continuation только если он ещё не nil под локом. `cancel()` закрывает сокет, тот же путь.
**Финал-детекция через счётчики** — `readyCommittedTranscriptLocked()` (все проверки под локом):

```swift
guard commitSent, partialText.isEmpty, postCommitCompleted else { return nil }
return finalText
```

где `postCommitCompleted` взводится только событием `...completed`, пришедшим ПОСЛЕ коммита (`serverEventCount > commitEventCount`).

### 5.6. Обработка серверных событий

Для КАЖДОГО входящего события `serverEventCount += 1`. Разбор: JSON-объект с обязательным полем `"type"`; неразбираемое — молча игнорируется.

| `type` | Действие |
|---|---|
| `conversation.item.input_audio_transcription.delta` | запомнить `item_id` (если есть); непустой `delta` (String) дописать в `partialText`; snapshot `finalText + partialText` → `onPartialUpdate` (main queue); затем `resumeIfReadyAfterCommit()` |
| `conversation.item.input_audio_transcription.completed` | если `commitEventCount != nil && serverEventCount > commitEventCount` → `postCommitCompleted = true`; запомнить `item_id`; если есть строковое `transcript` → `commitSegment(transcript)`, иначе только `resumeIfReadyAfterCommit()` |
| `input_audio_buffer.committed` | запомнить `item_id`; `resumeIfReadyAfterCommit()` |
| `error` | `code`/`message` из вложенного `error` (дефолты `"unknown"` / `"unknown realtime error"`, код обязателен строкой); лог; `terminalError = serverError(code:message:)`; `closed = true`; ожидающий continuation → failure |
| прочие | только `resumeIfReadyAfterCommit()` |

`commitSegment(_ transcript:)`:
- trim; непустой сегмент дописывается в `finalText` через пробел (`if !finalText.isEmpty { finalText += " " }`);
- `partialText = ""`;
- snapshot → `onPartialUpdate`; затем `resumeIfReadyAfterCommit()`.

`resumeIfReadyAfterCommit()`: если есть ожидающий continuation и `readyCommittedTranscriptLocked()` готова — `finalContinuation = nil`, `closed = true`, сокет `.normalClosure`, resume success с `finalText`.

### 5.7. Закрытие сокета

- Receive-loop завершился (ошибка `receive()` или отмена) → `finishWithClose()`: `closed = true`; ожидающий continuation: если `postCommitCompleted` → success с `finalText`, иначе → failure `closedBeforeFinal`. Т.е. сервер, закрывший соединение после коммита и completed, всё равно отдаёт финал.
- `cancel()` (идемпотентен): task из поля обнуляется; под локом `closed = true` и ожидающий continuation → `CancellationError`; `receiveTask?.cancel()`; `task.cancel(with: .normalClosure, reason: nil)`.

### 5.8. Отправка

`send(_ payload: [String: Any], over:)` — `JSONSerialization` → `.string`; ошибка отправки только логируется, не пробрасывается.

---

## 6. Gemini Live (`GeminiLiveTranscription` + `GeminiLiveTranscriptionService`)

Мотивация: у live-модели free-tier квота на порядки больше батчевой (батч — десятки запросов в день; live — токены в минуту, которые один спикер не исчерпает).

### 6.1. Константы и роутинг (`GeminiLiveTranscription`)

```swift
static let defaultBaseURL = "wss://generativelanguage.googleapis.com"
private static let servicePath =
    "/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
// Режим — параметр `mode: GeminiTranscriptionMode`; в провод идёт
// `mode.liveWireValue` (ВЕРХНИЙ регистр: "SMART"/"VERBATIM").
```

```swift
static func handlesModel(_ model: String) -> Bool {
    let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    return normalized.hasPrefix("gemini-") && normalized.hasSuffix("-transcribe-live")
}
```

### 6.2. URL сокета `socketURL(baseURL:)`

1. Пустая строка → `defaultBaseURL`.
2. Scheme: `https`/`wss` → `wss`; `http`/`ws` → `ws` (https-база из REST-доков апгрейдится); остальное → `nil`.
3. Host пуст → `nil`.
4. **Не-Google хост** (host не заканчивается на `googleapis.com`) → `URL(string: defaultBaseURL + servicePath)` — фоллбек, чтобы не открывать сокет, который никогда не заговорит этим протоколом.
5. Иначе: `components.path = servicePath`, `components.query = nil`.

Итог: `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`

### 6.3. Setup-сообщение

```swift
static func setupMessage(model: String, customVocabulary: String,
                         languageCodes: [String]? = nil,
                         mode: GeminiTranscriptionMode) throws -> String
```

Дословный JSON:

```json
{
  "setup": {
    "model": "models/gemini-3.5-transcribe-live",
    "generationConfig": {
      "responseModalities": ["TEXT"]
    },
    "inputAudioTranscription": {
      "mode": "SMART",
      "custom_vocabulary": ["Kubernetes", "OmniFlow"],
      "languageCodes": ["ru"]
    }
  }
}
```

- `model` — через `normalizedModelPath(_:)`: trim; префикс `models/` добавляется, если отсутствует (`models/gemini-...`).
- `inputAudioTranscription.mode` = `mode.liveWireValue` (верхний регистр) — `"SMART"` по умолчанию, `"VERBATIM"` при выборе verbatim в настройках.
- `custom_vocabulary` — `GeminiTranscription.vocabularyTerms(from:)` (те же split/dedup/лимит 1000); **пустой список — ключа нет**.
- **`languageCodes` (2026-11-05, Windows-parity)**: когда задан Spoken language
  (`transcription_language`, напр. `"ru"`) — `inputAudioTranscription.languageCodes = [code]`
  (ровно как в вин-версии; строковое поле `language` запрещено — сервер не отвечает
  setupComplete). Пусто/«Auto-detect» — ключа нет, автодетект.
- Ключевая нотация camelCase в setup (`generationConfig`, `responseModalities`, `inputAudioTranscription`, `realtimeInput`, `audioStreamEnd`), но `custom_vocabulary` — snake_case.

### 6.4. Аудио и конец потока

```json
{ "realtimeInput": { "audio": { "mimeType": "audio/pcm;rate=24000", "data": "<base64 PCM16>" } } }
```
`rate` — из `Configuration.sampleRate`, которая берётся из `AudioRecorder.realtimeSampleRate` (24000). Модель принимает и другие rate, если кадры честно объявляют реальный.

Конец аудио:

```json
{ "realtimeInput": { "audioStreamEnd": true } }
```

**Буфер до setupComplete**: сервер отбрасывает `realtimeInput`, отправленные во
время рукопожатия. Поэтому `appendPCM16` до `setupComplete` кладёт чанки в
`pendingChunks` (drop-oldest, лимит 200 ≈ 10 с; паритет вин-версии), а кадр
`setupComplete` дренирует буфер и отправляет всё в порядке захвата — иначе на
медленном setup терялись первые слова диктовки.

### 6.5. Сервис: конфигурация и жизненный цикл

```swift
struct Configuration {
    let baseURL: String
    let apiKey: String
    let model: String
    let customVocabulary: String
    let sampleRate: Int
}
```

`start()`:
1. `GeminiLiveTranscription.socketURL(baseURL:)`; `nil` → `RealtimeTranscriptionError.invalidBaseURL`.
2. Заголовок `x-goog-api-key: {apiKey}` — ключ едет в заголовке, чтобы не попадать в URL и логи (НЕ Bearer).
3. `socket.resume()`, затем **setup отправляется немедленно** (до старта receive-loop).
4. Старт receive-loop.

Состояние (под `stateQueue`): `transcript` (аккумулированный текст), `finalContinuation`, `streamEnded`, `closed`, `setupCompleted`, `terminalError`.

`appendPCM16`: если `closed` — молча; иначе `audioMessage` и отправка (ошибки отправки только логируются).

`commitAndAwaitFinal()`:
- Нет сокета / `closed` → `RealtimeTranscriptionError.notConnected`.
- `terminalError` уже установлен → бросить его.
- Под локом: если `streamEnded` уже true → немедленно вернуть накопленный `transcript`; иначе `streamEnded = true`, сохранить continuation, отправить `audioStreamEndMessage()`.

`cancel()`:
- `closed = true`, task обнуляется; `receiveTask?.cancel()`; сокет закрывается **`.goingAway`**; ожидающий continuation → `CancellationError`.

### 6.6. Парсинг серверных фреймов `parseServerFrame(_:)`

```swift
struct ServerFrame {
    var transcript: String?              // финал сегмента: inputTranscription (ЗАМЕНА); modelTurn не читается
    var interimTranscript: String?       // interimInputTranscription — ЗАМЕНА сегмента
    var activityStartsSegment = false    // voiceActivity ACTIVITY_START
    var activityEndsSegment = false      // voiceActivity ACTIVITY_END
    var isComplete: Bool = false
    var errorMessage: String?
    var isSetupComplete: Bool = false
}
```

Порядок разбора входящего текстового фрейма:
1. Не JSON-объект → пустой frame (ничего из флагов).
2. `root["error"]` — объект → `errorMessage = error["message"] ?? "Gemini live transcription failed."`, `isComplete = true`.
3. `root["setupComplete"]` присутствует (любое значение) → `isSetupComplete = true`.
4. `root["voiceActivity"]` — объект: `type == "ACTIVITY_START"` → `activityStartsSegment`; `"ACTIVITY_END"` → `activityEndsSegment`. Модели семейства `gemini-*-transcribe-live` шлют границы сегментов голосовой активностью, а не turnComplete.
5. `root["serverContent"]` — объект:
   - `inputTranscription.text` (String) → `transcript` — **финальный/уточнённый текст того же сегмента: ЗАМЕНА, не дельта** (вин-паритет `FeedFinal`; дельта-дополнение даёт «почти-дубль» интерима, см. §6.7). `modelTurn` игнорируется полностью (это вывод модели, не транскрипция пользователя).
   - `interimInputTranscription.text` непустой String → `interimTranscript`. Пустой интерим подаётся как есть — это валидный **сброс** открытого сегмента (вин-паритет; отбрасывание оставляло бы устаревший текст, который закоммитился бы на ACTIVITY_END).
   - Оба поля могут приходить в одном фрейме и в одной сессии — обрабатываются независимо, порядок применения: interim, затем final (final выигрывает в кадре).
   - `isComplete = (server["turnComplete"] as? Bool ?? false) || (server["generationComplete"] as? Bool ?? false)`.

### 6.7. Обработка фреймов сервисом (`LiveTranscriptAccumulator`)

Текст накапливает `LiveTranscriptAccumulator` (отдельный файл, порт вин-версии):
**оба** текстовых поля **заменяют** открытый сегмент — `feedInterim` (interim)
и `feedFinal` (inputTranscription — уточнённый финал того же сегмента; это НЕ
дельта: дополнение дублировало бы интерим «почти тем же текстом», т.к. сервер
шлифует сегмент и досылает финал с мелкими правками); `startSegment()` /
`endSegment()` коммитят сегменты по границам голосовой активности; `current()` /
`finalText()` = закоммиченные сегменты + открытый, через пробел. Без аккумулятора
каждый новый сегмент перезаписывал бы транскрипт — начало диктовки терялось
(наблюдено вживую 2026-10-27, см. тесты `LiveTranscriptAccumulatorTests`).

- `isSetupComplete` → `setupCompleted = true`; `lastInterimAt = now` (завести таймер тишины: при чистой тишине интеримов не будет вовсе, а adaptive finish обязан сработать); дренирование `pendingChunks` в сокет в порядке захвата (см. §6.4).
- `errorMessage` → лог; `RealtimeTranscriptionError.serverError(code: "live", message:)`; если ожидание идёт — resume failure, иначе сохранить в `terminalError`.
- Активность/текст (в любом сочетании, под одним `stateQueue.sync`): `lastInterimAt = now`; START → `startSegment()`; END → `endSegment()`; interim → `feedInterim`; inputTranscription → `feedFinal` (замена); snapshot `accumulator.current()` → `onPartialUpdate` (main queue).
- `isComplete` (turnComplete/generationComplete) → **конец ОБОРОТА сервера, не сессии**: модель шлёт его среди диктовки после шлифовки хвоста (02:37:47 в wire-логе: оборот закрыт при ещё зажатом хоткее). Resume success с `accumulator.finalText()` — ТОЛЬКО если конец уже запрошен (`streamEnded`); иначе кадр полностью игнорируется. Ставить `closed` из-за turnComplete нельзя — сокет умирал среди диктовки, отпускание хоткея давало `notConnected` → батч → 429 (25 RPD сгорали за вечер). Сессию закрывают только commit-финиш, ошибка соединения и `cancel()`.

### 6.8. Ошибка соединения до `setupComplete`

Live API отвергает плохой ключ на HTTP-upgrade: сокет просто не коннектится, error-фрейм не приходит. `describe(_:setupCompleted:)`:

```swift
guard !setupCompleted else { return error }
return RealtimeTranscriptionError.serverError(
    code: "live",
    message: "Could not connect to Gemini live transcription. Check the transcription API key."
)
```
Любая ошибка `receive()` до рукопожатия (URLError или POSIX) оборачивается в это сообщение; после `setupComplete` ошибка пробрасывается как есть. Если ожидание не начато — ошибка сохраняется в `terminalError` (и будет выброшена при `commitAndAwaitFinal`).

### 6.9. Adaptive finish (`commitAndAwaitFinal()`)

Модели `gemini-*-transcribe-live` **не присылают гарантированный turnComplete**:
чистая тишина не открывает VAD-оборот вообще, а после конца аудио сервер
досаливает хвост до ~3.2 с (проверено вживую 2026-10-26). Поэтому финал ждётся
адаптивно (порт вин-версии `FinishAsync`), а не «до первого кадра»:

- Константы: `finishMinWait = 0.8` с (минимум после `audioStreamEnd`), `finishSettle = 1.0` с (тишина в interim), `finishTimeout = 6.0` с (абсолютный потолок), `finishPollInterval = 0.08` с.
- `commitAndAwaitFinal()` отправляет `audioStreamEnd`, сохраняет continuation, ставит `streamEndedAt = now` и запускает поллинг `scheduleAdaptiveFinishCheck()` на `stateQueue` (не отдельный поток).
- Условие завершения: `sinceStop >= minWait && now - lastInterimAt >= settle`, либо `sinceStop >= timeout`. Финал = `accumulator.finalText()` — **пустая строка на чистой тишине**, resume success. Именно это чинит вечный спиннер на пустом аудио.
- `turnComplete`/`generationComplete`, ошибка соединения и `cancel()` резюмят continuation раньше поллинга — поллинг видит `finalContinuation == nil` и больше ничего не делает (повторный resume невозможен: continuation изымается под локом).
- Таймаут-срабатывание логируется: «live finish timed out after 6s; returning N transcript characters».

---

## 7. Роутинг realtime vs батч и fallback (AppState)

### 7.1. Настройки

- `realtimeStreamingEnabled` — UserDefaults `"realtime_streaming_enabled"` (Bool, для облачных сокетов).
- `realtimeStreamingModel` — UserDefaults `"realtime_streaming_model"` (String, модель стрима; может отличаться от батчевой `transcriptionModel`).
- `onDeviceLivePreviewEnabled` `[new]` — UserDefaults `"on_device_live_preview_enabled"` (Bool, дефолт `AppSettingsDefaults.onDeviceLivePreviewEnabled` = `true` `[new]`; управляет локальным live-превью для GigaAM-v4 независимо от `realtimeStreamingEnabled`, ADR-0013).
- `resolvedTranscriptionBaseURL` = trim(`transcriptionAPIURL`), если непуст, иначе `apiBaseURL` (LLM-базовый URL).
- `resolvedTranscriptionAPIKey` = trim(`transcriptionAPIKey`), если непуст, иначе `apiKey` (LLM-ключ).
- `resolvedTranscriptionLanguage` = `transcriptionLanguage`, нормализованный в нижний регистр и проверенный по списку допустимых кодов (`normalizeTranscriptionLanguage`); пустой/недопустимый → `nil`.

### 7.2. `startRealtimeStreamingIfEnabled()` — вызывается при старте записи

```swift
private func startRealtimeStreamingIfEnabled() {
    // 0. [new] Локальная модель GigaAM-v4 (проверяется ДО guard realtimeStreamingEnabled):
    //    никаких облачных WebSocket — аудио не покидает Mac (ADR-0012 / ADR-0013).
    if aiProvider == .onDevice || GigaAMModelCatalog.handlesModel(transcriptionModel) {
        guard onDeviceLivePreviewEnabled,
              GigaAMModelCatalog.isRuntimeSupported,
              gigaAMModelManager.state == .ready,
              !gigaAMModelManager.isDeleting else {
            return
        }
        start(realtimeService: GigaAMLiveTranscriptionService(computeMode: gigaAMComputeMode))
        return
    }

    guard realtimeStreamingEnabled else { return }
    let model = realtimeStreamingModel.trimmingCharacters(in: .whitespacesAndNewlines)

    // 1. Gemini live-модель — стримить именно её.
    if GeminiLiveTranscription.handlesModel(model) {
        startGeminiLiveStreaming(model: model)
        return
    }

    // 2. Батчевая Gemini-модель транскрипции: OpenAI-совместимый сокет
    //    не аутентифицируется Gemini-ключом — не открывать заведомо мёртвое соединение.
    guard !GeminiTranscription.handlesModel(transcriptionModel) else {
        os_log(.info, log: recordingLog, "realtime streaming skipped — Gemini transcription is file-based")
        return
    }

    // 3. Пустой base URL — скип.
    let trimmedBase = resolvedTranscriptionBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedBase.isEmpty else { ... skip ... }

    // 4. OpenAI-совместимый realtime.
    let config = RealtimeTranscriptionService.Configuration(
        baseURL: trimmedBase,
        apiKey: resolvedTranscriptionAPIKey,
        model: model,
        language: resolvedTranscriptionLanguage
    )
    start(realtimeService: RealtimeTranscriptionService(config: config))
}
```

`startGeminiLiveStreaming(model:)` строит `GeminiLiveTranscriptionService.Configuration(baseURL: resolvedTranscriptionBaseURL, apiKey: resolvedTranscriptionAPIKey, model: model, customVocabulary: customVocabulary, sampleRate: AudioRecorder.realtimeSampleRate, transcriptionMode: geminiTranscriptionMode, language: resolvedTranscriptionLanguage)`.

Итоговая матрица выбора:

| `realtimeStreamingModel` / флаг | Батчевая `transcriptionModel` / провайдер | Что стартует |
|---|---|---|
| любой (`on_device_live_preview_enabled == true`, ОС ≥ 15, `.ready`, `!isDeleting`) | `gigaam-v4-e2e-rnnt` или `aiProvider == .onDevice` `[new]` | **`GigaAMLiveTranscriptionService`** `[new]` (локальное превью 16 кГц, 0 байт по сети) + финал из WAV |
| любой (`on_device_live_preview_enabled == false` или модель не готова / удаляется / ОС < 15) | `gigaam-v4-e2e-rnnt` или `aiProvider == .onDevice` `[new]` | **ничего** — только локальный батч по WAV (§8) |
| `gemini-*-transcribe-live` (`realtimeStreamingEnabled == true`) | любой облачный | **Gemini Live** (стрим 24 кГц) |
| другое / пустое (`realtimeStreamingEnabled == true`) | `gemini-*-transcribe*` (не live) | **ничего** — realtime скип, только батч Gemini |
| другое / пустое (`realtimeStreamingEnabled == true`) | не-Gemini облачный | **OpenAI Realtime** (стрим 24 кГц) |
| `realtimeStreamingEnabled == false` | любой облачный | только батч |

`start(realtimeService:)`: `try service.start()`; при ошибке — лог, realtime-сервис не сохраняется (диктовка продолжается в батч). При успехе: `realtimeService = service`, подписка `service.onPartialUpdate = { [weak self] text in self?.overlayManager.updateInterimTranscript(text) }`, **перед подпиской аудио вызывается `audioRecorder.setPCM16SampleRate(service.preferredInputSampleRate)` `[new]`**, затем `audioRecorder.onPCM16Samples = { [weak service] data in service?.appendPCM16(data) }`.
`tearDownRealtimeService()`: `audioRecorder.onPCM16Samples = nil`, `audioRecorder.setPCM16SampleRate(AudioRecorder.realtimeSampleRate)` `[new]`, `realtimeService?.cancel()`, `realtimeService = nil`, `overlayManager.updateInterimTranscript("")`.

### 7.3. Остановка записи: `resolveRawTranscript`

```swift
private static func resolveRawTranscript(
    realtimeService: (any RealtimeTranscriptBackend)?,
    fileService: TranscriptionService,
    fileURL: URL,
    peakAudioLevel: Float
) async throws -> String
```

Правила (строгий порядок, чтобы не платить за оба транспорта):
0. **Гейт пустой записи (до любых провайдеров)**: транскрипция не начинается
   вовсе (`rawTranscript = ""` → штатный «Nothing to transcribe», доли секунды,
   ноль запросов), если ЛЮБОЕ из:
   - `lastRecordingDurationSeconds < minimumDictationDuration (0.5 с)` — случайный тап;
   - `lastRecordingSpeechSeconds < minimumSpeechSeconds (0.3 с)` — удержание без
     речи («думал и передумал»): `SpeechHeuristics` считает, сколько секунд
     сигнал стоял выше **собственного шумового пола сессии** (15-й перцентиль
     RMS × 3, абсолютный минимум 0.003); нормализованный уровень тут не годится —
     он подтягивает шум до «слышимого» (лог «recording effectively empty …»);
   - `sessionPeakAudioLevel < silencePeakLevelThreshold (0.03)` — цифровая тишина.
1. Если realtime-сервис есть:
   - `[new]` **Превью-бэкенд без финала (`!realtimeService.providesFinalTranscript`)**: вызывает `realtimeService.cancel()` и переходит напрямую к `fileService.transcribe(fileURL: fileURL)` (без 6-секундного `LiveFinishDecision`, ADR-0013).
   - Иначе (`providesFinalTranscript == true`): `try Task.checkCancellation()`; `withTaskCancellationHandler { try await realtimeService.commitAndAwaitFinal() } onCancel: { realtimeService.cancel() }`.
     - `CancellationError` → пробросить наверх (вся сессия отменяется).
     - **Любая другая ошибка** (serverError, notConnected) → фоллбек: `try await fileService.transcribe(fileURL: fileURL)` (батч по файлу WAV).
     - Успех с непустым текстом → вернуть текст.
     - Успех с **пустым** текстом: если пик уровня микрофона за сессию
       `peakAudioLevel < silencePeakLevelThreshold (0.03)` — вернуть `""` (чистая
       тишина: «Nothing to transcribe» без запросов); иначе — батч по WAV: Live-сессия
       могла не состояться, а речь осталась в файле (паритет вин-версии «Live wins,
       else WAV»; пик уровня копится в `AppState.sessionPeakAudioLevel` из
       подписки на `audioRecorder.$audioLevel`).
2. Если realtime-сервиса нет → сразу `fileService.transcribe(fileURL:)`.

Батч-фоллбек идёт через retry-политику §3.3 (3 попытки для облака, 1 попытка для GigaAM, transient-only).

Плюс санитарные проверки `AppState` вокруг:
- `[new]` В `stopAndTranscribe()` **до** `audioRecorder.stopRecording`: если `let service = realtimeService, !service.providesFinalTranscript`, сразу отцепляет `audioRecorder.onPCM16Samples = nil`, сбрасывает `audioRecorder.setPCM16SampleRate(AudioRecorder.realtimeSampleRate)`, вызывает `service.cancel()` и обнуляет `realtimeService = nil`, **не очищая** `overlayManager.updateInterimTranscript("")` — оверлей удерживает последний текст на время короткой `.transcribing`.
- В `handleStoppedRecording` перед коммитом облачного сервиса: `activeRealtime = realtimeService; realtimeService = nil; audioRecorder.onPCM16Samples = nil`; после завершения задачи — `defer { activeRealtime?.cancel() }`.

После получения `rawTranscript` конвейер продолжается: `parseTranscriptCommands` → пост-обработка (см. `11-postprocessing.md`).

---

## 8. Локальный транспорт GigaAM-v4 E2E RNN-T (CoreML) `[new]`

Референс: ADR-0012; файлы `Sources/GigaAMModelCatalog.swift`,
`Sources/GigaAMMelExtractor.swift`, `Sources/GigaAMTokenizer.swift`,
`Sources/GigaAMTranscriber.swift` `[new]` (контракты — спека 01 §4.8). Модель —
`ai-sage/GigaAM-v4` (head `e2e`, revision `rnnt`), CoreML-экспорт
`smkrv/gigaam-v4-e2e-rnnt-coreml@4501b92b55f6a6d22adc2bbd3f58491b999e0d32`. Математика
front-end — строго `salute-developers/GigaAM/gigaam/preprocess.py` и `model_info.json`
артефакта. Сетевых вызовов нет; `customVocabulary` и `language` моделью не
используются (русский + английский + IT-термины распознаются нативно).

### 8.1. Входное аудио (`GigaAMMelExtractor.loadSamples(from:)`) `[new]`

- `AVAudioFile(forReading:)` на WAV рекордера (PCM16 mono 16 000 Гц, спека 20).
- Если `processingFormat` уже `16 000 Гц, 1 канал` — чтение в `AVAudioPCMBuffer`
  (`.pcmFormatFloat32`) и копия `floatChannelData[0]` → `[Float]` в диапазоне
  `[-1.0, 1.0)`; иначе — `AVAudioConverter` в `16 kHz mono Float32` (ресемплинг и
  даунмикс).
- Ошибка открытия/конвертации → `TranscriptionError.audioPreparationFailed(String)`
  (non-retryable, сообщение без пути файла).

### 8.2. Нарезка длинных записей (`chunkRanges(for:)`) `[new]`

Окно `GigaAMv4Encoder` фиксировано: 30 с = `480_000` отсчётов → `2999` mel-фреймов.

1. `samples.count <= 480_000` → один кусок `0..<count`.
2. Иначе цикл по `chunkStart` (старт `0`):
   - остаток `count - chunkStart <= 480_000` → последний кусок `chunkStart..<count`;
   - иначе поиск silence valley в диапазоне
     `[chunkStart + 400_000 ..< chunkStart + 480_000]` (25–30 с куска): окна длиной
     `1600` отсчётов (100 мс) с шагом `800` (50 мс), старты
     `w = chunkStart + 400_000, …, chunkStart + 478_400` (99 окон, окно целиком внутри
     диапазона); энергия окна = средний квадрат амплитуды
     (`vDSP_measqv`); выбирается минимум (при равенстве — раннее окно);
   - разрез по центру тихого окна `cut = w + 800` (всегда `<= chunkStart + 479_200`);
     кусок `chunkStart..<cut`, далее `chunkStart = cut`.
3. Каждый кусок распознаётся независимо (§8.3–8.6); тексты кусков trim, пустые
   пропускаются, остальные склеиваются через одиночный пробел `" "`.
   Между кусками — `try Task.checkCancellation()`.

### 8.3. Mel-спектрограмма (`logMelSpectrogram(_:)`, `features(for:)`) `[new]`

Параметры: `sampleRate = 16_000`, `nFFT = 320` (`nFreqs = nFFT / 2 + 1 = 161`),
`winLength = 320`, `hopLength = 160`, `center = false` (без паддинга краёв), без
pre-emphasis и без нормализации амплитуды.

1. **Число фреймов**: `samples.count < 320` → `melFrames = 0` → кусок возвращает
   `""` **без вызова CoreML**; иначе
   `melFrames = min(2999, (samples.count - 320) / 160 + 1)` (`32_000 → 199`,
   `480_000 → 2999`). Фрейм `t` — отсчёты `[t · 160, t · 160 + 320)`.
2. **Периодическое окно Ханна** (как `torch.hann_window(320, periodic=True)`):
   `w[n] = Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(n) / 320.0)))`, `n = 0..<320`.
3. **Вещественный DFT на 320 точек матрицами** (окно вшито в базис,
   строится один раз в `Double`, хранится в `Float`, row-major):
   - `W_cos[n, k] = w[n] · cos(2π · k · n / 320)`, форма `[320 × 161]`;
   - `W_sin[n, k] = −w[n] · sin(2π · k · n / 320)`, форма `[320 × 161]`;
   - `Frames[t, n] = samples[t · 160 + n]`, форма `[melFrames × 320]`;
   - `Re = Frames × W_cos`, `Im = Frames × W_sin` — два вызова `vDSP_mmul`
     (`M = melFrames`, `N = 161`, `P = 320`), форма `[melFrames × 161]`;
   - спектр мощности `Power[t, k] = Re[t, k]² + Im[t, k]²` (`power = 2.0`, без
     нормировки на длину окна).
4. **64 HTK mel-фильтра** (`0...8000 Гц`, `norm = nil`, как `torchaudio
   melscale_fbanks(mel_scale="htk")`), `FB[161 × 64]`, считается в `Double`:
   - `hzToMelHTK(f) = 2595.0 * log10(1.0 + f / 700.0)`,
     `melToHzHTK(m) = 700.0 * (pow(10.0, m / 2595.0) - 1.0)`;
   - 66 точек: `m_i = hzToMelHTK(8000) · i / 65`, `f_i = melToHzHTK(m_i)`, `i = 0...65`;
   - `allFreqs[k] = 8000.0 * Double(k) / 160.0`, `k = 0...160`;
   - `FB[k, j] = max(0, min((allFreqs[k] − f_j) / (f_{j+1} − f_j),
     (f_{j+2} − allFreqs[k]) / (f_{j+2} − f_{j+1})))`, `j = 0...63`.
5. **Mel-проекция**: `Mel = Power × FB` через `vDSP_mmul` (`M = melFrames`, `N = 64`,
   `P = 161`), форма `[melFrames × 64]`.
6. **`SpecScaler`**: `logMel = logf(min(max(x, 1e-9), 1e9))` — натуральный логарифм
   в `Float32` (чистый fp32, без fp16-квантования буферов).
7. **Упаковка входов энкодера** (`GigaAMMelFeatures` `[new]`):
   - `features`: `MLMultiArray(shape: [1, 64, 2999], dataType: .float32)`; запись
     `features[0, m, t] = logMel[t · 64 + m]` **строго по `strides`** (смещение
     `m · strides[1] + t · strides[2]`); хвост `t ∈ melFrames..<2999` заполнен `0`;
   - `length`: `MLMultiArray(shape: [1], dataType: .int32)`, `length[0] = Int32(melFrames)`.

### 8.4. CoreML-контракт и профили исполнения `[new]`

| Модель (`Compiled/*.mlmodelc`) | Входы | Выходы |
|---|---|---|
| `GigaAMv4Encoder` (FLOAT16 внутри) | `features` Float32 `[1, 64, 2999]`, `length` Int32 `[1]` | `encoded` `[1, 768, 750]`, `encoded_len` `[1]` (`((length + 1) / 2 + 1) / 2`) |
| `GigaAMv4DecoderStep` (FLOAT32) | `token` Int32 `[1, 1]`, `h_in` / `c_in` Float32 `[1, 1, 320]` | `dec_out` `[1, 320]`, `h_out` / `c_out` `[1, 1, 320]` |
| `GigaAMv4JointStep` (FLOAT32) | `enc_t` Float32 `[1, 768]`, `dec_t` Float32 `[1, 320]` | `logits` `[1, 1025]` (сырые логиты, argmax-инвариантны) |

- **Формат весов и минимальная ОС** `[new]`: все три `model.mlmodel` ревизии
  `4501b92b55f6a6d22adc2bbd3f58491b999e0d32` имеют `specificationVersion = 9`
  (CoreML8), который компилируется и загружается только на **macOS 15.0+**.
  Приложение по-прежнему собирается под `-target <arch>-apple-macosx13.0`
  (`LSMinimumSystemVersion = 13.0`, спека 33 §2.1) ради облачных провайдеров;
  локальный режим — runtime-требование `GigaAMModelCatalog.minimumMacOSMajorVersion = 15`
  `[new]`, проверяемое через `GigaAMModelCatalog.isRuntimeSupported` `[new]` (§8.7).
- **Stride-safe доступ**: чтение и запись всех `MLMultiArray` (`features`, `encoded`,
  `logits`, `h`, `c`) — только через `strides` (смещение = Σ `index[i] · strides[i]`),
  без предположения о C-contiguous раскладке. Поддерживаемые `dataType`:
  `.float32`, `.double`, `.float16`; FP16 читается без Swift-типа `Float16`
  (недоступен на x86_64 macOS) — через `vImageConvert_Planar16FtoPlanarF` или
  `NSNumber`-сабскрипт; прочие типы и неожиданные формы →
  `TranscriptionError.localInferenceFailed("unexpected <name> output")`.
- **`enc_t`**: для фрейма `t` — новый `MLMultiArray [1, 768]` Float32 с
  `enc_t[0, c] = encoded[0, c, t]` (`c = 0..<768`), оба по `strides`.
- **Профили** `GigaAMComputeMode` `[new]` (UserDefaults `gigaam_compute_mode`):
  `.cpuExact` (дефолт) — все три модели `MLModelConfiguration.computeUnits = .cpuOnly`
  (токен-в-токен с PyTorch fp32); `.neuralEngine` — `Encoder` на `.cpuAndNeuralEngine`,
  `DecoderStep` + `JointStep` всегда `.cpuOnly` (FP16-округление в голове RNN-T
  переворачивает пограничные токены). На `x86_64` Neural Engine нет — CoreML
  исполняет на CPU.

### 8.5. Жадный RNN-T декодер (`GigaAMTranscriber.greedyDecode`) `[new]`

Константы: `blankID = 1024`, `vocabSize = 1024`, `numClasses = 1025`, `predHidden = 320`,
`encHidden = 768`, `maxSymbolsPerStep = 10`.

1. `(encoded, encodedLen) = backend.encode(features:length:)`.
2. `validFrames = max(0, min(750, encodedLen, ((melFrames + 1) / 2 + 1) / 2))`
   (`GigaAMTranscriber.validEncodedFrames`).
3. Старт: ровно один вызов
   `DecoderStep(token: 1024, h_in: zeros[1, 1, 320], c_in: zeros[1, 1, 320])` →
   `(decOut, hState, cState)`; `tokens = []`.
4. Для `t` в `0..<validFrames`:
   - `try Task.checkCancellation()` (кооперативная отмена по `Esc`);
   - `enc_t = encoded[0, :, t]` по `strides` (§8.4);
   - до `maxSymbolsPerStep = 10` раз: `logits = JointStep(enc_t, decOut)`;
     `bestID = argmax(logits[0, 0..<1025])` (ничья → меньший индекс);
     - `bestID == 1024` (blank) → переход к `t + 1` **без вызова `DecoderStep`**;
     - `0 <= bestID < 1024` → `tokens.append(bestID)`;
       `(decOut, hState, cState) = DecoderStep(token: bestID, h_in: hState, c_in: cState)`;
   - после 10 не-blank символов на одном `t` — принудительный переход к `t + 1`.
5. Результат — `tokens` → `GigaAMTokenizer.decode` (§8.6).

### 8.6. Детокенизация (`GigaAMTokenizer`) `[new]`

- `tokens.json` — JSON-массив ровно из `1024` строк (SentencePiece, `▁` = граница
  слова, `[0] == "<unk>"`); иной размер или невалидный JSON →
  `TranscriptionError.localModelInvalid`.
- `decode(_:)`: пропустить токен `0` (`"<unk>"`) и индексы вне `1..<1024`;
  склеить куски без разделителя; заменить `▁` (`\u{2581}`) на `" "`;
  trim пробелов по краям. Пунктуация и регистр приходят из модели (E2E).

### 8.7. Runtime, ошибки и встраивание в `TranscriptionService` `[new]`

- `actor GigaAMModelRuntime` (`shared`) сериализует доступ к загруженным
  `LiveGigaAMCoreMLBackend` + `GigaAMTokenizer`: `transcribe(fileURL:computeMode:)` →
  `loadSamples` → `chunkRanges` → на кусок `features` + `greedyDecode` + `decode` →
  склейка. Модели грузятся лениво или заранее в фоне через
  `prewarmIfNeeded(computeMode:)` (в `AppState` — единый
  `private func prewarmLocalModelIfNeeded()` `[new]` с проверками
  `isRuntimeSupported`, `aiProvider == .onDevice || GigaAMModelCatalog.handlesModel(transcriptionModel)`,
  `gigaAMModelManager.state == .ready`, `!gigaAMModelManager.isDeleting`: вызывается
  в конце `AppState.init()` после нормализации
  `transcriptionModel = AIProvider.adjustedBatchModel(current: transcriptionModel, provider: aiProvider)`,
  в `setAIProvider(_:)` при переходе на `.onDevice` и в `beginRecording()`; при
  смене `gigaAMComputeMode` одна последовательная `Task.detached(priority: .utility)`
  выполняет `unload()` и при готовности локального режима сразу
  `prewarmIfNeeded(computeMode:)`; после установки весов `.ready` в
  `GigaAMModelManager.startDownload()` для каталога по умолчанию также запускается
  фоновый `prewarmIfNeeded(computeMode:)`, спека 22 §4a.3); смена `computeMode` →
  перезагрузка.
- **Таймер авто-выгрузки** `[new]` (`idleUnloadSeconds = 300` c): в **начале**
  `transcribe(fileURL:computeMode:)` — до загрузки моделей и до долгого
  (10+ мин) прогона — запланированный таймер простоя отменяется (задача
  таймера `cancel()` + сброс поколения таймера), чтобы `unload()` не сработал
  посреди инференса; после завершения вызова (успех, ошибка или отмена,
  через `defer`) таймер планируется заново. `prewarmIfNeeded(computeMode:)`
  тоже отменяет старый таймер в начале и планирует новый в конце. Срабатывание
  таймера выгружает модели, только если его поколение совпадает с текущим
  и активного `transcribe` нет.
- **Поля таймера в `actor GigaAMModelRuntime`** `[new]`:
  `private var idleTimerGeneration: UInt64` `[new]` и
  `private var activeTranscriptions: Int` `[new]`. Инвариант: при входе в
  `transcribe(fileURL:computeMode:)` выполняются `activeTranscriptions += 1` и
  `idleTimerGeneration += 1` (прошлый sleep-таймер становится устаревшим и
  отменяется); в `defer` — `activeTranscriptions -= 1`, и новый 300-секундный
  таймер выгрузки запускается **только при `activeTranscriptions == 0`** (с
  захватом текущего `idleTimerGeneration`). Сработавший таймер вызывает `unload()`
  лишь при совпадении захваченного поколения с `idleTimerGeneration` и
  `activeTranscriptions == 0`.
- **Проверка ОС до загрузки моделей** `[new]`: `GigaAMModelRuntime.transcribe(fileURL:computeMode:)`
  и `prewarmIfNeeded(computeMode:)` первым делом проверяют
  `GigaAMModelCatalog.isRuntimeSupported` `[new]`; при `false` `transcribe`
  сразу бросает `TranscriptionError.localModelInvalid("On-device GigaAM-v4 requires macOS 15 or newer.")`
  (без чтения аудио, без `MLModel(contentsOf:)` и без сети; в тексте нет слов
  `"offline"` / `"network"`), а `prewarmIfNeeded` молча возвращается.
  `LiveGigaAMCoreMLBackend.init(compiledDirectory:computeMode:)` выполняет ту же
  проверку первой строкой и бросает ту же ошибку (страховка для прямых вызовов).
- Нет `install_receipt.json` / `Compiled/*.mlmodelc` → `.localModelNotInstalled`;
  ошибка `MLModel(contentsOf:configuration:)` или `tokens.json` ≠ 1024 →
  `.localModelInvalid(String)`; ошибка `prediction(from:)` или неожиданная форма →
  `.localInferenceFailed(String)`; `CancellationError` пробрасывается как есть.
- `TranscriptionService` для GigaAM-модели: `init` без нормализации `baseURL` (§3.1),
  `attempts = 1` (§3.3), таймаут `max(transcriptionTimeoutSeconds, 60)` (§3.2), гонка
  с таймером и отмена — общие (§3.3.1): отмена внешней задачи отменяет
  upload-задачу, и декодер выходит на ближайшем `Task.checkCancellation()`;
  срабатывание таймера бросает
  `.localInferenceFailed("Transcription timed out — try again.")` (`timeoutError(forModel:timeoutSeconds:)` `[new]`),
  а не `.transcriptionTimedOut`.
- Локальные ошибки (включая локальный таймаут) non-retryable
  (`isRetryableTranscriptionError == false`) и не подменяются на
  `"No internet — check connection"` даже при `NetworkMonitor.isOnline == false`
  (спека 00 §2.10).
- История и повтор (`retryTranscription(item:)`, `retryLastRecording()`, Setup-тест)
  идут через `makeTranscriptionService()` и автоматически получают локальный путь.
- **`transcribeSamples(_ samples: [Float], computeMode: GigaAMComputeMode) async throws -> String`** `[new]` (ADR-0013, для локального live-превью §8.8):
  - первой строкой проверяет `GigaAMModelCatalog.isRuntimeSupported` (при `false` бросает `TranscriptionError.localModelInvalid(GigaAMModelCatalog.unsupportedRuntimeMessage)`);
  - увеличивает `activeTranscriptions += 1` и отменяет таймер простоя (`cancelIdleUnloadTimer()`); в `defer` уменьшает `activeTranscriptions -= 1` и при `activeTranscriptions == 0 && loadedBackend != nil` заново планирует 300-секундную авто-выгрузку (`scheduleIdleUnload()`);
  - вызывает `try Task.checkCancellation()`, затем `let (backend, tokenizer) = try ensureLoaded(computeMode: computeMode)` **до** второго `try Task.checkCancellation()` — так дорогой холодный прогрев CoreML/ANE сохраняется в `loadedBackend` даже при ранней отмене задачи превью;
  - запускает `try GigaAMTranscriber.transcribe(samples: samples, backend: backend, tokenizer: tokenizer)` и пишет статичный лог длительности и числа сэмплов в `localTranscriptionLog` (без текста и путей).

### 8.8. Локальное live-превью во время записи (`GigaAMLiveTranscriptionService`, ADR-0013) `[new]`

Файл `Sources/GigaAMLiveTranscriptionService.swift` `[new]` (импорты только `Foundation`, `Accelerate`, `os`; входит в `TEST_PRODUCTION_SOURCES`, спека 33 §1). Локальный `os_log` — `private let localTranscriptionLog = OSLog(subsystem: "com.nick8cyber.omniflow", category: "LocalTranscription")` (только статичные сообщения, размеры и длительности, без текста и путей).

**Контракт и зависимости:**
- `final class GigaAMLiveTranscriptionService: RealtimeTranscriptBackend, @unchecked Sendable` `[new]`:
  - `preferredInputSampleRate = GigaAMModelCatalog.sampleRate` (`16_000`);
  - `providesFinalTranscript = false` (авторитетный финал всегда считается по сброшенному 16 kHz WAV-файлу).
- Инъекция для детерминированных тестов (без сети и без 483 МБ весов):
  - `typealias SampleTranscriber = @Sendable ([Float], GigaAMComputeMode) async throws -> String` `[new]` (дефолт — `GigaAMModelRuntime.shared.transcribeSamples(_:computeMode:)` `[new]`);
  - `struct TimingConfiguration: Equatable, Sendable` `[new]`:
    - `pollInterval: TimeInterval = 0.08`
    - `minInitialSamples: Int = 8_000` (0.50 с при 16 кГц)
    - `minStepSamples: Int = 4_800` (0.30 с при 16 кГц)
    - `minCooldownSeconds: TimeInterval = 0.35`
    - `maxCooldownSeconds: TimeInterval = 1.20`
    - `silenceRMSThreshold: Float = 0.008` (`-42 dBFS`)
    - `let minSpeechOnsetFrames: Int` `[new]` — минимальное число активных 20-мс фреймов речи в окне анализа для первого запуска CoreML.
    - Сигнатура `init` с обратной совместимостью:
      ```swift
      init(pollInterval: TimeInterval = 0.08,
           minInitialSamples: Int = 8_000,
           minStepSamples: Int = 4_800,
           minCooldownSeconds: TimeInterval = 0.35,
           maxCooldownSeconds: TimeInterval = 1.20,
           silenceRMSThreshold: Float = 0.008,
           minSpeechOnsetFrames: Int? = nil) {
          self.pollInterval = pollInterval
          self.minInitialSamples = minInitialSamples
          self.minStepSamples = minStepSamples
          self.minCooldownSeconds = minCooldownSeconds
          self.maxCooldownSeconds = maxCooldownSeconds
          self.silenceRMSThreshold = silenceRMSThreshold
          let scaledDefault = max(1, min(8, (minInitialSamples / 320) / 2))
          self.minSpeechOnsetFrames = max(1, minSpeechOnsetFrames ?? scaledDefault)
      }
      ```
      На продакшн-дефолте (`minInitialSamples = 8_000`) → `minSpeechOnsetFrames = 8` (`160 мс` устойчивой речи); на синтетических тестах с `minInitialSamples = 320` / `1_600` (без явного `minSpeechOnsetFrames`) автоматически получается `1` / `2`.

**Приём аудио (`appendPCM16(_ data: Data)`):**
- Под `NSLock` проверяет, что `start()` уже вызван и `!isStopped` (вызовы до `start()`, после `cancel()` / `commitAndAwaitFinal()` и при `data.count < 2` молча игнорируются).
- Нечётный хвостовой байт отбрасывается (`sampleCount = data.count / 2`).
- Декодирует 16-bit signed little-endian Int16 в `Float32` `[-1.0, 1.0)` (`Float(Int16(littleEndian: ...)) / 32768.0`).
- Под `NSLock` дописывает сэмплы в `activeWindowSamples: [Float]` и увеличивает `totalReceivedSamples += sampleCount`.

**Single-flight `runLoop()` (`Task.detached(priority: .utility)`):**
1. Запускается ровно одна фоновая задача; параллельных CoreML-вызовов не возникает никогда.
2. **Порог шага:** если `!needsRollover` (`state.samples.count <= GigaAMModelCatalog.maxWindowSamples`) и при этом `totalReceivedSamples < timing.minInitialSamples` (по умолчанию `8_000` = 0.50 с) или `totalReceivedSamples - lastProcessedTotalSamples < timing.minStepSamples` (по умолчанию `4_800` = 0.30 с), цикл спит `timing.pollInterval` и проверяет состояние снова (с учётом `Task.isCancelled` / `isStopped`).
3. **Покадровый адаптивный детектор речи, фильтр тишины и тихий rollover (`> 480_000` сэмплов без речи, OMF-4):** защищает старт диктовки от щелчка клавиши хоткея, стартового сигнала `Tink` (`0..40 мс`) и фонового комнатного шума.
   - Константы детектора:
     - `speechFrameSamples = 320` `[new]` (`20 мс` @ 16 кГц)
     - `onsetLookbackFrames = 75` `[new]` (`1.5 с`)
     - `maxEstimatedNoiseFloorRMS: Float = 0.020` `[new]`
     - `noiseFloorMultiplier: Float = 3.0` `[new]`
   - `private static func frameRMSValues(of samples: ArraySlice<Float>) -> [Float]` `[new]`:
     - на пустом срезе (`samples.isEmpty`) возвращает `[]`;
     - при `samples.count < 320` (`speechFrameSamples`) возвращает `[Self.rms(of: samples)]`;
     - иначе вычисляет `RMS` через `vDSP_rmsqv` по каждому полному 320-сэмпловому фрейму.
   - `private func hasSpeechActivity(in samples: [Float], tailCount: Int, hasSeenSpeech: Bool) -> Bool` `[new]`:
     1. `allFrames = Self.frameRMSValues(of: samples[...])`; при `allFrames.isEmpty` вернуть `false`.
     2. `recentFrames = Array(allFrames.suffix(Self.onsetLookbackFrames))`.
     3. Вычислить 15-й перцентиль `p15All` по отсортированным `allFrames` (`sortedAll[max(0, min(sortedAll.count - 1, Int(Double(sortedAll.count) * 0.15)))]`) и `p15Recent` по отсортированным `recentFrames`.
     4. `estimatedFloor = min(min(p15All, p15Recent), Self.maxEstimatedNoiseFloorRMS)`.
     5. `effectiveThreshold = max(timing.silenceRMSThreshold, estimatedFloor * Self.noiseFloorMultiplier)`.
     6. `tailSlice = samples.suffix(min(max(0, tailCount), samples.count))`, `tailFrames = Self.frameRMSValues(of: tailSlice)`, `activeTailFrames = tailFrames.reduce(0) { $0 + ($1 >= effectiveThreshold ? 1 : 0) }`.
     7. Условие старта (`!hasSeenSpeech`): `activeRecentFrames = recentFrames.reduce(0) { $0 + ($1 >= effectiveThreshold ? 1 : 0) }`; вернуть `activeTailFrames >= 1 && activeRecentFrames >= timing.minSpeechOnsetFrames`. При возврате `false` сэмплы из `activeWindowSamples` **не удаляются** (кроме silent rollover `> 480_000`), чтобы первый согласный звук реальной речи не обрезался.
     8. Условие продолжения (`hasSeenSpeech == true`): `minTailFrames = (tailFrames.count >= 2 && timing.minSpeechOnsetFrames >= 2) ? 2 : 1`; вернуть `activeTailFrames >= minTailFrames`.
   - Поведение `runLoop()` по результату `hasSpeechInTail = hasSpeechActivity(in: state.samples, tailCount: newSamplesCount, hasSeenSpeech: hasSeenSpeech)`:
     - если `!hasSpeechInTail`:
       - если `!hasSeenSpeech || settledAfterSpeech` (устойчивой речи ещё не было либо после речи уже выполнен завершающий прогон):
         - при `state.samples.count > GigaAMModelCatalog.maxWindowSamples` выполняется **тихий rollover** без вызова CoreML:
           - если `settledAfterSpeech == true`: весь речевой контент `state.samples` (`0..<state.samples.count`) уже распознан и лежит в `accumulator.currentSegment`; вызывается один раз `accumulator.endSegment()`, и весь учтённый снимок сбрасывается целиком через `_ = consumePrefixFromActiveWindow(state.samples.count)` (новые сэмплы, пришедшие параллельно после `snapshotState()`, сохраняются, а старый речевой хвост гарантированно удалён и не будет повторно декодирован при новой речи);
           - если `!hasSeenSpeech` (чистая тишина / шум без речи с начала записи > 30 с): накопленное окно сбрасывается тем же `_ = consumePrefixFromActiveWindow(state.samples.count)` без вызова CoreML;
         - обновляется `lastProcessedTotalSamples = state.totalReceived`, CoreML **не вызывается** до появления речи (`hasSpeechInTail == true`);
       - если ранее была речь и `!settledAfterSpeech` — выполняет ровно **один** завершающий прогон по текущему окну, ставит `settledAfterSpeech = true` и больше не вызывает CoreML на последующей тишине / фоновом шуме;
     - если `hasSpeechInTail` — выставляет `hasSeenSpeech = true`, сбрасывает `settledAfterSpeech = false` и выполняет прогон.
4. **Coalescing / Drop-While-Busy + адаптивный cooldown:**
   - пока идёт медленный прогон (например, холодный прогрев ANE ~11.8 с или медленный CPU), новые чанки из `appendPCM16(_:)` просто копятся в `activeWindowSamples`, не образуя очереди задач;
   - по окончании прогона длительностью `elapsed` цикл спит `min(max(elapsed, timing.minCooldownSeconds), timing.maxCooldownSeconds)` (кооперативно, прерываясь при отмене);
   - если за время прогона пришли новые сэмплы (`>= minStepSamples`), выполняется не более одного догоняющего прогона по полному актуальному буферу.
5. **Активный rollover окна `> 480_000` сэмплов (> 30 с):**
   - хранит накопленные завершённые фрагменты в `LiveTranscriptAccumulator`;
   - пока `workingSamples.count > GigaAMModelCatalog.maxWindowSamples` (`480_000`), берёт точку разреза `cut = GigaAMMelExtractor.chunkRanges(for: workingSamples).first!.upperBound` (silence-valley в `400_000..<480_000`, §8.2);
   - декодирует префикс `Array(workingSamples[0..<cut])`, **безусловно** вызывает `accumulator.feedFinal(prefixText)` перед `accumulator.endSegment()` (даже когда `prefixText.isEmpty`, чтобы очистить старый `currentSegment` и не закоммитить текст хвоста до декодирования `workingSamples`), и публикует `accumulator.current()` только при `!prefixText.isEmpty`;
   - под `NSLock` удаляет первые `cut` сэмплов (`consumePrefixFromActiveWindow(cut)`), удерживая размер активного окна `<= 480_000`;
   - после выхода из цикла: если оставшийся хвост `workingSamples.count >= GigaAMModelCatalog.winLength` (`320` сэмплов), сразу декодирует остаток, передаёт непустой результат в `accumulator.feedInterim(currentText)` и публикует склеенный `accumulator.current()` (`"<префикс> <новый хвост>"`).
6. **Стабилизация `onPartialUpdate` и обработка ошибок:**
   - публикация идёт по `accumulator.current()` после trim: только непустые уникальные строки (`!combined.isEmpty && combined != lastEmittedText`);
   - пустой вывод модели никогда не затирает уже показанное в оверлее превью;
   - доставка строго на `DispatchQueue.main.async` с повторной проверкой `!isStopped` под замком перед вызовом `onPartialUpdate` — поздние обновления после `cancel()` исключены;
   - `CancellationError` завершает цикл без ошибки; любая иная ошибка `sampleTranscriber` логируется статичным сообщением в `localTranscriptionLog` и тихо завершает цикл превью, не прерывая и не ломая запись.

**Завершение и отмена:**
- `commitAndAwaitFinal()` вызывает `cancel()` и немедленно возвращает `""`.
- `cancel()` идемпотентен: под `NSLock` выставляет `isStopped = true`, очищает `activeWindowSamples`, обнуляет/отменяет задачу `runLoop` (in-flight `sampleTranscriber` получает `Task.isCancelled`), гарантирует отсутствие любых последующих `onPartialUpdate`.

---

## Чек-лист «что должно получиться в коде»

- [ ] `RealtimeTranscriptBackend` — AnyObject-протокол: `onPartialUpdate`, `start() throws`, `appendPCM16(Data)`, `commitAndAwaitFinal() async throws -> String`, `cancel()`.
- [ ] Батч OpenAI/Groq: `POST {base}/audio/transcriptions`; multipart в порядке model → response_format → (language) → file; boundary = `UUID().uuidString`; Bearer-аутентификация.
- [ ] `response_format`: `verbose_json` только для `whisper-1`, `whisper-large-v3`, `whisper-large-v3-turbo` (lowercased), иначе `json`.
- [ ] Content-Type файла: `.wav`→`audio/wav`, `.mp3`→`audio/mpeg`, `.m4a`→`audio/mp4`, дефолт `audio/mp4`.
- [ ] Таймаут транскрипции: `UserDefaults` `"transcription_timeout_seconds"` > 0, иначе 20 с; гонка задача-загрузка vs таймер; `URLError.timedOut` → `transcriptionTimedOut`; `[new]` для GigaAM-модели таймаут → `localInferenceFailed("Transcription timed out — try again.")` через `timeoutError(forModel:timeoutSeconds:)`, без `NetworkMonitor.isOnline`.
- [ ] Валидация ключа: `GET {base}/models`, таймаут 10 с, Bearer; 200 = валиден.
- [ ] `friendlyHTTPMessage`: тексты 401/403/404/413/400/429/5xx/default — дословно из раздела 3.8.
- [ ] Нормализация base URL: http/https, хост обязателен, `"/"`→`""`, срез хвостовых слэшей.
- [ ] Gemini батч: `handlesModel` = `gemini-*` + содержит `transcribe` + не `-live`; не-Google хост → `https://generativelanguage.googleapis.com/v1beta`; endpoint `{base}/interactions`; auth `x-goog-api-key`.
- [ ] Тело Interactions: snake_case `generation_config.transcription_config`, `mode.type = mode.batchWireValue` (`"smart"`/`"verbatim"` из `gemini_transcription_mode`), `input[].mime_type`, inline base64; `custom_vocabulary` только при непустом списке; `language_codes` никогда.
- [ ] `vocabularyTerms`: split по `\n , ;`, trim, dedup по lowercased, `prefix(1000)`.
- [ ] Парсинг Interactions: сначала error-конверты ДВУХ форм (`{"error":{...}}` и `[{...}]`), затем `status == "completed"`, затем join `steps[type == nil || "model_output"].content[].text`, пусто → ошибка.
- [ ] OpenAI Realtime: URL `ws(s)://host[/v1]/realtime?intent=transcription` (не дублировать `/v1`); `session.update` с `audio/pcm rate=24000`, `turn_detection: null`; `input_audio_buffer.append` (base64) и `.commit`; дельты/комплиты склеиваются в `finalText`, финал = commit отправлен + `partialText` пуст + `completed` после коммита; `error` → terminal; закрытие `.normalClosure`; сервер закрылся после completed → финал всё равно возвращается.
- [ ] Gemini Live: `wss://generativelanguage.googleapis.com/ws/...BidiGenerateContent`; не-Google хост → дефолтный URL; `x-goog-api-key`; setup с `models/`-префиксом, `responseModalities: ["TEXT"]`, `inputAudioTranscription.mode = mode.liveWireValue` (`"SMART"`/`"VERBATIM"` из `gemini_transcription_mode`), опциональными `custom_vocabulary` и `languageCodes` (задан Spoken language); `realtimeInput.audio` с `audio/pcm;rate={sampleRate}` (24000 из `AudioRecorder.realtimeSampleRate`); конец — `audioStreamEnd: true`; закрытие `.goingAway`.
- [ ] Парсинг Live-фреймов: `error` → ошибка; `setupComplete` → флаг + арминг таймера тишины + дренаж буфера; `voiceActivity` → границы сегментов; `serverContent.inputTranscription.text` (финал, ЗАМЕНА) и `interimInputTranscription.text` (замена сегмента, пустой = сброс сегмента); `modelTurn` игнорируется; `turnComplete || generationComplete` → resume ТОЛЬКО при `streamEnded` (иначе игнор — это конец оборота, не сессии; `closed` из-за него не ставить).
- [ ] `LiveTranscriptAccumulator`: interim и inputTranscription оба ЗАМЕНЯЮТ открытый сегмент (финал-уточнение не дублирует интерим), START/END коммят сегменты, пустые не коммятся, `finalText()` включает открытый хвост; `modelTurn` не потребляется.
- [ ] Adaptive finish: minWait 0.8 с / settle 1.0 с / потолок 6.0 с / поллинг 0.08 с; тишина → resume success с `""`; поллинг идёт на `stateQueue` и бездействует после чужого resume.
- [ ] Буфер аудио до setupComplete: pendingChunks, drop-oldest 200, flush по порядку захвата при handshake.
- [ ] Ошибка соединения до `setupComplete` → сообщение «Could not connect to Gemini live transcription. Check the transcription API key.»
- [ ] Роутинг: `gemini-*-transcribe-live` → Live; батчевый Gemini в `transcriptionModel` → realtime отключён; иначе OpenAI Realtime; ошибка старта → без realtime; ошибка коммита (кроме отмены) → батч по файлу; realtime берёт `realtime_streaming_model`, отдельные transcription key/URL с фоллбеком на LLM key/URL.
- [ ] Пустой Live-результат: пик уровня < 0.03 → `""` без запросов; иначе батч по WAV.
- [ ] Retry-политика батча: 3 попытки; transient = emptyTranscript/timeout/pollFailed/transcriptionFailed/uploadFailed/submissionFailed/URLError/HTTP ≥ 500; 429 и прочие 4xx, invalidBaseURL, audioPreparationFailed, отмена — без ретрая.
- [ ] `[new]` GigaAM-v4: `handlesModel` = trim + регистронезависимо `"gigaam-v4-e2e-rnnt"`; `init` не требует `baseURL`/`apiKey`; `attempts = 1`; таймаут `max(configured, 60)`; локальные ошибки non-retryable; облачный WebSocket при локальной модели не стартует никогда; при `on_device_live_preview_enabled == true` + `isRuntimeSupported` + `.ready` + `!isDeleting` запускается локальное live-превью `GigaAMLiveTranscriptionService` (16 кГц, `providesFinalTranscript == false`, ADR-0013).
- [ ] `[new]` `RealtimeTranscriptBackend`: свойства `preferredInputSampleRate` (дефолт `24_000`) и `providesFinalTranscript` (дефолт `true`); `GigaAMLiveTranscriptionService` возвращает `16_000` / `false`; `AppState.start(realtimeService:)` выставляет `setPCM16SampleRate`, `stopAndTranscribe()` отменяет превью-бэкенд без сброса `interimTranscript`, `resolveRawTranscript` для `!providesFinalTranscript` идёт сразу в WAV без 6-секундного `LiveFinishDecision`.
- [ ] `[new]` `GigaAMModelRuntime.transcribeSamples(_:computeMode:)`: `activeTranscriptions`, отмена/перепланировка 300s idle-unload, `ensureLoaded(computeMode:)` до второго `try Task.checkCancellation()`.
- [ ] `[new]` `GigaAMLiveTranscriptionService`: `appendPCM16` Int16 LE → Float32 `[-1.0, 1.0)` (игнор до `start()`, после `cancel()`, `< 2` B и нечётного хвоста); `TimingConfiguration` с дефолтами `minInitialSamples = 8_000` (0.50 с), `silenceRMSThreshold = 0.008` (`-42 dBFS`) и `minSpeechOnsetFrames` `[new]` (обратная совместимость `init(..., minSpeechOnsetFrames: Int? = nil)` со шкалой `max(1, min(8, (minInitialSamples / 320) / 2))`, дефолт `8` = `160 мс`); single-flight `runLoop()` с coalescing / drop-while-busy и адаптивным cooldown `0.35…1.20` с; покадровый адаптивный детектор — константы `speechFrameSamples = 320` `[new]`, `onsetLookbackFrames = 75` `[new]`, `maxEstimatedNoiseFloorRMS = 0.020` `[new]`, `noiseFloorMultiplier = 3.0` `[new]` и методы `frameRMSValues(of:)` `[new]` (`vDSP_rmsqv`) + `hasSpeechActivity(in:tailCount:hasSeenSpeech:)` `[new]` (`3× min(p15All, p15Recent)`, `!hasSeenSpeech` без удаления сэмплов до rollover, `hasSeenSpeech` с `minTailFrames` и одним завершающим прогоном); тихий rollover (`!hasSpeechInTail && samples.count > 480_000`) сбрасывает весь учтённый снимок `consumePrefixFromActiveWindow(state.samples.count)` (при `settledAfterSpeech` с одним `accumulator.endSegment()`, при `!hasSeenSpeech` без CoreML); активный rollover `> 480_000` через `GigaAMMelExtractor.chunkRanges` + `LiveTranscriptAccumulator` всегда вызывает `accumulator.feedFinal(prefixText)` перед `accumulator.endSegment()` (даже при пустом `prefixText`); `onPartialUpdate` на main queue без дублей/пустых перезаписей и без поздних вызовов после `cancel()`; `commitAndAwaitFinal()` → `cancel()` + `""`.
- [ ] `[new]` Фоновый прогрев CoreML/ANE: `AppState.init()` нормализует `transcriptionModel = AIProvider.adjustedBatchModel(current: transcriptionModel, provider: aiProvider)` и вызывает `prewarmLocalModelIfNeeded()` `[new]`; тот же хелпер вызывается в `setAIProvider(.onDevice)` и `beginRecording()`; `gigaAMComputeMode.didSet` последовательно делает `unload()` → `prewarmIfNeeded` в одной `Task.detached(priority: .utility)`; `GigaAMModelManager.startDownload()` после `.ready` (для `defaultModelDirectory()`) запускает фоновый `prewarmIfNeeded`.
- [ ] `[new]` Mel: 16 кГц, nFFT/win 320, hop 160, `center = false`, periodic Hann, DFT-базис `320×161` через `vDSP_mmul`, 64 HTK-фильтра `0...8000` Гц без нормировки, `ln(clamp(x, 1e-9, 1e9))`; `melFrames = min(2999, (n − 320) / 160 + 1)`, `< 320` → `""` без CoreML; `features [1, 64, 2999]` с нулевым хвостом + `length [1]` Int32.
- [ ] `[new]` Нарезка `> 480_000`: silence valley в 25–30 с куска, окно 1600 / шаг 800, разрез по центру тихого окна; склейка через `" "`.
- [ ] `[new]` macOS 15.0+ для CoreML8-весов (`specificationVersion = 9`): `GigaAMModelCatalog.isRuntimeSupported == false` → `GigaAMModelRuntime.transcribe` / `LiveGigaAMCoreMLBackend.init` бросают `localModelInvalid("On-device GigaAM-v4 requires macOS 15 or newer.")` до загрузки моделей и без сети; сборка остаётся под `macosx13.0`.
- [ ] `[new]` `GigaAMModelRuntime`: таймер авто-выгрузки 300 c отменяется в начале `transcribe` (и `prewarmIfNeeded`) и перепланируется после завершения; устаревший таймер (другое поколение) не выгружает модели; поля `idleTimerGeneration: UInt64` / `activeTranscriptions: Int`, новый таймер в `defer` только при `activeTranscriptions == 0`.
- [ ] `[new]` RNN-T: `validFrames` по формуле §8.5; стартовый `DecoderStep(1024, zeros)`; blank → следующий `t` без `DecoderStep`; ≤ 10 символов на шаг; `Task.checkCancellation()` на каждом `t`; все `MLMultiArray` по `strides`; токенайзер 1024 / skip `<unk>` / `▁ → " "`.

---

## Новые сущности / New Entities

| Сущность | Раздел |
|---|---|
| `RealtimeTranscriptBackend.preferredInputSampleRate`, `RealtimeTranscriptBackend.providesFinalTranscript` (default extension `24_000` / `true`) `[new]` | §1.1, §2, §7.2, §7.3 |
| `Sources/GigaAMLiveTranscriptionService.swift`: `final class GigaAMLiveTranscriptionService`, `SampleTranscriber`, `TimingConfiguration` (включая `minSpeechOnsetFrames` `[new]`), константы `speechFrameSamples` `[new]`, `onsetLookbackFrames` `[new]`, `maxEstimatedNoiseFloorRMS` `[new]`, `noiseFloorMultiplier` `[new]`, `frameRMSValues(of:)` `[new]`, `hasSpeechActivity(in:tailCount:hasSeenSpeech:)` `[new]` | §1, §2, §7.2, §8.8 |
| `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` `[new]` | §8.7, §8.8 |
| `AppState.prewarmLocalModelIfNeeded()` (private) `[new]` | §8.7 |
| `AppSettingsDefaults.onDeviceLivePreviewEnabled = true`, `AppState.onDeviceLivePreviewEnabled` (`on_device_live_preview_enabled`) `[new]` | §7.1, §7.2 |
| `AudioRecorder.setPCM16SampleRate(_:)` (прямой 16 кГц поток для локального превью) `[new]` | §1.1, §2, §7.2, §7.3 |
| `AIProvider.onDevice`, `AIProvider.onDeviceBatchModel`, параметр `onDeviceLLMBackend` у `skipsLLMCleanup` `[new]` | §1.1 |
| `enum OnDeviceLLMBackend` (`on_device_llm_backend`) `[new]` | §1.1 |
| `GigaAMModelCatalog` (`handlesModel(_:)`, константы mel/RNN-T, `minimumTimeoutSeconds`) `[new]` | §1, §1.1, §3.2, §8 |
| `GigaAMModelCatalog.minimumMacOSMajorVersion = 15`, `isRuntimeSupported(osMajorVersion:)`, `isRuntimeSupported` `[new]` | §8.4, §8.7 |
| Отмена таймера авто-выгрузки в начале `GigaAMModelRuntime.transcribe(fileURL:computeMode:)` (поколение таймера) `[new]` | §8.7 |
| `GigaAMModelRuntime`: `private var idleTimerGeneration: UInt64`, `private var activeTranscriptions: Int` `[new]` | §8.7 |
| `GigaAMComputeMode` (`gigaam_compute_mode`) `[new]` | §3.1, §8.4 |
| `GigaAMMelExtractor` (`loadSamples(from:)`, `chunkRanges(for:)`, `logMelSpectrogram(_:)`, `features(for:)`), `GigaAMMelFeatures` `[new]` | §8.1–8.3 |
| `GigaAMCoreMLBackend`, `LiveGigaAMCoreMLBackend`, `GigaAMTranscriber` (`greedyDecode`, `validEncodedFrames`), `GigaAMModelRuntime` (`shared`, `transcribe(fileURL:computeMode:)`, `prewarmIfNeeded(computeMode:)`, `unload()`) `[new]` | §3.4, §8.4–8.7 |
| `GigaAMTokenizer` (`decode(_:)`) `[new]` | §8.6 |
| параметр `gigaAMComputeMode` у `TranscriptionService.init`, `transcriptionAttempts(forModel:)`, `effectiveTimeoutSeconds(forModel:configuredSeconds:)` `[new]` | §3.1–3.3 |
| `TranscriptionService.timeoutError(forModel:timeoutSeconds:)` `[new]` | §3.3.1, §3.9, §8.7 |
| `TranscriptionError.localModelNotInstalled` / `.localModelInvalid(String)` / `.localInferenceFailed(String)`, `TranscriptionError.isLocalModelError` `[new]` | §3.3, §3.9, §8.7 |
