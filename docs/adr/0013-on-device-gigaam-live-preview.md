# ADR-0013: Локальное live-превью в оверлее для On-Device (GigaAM-v4) `[new]`

- Статус: accepted (2026-12-04; задача OMF-2). Уточняет ADR-0012 в части потокового превью во время записи.
- Контекст: в ADR-0012 локальная модель `GigaAM-v4 E2E RNN-T` (`AIProvider.onDevice`) распознаёт запись только пакетом после отпускания хоткея, тогда как в облачном Gemini Live пользователь видит распознаваемые слова в плавающем оверлее `RecordingOverlay` прямо во время речи. Нужно добавить локальное потоковое превью в `RecordingOverlay` во время диктовки на `On-Device (GigaAM-v4)` без ухудшения приватности (`onDevice + none` → строго 0 байт по сети), без дополнительных зависимостей, строго под сборкой `swiftc` + `Makefile` и без изменений `OmniFlow.entitlements`.

## Решение

1. **Расширение контракта `RealtimeTranscriptBackend` без ломки облачных сервисов.**
   В `Sources/RealtimeTranscriptBackend.swift` добавляются два read-only свойства с обратными дефолтами в `extension RealtimeTranscriptBackend`:
   - `var preferredInputSampleRate: Int { get }` `[new]` — дефолт `24_000` (соответствует `AudioRecorder.realtimeSampleRate`; задано литералом `24_000`, так как `RealtimeTranscriptBackend.swift` входит в `TEST_PRODUCTION_SOURCES`, а `AudioRecorder.swift` — нет). `GigaAMLiveTranscriptionService` возвращает `GigaAMModelCatalog.sampleRate` (`16_000`).
   - `var providesFinalTranscript: Bool { get }` `[new]` — дефолт `true`. `GigaAMLiveTranscriptionService` возвращает `false`, так как единым источником истины для финального транскрипта остаётся сброшенный на диск 16 kHz WAV-файл.
   Существующие `GeminiLiveTranscriptionService` и `RealtimeTranscriptionService` сохраняют поведение без изменений (`24_000` Гц, `true`).

2. **Прямой поток `16 kHz` в `AudioRecorder` без повторного ресемплинга.**
   - В `LockedConverterCache.get(matching:target:)` (`Sources/AudioRecorder.swift`) проверяются **и** входной, **и** выходной формат: `converter.inputFormat == sourceFormat && converter.outputFormat == target`.
   - Добавляются `private let pcm16SampleRateLock = OSAllocatedUnfairLock<Int>(initialState: AudioRecorder.realtimeSampleRate)` `[new]`, предсозданный формат `pcm16Format16k` `[new]` (`16_000` Гц, mono, Int16 interleaved) и метод `func setPCM16SampleRate(_ sampleRate: Int)` `[new]` (при `sampleRate > 0` обновляет частоту и при изменении сбрасывает `pcm16ConverterCache.reset()`).
   - `appendSampleBufferToFile(_:)` возвращает записанный `AVAudioPCMBuffer` (`16 kHz mono Int16`); при `pcm16SampleRate == 16_000` метод `emitPCM16IfNeeded` берёт байты `int16ChannelData[0]` напрямую из этого буфера — **нулевой лишний вызов `AVAudioConverter`**. Для `24_000` (и любых других частот) работает прежняя ветка через `pcm16ConverterCache`.
   - `AppState.start(realtimeService:)` выставляет `audioRecorder.setPCM16SampleRate(service.preferredInputSampleRate)` до подписки `onPCM16Samples`; `tearDownRealtimeService()` и ранняя отмена превью на стопе сбрасывают частоту обратно на `AudioRecorder.realtimeSampleRate` (`24_000`).

