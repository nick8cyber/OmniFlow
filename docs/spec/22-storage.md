# Спецификация 22 — Хранилища: настройки, история пайплайна (Core Data), экспорт кейса, flag-файл записи

Референс: `Sources/KeychainStorage.swift` (тип `AppSettingsStorage`), `Sources/PipelineHistoryStore.swift`, `Sources/PipelineHistoryItem.swift`, `Sources/TestCaseExporter.swift`, `Sources/AppState.swift` (пути аудио, flag-файл, resolved-ключи), `Sources/AppName.swift`, `Sources/GigaAMModelManager.swift` `[new]` (каталог локальной модели, §4a).

Базовая папка данных: `<Application Support>/<AppName>/`, где `AppName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") ?? "OmniFlow"` (см. `00-architecture.md` / `01-contracts.md`). Dev-сборка получает собственную папку за счёт иного `CFBundleName`.

---

## 1. `AppSettingsStorage` (файл `.settings`)

`enum AppSettingsStorage` — namespace статических методов. Хранилище секретов и URL: плоский JSON-словарь `[String: String]`, ключ словаря = «account».

### 1.1 Расположение и права

- Каталог: `<AppSupport>/<AppName>/`, создаётся лениво (`createDirectory(withIntermediateDirectories: true)`, ошибки глушатся).
- Файл: `<AppSupport>/<AppName>/.settings`.
- Запись: `JSONEncoder().encode(dict)` → `data.write(to: url, options: [.atomic])` → `FileManager.setAttributes([.posixPermissions: 0o600])`. Ошибки глушатся (`try?`).
- Чтение: файла нет / битый JSON → `[:]` (самовосстановление).

### 1.2 Публичный API

```swift
static func load(account: String) -> String?   // миграция → чтение словаря → dict[account]
static func save(_ value: String, account: String)  // dict[account] = value; write
static func delete(account: String)            // dict.removeValue; write
```

Каждый read-modify-write цикл сериализуется общим `NSLock` (API статический и
доступен всему модулю; два конкурентных вызова не должны терять обновление).

### 1.3 Ключи (accounts), пишемые из AppState

| Ключ | Что хранит | Правило записи |
|---|---|---|
| `groq_api_key` | главный API-ключ | пустое значение → `delete` |
| `api_base_url` | главный base URL | пустое ИЛИ равное `defaultAPIBaseURL` (`https://api.groq.com/openai/v1`) → `delete` (дефолт НЕ сохраняется) |
| `transcription_api_url` | переопределение URL транскрипции | пустое (после trim) → `delete`, иначе сохраняется trim-нутым; при чтении из хранилища тоже trim-ится |
| `transcription_api_key` | переопределение ключа транскрипции | пустое → `delete` |

Остальные настройки приложения — в UserDefaults (см. `01-contracts.md`); в `.settings` живут только перечисленные.

### 1.4 Одноразовая миграция с Keychain

- Флаг внутри того же словаря: `keychain_migration_done` (значение `"true"`).
- `load(account:)` перед чтением вызывает `migrateFromKeychainIfNeeded(account:)`:
  1. если в словаре уже есть `keychain_migration_done` — выход;
  2. чтение из Keychain: `kSecClassGenericPassword`, `kSecAttrService = bundleID` (`Bundle.main.bundleIdentifier ?? "com.nick8cyber.omniflow"`), `kSecAttrAccount = account`, `kSecReturnData: true`, `kSecMatchLimit: kSecMatchLimitOne`; `SecItemCopyMatching`; успех — Data → UTF8 строка;
  3. если строка непустая (после тримминга): записать её в `dict[account]`, поставить флаг, затем `SecItemDelete` той же тройки (class/service/account);
  4. иначе — только поставить флаг (миграция считается выполненной и при пустом Keychain).

### 1.5 Resolved-значения транскрипции (AppState)

```swift
private var resolvedTranscriptionBaseURL: String {
    let trimmed = transcriptionAPIURL.trimmed
    return trimmed.isEmpty ? apiBaseURL : trimmed        // fallback на главный URL
}
private var resolvedTranscriptionAPIKey: String {
    let trimmed = transcriptionAPIKey.trimmed
    return trimmed.isEmpty ? apiKey : trimmed            // fallback на главный ключ
}
```

Потребители: `makeTranscriptionService()` и конфигурации realtime-сервисов (`RealtimeTranscriptionService.Configuration`, `GeminiLiveTranscriptionService.Configuration`), а также guard «URL пуст → realtime не стартуем».

