# OMF-6 · Договор приёмки (§31) — Выпуск релиза v0.7.0 `[new]`

Задача: OMF-6 «Выпуск релиза v0.7.0 (`CHANGELOG.md`, `Info.plist`, `OmniFlow.csproj`)» поверх `main @ 57f277019c8953c237539dfcc6f436cc79707146` (`57f2770`), авторизовано владельцем. Граница изменений релиза — `v0.6.0..HEAD`, включая принятые решения
[ADR-0011](../../adr/0011-local-pasteboard-handoff-isolation.md),
[ADR-0012](../../adr/0012-on-device-gigaam-v4-coreml.md) и
[ADR-0013](../../adr/0013-on-device-gigaam-live-preview.md).

## Объём изменений волны кода

- **Изменяемые файлы — ровно 3:** `CHANGELOG.md`, `Info.plist`, `windows/src/OmniFlow/OmniFlow.csproj`.
- **Явно вне объёма `OMF-6` (не изменяются):** `.github/workflows/dev-release.yml` и `.github/workflows/release.yml` (а также `.github/workflows/check.yml`), код и тесты (`Sources/`, `Tests/`), сборка и права приложения (`Makefile`, `OmniFlow.entitlements`), корневая документация (`README.md`, `AGENTS.md`), прочие документы в `docs/`.
- **Граница ответственности:** волна кода вносит и проверяет только эти 3 файла локально. Публикация в `origin/main` и зелёный `Check` CI, создание и пуш тега `v0.7.0`, прогон `Release` (`build-and-release` + `release-windows`), локальная нотаризация и штамповка `OmniFlow.dmg` и `OmniFlow.app` по `docs/runbooks/local-build-install.md`, перезаливка `OmniFlow.dmg` (`--clobber`) и TCC-безопасное обновление `/Applications/OmniFlow.app` до `0.7.0` выполняются координатором на пост-релизном этапе.

> [!NOTE] Почему workflows не входят в `OMF-6` (Вариант 1)
> Изменения файлов `.github/workflows/dev-release.yml` и `.github/workflows/release.yml` явно исключены из объёма `OMF-6`: OAuth App без `workflow` scope отклоняет публикацию коммитов с правками в `.github/workflows/*`. Починка `Dev Release` выносится за рамки `OMF-6`.

## Факты и базовые значения, сверенные по репозиторию (`main @ 57f2770`)

Источники истины: `CHANGELOG.md`, `Info.plist`, `windows/src/OmniFlow/OmniFlow.csproj`, `.github/scripts/changelog-section.sh`, `.agents/skills/omniflow-release/scripts/omniflow-release-check.sh`, `docs/runbooks/local-build-install.md`.

- **`CHANGELOG.md`:** верхняя секция — `## [0.6.0] - 2026-11-28`, русскоязычный пользовательский стиль без сырых SHA и внутренних идентификаторов задач.
- **`Info.plist`:** `CFBundleVersion` = `0.6.0`, `CFBundleShortVersionString` = `0.6.0` (`CFBundleIdentifier` = `com.nick8cyber.omniflow`, `LSMinimumSystemVersion` = `13.0`).
- **`windows/src/OmniFlow/OmniFlow.csproj`:** `<Version>0.6.0</Version>`.
- **`.github/workflows/dev-release.yml` и `.github/workflows/release.yml`:** не изменяются и остаются вне объёма `OMF-6`.
- **Тег `v0.7.0`:** отсутствует локально и в `origin` (предусловие `omniflow-release-check.sh`).

## Требуемые правки (волна кода — ровно 3 файла)

### 1. `CHANGELOG.md`

Добавить сверху (непосредственно над `## [0.6.0] - 2026-11-28`) секцию `## [0.7.0] - 2026-12-05` на русском языке в пользовательском стиле `0.6.0` (без сырых commit SHA и без внутренних номеров задач `OMF-*`) с тремя разделами, покрывающими все пользовательские изменения `v0.6.0..HEAD`:

- **`### Added`:**
  - Встроенный офлайн-провайдер **On-Device (`GigaAM-v4`) CoreML** для macOS 15+ (скачивание и проверка весов из настроек, выбор профиля вычислений, опциональный `LLM Backend`, ADR-0012).
  - Локальное живое превью диктовки 16 кГц в карточке оверлея во время записи (`Live preview while recording`, ADR-0013).
- **`### Improved`:**
  - Фоновый прогрев CoreML/ANE на старте приложения, при смене профиля вычислений и после скачивания весов.
  - Изоляция буфера обмена диктовки на текущем Mac без утечки в Universal Clipboard / Handoff (`.currentHostOnly`, ADR-0011).
- **`### Fixed`:**
  - Покадровый адаптивный фильтр начала речи в live-превью против ложного срабатывания от клика клавиши хоткея, стартового звука `Tink` и фонового шума комнаты.
  - Устранение дублирования хвоста фразы при >30 с rollover в длинной диктовке.
  - Исправления Edit Mode, `Paste Again` и проверки составных модификаторов хоткеев, а также корректная обработка конца WAV-файла в `AVAudioFile` на macOS 26.

