# ADR-0012: Локальное распознавание GigaAM-v4 E2E RNN-T через CoreML `[new]`

- Статус: accepted (2026-12-04; задача OMF-1). Уточняет ADR-0006: развилка
  провайдера расширена третьим, локальным режимом `onDevice` `[new]`.
  Уточнён [ADR-0013](0013-on-device-gigaam-live-preview.md) `[new]` (OMF-2): во время записи добавлено опциональное локальное live-превью в `RecordingOverlay` (`GigaAMLiveTranscriptionService` `[new]`, 16 кГц PCM16 без сети; финал по-прежнему из WAV).
- Контекст: оба существующих провайдера (ADR-0006) отправляют аудио с микрофона
  в облако и требуют API-ключа. Нужен режим, в котором речь (русский, английский
  и IT-термины) распознаётся строго на Mac, без ключа и без сети, а облачная
  LLM-постобработка подключается только по явному выбору пользователя.
  Архитектурный инвариант `AGENTS.md` запрещает SwiftPM, `.xcodeproj`,
  C++/Python-зависимости и расширение `OmniFlow.entitlements`.

## Решение

1. **Модель и артефакт.** Целевая модель — `GigaAM-v4 E2E RNN-T`
   (`ai-sage/GigaAM-v4`, MIT, 238M параметров, Zapformer-трансдьюсер со
   встроенной E2E-пунктуацией и капитализацией). Для macOS используется
   CoreML-экспорт `smkrv/gigaam-v4-e2e-rnnt-coreml` (MIT), зафиксированный на
   коммите Hugging Face `4501b92b55f6a6d22adc2bbd3f58491b999e0d32`:
   `GigaAMv4Encoder.mlpackage` (`FLOAT16`, фиксированное окно 30 с),
   `GigaAMv4DecoderStep.mlpackage` и `GigaAMv4JointStep.mlpackage` (`FLOAT32`),
   `tokens.json`, `model_info.json` — **11 файлов, `483_142_745` байт**.
   Веса не входят в бандл: пользователь скачивает их кнопкой в Settings/Setup.
2. **Стек — только системные фреймворки macOS 13.0+ SDK:** `CoreML`
   (инференс и `MLModel.compileModel(at:)`), `Accelerate` (`vDSP_mmul` для
   DFT и mel-проекции), `AVFoundation` (`AVAudioFile` / `AVAudioConverter` →
   16 кГц mono `Float32`), `CryptoKit` (`SHA256`), `Foundation`. Сборка
   остаётся `swiftc` + `Makefile` (`arm64` и `x86_64`, `ARCH=universal`);
   новых зависимостей и entitlements нет.
   **Target сборки и runtime разделены** `[new]`: приложение по-прежнему
   собирается под `-target <arch>-apple-macosx13.0` (`LSMinimumSystemVersion = 13.0`)
   и работает на macOS 13+ с облачными провайдерами, но все три
   `model.mlmodel` ревизии имеют `specificationVersion = 9` (CoreML8), поэтому
   локальный режим `onDevice` поддерживается **только на macOS 15.0+**
   (`GigaAMModelCatalog.minimumMacOSMajorVersion = 15`,
   `isRuntimeSupported(osMajorVersion:)`, `isRuntimeSupported` `[new]`). На
   macOS < 15 плитка `On-Device (GigaAM-v4)` неактивна («Requires macOS 15 or
   later»), а `GigaAMModelManager.startDownload()` и `GigaAMModelRuntime` отказывают
   до сети и компиляции с текстом `"On-device GigaAM-v4 requires macOS 15 or newer."`.
   Поднимать target всего приложения до 15.0 не стали: это отрезало бы
   пользователей macOS 13–14 от облачных режимов (спека 33 §2.1).