---

## 2. `PipelineHistoryStore` — Core Data

### 2.1 Модель (программная, без .xcdatamodeld)

- `NSPersistentContainer(name: "PipelineHistory", managedObjectModel:)`; модель строится в коде.
- Одна entity: **`PipelineHistoryEntry`**, `managedObjectClassName = NSStringFromClass(PipelineHistoryEntry.self)`; класс-обёртка `@objc(PipelineHistoryEntry) final class PipelineHistoryEntry: NSManagedObject` c `@NSManaged`-полями (в рантайме все — опциональные Swift-типы; строжесть задаётся схемой).

Полный список атрибутов (имя, тип `NSAttributeType`, optionality, default):

| # | Атрибут | Тип | Optional | Default |
|---|---|---|---|---|
| 1 | `intent` | string | да | `"dictation"` |
| 2 | `selectedText` | string | да | — |
| 3 | `capturedSelection` | string | да | — |
| 4 | `id` | UUID | **нет** | — |
| 5 | `timestamp` | date | **нет** | — |
| 6 | `rawTranscript` | string | **нет** | — |
| 7 | `postProcessedTranscript` | string | **нет** | — |
| 8 | `postProcessingPrompt` | string | да | — |
| 9 | `systemPrompt` | string | да | — |
| 10 | `contextSummary` | string | **нет** | — |
| 11 | `contextSystemPrompt` | string | да | — |
| 12 | `contextPrompt` | string | да | — |
| 13 | `contextScreenshotDataURL` | string | да | — |
| 14 | `contextScreenshotStatus` | string | **нет** | — |
| 15 | `postProcessingStatus` | string | **нет** | — |
| 16 | `debugStatus` | string | **нет** | — |
| 17 | `customVocabulary` | string | **нет** | — |
| 18 | `audioFileName` | string | да | — |
| 19 | `contextAppName` | string | да | — |
| 20 | `contextBundleIdentifier` | string | да | — |
| 21 | `contextWindowTitle` | string | да | — |

Связей нет; модель содержит только эту entity.

### 2.2 Загрузка стора и восстановление

- SQLite-путь: `<AppSupport>/<AppName>/PipelineHistory.sqlite` (каталог создаётся при init). Если путь получить не удалось — `NSPersistentStoreDescription()` (дефолтный).
- Описание стора: `shouldMigrateStoreAutomatically = true`, `shouldInferMappingModelAutomatically = true`.
- `loadPersistentStores` превращается в синхронный вызов: semaphore + `NSLock`, счётчик оставшихся колбэков = `max(1, descriptions.count)`; возвращается первая ошибка.
- Схема восстановления:
  1. успех → `isStoreLoaded = true`;
  2. провал → печать `"[PipelineHistoryStore] Failed to load persistent store at <path>. Attempting recovery."`; удалить файлы `<base>`, `<base>-wal`, `<base>-shm` (`destroySQLiteStoreFiles`); удалить осиротевшие записи аудио — все `audio/*.wav` в каталоге данных (`removeOrphanedAudioFiles`: строки-владельцы уничтожены вместе со стором, рекордер в этот каталог больше ничего не пишет); снять все `coordinator.persistentStores` (`try? coordinator.remove(store)`); пересоздать description и повторить загрузку;
  3. снова провал → печать `"[PipelineHistoryStore] Failed to recover persistent store. Falling back to in-memory history."`; снова снять stores; description с `type = NSInMemoryStoreType`; третья загрузка определяет `isStoreLoaded` (при неуспехе — false).
- Все операции при `isStoreLoaded == false` — no-op (возврат пустых результатов).

### 2.3 Операции (все — на `container.viewContext` через `performAndWait`)