### 2. `Info.plist`

- Обновить `CFBundleVersion`: `0.6.0` → `0.7.0`.
- Обновить `CFBundleShortVersionString`: `0.6.0` → `0.7.0`.
- Прочие ключи `Info.plist` не менять.

### 3. `windows/src/OmniFlow/OmniFlow.csproj`

- Обновить `<Version>`: `0.6.0` → `0.7.0`.
- Прочие свойства и ссылки `.csproj` не менять.

## Договор приёмки (§31)

1. `.github/scripts/changelog-section.sh 0.7.0` → exit code `0`, выводит секцию `## [0.7.0] - 2026-12-05` с разделами `### Added`, `### Improved`, `### Fixed` без сырых SHA и номеров `OMF-*`.
2. `.agents/skills/omniflow-release/scripts/omniflow-release-check.sh 0.7.0` → exit code `0`, выводит `Release checks passed for v0.7.0`.
3. `make check` → exit code `0` (`typecheck` + `test` + `validate`, включая `plutil -lint Info.plist OmniFlow.entitlements`, `bash -n` для всех shell-скриптов и YAML-парсинг всех `.github/workflows/*.yml`).
4. `git diff --check` → exit code `0`, пустой вывод; в волне кода изменены ровно 3 файла (`CHANGELOG.md`, `Info.plist`, `windows/src/OmniFlow/OmniFlow.csproj`), файлы `.github/workflows/dev-release.yml` и `.github/workflows/release.yml` не изменены.

## Как проверять

| # | Команда | Ожидание | Где описано |
|---|---|---|---|
| 1 | `.github/scripts/changelog-section.sh 0.7.0` | exit `0`, в stdout секция `## [0.7.0] - 2026-12-05` до следующей секции `## [0.6.0]` | `.agents/skills/omniflow-release/SKILL.md` |
| 2 | `.agents/skills/omniflow-release/scripts/omniflow-release-check.sh 0.7.0` | exit `0`, строка `Release checks passed for v0.7.0` | `.agents/skills/omniflow-release/SKILL.md` |
| 3 | `make check` | exit `0` (`typecheck` + `test` с `OmniFlowTests passed` + `validate`: `plutil -lint Info.plist OmniFlow.entitlements`, `bash -n`, YAML-парсинг `.github/workflows/*.yml`) | `docs/spec/33-build.md`, `Makefile` |
| 4 | `git diff --check` и `git diff --name-only <base>..HEAD` | exit `0`, пустой вывод `git diff --check`; ровно 3 файла волны кода (`CHANGELOG.md`, `Info.plist`, `windows/src/OmniFlow/OmniFlow.csproj`), версии `0.7.0` в `Info.plist` и `OmniFlow.csproj`, без изменений `.github/workflows/*` | `AGENTS.md`, этот договор |

## Пост-релизные шаги координатора (вне волны кода)

> [!IMPORTANT]
> Следующие шаги выполняются координатором **после** публикации изменений волны кода в `origin/main` и не входят в локальный коммит волны кода:
> 1. **Публикация в `origin/main` и CI `Check`:** запушить изменения в `origin/main` и дождаться завершения workflow `Check` со статусом `completed / success`.
> 2. **Тег `v0.7.0` и прогон `Release`:** создать и запушить тег `v0.7.0`, дождаться `completed / success` workflow `Release` (`build-and-release` + `release-windows`), проверить публикацию `OmniFlow.dmg` и `OmniFlow.exe` и совпадение тела релиза с секцией `CHANGELOG.md`.
> 3. **Локальная нотаризация и штамповка `OmniFlow.dmg` и `OmniFlow.app`:** скачать `OmniFlow.dmg` из релиза `v0.7.0`, выполнить локальную нотаризацию и штамповку `OmniFlow.dmg` и `OmniFlow.app` по `docs/runbooks/local-build-install.md`, проверить `xcrun stapler validate` и перезалить `OmniFlow.dmg` в релиз `v0.7.0` (`--clobber`).
> 4. **TCC-безопасное обновление `/Applications/OmniFlow.app` до `0.7.0`:** по `docs/runbooks/local-build-install.md` (только при завершённом OmniFlow) обновить `/Applications/OmniFlow.app` до `0.7.0`, сверить `codesign -dr -` с предыдущей установкой, проверить `codesign --verify --deep --strict`, `xcrun stapler validate`, `spctl` и запустить приложение.

## Новые сущности / New Entities

| Сущность | Где | Статус |
|---|---|---|
| `docs/specs/acceptance/OMF-6.md` (этот файл) | `docs/specs/acceptance/` | `[new]` |

Новых Swift/C#-сущностей, тестов, ключей настроек или артефактов сборки в OMF-6 нет.