3. **Третья ветка развилки провайдера.** `AIProvider.onDevice` `[new]`
   (`rawValue = "onDevice"`, `title = "On-Device (GigaAM-v4)"`,
   `sfSymbol = "waveform.and.mic"`), каноническая модель
   `AIProvider.onDeviceBatchModel = "gigaam-v4-e2e-rnnt"` `[new]`
   (`GigaAMModelCatalog.modelID` `[new]`). Опциональный LLM-бэкенд —
   `enum OnDeviceLLMBackend` `[new]` (`none` | `gemini` | `openAICompatible`,
   UserDefaults `on_device_llm_backend`, дефолт `none`):
   - `none` — 100% локальный режим: ключ не нужен; `skipsLLMCleanup` → `true`
     (outcome `.builtInProviderCleanup`); контекст и скриншот не снимаются;
     `/models` не запрашивается; Edit Mode отказывает мгновенно на старте, до начала записи
     (`"Edit Mode needs an LLM backend — select one in Settings → AI Provider."`), а
     страховка в `processTranscript` отвечает той же ошибкой без сети и
     без вставки поверх выделения (ADR-0009). Решение для автоматического
     Edit Mode: при выделенном тексте и включённом автоматическом Edit Mode
     запись сразу отклоняется с той же подсказкой выбрать LLM-бэкенд в
     Settings → AI Provider (без фолбэка на обычную диктовку); перевод Output Language
     пропускается с фолбэком на исходный транскрипт
     (`.preservedExactWordingTranslationFailedFallback`).
   - `gemini` / `openAICompatible` — гибрид: аудио распознаётся локально и не
     покидает Mac, а LLM-cleanup, Edit Mode, перевод и `AppContextService`
     идут через выбранный бэкенд по той же логике `resolveLLMBaseURL` /
     `resolveLLMAPIKey`.
   - **Изоляция LLM-ключа и URL** `[new]`: активный LLM-провайдер
     вычисляет чистый `AIProvider.effectiveLLMProvider(onDeviceLLMBackend:) -> AIProvider?`
     `[new]` (`.onDevice` + `none` → `nil`, гибрид → `llmProvider`, облако →
     `self`), а чистые `AIProvider.resolveLLMBaseURL(provider: AIProvider?, …)` /
     `resolveLLMAPIKey(provider: AIProvider?, …)` `[new]` возвращают `""` для `nil`
     и `.onDevice`. В `none` `resolvedLLMBaseURL == ""` и `resolvedLLMAPIKey == ""`
     даже при сохранённых `groq_api_key` / `api_base_url`: фолбэк на
     `.openAICompatible` запрещён, так что старый ключ не уйдёт на Groq или
     custom endpoint, даже если какой-то guard пропущен. Кнопка Context →
     `Test` во вкладке Processing при `!hasLLMBackend` отключена и защищена
     guard в `runTest()` (спеки 00 §4.14, 30 §6.5).
4. **Маршрутизация по модели, а не только по провайдеру.**
   `GigaAMModelCatalog.handlesModel(_:)` `[new]` (trim + регистронезависимое
   сравнение с `"gigaam-v4-e2e-rnnt"`) включает локальный транспорт в
   `TranscriptionService` в любом режиме: `init` не нормализует HTTP
   `baseURL`, `transcribe(fileURL:)` делает ровно **1** попытку, эффективный
   таймаут — `max(transcriptionTimeoutSeconds, 60)`, локальные ошибки
   `TranscriptionError.localModelNotInstalled` / `.localModelInvalid(String)` /
   `.localInferenceFailed(String)` `[new]` не ретраятся (таймаут локальной
   модели — тоже `.localInferenceFailed`, см. «Последствия»). Realtime-WebSocket при
   локальной модели не открывается.
5. **SHA-256 до компиляции.** `GigaAMModelManager` `[new]` скачивает все 11
   файлов с зашитой ревизии в `.staging-<uuid>`, проверяет точный размер и
   `CryptoKit.SHA256` каждого файла **строго до** `MLModel.compileModel(at:)`;
   любое расхождение (в том числе 1 байт) — отказ установки без компиляции.
   Манифест — `docs/spec/22-storage.md` §4a.
6. **Профили исполнения.** `GigaAMComputeMode` `[new]` (UserDefaults
   `gigaam_compute_mode`): `.cpuExact` (дефолт; все три модели `.cpuOnly`,
   токен-в-токен с PyTorch fp32) и `.neuralEngine` (`Encoder` на
   `.cpuAndNeuralEngine`, `DecoderStep` + `JointStep` всегда `.cpuOnly`).
7. **Память.** `actor GigaAMModelRuntime` `[new]` сериализует доступ к
   загруженным `MLModel`, прогревает их в фоне на старте записи и выгружает
   через `300` с простоя, при уходе с `.onDevice`, смене профиля и удалении
   модели. Таймер простоя отменяется в начале `transcribe` (до долгого
   прогона) и перепланируется после него `[new]`; `GigaAMModelManager`
   защищает состояние поколением загрузки `downloadGeneration` и
   сериализует `deleteModel()` с `startDownload()` `[new]` (спеки 10 §8.7, 22 §4a.5).