- `loadAllHistory() -> [PipelineHistoryItem]`: fetch entity `"PipelineHistoryEntry"`, сортировка `NSSortDescriptor(key: "timestamp", ascending: false)`; конвертация `makeHistoryItem` с восстановлением дефолтов: `intent` — rawValue с fallback `.dictation`; `timestamp ?? Date()`; `rawTranscript/postProcessedTranscript/contextSummary ?? ""`; `contextScreenshotStatus ?? "available (image)"`; `postProcessingStatus/debugStatus/customVocabulary ?? ""`.
- `append(_ item:, maxCount:) throws -> [String]`: `insert(item)` затем `trim(to: maxCount)`; возвращает имена вытесненных аудиофайлов.
- `update(_ item:) throws`: fetch по `NSPredicate(format: "id == %@", item.id as CVarArg)`; перезапись полей: intent, selectedText, capturedSelection, rawTranscript, postProcessedTranscript, postProcessingPrompt, systemPrompt, contextSystemPrompt, postProcessingStatus, debugStatus, contextAppName, contextBundleIdentifier, contextWindowTitle (timestamp/скриншот/аудио НЕ трогаются).
- `delete(id: UUID) throws -> String?`: fetch по id → удалить; вернуть `audioFileName` удалённого.
- `clearAll() throws -> [String]`: удалить все (та же сортировка), вернуть все `audioFileName`.
- `trim(to maxCount:) throws -> [String]`: `maxCount <= 0` → эквивалент `clearAll()`; иначе если `entities.count > maxCount` — удалить хвост после первых `maxCount` (сортировка timestamp desc), вернуть их `audioFileName`.
- `saveContext()`: `guard viewContext.hasChanges`; `try viewContext.save()`; при ошибке `rollback()` + throw.

### 2.4 Лимит истории

- `AppState.maxPipelineHistoryCount = 20` (`let`, не настраивается).
- При append в AppState: `pipelineHistoryStore.append(newEntry, maxCount:)`; для каждого вытесненного имени — `Self.deleteAudioFile(name)` (удаление `<AppSupport>/<AppName>/audio/<name>`); затем `pipelineHistory = pipelineHistoryStore.loadAllHistory()`.

### 2.5 Аудиофайлы записей

- Каталог: `<AppSupport>/<AppName>/audio/` (`AppState.audioStorageDirectory()`, создаётся лениво).
- `saveAudioFile(from tempURL:) -> SavedAudioFile?`: имя `UUID().uuidString + ".wav"`, `FileManager.copyItem`; при ошибке — os_log `"failed to persist audio file …"` и nil (тогда транскрипция читает исходный temp-файл, а история остаётся без аудио).
- `deleteAudioFile(_ name:)`: `removeItem`, ошибки глушатся.
- Источник WAV — temp-файл `AudioRecorder` (`stopRecording` completion; см. `20-audio.md`).

### 2.5.1 Последняя упавшая запись (`last_failed_audio_file`) — «Paste Last Recording»

Паритет вин-версии (save-on-failure, c2520d4): неудавшаяся диктовка не теряется.

- `AppState.lastFailedAudioFileName` — `@Published`, UserDefaults ключ
  `"last_failed_audio_file"` (String). Записывается в
  `finishTranscriptionWithError` при непустом `savedAudioFile.fileName`.
- `retryLastRecording()` (меню, см. `30-ui.md` §3): guard `!isRecording && !isTranscribing`;
  файл обязан существовать в `audioStorageDirectory()` (иначе маркер сбрасывается);
  на время ретрая `isTranscribing = true` (меню задизейблено, хоткеи ждут);
  статус `"Retrying last recording..."`.
- Успех: маркер **сбрасывается** (несвежую запись нельзя вставить дважды случайно),
  `lastTranscript = text`, `writeTranscriptToPasteboard` + `pasteAtCursor()`,
  статус `"Pasted at cursor!"`.
- Пустой текст → статус `"Retry produced no text"` (маркер остаётся).
- `CancellationError` → тихий сброс статуса; прочая ошибка → тост `showError`.
- Ретрай идёт через `TranscriptionService.transcribe` — с полной retry-политикой
  (3 попытки, transient-only; см. `10-transcription.md` §3.3).

### 2.6 `PipelineHistoryItem` (DTO, Codable)

Поля (и их дефолты в init): `intent: PipelineHistoryItemIntent = .dictation`, `selectedText: String?`, `capturedSelection: String?`, `id: UUID = UUID()`, `timestamp: Date`, `rawTranscript: String`, `postProcessedTranscript: String`, `postProcessingPrompt: String?`, `systemPrompt: String? = nil`, `contextSummary: String`, `contextSystemPrompt: String? = nil`, `contextPrompt: String? = nil`, `contextScreenshotDataURL: String?`, `contextScreenshotStatus: String`, `postProcessingStatus: String`, `debugStatus: String`, `customVocabulary: String`, `audioFileName: String? = nil`, `contextAppName: String? = nil`, `contextBundleIdentifier: String? = nil`, `contextWindowTitle: String? = nil`.

`enum PipelineHistoryItemIntent: String, Codable { case dictation; case commandAutomatic = "command:automatic"; case commandManual = "command:manual" }`.

---

## 3. `TestCaseExporter` — экспорт отладочного кейса

