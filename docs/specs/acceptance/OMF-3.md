# OMF-3 · Договор приёмки (§31) — Устранение дублирования слов при >30 с rollover live-превью и фоновый прогрев CoreML/ANE на старте `[new]`

Задача: OMF-3 «Устранение дублирования слов при >30 с rollover live-превью и фоновый прогрев CoreML/ANE на старте» (по итогам `design_check` `main @ 2c5b8fe`). Решение —
[ADR-0013](../../adr/0013-on-device-gigaam-live-preview.md); спеки —
`docs/spec/00-architecture.md`, `docs/spec/10-transcription.md`, `docs/spec/22-storage.md`, `docs/spec/32-tests.md`.

## Договор приёмки (§31)

1. `make typecheck` → exit code `0`, 0 предупреждений/ошибок (`-warnings-as-errors`).
2. `make test` → exit code `0`, `OmniFlowTests passed` в stdout; сьют `GigaAMLiveTranscriptionTests` (**10 тестов**, включая новые регрессионные `testSilentRolloverDropsEntireSettledWindowWithoutDuplication` `[new]` и `testActiveRolloverWithEmptyPrefixClearsStaleInterim` `[new]`) детерминированно проходит без сети и без 483 МБ весов (и оба новых теста падают на базовом коммите `2c5b8fe` по TDD Fail-First), проверяя:
   - полный сброс учтённого settled-окна (`consumePrefixFromActiveWindow(state.samples.count)`) на тихом rollover `> 480_000` сэмплов с одним `accumulator.endSegment()` (при `settledAfterSpeech == true`) и 0 вызовами CoreML (включая чистую тишину `!hasSeenSpeech` > 30 с), без повторного декодирования старого речевого хвоста и без дублирования слов при новой речи;
   - безусловный вызов `accumulator.feedFinal(prefixText)` перед `accumulator.endSegment()` при активном rollover `> 480_000` сэмплов с пустым `prefixText`, очищающий устаревший `currentSegment` вместо его коммита.
3. `make check` → exit code `0` (`typecheck` + `test` + `validate`).
4. `make ARCH=universal CODESIGN_IDENTITY=-` → exit code `0`, `arm64` + `x86_64`, `OmniFlow.entitlements` содержит только `com.apple.security.device.audio-input`.
5. `git diff --check` → exit code `0`, пустой вывод.

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `make typecheck` | exit `0`, вывод без `warning:` / `error:` (`-warnings-as-errors`) | спека 33 §3.1 |
| 2 | `make test` | exit `0`, последняя строка `OmniFlowTests passed`; 22 сьюта / 24 файла (`GigaAMLiveTranscriptionTests` — **10 тестов**, включая № 9 `testSilentRolloverDropsEntireSettledWindowWithoutDuplication` `[new]` и № 10 `testActiveRolloverWithEmptyPrefixClearsStaleInterim` `[new]`, оба падают на `2c5b8fe` по TDD Fail-First) | спека 32 §1.1, §12c |
| 3 | `make check` | exit `0` (`typecheck` + `test` + `validate`) | спека 33 §3.1 |
| 4 | `make ARCH=universal CODESIGN_IDENTITY=-` | exit `0`; `lipo -archs "build/OmniFlow Dev.app/Contents/MacOS/OmniFlow Dev"` → `x86_64 arm64`; `plutil -p OmniFlow.entitlements` — один ключ `com.apple.security.device.audio-input` | спека 33 §2.1, §4 |
| 5 | `git diff --check` | exit `0`, пустой вывод | `AGENTS.md` |

> [!NOTE]
> Изменения в `Sources/AppState.swift` (нормализация `transcriptionModel` в `AppState.init()`,
> единый хелпер `prewarmLocalModelIfNeeded()` `[new]` в `init()`, `setAIProvider(_:)`,
> `beginRecording()`, последовательный `unload() → prewarmIfNeeded` в `gigaAMComputeMode.didSet`)
> и фоновый прогрев после `.ready` в `Sources/GigaAMModelManager.swift` не покрываются
> живой загрузкой CoreML/ANE в `make test` (`AppState.swift` зависит от AppKit и не входит в
> `TEST_PRODUCTION_SOURCES`, а тесты работают без 483 МБ весов); их типобезопасность
> проверяется `make typecheck` и `make ARCH=universal CODESIGN_IDENTITY=-`, а живое поведение
> — ручным прогоном ниже.

> [!IMPORTANT]
> Договор покрывает сборку и детерминированные тесты. По `AGENTS.md` изменения,
> затрагивающие живое превью во время записи и прогрев CoreML/ANE в подписанном
> приложении, требуют ручного прогона до merge:
> 1. Диктовка > 35 с с длинной паузой в режиме `On-Device (GigaAM-v4)` (`onDevice + none`):
>    слова до паузы не дублируются в `RecordingOverlay` при возобновлении речи после
>    тихого rollover; 0 байт по сети.
> 2. Запуск приложения с готовыми весами GigaAM-v4 (и отдельно — переключение провайдера на
>    `On-Device`, смена профиля `CPU Exact` ↔ `Neural Engine`, завершение установки весов):
>    прогрев CoreML/ANE проходит в фоне без блокировки UI, и первая диктовка показывает
>    live-превью без холодной задержки прогрева.
> Сборка с `CODESIGN_IDENTITY=-` — только проверка компиляции, её не устанавливают
> в `/Applications`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-3.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |
| `AppState.prewarmLocalModelIfNeeded()` (private) | спека 00 §2.3, §2.7, §4.14; спека 10 §8.7; ADR-0013 | `[new]` |
| `GigaAMLiveTranscriptionTests.testSilentRolloverDropsEntireSettledWindowWithoutDuplication` (тест № 9) | спека 32 §12c | `[new]` |
| `GigaAMLiveTranscriptionTests.testActiveRolloverWithEmptyPrefixClearsStaleInterim` (тест № 10) | спека 32 §12c | `[new]` |