8. **Граница платформы.** Решение — только macOS. Каталог `windows/` не
   меняется; parity-таблица Windows-версии этот режим не включает.

## Последствия

- Диктовка работает без ключа и без сети; в режиме `none` ни аудио, ни текст,
  ни контекст не покидают Mac. Единственная новая сетевая операция —
  скачивание весов с Hugging Face по нажатию пользователя (GET на
  зафиксированную ревизию, без пользовательских данных и телеметрии).
- Локальный режим доступен только на macOS 15.0+ `[new]`; на macOS 13–14
  приложение работает как раньше, с облачными провайдерами. Сохранённый
  `ai_provider = "onDevice"` после переноса настроек на старую ОС даёт понятную
  локальную ошибку без сетевых запросов.
- Диск: ~483 МБ скачивания + скомпилированные `.mlmodelc`; на пике установки
  нужно ~1 ГБ, staging удаляется после компиляции. Память: модели держатся
  загруженными не дольше `300` с после последнего использования.
- Профиль `.neuralEngine` быстрее, но допускает расхождение отдельных токенов
  с эталоном; дефолт — точный CPU. На `x86_64` Neural Engine нет, CoreML
  исполняет на CPU.
- Таймаут локального инференса — тоже локальная ошибка: локальный путь бросает
  `TranscriptionError.localInferenceFailed("Transcription timed out — try again.")`
  (`TranscriptionService.timeoutError(forModel:timeoutSeconds:)` `[new]`), а не
  `.transcriptionTimedOut`. `AppState.formattedTranscriptionError` для локальных
  ошибок (`isLocalModelError`) возвращает их текст до строковых эвристик и
  **не обращается к `NetworkMonitor.isOnline`**: таймаут локальной модели на
  Mac без сети (`isOnline == false`) не показывается как
  `"No internet — check connection"`. В текстах локальных ошибок нет слов
  `"offline"` и `"network"` (спеки 00 §2.10, 10 §3.3.1, §3.9).
- Сверка манифеста (2026-12-04): все 11 артефактов на ревизии
  `4501b92b55f6a6d22adc2bbd3f58491b999e0d32` проверены через Hugging Face API:
  LFS-объекты (6 файлов: три `model.mlmodel` и три `weight.bin`) — по
  `lfs.oid` (SHA-256 содержимого) и `size`, обычные файлы (5 файлов: три
  `Manifest.json`, `model_info.json`, `tokens.json`) — прямым пересчётом SHA-256
  скачанного содержимого. В исходном описании задачи у
  `GigaAMv4Encoder…/weight.bin` пропущен символ хеша (63 вместо 64),
  а у `GigaAMv4DecoderStep…/model.mlmodel` переставлены два символа
  (`…f7b90204…` вместо `…f7b09204…`); в спеке 22 §4a.2 зафиксированы
  проверенные значения.
- Откат: удалить кейс `.onDevice` и файлы `Sources/GigaAM*.swift`;
  сохранённое `ai_provider = "onDevice"` мигрирует обратно через
  `AIProvider.migrate` по `transcription_model`.
  - **Откат на старый билд** (версия без `onDevice`): перед запуском старого
    билда нужно сбросить `transcription_model` — в настройках текущего билда
    переключиться на облачный провайдер (`adjustedBatchModel` сам поставит
    `whisper-large-v3` или `gemini-3.5-transcribe`) или вручную
    `defaults write <bundle-id> transcription_model whisper-large-v3`. Иначе
    прежний билд (не знает `GigaAMModelCatalog`) мигрирует провайдер в
    `openAICompatible`, отправит `"gigaam-v4-e2e-rnnt"` в Groq
    (`/audio/transcriptions`) и получит ошибку 4xx (неизвестная модель).
    Ключи `on_device_llm_backend` / `gigaam_compute_mode` и каталог
    `Models/gigaam-v4-e2e-rnnt/` старый билд просто игнорирует.