`struct TestCaseExporter`, статические методы. Назначение: самодостаточный ZIP для багрепорта.

### 3.1 UI-поток (`exportWithSavePanel(item:audioDirURL:)`)

- `@MainActor`. `NSSavePanel`: `allowedContentTypes = [UTType.zip]`; `nameFieldStringValue = "omniflow-case-<timestamp>.zip"`; `title = "Export Test Case"`; `message = "Choose where to save the test case ZIP."`; `panel.begin { response in … }`.
- `<timestamp>` = `isoTimestamp(from: item.timestamp)`: `ISO8601DateFormatter` c опциями `[.withFullDate, .withTime, .withColonSeparatorInTime]`, затем замена `:` на `-` (например `2026-02-24T15-04-05`).
- При `.OK`: работа на `DispatchQueue.global(qos: .userInitiated)`; при ошибке — `NSAlert` `"Export Failed"` с `error.localizedDescription`, `runModal` на main.

### 3.2 Состав ZIP

```
omniflow-case-<timestamp>.zip
├── case.json                     # метаданные, транскрипты, контекст, промпты, настройки
├── screenshot.jpg (или .png)     # декод из contextScreenshotDataURL, если есть
└── <audioFileName>               # копия исходного WAV, если есть
```

### 3.3 `writeZip` — алгоритм

1. Temp-каталог `<tmp>/omniflow-case-<UUID>/`; `defer` — удалить его.
2. Скриншот: `decodeDataURL` (индекс последней запятой, `Data(base64Encoded:, options: .ignoreUnknownCharacters)`); провал → `.screenshotDecodeFailed`. Расширение: `dataURL.hasPrefix("data:image/png") ? "png" : "jpg"`; файл `screenshot.<ext>`, в case.json — путь `"./screenshot.<ext>"`.
3. Аудио: файл `<audioDirURL>/<audioFileName>`; отсутствует → `.missingAudioFile(audioFileName)` (фатально для экспорта). Копия в temp под тем же именем, путь `"./<audioFileName>"`.
4. case.json (JSONSerialization, `[.prettyPrinted, .sortedKeys]`):

```json
{
  "id": "case-<timestamp>",
  "exported_at": "<ISO8601 от текущего Date>",
  "intent": "<item.intent.rawValue>",
  "run_uuid": "<item.id.uuidString>",
  "run_timestamp": "<ISO8601 от item.timestamp>",
  "metadata": {
    "app_name": "<contextAppName ?? \"\">",
    "bundle_identifier": "<contextBundleIdentifier ?? \"\">",
    "window_title": "<contextWindowTitle ?? \"\">",
    "selected_text": "<capturedSelection ?? selectedText ?? \"\">"
  },
  "pipeline": {
    "raw_transcript": "...",
    "post_processed_transcript": "...",
    "context_summary": "...",
    "context_prompt": "<… ?? \"\">",
    "post_processing_prompt": "<… ?? \"\">",
    "post_processing_status": "...",
    "screenshot_status": "<contextScreenshotStatus>",
    "screenshot_path": "./screenshot.jpg",   // только если есть
    "audio_path": "./<UUID>.wav"             // только если есть
  },
  "settings": {
    "custom_vocabulary": "...",
    "system_prompt": "<… ?? \"\">",
    "context_system_prompt": "<… ?? \"\">"
  }
}
```

5. Архивация: подкаталог `__archive-work` внутри temp; `destinationTemp = __archive-work/<UUID>.zip`; список файлов temp (без `__archive-work`); `Process`:
   - `executableURL = /usr/bin/zip`, `arguments = ["-r", destinationTemp.path] + archiveContents`, `currentDirectoryURL = tempDir`;
   - `run()` + `waitUntilExit()`; `terminationStatus != 0` → `.zipFailed(Int32)`;
   - публикация: если назначение существует — `replaceItemAt(destination, withItemAt: destinationTemp)`, иначе `moveItem`.

### 3.4 Ошибки (`ExportError`, LocalizedError)

| Кейс | Текст |
|---|---|
| `.tempDirectoryCreationFailed(underlying?)` | `Could not create temporary export directory: <msg>` / без underlying: `Could not create temporary export directory` |
| `.zipFailed(code)` | `zip exited with code <code>` |
| `.screenshotDecodeFailed` | `Could not decode screenshot data URL` |
| `.missingAudioFile(name)` | `Missing audio file for export: <name>` |

---

## 4. Flag-файл `is-recording`

### 4.1 Путь и содержимое

