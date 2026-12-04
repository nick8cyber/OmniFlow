# OMF-1 · Договор приёмки (§31) — GigaAM-v4 E2E RNN-T (CoreML) `[new]`

Задача: OMF-1 «Локальная модель GigaAM-v4 E2E RNN-T (CoreML)». Решение —
[ADR-0012](../../adr/0012-on-device-gigaam-v4-coreml.md); спеки —
`docs/spec/00`, `01`, `10`, `11`, `12`, `22`, `30`, `32`, `33`.

## Договор приёмки (§31)

1. `make typecheck` → exit code `0`, 0 предупреждений/ошибок.
2. `make test` → exit code `0`, `OmniFlowTests passed` в stdout; `GigaAMTests` детерминированно (без сети и без 483 МБ весов) проверяет `GigaAMMelExtractor` (`32_000 -> 199`, `480_000 -> 2999`, `<320 -> 0`, `[1, 64, 2999]`, 64 HTK mel, `ln(clamp(1e-9, 1e9))`), silence-valley chunking `> 480_000`, `GigaAMTokenizer` (`1024`, `▁ -> " "`, skip `<unk>`, невалидный размер), жадный цикл `GigaAMTranscriber` на мок-бэкенде (`blankID=1024`, multi-symbol step, кап `10`, нетривиальные `strides`), проверку SHA-256 всех 11 файлов (`483_142_745` B) с отказом при 1-байтовом искажении до `MLModel.compileModel`, маршрутизацию `AIProvider.onDevice`, `OnDeviceLLMBackend`, `TranscriptionService` с пустыми `apiKey`/`baseURL`, `attempts == 1`, `isRetryableTranscriptionError == false`, `AppState.formattedTranscriptionError` и загрузку синтетических PCM16 WAV через `GigaAMMelExtractor.loadSamples(from:)` без ошибки EOF (16 kHz mono `24_000` / `70_000` кадров; 48 kHz stereo `48_000` / `72_000` кадров с ресемплингом в 16 kHz mono) — всего 18 тестов.
3. `make check` → exit code `0`.
4. `make ARCH=universal CODESIGN_IDENTITY=-` → exit code `0`, `arm64` + `x86_64`, `OmniFlow.entitlements` содержит только `com.apple.security.device.audio-input`.
5. `git diff --check` → exit code `0`, пустой вывод.

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `make typecheck` | exit `0`, вывод без `warning:` / `error:` (`-warnings-as-errors`) | спека 33 §3.1 |
| 2 | `make test` | exit `0`, последняя строка `OmniFlowTests passed`; `GigaAMTests` `[new]` — 18 тестов (включая № 15 `isRuntimeSupported(osMajorVersion:)`: `13/14 → false`, `15/26 → true`; № 16 `effectiveLLMProvider` + пустые LLM-URL/ключ при `onDevice + none`; № 17 `testLoadSamples16kMonoPCM16WAV` и № 18 `testLoadSamplesResamples48kStereoPCM16WAV` — `GigaAMMelExtractor.loadSamples(from:)` на синтетических PCM16 WAV без ошибки EOF `[new]`) | спека 32 §1.1, §12b |
| 3 | `make check` | exit `0` (`typecheck` + `test` + `validate`) | спека 33 §3.1 |
| 4 | `make ARCH=universal CODESIGN_IDENTITY=-` | exit `0`; `lipo -archs "build/OmniFlow Dev.app/Contents/MacOS/OmniFlow Dev"` → `x86_64 arm64`; `plutil -p OmniFlow.entitlements` — один ключ `com.apple.security.device.audio-input` | спека 33 §2.1, §4 |
| 5 | `git diff --check` | exit `0`, пустой вывод | `AGENTS.md` |

> [!NOTE]
> Пункт 2 о `AppState.formattedTranscriptionError` проверяется без AppKit:
> `AppState.swift` не входит в `TEST_PRODUCTION_SOURCES`, поэтому `GigaAMTests`
> закрепляет его контракт через `TranscriptionError.isLocalModelError` `[new]` и
> инвариант текстов локальных ошибок (спека 32 §12b, тест 14; спека 00 §2.10).

> [!IMPORTANT]
> Договор покрывает сборку и детерминированные тесты. По `AGENTS.md` изменения,
> затрагивающие микрофон, подписанное приложение и скачивание весов, требуют
> отдельного ручного теста до merge: установка модели, диктовка в режиме
> `onDevice` без сети, отмена по `Esc`, гибрид с LLM-бэкендом;
> `onDevice + none`: Edit Mode (automatic и manual) отклоняется до записи с
> подсказкой; Context → Test недоступен/не шлёт запросов `[new]`; на macOS < 15
> (если есть стенд) плитка On-Device неактивна с «Requires macOS 15 or later» `[new]`.
> Сборка с
> `CODESIGN_IDENTITY=-` — только проверка компиляции, её не устанавливают в
> `/Applications`.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-1.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |
| `enum GigaAMTests` (`Tests/GigaAMTests.swift`) | спека 32 §12b | `[new]` |
| `GigaAMMelExtractor`, `GigaAMTokenizer`, `GigaAMTranscriber`, `GigaAMModelManager`, `GigaAMModelCatalog` | спека 01 §4.8 | `[new]` |
| `AIProvider.onDevice`, `OnDeviceLLMBackend` | спека 01 §2.1 | `[new]` |
| `AIProvider.effectiveLLMProvider(onDeviceLLMBackend:)`, `AIProvider.resolveLLMBaseURL` / `resolveLLMAPIKey` (`provider: AIProvider?`) | спека 01 §2.1; 32 §12b, тест 16 | `[new]` |
| `GigaAMModelCatalog.minimumMacOSMajorVersion`, `isRuntimeSupported(osMajorVersion:)`, `isRuntimeSupported` | спека 01 §4.8; 32 §12b, тест 15 | `[new]` |
| Ручная проверка `onDevice + none` (Edit Mode до записи, Context → Test) и macOS < 15 | блок `IMPORTANT` | `[new]` |
| `TranscriptionError.localModelNotInstalled` / `.localModelInvalid(String)` / `.localInferenceFailed(String)`, `isLocalModelError` | спека 01 §4.1 | `[new]` |
