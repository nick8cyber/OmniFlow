# OMF-4 · Договор приёмки (§31) — Устранение ложного первого слова в live-превью на старте записи (щелчок клавиши, сигнал Tink и фоновый шум) `[new]`

Задача: OMF-4 «Устранение ложного первого слова в live-превью на старте записи (щелчок клавиши, сигнал Tink и фоновый шум)» (по итогам утреннего живого теста владельца и архитектурного разбора `main @ f673d315`). Решение —
[ADR-0013](../../adr/0013-on-device-gigaam-live-preview.md); спеки —
`docs/spec/00-architecture.md`, `docs/spec/01-contracts.md`,
`docs/spec/10-transcription.md`, `docs/spec/32-tests.md`.

## Договор приёмки (§31)

1. `make typecheck` → exit code `0`, 0 предупреждений/ошибок (`-warnings-as-errors`).
2. `make test` → exit code `0`, `OmniFlowTests passed` в stdout; сьют `GigaAMLiveTranscriptionTests` (**12 тестов**, включая новые регрессионные `testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` `[new]` и `testElevatedRoomNoiseSettlesAfterSpeechPause` `[new]`) детерминированно проходит офлайн без 483 МБ весов. Оба новых теста используют ускоренные `pollInterval: 0.005`, `minCooldownSeconds: 0.005`, `maxCooldownSeconds: 0.02` при дефолтных `minInitialSamples`, `minStepSamples`, `silenceRMSThreshold` и **не** обращаются к новому полю `minSpeechOnsetFrames` (проверка `TimingConfiguration.default.minSpeechOnsetFrames == 8` выполняется в тесте № 1 `testBackendContractsAndDefaults`), чтобы при переносе этих двух тестов на базовый коммит `f673d315` сьют компилировался и оба теста падали именно на проверке числа вызовов `sampleTranscriber` (честный TDD Fail-First):
   - тест № 11 (`testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` `[new]`): стартовый клик/`Tink` (`60 мс` = 3 фрейма) и одиночный стук (`100 мс` = 5 фреймов) амплитудой `>= 0.1` RMS (`Int16(8_000)` ≈ `0.244`), разделённые `>= 1.5 с` (`>= 24_000` сэмплов) комнатного шума `≈ 0.004` RMS (`Int16(130)`), дают **0** вызовов `sampleTranscriber`; последующая реальная речь `>= 0.1` RMS (`Int16(8_000)`) длительностью `>= 12` фреймов (`>= 240 мс`) запускает инференс с сохранением начальных сэмплов (без обрезания первого согласного звука);
   - тест № 12 (`testElevatedRoomNoiseSettlesAfterSpeechPause` `[new]`): на стационарном комнатном шуме `≈ 0.012` RMS (`Int16(393)` — выше и старого `0.002`, и нового статического `0.008`, что проверяет именно адаптивную полку `3× p15`, `effectiveThreshold = max(silenceRMSThreshold, min(min(p15All, p15Recent), 0.020) * 3.0)`) сервис удерживает **0** вызовов `sampleTranscriber`, декодирует последующую реальную речь `>= 0.1` RMS (`Int16(8_000)`), а за **6 шагов паузы** с шумом `0.012` RMS выполняет ровно **1** завершающий прогон (`settledAfterSpeech = true`) и **0** лишних вызовов.