- Путь: `<AppSupport>/<AppName>/is-recording` (`AppState.recordingStateFlagURL()`; имя берётся из `CFBundleName`, fallback `"OmniFlow"`).
- Содержимое: строка `String(Date().timeIntervalSince1970)` — Unix timestamp (секунды, float, например `1740000000.123456`) момента СТАРТА записи. Внешние инструменты поллят файл: существует → идёт запись; устаревший timestamp → признак нечистого завершения.
- Файл существует ⟺ `isRecording == true`.

### 4.2 Запись/снятие

- `AppState.writeRecordingStateFlag(_ recording: Bool)` — static; вызывается из `didSet` `isRecording` (при `true` и при `false`) и принудительно с `false` в teardown-путях.
- `recording = true` → создать каталог при необходимости, атомарно записать timestamp (`timestamp.write(to: url, atomically: true, encoding: .utf8)`).
- `recording = false` → `removeItem`.
- Всё исполняется на выделенной serial-очереди `recordingStateFlagQueue` (`label: "com.nick8cyber.omniflow.recording-state-flag"`), чтобы дисковый I/O не тормозил старт/стоп; все ошибки глушатся (`try?`) — файл консультативный.

---

## 4a. Каталог локальной модели GigaAM-v4 (`GigaAMModelManager`) `[new]`

Решение — ADR-0012; контракты `GigaAMModelManager`, `GigaAMModelState`,
`GigaAMArtifactFile`, `GigaAMModelCatalog` `[new]` — спека 01 §4.8.

### 4a.1 Расположение

```
<Application Support>/<AppName>/Models/gigaam-v4-e2e-rnnt/   ← GigaAMModelManager.defaultModelDirectory() [new]
  Compiled/
    GigaAMv4Encoder.mlmodelc/
    GigaAMv4DecoderStep.mlmodelc/
    GigaAMv4JointStep.mlmodelc/
  tokens.json
  model_info.json
  install_receipt.json
  .staging-<uuid>/        ← только на время установки, удаляется всегда
```

Каталог создаётся лениво (`createDirectory(withIntermediateDirectories: true)`).
Dev-сборка получает собственную копию за счёт иного `CFBundleName`. Веса не
входят в бандл и в историю/экспорт кейса (§3).

### 4a.2 Манифест ревизии (`GigaAMModelCatalog.artifacts`) `[new]`

Источник: `https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/4501b92b55f6a6d22adc2bbd3f58491b999e0d32/`
+ `relativePath` (HTTPS GET, без заголовков авторизации и пользовательских данных).
Ровно **11 файлов**, суммарно **`483_142_745` байт** (`GigaAMModelCatalog.totalByteCount`):

| # | `relativePath` | Байт | SHA-256 |
|---|---|---|---|
| 1 | `model_info.json` | `1252` | `0d50456641f456c447b8923a02113ebe737c3914744a1946fc8ecb2a1b9ce854` |
| 2 | `tokens.json` | `9038` | `378b4f20614bff4a70560d1b2b434a78a4d2e38dca24b4a80d8765149acf061d` |
| 3 | `GigaAMv4Encoder.mlpackage/Manifest.json` | `617` | `0630272118ee26be7fcdc12f25ee31ad03b9ed736fccef2ace635fb176894a00` |
| 4 | `GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/model.mlmodel` | `1192895` | `8a7ccad1d408d7bd0abf1cb33ea4230cb42e5907792f63e1a82f87f5f2dcc695` |
| 5 | `GigaAMv4Encoder.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | `474624576` | `4b603bf7fd65eb51f271b4104afcf6345ec6f3c46fc559cb4551a9cd4e9fd6f8` |
| 6 | `GigaAMv4DecoderStep.mlpackage/Manifest.json` | `617` | `17318ef018cd07c2f0e3846df372cb71ffb26428e3900a011372ab292b843395` |
| 7 | `GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/model.mlmodel` | `4952` | `6c38066ce00c07e8f7b09204b62dfd0a7a377d59d1c98b8a8bba3791951c9e4b` |
| 8 | `GigaAMv4DecoderStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | `4594240` | `b31da45fb56c79e1b9cb2d39ff63ef907e8eb8d554f21f5506e9bf8ed8f24b46` |
| 9 | `GigaAMv4JointStep.mlpackage/Manifest.json` | `617` | `1ae2246d802402d8edff4c3e9c0afe697f3b8e24c54d1c90287ecd7bd84c1cf0` |
| 10 | `GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/model.mlmodel` | `2133` | `37ba1347756fa1c3f248b8eb8490ac05f7b07b1c3852aa4d5ba6d859867054a2` |
| 11 | `GigaAMv4JointStep.mlpackage/Data/com.apple.CoreML/weights/weight.bin` | `2711808` | `504e10d0822ad73a34702686a08dca7851a3cced785a986521377a12042846dd` |

