# OMF-2 · Договор приёмки (§31) — Локальное live-превью в оверлее для On-Device (GigaAM-v4) `[new]`

Задача: OMF-2 «Локальное live-превью в оверлее для On-Device (GigaAM-v4)». Решение —
[ADR-0013](../../adr/0013-on-device-gigaam-live-preview.md); спеки —
`docs/spec/00`, `01`, `10`, `20`, `30`, `32`, `33`.

## Договор приёмки (§31)

1. `make typecheck` → exit code `0`, 0 предупреждений/ошибок (`-warnings-as-errors`).
2. `make test` → exit code `0`, `OmniFlowTests passed` в stdout; новый сьют `GigaAMLiveTranscriptionTests` `[new]` (8 тестов) и обновлённый `AppSettingsDefaultsTests` (3 теста) детерминированно (без сети и без 483 МБ весов, на инжектируемом `SampleTranscriber`) проверяют:
   - дефолт `AppSettingsDefaults.onDeviceLivePreviewEnabled == true` и контракты `RealtimeTranscriptBackend` (`preferredInputSampleRate == 16_000`, `providesFinalTranscript == false` для `GigaAMLiveTranscriptionService`; `24_000` / `true` для облачных сервисов);
   - декодирование `appendPCM16(_:)` Int16 LE → `Float32` `[-1.0, 1.0)`, игнорирование пустых данных (`< 2` B), нечётного хвостового байта и вызовов до `start()` / после `cancel()`;
   - single-flight coalescing (drop-while-busy): серия чанков во время медленного прогона не копит очередь — не более одного догоняющего прогона по полному актуальному буферу;
   - подавление холостых прогонов на тишине (ровно один завершающий прогон после речи, затем 0 вызовов на тихих чанках до нового голоса);
   - стабилизацию `onPartialUpdate` на main queue (без дубликатов и пустых строк поверх непустого превью);
   - rollover окна `> 480_000` сэмплов (> 30 с) через silence-valley в `400_000..<480_000`, фиксацию префикса в `LiveTranscriptAccumulator` и склейку `"<префикс> <новый хвост>"` при размере активного окна `<= 480_000`;
   - мгновенную кооперативную отмену `cancel()` / `commitAndAwaitFinal()` (возврат `""`, обрыв in-flight прогона по `Task.isCancelled`, отсутствие поздних `onPartialUpdate` после `cancel()`);
   - работу `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` (`localModelNotInstalled` при пустом каталоге модели без падения).
3. `make check` → exit code `0` (`typecheck` + `test` + `validate`).
4. `make ARCH=universal CODESIGN_IDENTITY=-` → exit code `0`, `arm64` + `x86_64`, `OmniFlow.entitlements` содержит только `com.apple.security.device.audio-input`.
5. `git diff --check` → exit code `0`, пустой вывод.

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `make typecheck` | exit `0`, вывод без `warning:` / `error:` (`-warnings-as-errors`) | спека 33 §3.1 |
| 2 | `make test` | exit `0`, последняя строка `OmniFlowTests passed`; 22 сьюта (`GigaAMLiveTranscriptionTests` `[new]` — 8 тестов, `AppSettingsDefaultsTests` — 3 теста, `GigaAMTests` — 18 тестов) | спека 32 §1.1, §12, §12c |
| 3 | `make check` | exit `0` (`typecheck` + `test` + `validate`) | спека 33 §3.1 |
| 4 | `make ARCH=universal CODESIGN_IDENTITY=-` | exit `0`; `lipo -archs "build/OmniFlow Dev.app/Contents/MacOS/OmniFlow Dev"` → `x86_64 arm64`; `plutil -p OmniFlow.entitlements` — один ключ `com.apple.security.device.audio-input` | спека 33 §2.1, §4 |
| 5 | `git diff --check` | exit `0`, пустой вывод | `AGENTS.md` |

> [!NOTE]
> Изменения в `AudioRecorder` (`setPCM16SampleRate(_:)`, прямой 16 кГц путь без
> второго `AVAudioConverter`, проверка `converter.outputFormat == target` в
> `LockedConverterCache.get(matching:target:)`) и `AppState` не входят в
> `TEST_PRODUCTION_SOURCES` (зависят от `AVCaptureSession` / AppKit); их
> типобезопасность проверяется `make typecheck` и `make ARCH=universal CODESIGN_IDENTITY=-`,
> а живой захват микрофона и отображение в `RecordingOverlay` — ручным прогоном ниже.

> [!IMPORTANT]
> Договор покрывает сборку и детерминированные тесты. По `AGENTS.md` изменения,
> затрагивающие микрофон (`AudioRecorder`), `RecordingOverlay` и подписанное
> приложение, требуют отдельного ручного теста до merge:
> 1. `onDevice + none` (без сети): диктовка 5–10 с и > 35 с — слова появляются в
>    `RecordingOverlay` во время речи, плавно удерживаются во время короткой
>    `.transcribing`, финал вставляется из WAV; 0 байт по сети.
> 2. Отмена по `Esc` во время диктовки — превью немедленно останавливается,
>    текст оверлея очищается.
> 3. Выключение тумблера «Live preview while recording» в Settings → AI Provider
>    (в том числе во время записи) — превью отключается, диктовка продолжает
>    работать по WAV; переключение на Gemini Live / OpenAI Realtime продолжает
>    стримить 24 кГц без искажений.
> 4. Гибридный режим (`onDevice + gemini/openAICompatible`) — превью локальное,
>    в выбранный LLM уходит только финальный транскрипт.
> Сборка с `CODESIGN_IDENTITY=-` — только проверка компиляции, её не устанавливают
> в `/Applications`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-2.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |
| `docs/adr/0013-on-device-gigaam-live-preview.md` | `docs/adr/` | `[new]` |
| `RealtimeTranscriptBackend.preferredInputSampleRate`, `RealtimeTranscriptBackend.providesFinalTranscript` | спека 01 §4.4, 10 §2 | `[new]` |
| `AudioRecorder.pcm16SampleRateLock`, `AudioRecorder.pcm16Format16k`, `AudioRecorder.setPCM16SampleRate(_:)`, проверка `converter.outputFormat == target` | спека 01 §3.1, 20 §1.1–3.2 | `[new]` |
| `Sources/GigaAMLiveTranscriptionService.swift`: `GigaAMLiveTranscriptionService`, `SampleTranscriber`, `TimingConfiguration` | спека 01 §4.8, 10 §8.8 | `[new]` |
| `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` | спека 01 §4.8, 10 §8.7 | `[new]` |
| `AppSettingsDefaults.onDeviceLivePreviewEnabled = true`, `AppState.onDeviceLivePreviewEnabled` (`on_device_live_preview_enabled`) | спека 00 §2.2–2.3, 01 §2.1–2.2, 30 §6.4 | `[new]` |
| `Tests/GigaAMLiveTranscriptionTests.swift`: `enum GigaAMLiveTranscriptionTests` (8 тестов) | спека 32 §12c | `[new]` |