3. `make check` → exit code `0` (`typecheck` + `test` + `validate`).
4. `make ARCH=universal CODESIGN_IDENTITY=-` → exit code `0`, `arm64` + `x86_64`, `OmniFlow.entitlements` содержит только `com.apple.security.device.audio-input`.
5. `git diff --check` → exit code `0`, пустой вывод.

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `make typecheck` | exit `0`, вывод без `warning:` / `error:` (`-warnings-as-errors`) | спека 33 §3.1 |
| 2 | `make test` | exit `0`, последняя строка `OmniFlowTests passed`; 22 сьюта / 24 файла (`GigaAMLiveTranscriptionTests` — **12 тестов**, включая № 11 `testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` `[new]` и № 12 `testElevatedRoomNoiseSettlesAfterSpeechPause` `[new]`, оба падают на `f673d315` по TDD Fail-First) | спека 32 §1.1, §12c |
| 3 | `make check` | exit `0` (`typecheck` + `test` + `validate`) | спека 33 §3.1 |
| 4 | `make ARCH=universal CODESIGN_IDENTITY=-` | exit `0`; `lipo -archs "build/OmniFlow Dev.app/Contents/MacOS/OmniFlow Dev"` → `x86_64 arm64`; `plutil -p OmniFlow.entitlements` — один ключ `com.apple.security.device.audio-input` | спека 33 §2.1, §4 |
| 5 | `git diff --check` | exit `0`, пустой вывод | `AGENTS.md` |

> [!NOTE]
> Изменения локализованы в `Sources/GigaAMLiveTranscriptionService.swift` и
> `Tests/GigaAMLiveTranscriptionTests.swift` (оба входят в `make test` и
> детерминированно проверяются офлайн без 483 МБ весов через инъекцию
> `SampleTranscriber`). Поведение с реальным микрофоном, системным сигналом
> `Tink` и живой моделью CoreML `GigaAM-v4` дополнительно подтверждается ручным
> прогоном ниже.

> [!IMPORTANT]
> Договор покрывает сборку и детерминированные тесты. По `AGENTS.md` изменения,
> затрагивающие захват с микрофона и живое превью во время записи в подписанном
> приложении, требуют ручного прогона до merge:
> 1. Запустить диктовку в режиме `On-Device (GigaAM-v4)` (`onDevice + none`) и
>    выдержать **1.5 с** тишины после стартового сигнала `Tink` и механического
>    щелчка клавиши хоткея при обычном комнатном шуме → **0 ложных слов**
>    (отсутствуют галлюцинации вроде `"Okay."` / `"Да."`) в `RecordingOverlay`.
> 2. Сразу после паузы произнести короткую реальную фразу → чистый вывод в
>    `RecordingOverlay` и в финальном тексте без обрезания первого согласного
>    звука; 0 байт по сети.
> 3. Произнести тихую речь на обычном расстоянии от микрофона → live-превью в
>    `RecordingOverlay` стартует не позже ~1 с и корректно обновляется.
> 4. Повторить диктовку при повышенном постоянном фоне вентилятора или
>    кондиционера → **0 ложных слов** на старте, корректное превью во время речи
>    и ровно **1** завершающее обновление после паузы (без повторных холостых
>    прогонов в паузе).
> Сборка с `CODESIGN_IDENTITY=-` — только проверка компиляции, её не устанавливают
> в `/Applications`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-4.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |
| `TimingConfiguration.minSpeechOnsetFrames` (с обратной совместимостью `init(..., minSpeechOnsetFrames: Int? = nil)`) | спеки 00 §2.1, 01 §4.8, 10 §8.8; ADR-0013 | `[new]` |
| Константы детектора `GigaAMLiveTranscriptionService`: `speechFrameSamples = 320`, `onsetLookbackFrames = 75`, `maxEstimatedNoiseFloorRMS = 0.020`, `noiseFloorMultiplier = 3.0` | спеки 00 §2.1, 10 §8.8; ADR-0013 | `[new]` |
| `GigaAMLiveTranscriptionService.frameRMSValues(of:)` (private static) | спека 10 §8.8; ADR-0013 | `[new]` |
| `GigaAMLiveTranscriptionService.hasSpeechActivity(in:tailCount:hasSeenSpeech:)` (private) | спека 10 §8.8; ADR-0013 | `[new]` |
| `GigaAMLiveTranscriptionTests.testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` (тест № 11) | спека 32 §12c | `[new]` |
| `GigaAMLiveTranscriptionTests.testElevatedRoomNoiseSettlesAfterSpeechPause` (тест № 12) | спека 32 §12c | `[new]` |