> [!NOTE]
> Сверка манифеста (2026-12-04): все 11 артефактов на ревизии
> `4501b92b55f6a6d22adc2bbd3f58491b999e0d32` проверены через Hugging Face API:
> LFS-объекты (6 файлов: #4, #5, #7, #8, #10, #11 — три `model.mlmodel` и три
> `weight.bin`) — по `lfs.oid` (SHA-256 содержимого) и `size`, обычные файлы
> (5 файлов: #1, #2, #3, #6, #9 — `model_info.json`, `tokens.json`, три
> `Manifest.json`) — прямым пересчётом SHA-256 скачанного содержимого. В строках
> #5 и #7 исправлены опечатки исходного описания задачи (ADR-0012, «Последствия»).

### 4a.3 Установка (`startDownload()` → `installVerifiedArtifacts`) `[new]`

Запускается только кнопкой пользователя (Settings → AI Provider или Setup, спека
30 §6.4, §7.1). Состояния `GigaAMModelState` `[new]` публикуются на main queue.

0. **Проверка ОС** `[new]`: `startDownload()` первым делом проверяет
   `GigaAMModelCatalog.isRuntimeSupported` (веса ревизии — CoreML8,
   `specificationVersion = 9`, macOS 15.0+; само приложение — macOS 13.0+). При
   `false` — сразу `state = .failed("On-device GigaAM-v4 requires macOS 15 or newer.")`
   (`GigaAMModelCatalog.unsupportedRuntimeMessage` `[new]`): без сетевого запроса,
   без создания `.staging-<uuid>`, без вызова `MLModel.compileModel(at:)`; в тексте
   нет слов `"offline"` / `"network"`. Затем guard конкурентности (§4a.5):
   идёт загрузка или `isDeleting == true` → вызов игнорируется; иначе
   `downloadGeneration += 1`, текущее значение захватывается задачей загрузки.

1. `state = .downloading(progress: 0)`; создаётся `.staging-<uuid>` (`UUID().uuidString`)
   внутри каталога модели.
2. 11 файлов скачиваются последовательно (`URLSession` download task) в
   `.staging-<uuid>/<relativePath>` с сохранением структуры `.mlpackage`; прогресс =
   скачанные байты / `483_142_745`. HTTP-статус ≠ 200 или ошибка транспорта →
   `state = .failed("Download failed. Check your connection and try again.")`,
   staging удаляется.
3. `state = .verifying`; `verifyArtifact(_:at:)` `[new]` для **всех 11** файлов:
   точное совпадение размера (`FileManager.attributesOfItem`, `.size`) и
   `CryptoKit.SHA256` (потоково, блоками по 1 МБ, без загрузки 474 МБ в память;
   hex в нижнем регистре). Любое расхождение (в том числе 1 байт) →
   `TranscriptionError.localModelInvalid("checksum mismatch for <relativePath>")`,
   установка прерывается **до любого вызова `MLModel.compileModel(at:)`**,
   staging удаляется, `state = .failed(...)`.
4. `state = .compiling`; три `.mlpackage` компилируются `MLModel.compileModel(at:)`
   (в тестах — инъектируемый `compileModel: (URL) throws -> URL`), результат
   перемещается в `Compiled/<name>.mlmodelc` (замена старой копии через
   `replaceItemAt`); `tokens.json` и `model_info.json` копируются в корень каталога.
   Шаги 3–4 целиком выполняет статический
   `installVerifiedArtifacts(stagingDirectory:modelDirectory:artifacts:compileModel:)`
   `[new]` (детерминированно тестируется на синтетических файлах, спека 32
   §12b); шаги 5–7 — `startDownload()`.
5. Проверка загрузкой: `MLModel(contentsOf:configuration:)` (`.cpuOnly`) для всех
   трёх `.mlmodelc` и `GigaAMTokenizer(contentsOf:)` `[new]`; ошибка →
   `.localModelInvalid(...)`, `Compiled/` и скопированные JSON удаляются.