3. **Локальный сервис превью `GigaAMLiveTranscriptionService` `[new]`.**
   Отдельный чистый модуль `Sources/GigaAMLiveTranscriptionService.swift` `[new]` (только `Foundation`, `Accelerate`, `os`, без AppKit/SwiftUI; входит в `TEST_PRODUCTION_SOURCES` — `32 → 33` файла):
   - реализует `RealtimeTranscriptBackend` с `preferredInputSampleRate = 16_000` и `providesFinalTranscript = false`;
   - принимает инжектируемый `SampleTranscriber = @Sendable ([Float], GigaAMComputeMode) async throws -> String` `[new]` (по умолчанию `GigaAMModelRuntime.shared.transcribeSamples(_:computeMode:)` `[new]`) и `TimingConfiguration` `[new]` (`pollInterval = 0.08`, `minInitialSamples = 6_400` / 0.40 с, `minStepSamples = 4_800` / 0.30 с, `minCooldownSeconds = 0.35`, `maxCooldownSeconds = 1.20`, `silenceRMSThreshold: Float = 0.002`) для детерминированного тестирования без сети и 483 МБ весов;
   - `appendPCM16(_:)` декодирует 16-bit LE PCM в `Float32` `[-1.0, 1.0)` (отбрасывая пустые данные, нечётный хвостовой байт и вызовы до `start()` / после `cancel()` / `commitAndAwaitFinal()`);
   - **single-flight `runLoop()`** (`Task.detached(priority: .utility)`): не допускает параллельных CoreML-задач; работает по схеме coalescing / drop-while-busy (во время медленного прогона, например холодного прогрева ANE ~11.8 с, чанки копятся в `activeWindowSamples`, после прогона длительностью `elapsed` цикл спит `min(max(elapsed, minCooldownSeconds), maxCooldownSeconds)`);
   - **фильтр тишины**: RMS вновь пришедшего хвоста через `vDSP_rmsqv`; при `rms < silenceRMSThreshold` после речи выполняется ровно один завершающий прогон (`settledAfterSpeech = true`), после чего CoreML не вызывается до нового голоса (`rms >= silenceRMSThreshold`);
   - **rollover окна `> 480_000` сэмплов (> 30 с)**: использует `LiveTranscriptAccumulator`; при переполнении активного окна ищет silence-valley через `GigaAMMelExtractor.chunkRanges(for: activeWindowSamples).first!.upperBound` (в `400_000..<480_000`), фиксирует префикс (`feedFinal` + `endSegment`), удаляет `cut` сэмплов из `activeWindowSamples` под `NSLock` и сразу декодирует остаток (`>= 320` сэмплов), публикуя склеенный `accumulator.current()`;
   - **стабилизация `onPartialUpdate`**: только непустые уникальные строки на `DispatchQueue.main.async` с повторной проверкой `!isStopped`; пустой результат не затирает уже показанное превью; ошибки фонового превью тихо завершают цикл с безопасным статичным логом в `localTranscriptionLog` без срыва записи.

4. **Кэшируемый прогрев и единый источник истины финала (WAV).**
   - В `actor GigaAMModelRuntime` (`Sources/GigaAMTranscriber.swift`) добавляется `transcribeSamples(_ samples: [Float], computeMode: GigaAMComputeMode) async throws -> String` `[new]`: учитывает `activeTranscriptions`, отменяет/перепланирует 300-секундный idle-unload, вызывает `ensureLoaded(computeMode:)` **до** второго `try Task.checkCancellation()`, чтобы дорогой прогрев ANE/CoreML сохранялся в кэше даже при ранней отмене превью.
   - В `AppState.stopAndTranscribe()` (до `audioRecorder.stopRecording`): если `let service = realtimeService, !service.providesFinalTranscript`, сразу отцепляется `onPCM16Samples`, сбрасывается частота на `24_000`, вызывается `service.cancel()` и обнуляется `realtimeService = nil`, но `overlayManager.updateInterimTranscript("")` **не вызывается** — оверлей плавно удерживает последний распознанный текст на время короткой фазы `.transcribing`.
   - В `AppState.resolveRawTranscript`: если у переданного сервиса `!providesFinalTranscript`, он отменяется и конвейер сразу идёт в `fileService.transcribe(fileURL:)` без 6-секундного `LiveFinishDecision`. `GigaAMLiveTranscriptionService.commitAndAwaitFinal()` вызывает `cancel()` и возвращает `""`.
   - Отмена по `Esc` (`tearDownRealtimeService()`) вызывает `cancel()`, сбрасывает `setPCM16SampleRate(24_000)` и очищает `overlayManager.updateInterimTranscript("")`.

5. **Настройка и UI.**
   - `AppSettingsDefaults.onDeviceLivePreviewEnabled = true` `[new]` (`Sources/AppSettingsDefaults.swift`) и `@Published var onDeviceLivePreviewEnabled: Bool` `[new]` в `AppState` (UserDefaults `"on_device_live_preview_enabled"`, дефолт `true`). Выключение тумблера во время активной записи немедленно останавливает локальное превью (`providesFinalTranscript == false`).
   - В `AppState.startRealtimeStreamingIfEnabled()` ветка `aiProvider == .onDevice || GigaAMModelCatalog.handlesModel(transcriptionModel)` проверяется **первой** (до `guard realtimeStreamingEnabled`): облачный WebSocket не открывается никогда, а локальное превью запускается при выполнении всех четырёх условий: `onDeviceLivePreviewEnabled`, `GigaAMModelCatalog.isRuntimeSupported`, `gigaAMModelManager.state == .ready`, `!gigaAMModelManager.isDeleting`.
   - В `OnDeviceProviderFields` (`Sources/Settings/SettingsShared.swift`) между `Performance` и `LLM Backend` добавляется тумблер `"Live preview while recording"` (`.switch`) с подписью `"Shows recognized words in the floating overlay while you speak. Turn off to reduce CPU use on older Macs."`.
   - В `SetupView` (`Sources/SetupView.swift`) подпись кнопки `Advanced Provider Settings` для `.onDevice` обновляется на `"Performance profile, live preview, and optional LLM backend"`.