- Синхронизированные спеки: `00-architecture.md` (§1.4, §2.1–2.3, §2.6, §2.7,
  §2.10, §4.3, §4.6, §4.14), `01-contracts.md` (§1.2, §2.1, §2.2, §4.1, §4.8,
  §5.5, §9), `10-transcription.md` (§1, §1.1, §3, §3.3.1, §3.9, §7.2, §8),
  `11-postprocessing.md` (§11), `12-models-parsing.md` (§1.4),
  `22-storage.md` (§4a), `30-ui.md` (§6.0, §6.3–6.5, §7, §10),
  `32-tests.md` (§1, §12b, §13), `33-build.md` (§1, §2.1, §4); договор приёмки —
  `docs/specs/acceptance/OMF-1.md`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `AIProvider.onDevice`, `AIProvider.onDeviceBatchModel` | `Sources/AIProvider.swift` | `[new]` |
| `AIProvider.effectiveLLMProvider(onDeviceLLMBackend:)`, `AIProvider.defaultLLMBaseURL`, `AIProvider.resolveLLMBaseURL(provider: AIProvider?, apiBaseURL:)`, `AIProvider.resolveLLMAPIKey(provider: AIProvider?, apiBaseURL:apiKey:transcriptionAPIKey:)` | `Sources/AIProvider.swift` | `[new]` |
| `GigaAMModelCatalog.minimumMacOSMajorVersion`, `isRuntimeSupported(osMajorVersion:)`, `isRuntimeSupported`, `unsupportedRuntimeMessage`, `unsupportedRuntimeHint` | `Sources/GigaAMModelCatalog.swift` `[new]` | `[new]` |
| `AppState.hasLLMBackend` | `Sources/AppState.swift` | `[new]` |
| `GigaAMModelManager.downloadGeneration` (private), `@Published private(set) var GigaAMModelManager.isDeleting: Bool` | `Sources/GigaAMModelManager.swift` `[new]` | `[new]` |
| `GigaAMModelRuntime`: `private var idleTimerGeneration: UInt64`, `private var activeTranscriptions: Int` | `Sources/GigaAMTranscriber.swift` `[new]` | `[new]` |
| `ProviderCard(isEnabled:disabledHint:)` | `Sources/UITheme.swift` | `[new]` |
| `AppState.resolvedLLMAPIKey` без `private` (тест System Prompt в `ProcessingTab`) | `Sources/AppState.swift` | `[new]` |
| `enum OnDeviceLLMBackend` (`on_device_llm_backend`) | `Sources/AIProvider.swift` | `[new]` |
| `enum GigaAMModelCatalog`, `struct GigaAMArtifactFile`, `enum GigaAMComputeMode` (`gigaam_compute_mode`) | `Sources/GigaAMModelCatalog.swift` `[new]` | `[new]` |
| `enum GigaAMMelExtractor`, `struct GigaAMMelFeatures` | `Sources/GigaAMMelExtractor.swift` `[new]` | `[new]` |
| `struct GigaAMTokenizer` | `Sources/GigaAMTokenizer.swift` `[new]` | `[new]` |
| `protocol GigaAMCoreMLBackend`, `final class LiveGigaAMCoreMLBackend`, `enum GigaAMTranscriber`, `actor GigaAMModelRuntime` | `Sources/GigaAMTranscriber.swift` `[new]` | `[new]` |
| `final class GigaAMModelManager`, `enum GigaAMModelState` | `Sources/GigaAMModelManager.swift` `[new]` | `[new]` |
| `TranscriptionError.localModelNotInstalled` / `.localModelInvalid(String)` / `.localInferenceFailed(String)`, `TranscriptionError.isLocalModelError` | `Sources/TranscriptionService.swift` | `[new]` |
| `TranscriptionService.timeoutError(forModel:timeoutSeconds:)` | `Sources/TranscriptionService.swift` | `[new]` |
| `AppState.rejectCommandModeLLMBackendRequirement(triggerMode:)` (private) | `Sources/AppState.swift` | `[new]` |
| `AppState.onDeviceLLMBackend`, `AppState.gigaAMComputeMode`, `AppState.gigaAMModelManager` | `Sources/AppState.swift` | `[new]` |
| `struct OnDeviceProviderFields`, `struct GigaAMModelCardContent` | `Sources/Settings/SettingsShared.swift` | `[new]` |
| `enum GigaAMTests` | `Tests/GigaAMTests.swift` `[new]` | `[new]` |