6. Запись `install_receipt.json` (atomic):
   ```json
   {
     "modelID": "gigaam-v4-e2e-rnnt",
     "revision": "4501b92b55f6a6d22adc2bbd3f58491b999e0d32",
     "totalByteCount": 483142745,
     "installedAt": "<ISO 8601 UTC>",
     "artifacts": [{"path": "<relativePath>", "sha256": "<hex>"}]
   }
   ```
   (`artifacts` — все 11 записей в порядке §4a.2).
7. Удаление `.staging-<uuid>` вместе с исходными `.mlpackage`; `self.publishState(.ready, for: generation)`.
   Сразу после `self.publishState(.ready, for: generation)`: если
   `targetDirectory.standardizedFileURL == Self.defaultModelDirectory().standardizedFileURL`,
   читается текущий `GigaAMComputeMode` из `UserDefaults.standard` (ключ
   `GigaAMComputeMode.storageKey`, fallback `.cpuExact`) и запускается фоновый
   прогрев `Task.detached(priority: .utility) { await GigaAMModelRuntime.shared.prewarmIfNeeded(computeMode: mode) }`
   (не блокирует публикацию `.ready`; для нестандартных тестовых каталогов не
   запускается).

### 4a.4 Состояние, отмена, удаление `[new]`

- `refreshState()` (init и показ UI): `.ready`, если `install_receipt.json` читается,
  `revision` и `modelID` совпадают с каталогом и существуют 3 `.mlmodelc` +
  `tokens.json`; иначе `.notInstalled`. Оставшиеся от прерванной установки
  `.staging-*` удаляются.
- `cancelDownload()`: отмена текущей загрузки, `downloadGeneration += 1` `[new]`,
  удаление staging, `state = .notInstalled`.
- `deleteModel()`: `GigaAMModelRuntime.shared.unload()` `[new]`, затем удаление всего
  каталога `gigaam-v4-e2e-rnnt/`, `state = .notInstalled` (порядок и сериализация
  с `startDownload()` — §4a.5).
- Диск: ~483 МБ скачивания + скомпилированные `.mlmodelc`; на пике установки
  ~1 ГБ. Логи менеджера — статичные сообщения без путей пользователя.

### 4a.5 Конкурентность менеджера `[new]`

- **Поколение загрузки** `downloadGeneration: UInt64` `[new]` (изменяется только на
  main queue): инкремент в `startDownload()` и `cancelDownload()`. Задача загрузки
  захватывает своё поколение и перед каждой публикацией `state` (прогресс,
  `.verifying`, `.compiling`, `.ready`, `.failed`), перед очисткой ссылки на текущую
  задачу и перед перемещением в `Compiled/` сравнивает его с текущим: при
  несовпадении тихо удаляет свой staging и выходит, не трогая `state` и чужие
  задачи. Сценарий «`Cancel` → сразу `Download`»: запоздавший финал
  отменённой задачи не пишет `.notInstalled` / `.failed` поверх новой загрузки
  и не обнуляет ссылку на новую задачу.
- **Флаг удаления** `@Published private(set) var isDeleting: Bool` `[new]` (публикуется
  на main queue): UI (Setup и `GigaAMModelCardContent`) отключает кнопки `Download`
  и `Delete`, пока `isDeleting == true`.
- **Сериализация `deleteModel()` и `startDownload()`** `[new]`: `deleteModel()` на main
  queue первой строкой выполняет `guard !isDeleting else { return }` (защита от
  двойного нажатия `Delete`), затем ставит `isDeleting = true`, отменяет текущую загрузку
  (`downloadGeneration += 1`), затем во внутренней `Task { @MainActor in … }` (сам
  метод остаётся синхронным) дожидается `await GigaAMModelRuntime.shared.unload()`,
  затем удаляет каталог и только после этого ставит `state = .notInstalled`
  и `isDeleting = false`. Пока `isDeleting == true`, `startDownload()` не стартует
  (UI держит кнопку `Download` неактивной), поэтому новая установка не
  может быть стёрта запоздавшим удалением каталога.

---

## 5. Чек-лист «что должно получиться в коде»

