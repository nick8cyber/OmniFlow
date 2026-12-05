# OMF-5 · Договор приёмки (§31) — Актуализация README.md и AGENTS.md под ADR-0012 / ADR-0013 `[new]`

Задача: OMF-5 «Актуализация `README.md` и `AGENTS.md` под ADR-0012 / ADR-0013 и чистка старых веток» поверх `main @ a5025053c92f0fd0f0f350466d54896cf49046df` (`a502505`). Основание — принятые и реализованные решения
[ADR-0012](../../adr/0012-on-device-gigaam-v4-coreml.md) (on-device `GigaAM-v4` E2E RNN-T через CoreML) и
[ADR-0013](../../adr/0013-on-device-gigaam-live-preview.md) (локальное 16 kHz live-превью в `RecordingOverlay`).

## Объём изменений волны кода

- **Изменяемые файлы — ровно 2:** `README.md` и `AGENTS.md`.
- **Не изменяются:** код (`Sources/`, `Tests/`), сборка и метаданные (`Makefile`, `Info.plist`, `OmniFlow.entitlements`, `CHANGELOG.md`), Windows-клиент (`windows/`), прочие документы в `docs/`.
- **Сборка и установка:** пересборка и переустановка `/Applications/OmniFlow.app` не требуются.

## Факты и UI-строки, сверенные по коду (`main @ a502505`)

Источники истины: `Sources/GigaAMModelCatalog.swift`, `Sources/AIProvider.swift`, `Sources/Settings/SettingsShared.swift`, `Sources/GigaAMModelManager.swift`, `Info.plist`, `Makefile`.

- **Требование к ОС:** встроенная CoreML 8 (`specificationVersion = 9`) модель `GigaAM-v4` требует **macOS 15+** (`GigaAMModelCatalog.minimumMacOSMajorVersion = 15`, **не** macOS 14+); само приложение сохраняет поддержку **macOS 13+** (`Info.plist` `LSMinimumSystemVersion = 13.0`, `Makefile` `-target *-apple-macosx13.0`) для облачных провайдеров.
- **Провайдеры (`AIProvider.title`):** `On-Device (GigaAM-v4)`, `Google Gemini`, `Groq / OpenAI-compatible`.
- **Установка модели (`GigaAMModelCardContent`, `GigaAMModelManager`, `GigaAMModelCatalog`):** карточка `On-Device Model` с заголовком `GigaAM-v4 (~483 MB)`, кнопка `Download`; скачивание **11 артефактов** (`483_142_745` байт) с проверкой размера и SHA-256 и локальной компиляцией CoreML в `~/Library/Application Support/OmniFlow/Models/gigaam-v4-e2e-rnnt`.
- **Живое превью 16 kHz (`OnDeviceProviderFields`):** переключатель `Live preview while recording`.
- **Профили `Performance` (`GigaAMComputeMode.title`):** `CPU (exact)` и `Neural Engine (faster)`.
- **Опциональный `LLM Backend` (`OnDeviceLLMBackend.title`):** `None (100% on-device)`, `Google Gemini`, `Groq / OpenAI-compatible`.

## Требуемые правки документации

### 1. `README.md` (английский язык, в едином стиле файла; 5 секций)

1. **`## Quick Start` (п. 2):** указать оба пути настройки — облачный API-ключ (бесплатный ключ Gemini из Google AI Studio или ключ Groq) **или** выбор `On-Device (GigaAM-v4)` в `Settings → AI Provider` и скачивание встроенной модели `GigaAM-v4` (~483 MB, macOS 15+) для полностью автономной диктовки без API-ключей.
2. **`## Features`:**
   - в пункте **Explicit provider choice:** перечислить все три режима: **On-Device (GigaAM-v4)**, **Google Gemini**, **Groq / OpenAI-compatible**;
   - добавить пункт **On-device CoreML dictation (GigaAM-v4):** офлайн-диктовка на macOS 15+ со встроенной пунктуацией и капитализацией, живым потоковым превью 16 kHz в карточке оверлея во время речи (`Live preview while recording`), выбором профиля `CPU (exact)` или `Neural Engine (faster)` и опциональным подключением `LLM Backend` для очистки, перевода и Edit Mode.