## Последствия

- Пользователь режима **On-Device (GigaAM-v4)** получает живой визуальный отклик в плавающем оверлее во время речи с тем же UX, что у Gemini Live, без компромисса по точности финала (финал всегда считается по полному WAV) и без 6-секундной задержки коммита.
- **Приватность сохранена полностью:** в `onDevice + none` — строго **0 байт** по сети; в гибридном режиме (`onDevice + gemini/openAICompatible`) live-превью работает локально на Mac, а в выбранный LLM уходит только финальный текст. Логи превью (`os_log`, категория `"LocalTranscription"`) содержат только статичные сообщения, размеры и длительности — никогда текст транскрипта или пути.
- **Нагрузка и отклик:** на слабых CPU или при холодном прогреве ANE механизм single-flight + drop-while-busy + адаптивный cooldown (`0.35…1.20` с) и фильтр тишины предотвращают накопление очереди задач и холостой нагрев; при желании пользователь может выключить тумблер `"Live preview while recording"` в Settings → AI Provider.
- **Сборка и платформа:** новых зависимостей, фреймворков и entitlements нет (`OmniFlow.entitlements` по-прежнему содержит только `com.apple.security.device.audio-input`), сборка остаётся `swiftc` + `Makefile` с target `macosx13.0` (`ARCH=universal` — `arm64` + `x86_64`), runtime локального превью ограничен тем же `GigaAMModelCatalog.isRuntimeSupported` (macOS 15.0+). Изменения затрагивают только macOS; каталог `windows/` не меняется.
- **Откат:** достаточно выключить `on_device_live_preview_enabled` (пользовательски) либо удалить `Sources/GigaAMLiveTranscriptionService.swift` и ветку в `startRealtimeStreamingIfEnabled()` — сохранённый ключ `on_device_live_preview_enabled` в `UserDefaults` старые версии игнорируют безопасно.
- Синхронизированные спеки: `00-architecture.md` (§1.3, §1.4, §2.1–2.3, §2.8, §2.9, §3, §4.2, §4.6, §4.14), `01-contracts.md` (§1.2, §2.2, §3.1, §4.4, §4.8, §10), `10-transcription.md` (§1, §1.1, §2, §7.1–7.3, §8.7, §8.8), `20-audio.md` (§1.1, §1.2, §2, §3.1, §3.2, §10.6, §12), `30-ui.md` (§6.4, §7.1, §10), `32-tests.md` (§1, §12, §12c, §13), `33-build.md` (§1, §4); договор приёмки — `docs/specs/acceptance/OMF-2.md`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/adr/0013-on-device-gigaam-live-preview.md` (этот файл) | `docs/adr/` | `[new]` |
| `RealtimeTranscriptBackend.preferredInputSampleRate`, `RealtimeTranscriptBackend.providesFinalTranscript` (default extension `24_000` / `true`) | `Sources/RealtimeTranscriptBackend.swift` | `[new]` |
| `AudioRecorder.pcm16SampleRateLock`, `AudioRecorder.pcm16Format16k`, `AudioRecorder.setPCM16SampleRate(_:)` | `Sources/AudioRecorder.swift` | `[new]` |
| `Sources/GigaAMLiveTranscriptionService.swift`: `final class GigaAMLiveTranscriptionService`, `SampleTranscriber`, `TimingConfiguration` | `Sources/GigaAMLiveTranscriptionService.swift` `[new]` | `[new]` |
| `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` | `Sources/GigaAMTranscriber.swift` | `[new]` |
| `AppSettingsDefaults.onDeviceLivePreviewEnabled = true` | `Sources/AppSettingsDefaults.swift` | `[new]` |
| `AppState.onDeviceLivePreviewEnabled` (UserDefaults `"on_device_live_preview_enabled"`) | `Sources/AppState.swift` | `[new]` |
| `Tests/GigaAMLiveTranscriptionTests.swift`: `enum GigaAMLiveTranscriptionTests` | `Tests/GigaAMLiveTranscriptionTests.swift` `[new]` | `[new]` |
| `docs/specs/acceptance/OMF-2.md` | `docs/specs/acceptance/` | `[new]` |