- [ ] `.settings` — JSON-словарь `[String:String]` в `<AppSupport>/<AppName>/`, atomic write, chmod 0600; битый файл трактуется как пустой.
- [ ] Ключи: `groq_api_key`, `api_base_url` (не хранится при пустом/дефолтном `https://api.groq.com/openai/v1`), `transcription_api_url`, `transcription_api_key` (пустые не хранятся).
- [ ] Keychain-миграция: kSecClassGenericPassword, service = bundleID, одноразово, флаг `keychain_migration_done` в самом словаре, удаление старой записи.
- [ ] `resolvedTranscriptionBaseURL/APIKey`: пустое переопределение → главное значение; используется и батч-сервисом, и realtime.
- [ ] Core Data: программная модель, контейнер `PipelineHistory`, entity `PipelineHistoryEntry` с 21 атрибутом (таблица выше), SQLite `<AppSupport>/<AppName>/PipelineHistory.sqlite`, автопересоздание с удалением `-wal`/`-shm`, in-memory fallback, `isStoreLoaded`-гейт.
- [ ] Лимит 20 записей, trim по `timestamp` desc, вытесненные WAV удаляются с диска; аудио в `<AppSupport>/<AppName>/audio/<UUID>.wav`.
- [ ] Экспорт: NSSavePanel (`omniflow-case-<ISO с заменой:>-.zip`), ZIP из case.json + screenshot.jpg/png + WAV; case.json — схема из 3.3; сборка `/usr/bin/zip -r` через Process, код возврата → `.zipFailed`; replace/move на место назначения.
- [ ] `is-recording`: путь `<AppSupport>/<AppName>/is-recording`, содержимое — Unix timestamp старта, запись/снятие на serial-очереди, ошибки глушатся.
- [ ] `[new]` GigaAM-v4: каталог `<Application Support>/<AppName>/Models/gigaam-v4-e2e-rnnt/`; 11 файлов §4a.2 (`483_142_745` B) в `.staging-<uuid>`; размер + SHA-256 всех файлов строго до `MLModel.compileModel(at:)`; `Compiled/*.mlmodelc` + `tokens.json` + `model_info.json` + `install_receipt.json`; staging и исходные `.mlpackage` удаляются; сразу после `publishState(.ready, for: generation)` при совпадении `targetDirectory.standardizedFileURL == Self.defaultModelDirectory().standardizedFileURL` запускается фоновый `Task.detached(priority: .utility) { await GigaAMModelRuntime.shared.prewarmIfNeeded(computeMode: mode) }` с режимом из `UserDefaults.standard` (`GigaAMComputeMode.storageKey`, fallback `.cpuExact`); `deleteModel()` выгружает runtime и стирает каталог.
- [ ] `[new]` `startDownload()` на macOS < 15 (`GigaAMModelCatalog.isRuntimeSupported == false`) → сразу `.failed("On-device GigaAM-v4 requires macOS 15 or newer.")` без сети и компиляции.
- [ ] `[new]` `downloadGeneration`: финальное состояние и очистка задачи — только при совпадении поколения; `deleteModel()` и `startDownload()` сериализованы через `@Published private(set) var isDeleting` (`guard !isDeleting else { return }` в начале `deleteModel()`; кнопки `Download`/`Delete` неактивны во время удаления, §4a.5).

---

## Новые сущности / New Entities

| Сущность | Раздел |
|---|---|
| `Sources/GigaAMModelManager.swift`: `final class GigaAMModelManager` (`defaultModelDirectory()`, `startDownload()`, `cancelDownload()`, `deleteModel()`, `refreshState()`, `verifyArtifact(_:at:)`, `installVerifiedArtifacts(stagingDirectory:modelDirectory:artifacts:compileModel:)`) `[new]` | §4a |
| `enum GigaAMModelState` (`notInstalled`, `downloading(progress:)`, `verifying`, `compiling`, `ready`, `failed(String)`) `[new]` | §4a.3, §4a.4 |
| `GigaAMModelCatalog.artifacts` / `totalByteCount` / `revision`, `struct GigaAMArtifactFile` `[new]` | §4a.2 |
| `GigaAMTokenizer(contentsOf:)` `[new]` | §4a.3 |
| `GigaAMModelRuntime.shared.unload()`, фоновый `prewarmIfNeeded(computeMode:)` в `startDownload()` после `.ready` `[new]` | §4a.3, §4a.4 |
| `GigaAMModelCatalog.isRuntimeSupported`, `GigaAMModelCatalog.unsupportedRuntimeMessage` (проверка macOS 15.0+ в `startDownload()`) `[new]` | §4a.3 |
| `GigaAMModelManager.downloadGeneration` (private), `@Published private(set) var GigaAMModelManager.isDeleting: Bool` `[new]` | §4a.3, §4a.4, §4a.5 |
| `TranscriptionError.localModelInvalid(String)` `[new]` | §4a.3 |
| Файлы `install_receipt.json`, `.staging-<uuid>`, `Compiled/*.mlmodelc` `[new]` | §4a.1 |