3. **`## Design Decisions`:** упомянуть `ADR-0012` / `ADR-0013` (on-device `GigaAM-v4` CoreML и локальное live-превью) в ряду ключевых архитектурных решений, сохранив действующие ссылки на `docs/adr/`, `docs/adr/decision-tree.md` и `docs/spec/`.
4. **`## Privacy`:** дополнить, что в режиме **On-Device (GigaAM-v4)** при `LLM Backend` = `None (100% on-device)` аудио и текст не покидают Mac (нулевой сетевой трафик после скачивания модели).
5. **`## Using a Local Model`:** разделить на два чётких сценария с сохранением существующего блока `<details>` про таймауты (`defaults write com.nick8cyber.omniflow ...` и `defaults delete com.nick8cyber.omniflow ...`):
   - **Built-in On-Device Dictation (`GigaAM-v4` CoreML, macOS 15+):** выбор `On-Device (GigaAM-v4)` в `Settings → AI Provider`, кнопка `Download` (~483 MB, 11 артефактов с проверкой размера и SHA-256 и локальной компиляцией CoreML в `~/Library/Application Support/OmniFlow/Models/gigaam-v4-e2e-rnnt`), переключатель `Live preview while recording`, профили `CPU (exact)` и `Neural Engine (faster)`, опциональный `LLM Backend` (`None (100% on-device)`, `Google Gemini`, `Groq / OpenAI-compatible`).
   - **Self-Hosted OpenAI-Compatible Servers (`Ollama`, `LM Studio`, etc.):** существующий текст и существующий блок `<details>` с таймаутами.

### 2. `AGENTS.md` (только `## Repository map`)

Вводный абзац и разделы `Working rules`, `Verification`, `Privacy and security`, `Definition of done`, `Code review rules` сохраняются **без изменений**. В `## Repository map`:

- обновить строку облачной транскрипции: `Sources/TranscriptionService.swift`, `Sources/GeminiTranscription.swift`, `Sources/GeminiLiveTranscriptionService.swift`, `Sources/RealtimeTranscriptionService.swift`, and `Sources/RealtimeTranscriptBackend.swift`: cloud batch and live transcription providers.
- добавить строку on-device-конвейера: `Sources/GigaAMModelCatalog.swift`, `Sources/GigaAMModelManager.swift`, `Sources/GigaAMMelExtractor.swift`, `Sources/GigaAMTokenizer.swift`, `Sources/GigaAMTranscriber.swift`, and `Sources/GigaAMLiveTranscriptionService.swift`: on-device `GigaAM-v4` CoreML model installation, inference, and 16 kHz live overlay preview.
- заменить несуществующий `Sources/SettingsView.swift` на `Sources/Settings/`, `Sources/SetupView.swift`, `Sources/RecordingOverlay.swift`, and other SwiftUI/AppKit files: user interface.

## Договор приёмки (§31)

1. `make check` → exit code `0` (`typecheck` + `test` + `validate`).
2. `git diff --check` → exit code `0`, пустой вывод.
3. Все локальные markdown-ссылки и упомянутые пути репозитория в `README.md` и `AGENTS.md` указывают на реально существующие файлы/каталоги (несуществующий путь `Sources/SettingsView.swift` удалён; в волне кода изменены ровно 2 файла `README.md` и `AGENTS.md`, а в `AGENTS.md` затронут только раздел `## Repository map`).

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `make check` | exit `0` (`typecheck` + `test` + `validate`, последняя строка тестов `OmniFlowTests passed`) | спека 33 §3.1 |
| 2 | `git diff --check` | exit `0`, пустой вывод | `AGENTS.md` |
| 3 | Проверка локальных markdown-ссылок и путей репозитория в `README.md` и `AGENTS.md` (например, через Python-проход по локальным `[...](...)`, `src="..."` и бэктик-путям `Sources/...`, `Tests/...`, `docs/...`, `windows/...`, `Resources/...`, `.github/...`) + `git diff --name-only <base>..HEAD` | все локальные пути существуют на диске; `Sources/SettingsView.swift` отсутствует; в волне кода изменены ровно `README.md` и `AGENTS.md` | этот договор |

> [!NOTE]
> Изменения OMF-5 ограничиваются корневой документацией (`README.md`, `AGENTS.md`)
> и договором приёмки (`docs/specs/acceptance/OMF-5.md`). Код приложения, тесты,
> `Info.plist`, `OmniFlow.entitlements`, `Makefile`, `CHANGELOG.md` и `windows/`
> не меняются, поэтому сборка `.app`, ручной тест TCC/микрофона/оверлея и
> переустановка `/Applications/OmniFlow.app` не требуются.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-5.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |

Новых сущностей кода, тестов, ключей настроек или артефактов сборки в OMF-5 нет.
