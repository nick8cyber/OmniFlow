# 32 — Тесты

Спека тестового слоя. Референс: `Tests/` — **24 файла**: `TestMain.swift`,
`TestSupport.swift` и **22 сюита**: `AIProviderTests`,
`AppContextServiceTests`, `AppSettingsDefaultsTests`,
`GeminiLiveTranscriptionTests`, `GeminiTranscriptionTests`,
`GigaAMLiveTranscriptionTests` `[new]`, `GigaAMTests` `[new]`,
`LiveAudioLevelNormalizerTests`, `LiveFinishDecisionTests`,
`LiveTranscriptAccumulatorTests`, `LLMCooldownManagerTests`,
`ModelConfigurationTests`, `ModelListServiceTests`, `OverlayTextFitterTests`,
`PasteGateTests`, `PasteboardPolicyTests`, `PostProcessingFallbackTests`,
`SemanticVersionTests`, `ShortcutCoreTests`, `SpeechHeuristicsTests`,
`TranscriptionServiceTests`, `TranscriptTextCoreTests`.
(Сюиты добавлялись последовательно по спекам/аудитам и ADR-0004/0009/0011/0012/0013;
для всех 22 актуальный порядок вызова закреплён в `TestMain.swift`.)

Никакого XCTest: свой мини-раннер на `fatalError`. Первое непройденное
ожидание роняет процесс с `file:line` — это и есть «красный» прогон.

---

## 1. Инфраструктура

### 1.1 TestMain.swift — точка входа раннера

```swift
@main
struct OmniFlowTests {
    static func main() {
        OverlayTextFitterTests.run()
        PasteGateTests.run()
        PasteboardPolicyTests.run()
        AIProviderTests.run()
        AppContextServiceTests.run()
        AppSettingsDefaultsTests.run()
        GeminiLiveTranscriptionTests.run()
        GeminiTranscriptionTests.run()
        GigaAMTests.run()                    // [new] ADR-0012, §12b
        GigaAMLiveTranscriptionTests.run()   // [new] ADR-0013, §12c
        LiveAudioLevelNormalizerTests.run()
        LiveFinishDecisionTests.run()
        LiveTranscriptAccumulatorTests.run()
        ModelConfigurationTests.run()
        ModelListServiceTests.run()
        PostProcessingFallbackTests.run()
        ShortcutCoreTests.run()
        SemanticVersionTests.run()
        SpeechHeuristicsTests.run()
        LLMCooldownManagerTests.run()
        TranscriptionServiceTests.run()
        TranscriptTextCoreTests.run()
        print("OmniFlowTests passed")
    }
}
```

Каждый сьют — `enum` со `static func run()`, который вызывает все свои
`private static func test...()` по порядку. Успех всего прогона — строка
`OmniFlowTests passed` в stdout.

### 1.2 TestSupport.swift — ассерты

```swift
enum TestSupport {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String,
                       file: StaticString = #filePath, line: UInt = #line)
    // guard condition else { fatalError("\(file):\(line): \(message)") }

    static func expectEqual<T: Equatable>(_ actual: @autoclosure () -> T,
                                          _ expected: @autoclosure () -> T, ...)
    // expect(actual == expected, "Expected \(expected), got \(actual)")

    static func expectApproximatelyEqual(_ actual: Double, _ expected: Double,
                                         accuracy: Double = 0.000_001, ...)
    // expect(abs(actual - expected) <= accuracy, "Expected \(expected) ± \(accuracy), got \(actual)")
}
```

- `expect` — условие + сообщение; `expectEqual` — сравнение Equatable;
  `expectApproximatelyEqual` — дельта с дефолтом `0.000_001`.
- Все три роняют процесс через `fatalError` с координатами (автокlosures —
  чтобы ленивое вычисление не выполнялось при уже упавшем ранее ассерте).

### 1.3 Правила

- **Никаких живых API и сети**: всё тестируется на синтетических фикстурах —
  строках, `Data`, `HTTPURLResponse`, собранных вручную, JSON-строках.
- Асинхронные и сетевые слои тестируются через чистые, детерминированные
  функции (построители запросов/парсеры/классификаторы), которые подлежат
  извлечению из сервисов (см. спеки 10–23: именно эти чистые функции должны
  существовать в проде, чтобы тесты были возможны).
- Файлы фикстур с пометкой «synthetic» в текстах — намеренная маркировка
  синтетических данных.
- Сьюты компилируются только с подмножеством продакшн-файлов
  (см. `TEST_PRODUCTION_SOURCES` в спеке 33) — тесты не тянут AppKit/SwiftUI-слой.

---

## 2. SemanticVersionTests (spека 31, §2)

`run()` вызывает: `testParsingAndBuildMetadata`, `testCoreVersionOrdering`,
`testOfficialPrereleaseOrdering`, `testInvalidVersionsAreRejected`.

- **testParsingAndBuildMetadata**:
  - `" v1.2.3 "` парсится так же, как `"V1.2.3"` (trim + регистр префикса);
  - `"1.2.3+build.1"` == `"1.2.3+build.2"` (build metadata не влияет на равенство);
  - `1.2.3-alpha < 1.2.3` (prerelease раньше стабильного);
  - `1.2.3-1 < 1.2.3-alpha` (числовой идентификатор раньше буквенного);
  - `1.2.3-alpha < 1.2.3-alpha.1` (более короткий список раньше).
- **testCoreVersionOrdering**: `1.2.3 < 1.2.4`, `1.2.9 < 1.3.0`, `1.9.9 < 2.0.0`.
- **testOfficialPrereleaseOrdering**: строгий порядок цепочки
  `1.0.0-alpha < 1.0.0-alpha.1 < 1.0.0-alpha.beta < 1.0.0-beta < 1.0.0-beta.2 <
  1.0.0-beta.11 < 1.0.0-rc.1 < 1.0.0` (последовательные сравнения соседних).
- **testInvalidVersionsAreRejected**: `SemanticVersion(nil)` для
  `""`, `"1.2"`, `"1.2.3.4"`, `"one.2.3"`, `"1.2.3-"`, `"1.2.3-alpha..1"`.
- Хелпер `version(_:)` — `fatalError`, если валидная строка не распарсилась.

---

## 3. ShortcutCoreTests (спека шорткатов)

`run()` вызывает 17 тестов. Используют чистое ядро: `ShortcutMatcher.reduce(state:event:configuration:)`
→ `(state, emittedEvents, consumeDecision)`, `ShortcutInputState.hasPressedShortcutInputs(configuration:)`,
`ShortcutBinding`, `ShortcutValidation`,
`DictationShortcutSessionController.handle(event:isTranscribing:)`.
События: `.modifierChanged(keyCode:isDown:)`, `.keyChanged(keyCode:isDown:isRepeat:)`,
`.backendReset`. Константы клавиш: 63 = Fn, 61 = Right Option, 58 = Left Option,
55 = Left Command, 54 = Right Command, 56 = Left Shift, 96 = F5.
`.defaultHold` / `.defaultToggle` — дефолтные биндинги конфигурации.

1. **testBareFnHoldLifecycle** — hold = голый Fn (keyCode 63):
   нажатие → `[.holdActivated]` + `.consume`; отпускание → `[.holdDeactivated]` + `.consume`.
2. **testDefaultShortcutSpecificityOrdering** — hold/toggle по умолчанию;
   зажатый Left Command (55) не триггерит; поверх него Fn (63) вниз →
   `[.toggleActivated, .holdActivated]` (toggle специфичнее — перехватывает),
   Fn вверх → `[.holdDeactivated, .toggleDeactivated]`.
3. **testRightOptionPresetIsSideSpecific** — hold = Right Option: Left Option
   (58) не даёт событий; Right Option (61) → `[.holdActivated]`.
4. **testExactModifierMatching** — `ShortcutBinding.exactModifierKeyCodesMatch`:
   generic Command-биндинг (exact [54, 55]) принимает [54] и [55]; [55, 56]
   (лишний Shift) инвалидирует exact [55]; но с
   `permittedAdditionalExactMatchModifiers: [.shift]` — валидно.
5. **testReducerHonorsExactModifierMatching** — F5+Command c exact [55]
   (Left Command): Right Command + F5 → нет событий; Left Command + F5 →
   `[.holdActivated]`; добавленный Shift инвалидирует; конфигурация с
   permitted `.shift` снова пропускает.
6. **testRepeatedKeyDownDoesNotReactivate** — авто-repeat (`isRepeat: true`)
   не даёт нового события, состояние не меняется, решение `.consume`.
7. **testPasteAgainFiresOnLeadingEdgeOnly** — copyAgain-биндинг: первый down →
   `[.copyAgainTriggered]`; repeat → нет; up → нет; второй down → снова триггер.
8. **testBackendResetClearsActiveBindings** — `.backendReset` при активных
   hold+toggle эмитит `[.holdDeactivated, .toggleDeactivated]`, решение
   `.passthrough`, очищает `pressedKeyCodes`, `pressedModifierKeyCodes`,
   `holdIsActive/toggleIsActive`.
9. **testBindingMigrationAndIdentity** — `normalizedForStorageMigration`:
   exact `[999, 61]` → `[61]` и modifiers выводятся `[.option]` (999 не
   валидный модификатор-код, 61 → Option); `id` биндинга не зависит от порядка
   модификаторов и exact-кодов (`[.command,.option]/[55,58]` == `[.option,.command]/[58,55]`).
10. **testConflictDetection** — `conflicts(with:)`: идентичные конфликтуют,
    симметрично; разные primary key — нет; disabled не конфликтует ни с чем.
11. **testHoldSessionControllerLifecycle** — `.holdActivated` при
    `isTranscribing: true` → nil; при false → `.start(.hold)`;
    `.holdDeactivated` → `.stop`; после — `activeMode == nil`.
12. **testToggleSessionControllerLifecycle** — первый `.toggleActivated` →
    `.start(.toggle)`; второй активации → nil (уже активен);
    `.toggleDeactivated` → nil, но `toggleStopArmed == true` (arm на stop);
    следующая активация → `.stop`; `activeMode == nil`.
13. **testHoldToToggleSessionControllerLifecycle** — hold → `.start(.hold)`;
    `.toggleActivated` поверх → `.switchedToToggle`; `.holdDeactivated` → nil
    (режим не гаснет); `activeMode == .toggle`; `.copyAgainTriggered` → nil.
    Плюс ручное API: `beginManual(mode: .hold)` → activeMode .hold;
    `forceToggleMode()` → .toggle; `reset()` → nil и `toggleStopArmed == false`.
14. **testPasteAgainEditModeModifierValidation** — `ShortcutValidation.validateAssignment`:
    при `activeManualEditModeModifier == nil` (Edit Mode выкл. или Automatic)
    `Right Option`, составной `Option + Right Shift` и `Option + F5` разрешены для
    `Paste Again`; при `.option` — все они отклоняются с
    `"Paste Again cannot share the Edit Mode modifier."` (тогда как `F5` или при
    `.shift` разрешены); конфликты `hold`/`toggle`/`copyAgain` проверяются в любом
    режиме.
15. **testManualEditModeModifierCollisionMessages** — `ShortcutValidation.manualEditModeModifierCollision`:
    голый пресет `Right Option` (`modifiers: []`) против `.option` →
    `"That modifier is already the Paste Again shortcut."`; составные
    `Right Option + Cmd`, `defaultToggle` (`Cmd + Fn`), `Option + Right Shift` и
    `Option + F5` → `"That modifier is already part of ..."`; disabled → `nil`.
16. **testHasPressedShortcutInputsDetectsBareModifierPresets** — конфигурация с
    `hold = .defaultHold` (`Fn`) и `copyAgain = Right Option`: зажатие `Right Option`
    (61) или `Fn` (63) → `true`, отпускание → `false`; несвязанный `Left Option` (58) → `false`.
17. **testHasPressedShortcutInputsCompositeAndManualEditModeModifiers** — составной
    `.modifierKey` без exact (`defaultToggle` = `Cmd + Fn`): отпускание `Fn` при зажатом
    `Cmd` → `true`; составной `.modifierKey` с exact (`Option + Right Shift` `[58, 60]`):
    удержание `Left Option` → `true`, чужой `Right Option` (61) → `false`; голый
    side-specific `Right Option` с `modifiers: [.option]` не реагирует на `Left Option`
    (58); с `permittedAdditionalExactMatchModifiers: [.option]` при `hold = Fn` удержание
    `Left`/`Right Option` после отпускания `Fn` → `true`, а на полностью disabled
    конфигурации → `false`.

---

## 4. TranscriptTextCoreTests (спека транскрипт-ядра)

`run()` вызывает 9 тестов. Чистые функции:
`TranscriptionResponseParser.parse(Data) throws -> String` (ошибка
`TranscriptionResponseParsingError.invalidResponse`),
`TranscriptOutputSanitizer` (`postProcessedTranscript`, `verbatimTranslation`,
`commandModeTranscript`, `appearsToHaveExecutedInstruction`) и
`TranscriptCommandParser.parse(from:pressEnterCommandEnabled:)` (спека 00 §4.7,
перенесён сюда из AppState аудитом A ради покрытия).

1. **testJSONTranscriptParsing** — `{"text": "Synthetic transcript."}` →
   текст; `{"text": ""}` → `""`.
2. **testNonTranscriptJSONFallsBackToUTF8** — не-транскриптный JSON
   (`{"synthetic": "fallback"}`) возвращается как UTF8-строка тела
   (re-serialized: `"{   \"synthetic\": \"fallback\" }"` — с отступами исходника).
3. **testInvalidTranscriptResponses** — `invalidResponse` для: пустой Data;
   whitespace-only (`" \n\t "`); битый JSON (`"{malformed synthetic JSON"`);
   невалидный UTF-8 (`[0xFF, 0xFE]`). Неверный тип ошибки — провал.
4. **testHighConfidenceHallucinationsAreSuppressed** — подавление
   галлюцинаций Whisper по `no_speech_prob`: `{"text": "Thank you.",
   "segments":[{"no_speech_prob": 0.1}]}` → `""` (порог ≥ 0.1);
   `"  THANK YOU FOR WATCHING!!!  "` с prob 0.9 → `""` (нормализованная
   фраза-галлюцинация).
5. **testPossibleRealSpeechIsPreserved** — prob 0.099 → текст сохраняется
   (`0.099 < порога`); сегменты без `no_speech_prob` или без сегментов —
   сохраняется; речь, не входящая в словарь галлюцинаций
   (`"Synthetic project update."`, prob 0.95) — сохраняется.
6. **testPostProcessedTranscriptSanitization** —
   `postProcessedTranscript`: trim внешних пробелов и парных обрамляющих
   кавычек (`"  \"Synthetic output.\" \n"` → `Synthetic output.`);
   `EMPTY`/`"EMPTY"` (регистр/кавычки) → `""`; `empty` (не спец-слово) →
   `empty`; whitespace → `""`.
7. **testModeSpecificSanitization** — `verbatimTranslation` сохраняет
   литеральное `EMPTY` и снимает только обрамляющие кавычки/пробелы;
   `commandModeTranscript` сохраняет внутренние кавычки
   (`"Keep command quotes"` с кавычками).
8. **testInstructionExecutionGuard** —
   `appearsToHaveExecutedInstruction(rawTranscript:cleanedTranscript:outputLanguage:)`:
   - «Write an email…» → «Sure, here's a draft: …» — **true** (ассистент-стиль);
   - «Write a haiku…» → стих с малым пересечением — **true** (low-overlap);
   - идентичный текст — **false** (честная очистка);
   - «Sure, the synthetic launch is Friday.» без инструкции — **false**;
   - запрос «Translate…» с outputLanguage `Italian` и иноязычным выводом —
     **false** (явный перевод обходит guard).
9. **testPressEnterCommandParsing** (регекс 00 §4.7) — выключенный флаг →
   trimmed текст, `shouldPressEnterAfterPaste = false`; канонические хвосты
   (`"Synthetic text. Press enter"`, `", press enter!"`, перенос/таб между
   словами, `"PRESS ENTER!!!"`) → команда вырезана (сепаратор входит в match),
   `true`; голое `"Press enter"` → пустой транскрипт + `true`; «press the
   enter key» в середине и текст без команды → без изменений, `false`;
   whitespace-only → `""` + `false`.

---

## 5. ModelConfigurationTests (спека моделей)

`run()` вызывает 4 теста. Функции: `ModelConfiguration.config(for:)` →
`ModelConfig { maxCompletionTokens, reasoningEffort, includeReasoning,
shouldStripThinkTags }`, списки `llmModels/visionModels/transcriptionModels`,
`stripThinkTags(_:)`.

1. **testProviderlessAliasesMatchCanonicalModels** — алиасы без провайдера
   нормализуются (trim + lowercase) к канону, конфиги идентичны по всем 4
   полям: `" GPT-OSS-20B "` ≡ `openai/gpt-oss-20b`; `gpt-oss-120b` ≡
   `openai/gpt-oss-120b`; `gpt-oss-safeguard-20b` ≡
   `openai/gpt-oss-safeguard-20b`; `qwen3-32b` ≡ `qwen/qwen3-32b`;
   `" QWEN3.6-27B "` ≡ `qwen/qwen3.6-27b`.
2. **testKnownModelSettingsRemainStable** — стабильные конфиги:
   - `openai/gpt-oss-20b`: maxCompletionTokens 4096, reasoningEffort `"low"`,
     includeReasoning false, shouldStripThinkTags false;
   - `qwen/qwen3.6-27b`: reasoningEffort `"none"`, includeReasoning false,
     shouldStripThinkTags **true**;
   - неизвестная модель (`example/unknown-model`): все nil, кроме
     shouldStripThinkTags = false.
3. **testModelListsAreConsistent** — списки без дубликатов
   (`Set == count` для llm/vision/transcription);
   `visionModels` — подмножество `llmModels`.
4. **testThinkTagStripping** — `stripThinkTags`:
   `"<think>hidden</think> Visible output"` → `"Visible output"`;
   два блока think → остаётся хвост; незакрытый `<think>unfinished` → `""`;
   текст с «ложным» маркером без открывающего тега не меняется.

---

## 6. AppContextServiceTests (спека контекст-сервиса)

`run()` вызывает 5 тестов. Функции:
`AppContextService.activitySummary(from:model:)` — суммаризация вывода
context-модели; `ModelConfiguration` (пересечение со спекой 5).

1. **testQwenRawOutputIsSummarized** — для `qwen/qwen3.6-27b` берутся первые
   **два предложения** из ответа («…launch. …steps.»), третье отбрасывается.
2. **testQwenReasoningOutputIsStripped** — блок `<think>…</think>` вырезается
   целиком (включая переносы), остаётся чистый summary; вхождение
   «Hidden chain of thought» в результате запрещено.
3. **testNonStrippingModelPreservesExistingBehavior** — для не-Qwen модели
   (`meta-llama/llama-4-scout-17b-16e-instruct`) вывод возвращается **как есть**
   (think-блок не режется, предложения не усекаются).
4. **testDeprecatedGroqModelsAreNotPredefined** — из `llmModels` удалены
   `qwen/qwen3-32b`, `meta-llama/llama-4-scout-17b-16e-instruct`,
   `llama-3.1-8b-instant`, `llama-3.3-70b-versatile`; новый фолбэк
   `qwen/qwen3.6-27b` присутствует.
5. **testQwenCleanupDisablesReasoning** — `config(for: "qwen/qwen3.6-27b")`:
   `reasoningEffort == "none"`, `includeReasoning == false`.

---

## 7. GeminiTranscriptionTests (спека Gemini batch)

`run()` вызывает 6 тестов. Чистые функции `GeminiTranscription`:
`handlesModel(_:)`, `resolvedBaseURL(from:)`, `endpoint(baseURL:)`,
`requestBody(model:audioData:mimeType:customVocabulary:)`, `vocabularyTerms(from:)`,
`transcript(fromResponse:) throws`, `failureMessage(fromResponse:fallback:)`,
константа `defaultBaseURL`.

1. **testOnlyInteractionsCapableModelsAreRouted** — `gemini-3.5-transcribe`
   роутится (в т.ч. `" GEMINI-3.5-TRANSCRIBE "` — trim+case); НЕ роутятся:
   `gemini-3.5-transcribe-live`, `whisper-large-v3`, `gemini-3.5-flash`.
2. **testGroqProviderURLIsReplacedWithGoogleHost** — Groq-URL и пустая строка
   подменяются на `defaultBaseURL`; явный Google-URL сохраняется;
   `endpoint` = `<base>/interactions`.
3. **testRequestAsksForSmartModeWithInlineAudio** — тело запроса:
   `model`; `input` — ровно один элемент `{type: "audio", mime_type: "audio/wav",
   data: <base64>}`; `generation_config.transcription_config.mode.type == "smart"`;
   `custom_vocabulary == ["OmniFlow", "Groq"]`; `language_codes` отсутствует
   (пиннинг языка ломает smart mode); отсутствуют `timestamp_granularities` и
   `diarization_mode` (smart их не принимает).
4. **testVocabularyIsSplitDeduplicatedAndCapped** —
   `"Kubernetes\nBigQuery; Groq , Groq"` → `["Kubernetes", "BigQuery", "Groq"]`
   (разделители `,\n;` и пробелы, дедуп); мусорная строка → `[]`;
   1200 терминов → ровно **1000** (кап); пустой словарь в теле запроса
   **опускается**, а не шлётся пустым списком.
5. **testTranscriptIsReadFromModelOutput** — парсер ответа Interactions API:
   `steps[type=model_output].content[].text`, trim → `"Hello there."`;
   пустой/пробельный текст → **throw**; `status != "completed"` → throw;
   не-JSON → throw (хелпер `expectThrows`).
6. **testFailuresSurfaceGoogleMessage** — `failureMessage`:
   `{"error":{...,"message":"You exceeded your current quota."}}` → сообщение
   Google; не-JSON → fallback (`"HTTP 500"`); ошибки, завёрнутые в **массив**
   (`[{error:…}]` — формат auth-ошибок), тоже распознаются; error-тело при
   HTTP 200 не парсится как транскрипт (throw).

---

## 8. GeminiLiveTranscriptionTests (спека Gemini live)

`run()` вызывает 5 тестов. Чистые функции `GeminiLiveTranscription`:
`handlesModel(_:)`, `socketURL(baseURL:)`, `setupMessage(model:customVocabulary:)`,
`audioMessage(pcm16:sampleRate:)`, `audioStreamEndMessage()`,
`parseServerFrame(_:)` → `ServerFrame {transcript, isComplete, isSetupComplete, errorMessage}`.

1. **testOnlyLiveModelsAreRouted** — live-модель роутится (в т.ч. с пробелами
   и верхним регистром); batch-модель и чужие провайдеры — нет; для трёх
   моделей (`gemini-3.5-transcribe`, `gemini-3.5-transcribe-live`,
   `whisper-large-v3`) два роутера **не пересекаются** (не более одного claims).
2. **testSocketURLIsDerivedFromAnyGeminiBase** — ожидаемый сокет:
   `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent`;
   https-база `/v1beta` → wss + service path; **пустая база** и даже
   Groq-база дают тот же URL (fallback); query-параметры базы (например
   `?key=secret`) отбрасываются — секрет не протекает.
3. **testSetupAsksForSmartModeAndVocabulary** — setup-фрейм:
   `setup.model == "models/gemini-3.5-transcribe-live"` (namespacing models/);
   `generationConfig.responseModalities == ["TEXT"]`;
   `inputAudioTranscription.mode == "SMART"` (верхний регистр, в отличие от
   batch-API) и `== "VERBATIM"` при `mode: .verbatim`;
   `custom_vocabulary` — дедуплицированный `["OmniFlow", "Groq"]`;
   `language_codes` нет (авто-детект); пустой словарь опускается;
   модель с префиксом `models/` не дублируется.
4. **testAudioFramesDeclareTheRealSampleRate** — `realtimeInput.audio`:
   `mimeType == "audio/pcm;rate=24000"` (рекордер шлёт 24 кГц — фрейм обязан
   сказать 24k, а не документированные 16k); `data` = base64 PCM;
   `audioStreamEndMessage` → `realtimeInput.audioStreamEnd == true`.
5. **testServerFramesAreClassified** — парсер серверных фреймов:
   `serverContent.inputTranscription.text` → transcript (не complete);
   `serverContent.turnComplete:true` и `generationComplete:true` → complete;
   `setupComplete` → `isSetupComplete`, но не complete;
   `error.message` → errorMessage и complete (ошибка заканчивает ход);
   мусор (`"not json"`) → ничего не выставлен, не падает.
6. **testInterimAndActivityFramesAreClassified** — протокол transcribe-live:
   `serverContent.interimInputTranscription.text` → `interimTranscript` (не
   дельта, не complete); пустой интерим подаётся как `""` (сброс сегмента, вин-паритет);
   `voiceActivity.type == "ACTIVITY_START"` → `activityStartsSegment` (не end);
   `"ACTIVITY_END"` → `activityEndsSegment` (не start).

---

## 8a. SpeechHeuristicsTests (спека 10 §7.3, гейт пустой записи)

1. **testSilenceYieldsNoSpeech** — ровный шум пола ≈ 0 секунд речи.
2. **testSustainedSpeechAboveFloorIsCounted** — 40% выборки выше пола → 0.8 с
   речи из 2.0 с; пол трекает тихую часть.
3. **testBriefCoughIsNotSpeech** — одиночный громкий транзиент (кашель/клик) —
   не устоявшаяся речь.
4. **testDeadCalmRoomHissIsNotSpeech** — абсолютный минимум 0.003 не даёт шипению
   мёртвой комнаты считать себя речью.
5. **testEmptyInputsAreSafe** — пустые сэмплы/нулевая длительность → 0.

## 8b. LiveTranscriptAccumulatorTests (спека 10 §6.7)

Порт вин-`LiveTranscriptAccumulatorTests` — регрессия «потерянного начала»:
интерим transcribe-live ЗАМЕНЯЕТ открытый сегмент, сегменты коммятся по
границам голосовой активности.

1. **testInterimReplacesCurrentSegmentNotAccumulates** — два интерима подряд →
   `current()` = последний («первый текст»), а не конкатенация.
2. **testEndSegmentCommitsAndNextSegmentStartsClean** — после `endSegment()`
   новый интерим не затирает закоммиченное («первая фраза целиком вторая»).
3. **testStartSegmentClosesAnyOpenSegment** — `startSegment()` закрывает
   открытый сегмент.
4. **testEmptySegmentsAreNotCommitted** — пустые START/END — идемпотентные
   no-op; двойной `endSegment()` безопасен.
5. **testFinalIncludesOpenSegmentTail** — `finalText()` включает незакрытый
   хвост («раз два три»).
6. **testFinalReplacesRefinedInterimWithoutDuplicate** — регрессия дублей:
   сервер шлифует сегмент и досылает финал — `feedFinal` ЗАМЕНЯЕТ интерим
   («раз раз проверка связи» → «раз, раз, проверка связи»), не дополняет.

---

## 8c. TranscriptionServiceTests — retry-политика (спека 10 §3.3)

Порт вин-`ProviderRetryTests` (без сети — чистые функции + counting closure).

1. **testRetryPolicyClassifiesErrors** — `isRetryableTranscriptionError`:
   transient (да) = `emptyTranscript`, `transcriptionTimedOut`, `pollFailed`,
   `uploadFailed`, `httpStatus(503)`, `URLError(.networkConnectionLost)`;
   fail fast (нет) = `httpStatus(429)`, `httpStatus(401)`, `invalidBaseURL`,
   `audioPreparationFailed`, `CancellationError`.
2. **testRetryLoopRepeatsTransientFailuresOnSameProvider** —
   `transcribeWithRetries`: 2×HTTP 503 → успех на 3-й попытке (ровно 3 вызова);
   HTTP 401 → ровно 1 вызов и throw; пустой текст → 3 вызова → throw
   `emptyTranscript`; успех с первой попытки → 1 вызов, без ретрая.

---

## 8d. AIProviderTests (спека 30 §6.3, развилка провайдера)

- миграция `stored: nil` по `transcription_model` (gemini-подстрока → `.gemini`,
  включая регистр; whisper/gpt → `.openAICompatible`); явные stored-значения
  приоритетны;
- `adjustedBatchModel`: переход whisper→Gemini ставит `gemini-3.5-transcribe`,
  обратный — `whisper-large-v3`; свои модели не трогаются;
- `adjustedLiveModel`: переход на Gemini ставит `gemini-3.5-transcribe-live`,
  уход с Gemini сбрасывает в пусто (дефолт провайдера);
- `skipsLLMCleanup(geminiTranscriptionMode:onDeviceLLMBackend:)`: true только у `.gemini` +
  `.smart`; `.gemini` + `.verbatim` → false (cleanup OmniFlow работает),
  у `.openAICompatible` — всегда false. `[new]` Параметр `onDeviceLLMBackend`
  обязателен (без значения по умолчанию, спека 01 §2.1): все четыре
  существующих вызова в `Tests/AIProviderTests.swift` передают его явно
  (`onDeviceLLMBackend: .none`) — иначе тестовая сборка не компилируется;
  для `.gemini` / `.openAICompatible` значение бэкенда на результат не влияет.

## 9. LLMCooldownManagerTests (спека cooldown)

`run()` вызывает 4 теста. Чистая статическая функция
`LLMCooldownManager.rateLimitCooldown(from: HTTPURLResponse) -> (seconds: TimeInterval, isDaily: Bool)`;
фикстура — `HTTPURLResponse(url: groq-chat-completions, statusCode: 429, headerFields:)`.

1. **testDailyQuotaTakesPriority** — при `x-ratelimit-remaining-requests: 0`
   приоритет у окна requests: headers
   `{"x-ratelimit-remaining-requests": "0", "x-ratelimit-reset-requests": "2m59.56s",
   "retry-after": "2"}` → seconds **179.56**, isDaily **true**
   (это признак дневного лимита Groq);
   при `remaining-requests: 1` — берётся `retry-after` (`7.66`, isDaily false).
2. **testRetryAndTokenDurations** — парсинг durations: `"120ms"` → 0.12;
   `"1h2m3.5s"` → 3723.5; `x-ratelimit-reset-tokens: "8.25s"` → 8.25.
3. **testMalformedDurationsUseSafeFallback** — невалидные значения
   `"-3"`, `"nan"`, `"inf"`, `"1d"`, `"1h30"`, `""` → безопасный дефолт
   **60 c**, isDaily false.
4. **testPersistenceKeyIsStable** — `LLMCooldownManager.udKey(for: "openai/gpt-oss-20b")`
   == `"llm_cooldown_expiry_openai/gpt-oss-20b"` (ключ, по которому
   SettingsView читает expiry напрямую).

---

## 10. LiveAudioLevelNormalizerTests (спека аудио 20 §9)

`run()` вызывает 8 тестов. Чистая value-тип структура
`LiveAudioLevelNormalizer` (`normalizedLevel(forRMS:)`, `reset()`) — единственный
сюит, закрывающий прежнее противоречие «спека 01 заявляет покрытие, сюита нет».

1. **testConstantsMatchSpec** — все 13 констант (0.00001 / 18 / 8 / 3 / 0.12 /
   0.06 / 4 / 0.12 / 0.02 / 0.55 / 0.04 / 0.45 / 0.12) в точности.
2. **testSilenceStaysAtZero** — `rms = 0` → 0 на каждом из 10 вызовов.
3. **testNoiseGateSilencesQuietInput** — −54 дБ (внутри floor+3 дБ) →
   гейт 0.06 обнуляет, 10 вызовов подряд.
4. **testFirstLoudSampleUsesAttackBlend** — −6 дБ (rms 0.5) на свежем
   нормализаторе клампится в normalized 1.0 → первый вывод ровно 0.45.
5. **testActiveSpeechIsVisible** — −51.9 дБ: внутри speech-маржи, но ниже
   видимого пола 0.12 → bump до 0.12 (первый вывод 0.12·0.45); за 60 вызовов
   вывод сходится к ≥ 0.119.
6. **testAttackIsFasterThanRelease** — вход, растущий на +12 дБ/кадр, держит
   normalized в 1.0 → display > 0.99 за 40 кадров; один кадр тишины — спад
   ровно на release-бленд 0.12 (level·0.88) и > 0.45.
7. **testCeilingAdaptationKeepsLoudInputBelowFullScale** — постоянный −26 дБ
   (rms 0.05) поднимает peakCeiling → вывод стабилизируется в (0.5, 0.9),
   не прилипая к 1.0.
8. **testResetRestoresInitialState** — после громкого прогона `reset()` и тот
   же вход дают снова 0.45.

---

## 11. PostProcessingFallbackTests (спека 11 §4.5–4.7, §6)

`run()` вызывает 13 тестов. `PostProcessingService` с инъекцией транспорта
(`init(..., transport:)`) на скриптованном in-process моке (`ScriptedTransport`):
ответ выбирается по `model` из тела запроса, все вызовы записываются —
никакой сети. Асинхронные тесты — через `runAndWait` (semaphore + detached Task,
как в `LLMCooldownManagerTests`). Уникальные имена моделей на тест изолируют
состояние `LLMCooldownManager.shared`; 429 без заголовков даёт in-memory
кулдаун 60 c и не трогает UserDefaults.

Cleanup (`postProcess`, spec 11 §4.5):
1. **testCleanupRetriesOnRateLimitThenSucceeds** — primary 429 → fallback
   отвечает → результат fallback'а, prompt называет fallback-модель, вызовы
   `[primary, fallback]`.
2. **testCleanupThrowsWhenBothAttemptsAreRateLimited** — оба 429 →
   `PostProcessingError.rateLimited` (модель fallback), оба вызова.
3. **testCleanupRetriesOnEmptyOutput** — primary `"   "` → `emptyOutput` →
   fallback-текст возвращён, оба вызова.
4. **testCleanupThrowsWhenBothAttemptsReturnEmptyOutput** — оба пустые →
   `emptyOutput` после второй попытки.
5. **testCleanupEmptySentinelIsNotRetried** — literal `EMPTY` (санитайзер → "")
   возвращается пустым успехом, fallback НЕ вызывается — parity с референсом
   (пустая проверка до санитайзера), зафиксировано специально.
6. **testCleanupFallsBackToRawOnSuspectedInstructionExecution** — на «Write a
   short story…» обе модели отвечают «Sure, here's…» → guard срабатывает дважды
   → результат = raw транскрипт, prompt `""`, ровно 2 вызова.
7. **testCleanupDoesNotRetryNonRetryableErrors** — HTTP 500 →
   `requestFailed(500)`, ровно 1 вызов (fallback не тратится).
8. **testCleanupCircuitBreakerSkipsTheRequest** — обе модели в кулдауне →
   raw + `skippedCooldown == true` + prompt `""`, **0 вызовов**.

Command (`commandTransform`, spec 11 §4.6):
9. **testCommandPathRetriesOnRateLimit** — primary 429 → fallback →
   «Edited text», вызовы `[primary, fallback]`.
10. **testCommandPathHasNoInstructionGuard** — ассистентская преамбула в
    ответе принимается как есть (guard в command-пути не вызывается), 1 вызов.
11. **testCommandPathCircuitBreakerReturnsSelectedText** — кулдаун обеих →
    trimmed selectedText, prompt `""`, 0 вызовов; флага `skippedCooldown`
    (в отличие от cleanup) нет — по спеке 11 §6.

Translate (`translateVerbatim`, spec 11 §4.7):
12. **testTranslatePathRetriesOnEmptyOutput** — primary `"   "` → fallback
    «Parole sintetiche».
13. **testTranslatePathDoesNotRegisterCooldowns** — 429 → ретрай успешно; после
    `isInCooldown(primary/fallback) == false` — translate не пишет кулдауны.

---

## 12. AppSettingsDefaultsTests (спека 00 §2.2, пиннинг дефолтов)

`run()` вызывает 3 теста. AppState читает UserDefaults через константы
`AppSettingsDefaults`, так что смена дефолта в проде ломает сюит.

1. **testCommandModeIsDisabledByDefault** — `commandModeEnabled == false`
   (A-P1-1: свежая установка не должна превращать диктовку в Edit Mode).
2. **testManualModifierDefaultsToOption** — `commandModeManualModifierRawValue
   == "option"` (A-P2-1: Cmd коллирует с дефолтным toggle-биндингом).
3. **testOnDeviceLivePreviewIsEnabledByDefault** `[new]` —
   `AppSettingsDefaults.onDeviceLivePreviewEnabled == true` (ADR-0013:
   локальное live-превью в оверлее включено по умолчанию).

---

## 12a. PasteboardPolicyTests (спека 00 §4.9)

`run()` вызывает 4 теста для `Sources/PasteboardPolicy.swift`:

1. **testDetectsUniversalClipboardMarkers** — `com.apple.is-remote-clipboard`,
   `com.apple.remote-clipboard`, `com.apple.remote-clipboard.*` (без учёта
   регистра) распознаются как remote; локальные UTI и пустой буфер — нет.
2. **testShouldSnapshotSkipsRemoteAndDisabled** — `preserveClipboard == false`,
   board-level remote-маркер (до обращения к `pasteboardItems`) и item-level
   remote-маркер возвращают `false`; локальный или пустой буфер при
   `preserveClipboard == true` возвращают `true`.
3. **testShouldSkipLazyPromiseAndRemoteTypes** — пропускает remote-маркеры и lazy
   file promises (`com.apple.pasteboard.promised-*`,
   `com.apple.NSFilePromiseItemMetaData`, `Apple files promise pasteboard type`,
   `NSFilesPromisePboardType`), оставляя обычные локальные UTI.
4. **testTransientMarkerListPreservesAllFourConventions** — проверяет точный список
   и порядок 4 маркеров (`org.nspasteboard.TransientType`,
   `ConcealedType`, `AutoGeneratedType`, `de.petermaurer.TransientPasteboardType`).

---

## 12b. GigaAMTests (спека 10 §8, 22 §4a, ADR-0012) `[new]`

Файл `Tests/GigaAMTests.swift` `[new]`, `enum GigaAMTests` `[new]`; `run()` вызывает
18 тестов. Все проверки детерминированы: **без сети, без 483 МБ весов и без
реального аудио** — синтетические сигналы (синус 440 Гц, тишина,
псевдослучайный шум из фиксированного LCG-сида), синтетические
токены, скриптованный in-process `MockGigaAMBackend: GigaAMCoreMLBackend` (счётчики
вызовов `encode` / `decoderStep` / `joint`) и временные файлы в
`FileManager.default.temporaryDirectory/<UUID>` (удаляются в конце теста).

Mel front-end (`GigaAMMelExtractor`, спека 10 §8.3):
1. **testMelFrameCount** — `melFrameCount(sampleCount:)`: `0 → 0`, `319 → 0`,
   `320 → 1`, `32_000 → 199`, `480_000 → 2999`, `960_000 → 2999` (кап).
2. **testFeaturesShapeAndPadding** — `features(for:)` на 32 000 отсчётах синуса:
   `features.shape == [1, 64, 2999]`, `dataType == .float32`, `length.shape == [1]`,
   `length[0] == 199`, все значения `t ∈ 199..<2999` равны `0`, значения `t < 199`
   конечны; вход из 300 отсчётов → `GigaAMTranscriber.transcribe` возвращает `""`
   при **0** вызовов мок-бэкенда.
3. **testPeriodicHannWindow** — `periodicHannWindow()`: 320 значений, `w[0] == 0`,
   `w[160] == 1`, `w[80] ≈ 0.5` (±1e-6), симметрия `w[n] == w[320 − n]` (periodic, не
   symmetric-окно).
4. **testHTKMelFilterBank** — `htkMelFilterBank()`: `161 × 64` значений, все в
   `[0, 1]`; каждый из 64 фильтров имеет ненулевой коэффициент; `FB[0, *] == 0`
   (0 Гц) и `abs(FB[160, 63]) < 1e-6` (8000 Гц = верхняя граница; точное
   `== 0` запрещено: HTK round-trip `melToHzHTK(hzToMelHTK(8000))` даёт
   `8000.000000000002`, и в `Float` коэффициент ≈ `5.498e-15`); максимум фильтра `j`
   лежит в одном из двух бинов, соседних с `melToHzHTK(m_{j+1})`;
   `hzToMelHTK(700) == 2595 · log10(2)` (HTK-формулы §8.3, не Slaney).
5. **testLogClampUsesNaturalLog** — 32 000 нулевых отсчётов → каждое значение
   `logMelSpectrogram` равно `logf(1e-9)` (≈ −20.723 — натуральный логарифм с
   нижним клампом, не `log10`); синус 440 Гц (амплитуда 0.5) даёт конечные
   значения, не все равные `logf(1e-9)`, и все `≤ logf(1e9)`.
6. **testSilenceValleyChunking** — `chunkRanges(for:)`: 480 000 отсчётов → один кусок
   `0..<480_000`; 1 000 000 отсчётов шума с нулевой вставкой
   `440_000..<443_200` → первый разрез ровно `440_800` (раннее целиком тихое
   окно `440_000` + 800), куски смежны и покрывают `0..<1_000_000`, каждый
   `≤ 480_000`; склейка текстов кусков на моке — через одиночный пробел.

Токенайзер (спека 10 §8.6):
7. **testTokenizerDecode** — 1024 синтетических куска (`[0] = "<unk>"`,
   `[1] = "▁При"`, `[2] = "вет"`, `[3] = ","`, `[4] = "▁мир"`, остальные `"▁x<i>"`):
   `decode([1, 2, 3, 0, 4, 1024, -1])` == `"Привет, мир"` (skip `<unk>`, индексы вне
   `1..<1024`, `▁ → " "`, trim); 1023 куска → `init(pieces:)` бросает
   `TranscriptionError.localModelInvalid`.

Жадный RNN-T на мок-бэкенде (спека 10 §8.4–8.5):
8. **testGreedyDecodeBlankAndMultiSymbol** — `melFrames = 199` →
   `validEncodedFrames(melFrames: 199, encodedLength: 750) == 50`; скрипт joint: на
   `t = 0` — `[7, 9, 1024]`, далее `1024`: результат `[7, 9]`; `decoderStep` вызван
   ровно 3 раза (стартовый с токеном `1024` и нулевыми `h`/`c` + по одному на
   токен), blank не вызывает `DecoderStep`; `joint` вызван `3 + 49` раз;
   `h_in`/`c_in` каждого шага = `h_out`/`c_out` предыдущего.
9. **testGreedyDecodeCapsSymbolsPerStep** — joint всегда отдаёт `5`, `validFrames = 3`
   → ровно `30` токенов (`maxSymbolsPerStep = 10` на каждый `t`), `decoderStep`
   вызван `1 + 30` раз; `encodedLength` меньше формулы → берётся минимум, `0` →
   пустой результат без вызовов `joint`.
10. **testStrideSafeTensorAccess** — мок возвращает `encoded [1, 768, 750]` с
    нетривиальными `strides` (транспонированная раскладка
    `MLMultiArray(dataPointer:shape:dataType:strides:)`, `strides = [576_000, 1, 768]`) и
    значениями `c + 1000 · t`: `enc_t`, переданный в `joint`, содержит ровно
    `c + 1000 · t`; `logits [1, 1025]` со `strides = [2050, 2]` (через элемент) —
    `argmax` находит заданный индекс, ничья → меньший индекс; `features` с
    нестандартными `strides` читается через `float(at:in:)` без потерь.

Артефакты и установка (спека 22 §4a):
11. **testArtifactManifestMatchesRevision** — `GigaAMModelCatalog.artifacts.count == 11`,
    сумма `byteCount == 483_142_745 == totalByteCount`, каждый `sha256` — 64 символа
    `[0-9a-f]`, `relativePath` уникальны и совпадают с таблицей §4a.2 (включая
    размеры и хеши строк #5 и #7), `revision ==
    "4501b92b55f6a6d22adc2bbd3f58491b999e0d32"`, `remoteURL` каждого файла —
    `https://huggingface.co/smkrv/gigaam-v4-e2e-rnnt-coreml/resolve/<revision>/<relativePath>`.
12. **testChecksumRejectsOneByteCorruptionBeforeCompile** — синтетический staging из
    3 фейковых `.mlpackage` + 2 JSON (детерминированные байты, ожидаемые SHA-256
    считаются `CryptoKit` в тесте): `verifyArtifact` проходит;
    `installVerifiedArtifacts(…, compileModel:)` вызывает `compileModel` ровно 3 раза и
    только после проверки всех файлов; инверсия **одного байта** в любом
    файле (и отдельно — усечение на 1 байт) → `TranscriptionError.localModelInvalid`,
    `compileModel` вызван **0** раз, `Compiled/` не создан.

Маршрутизация и ошибки (спека 10 §1.1, §3, §8.7; 11 §11; 00 §2.10):
13. **testOnDeviceProviderRouting** — `AIProvider.onDevice.rawValue == "onDevice"`,
    `title == "On-Device (GigaAM-v4)"`, `sfSymbol == "waveform.and.mic"`;
    `migrate(stored: "onDevice", …) == .onDevice`, `migrate(stored: nil,
    transcriptionModel: "gigaam-v4-e2e-rnnt") == .onDevice`;
    `adjustedBatchModel(whisper, .onDevice) == "gigaam-v4-e2e-rnnt"`,
    `adjustedBatchModel(gigaam, .openAICompatible) == "whisper-large-v3"`,
    `adjustedBatchModel(gigaam, .gemini) == "gemini-3.5-transcribe"`,
    `adjustedLiveModel(_, .onDevice) == ""`; `skipsLLMCleanup(geminiTranscriptionMode:onDeviceLLMBackend:)`
    (параметр передаётся явно — дефолта нет) у `.onDevice`:
    `.none → true`, `.gemini` / `.openAICompatible → false`; `hasLLMBackend` у `.onDevice`
    + `.none` → `false`, у всех остальных → `true`; `OnDeviceLLMBackend.llmProvider`
    (`nil` / `.gemini` / `.openAICompatible`), `storageKey == "on_device_llm_backend"`;
    `GigaAMComputeMode.storageKey == "gigaam_compute_mode"`, `cpuExact` → оба
    `MLComputeUnits` `.cpuOnly`, `neuralEngine` → encoder `.cpuAndNeuralEngine`, head
    `.cpuOnly`; `handlesModel("  GigaAM-V4-E2E-RNNT ")` true, `handlesModel("whisper-large-v3")`
    false; `ModelConfiguration.transcriptionModels` содержит `"gigaam-v4-e2e-rnnt"`.
14. **testLocalTranscriptionServiceContract** — `TranscriptionService(apiKey: "",
    baseURL: "", transcriptionModel: "gigaam-v4-e2e-rnnt")` не бросает (тот же вызов
    с `whisper-large-v3` бросает `invalidBaseURL`); `transcriptionAttempts(forModel:)`:
    GigaAM → `1`, whisper → `3`; `effectiveTimeoutSeconds(forModel:configuredSeconds:)`:
    `(gigaam, 20) → 60`, `(gigaam, 90) → 90`, `(whisper, 20) → 20`;
    `transcribeWithRetries(attempts: 1)` с пустым результатом → ровно 1 вызов и
    `emptyTranscript`; `isRetryableTranscriptionError == false` для
    `.localModelNotInstalled`, `.localModelInvalid("x")`, `.localInferenceFailed("x")`;
    `isLocalModelError` — `true` для трёх локальных кейсов и `false` для остальных;
    `[new]` `timeoutError(forModel:timeoutSeconds:)`: `(gigaam, 60)` →
    `.localInferenceFailed("Transcription timed out — try again.")` с
    `isLocalModelError == true` и `isRetryableTranscriptionError == false`,
    `(whisper, 20)` → `.transcriptionTimedOut(20)` с `isLocalModelError == false`;
    `localizedDescription` локальных ошибок (в нижнем регистре, включая
    локальный таймаут) не содержит сетевых триггеров эвристик
    `formattedTranscriptionError` (`"offline"`, `"network"`, `"internet connection"`,
    `"not connected"`, `"cannot find host"`); `"timed out"` допустимо только в
    локальном таймауте, который `formattedTranscriptionError` перехватывает на
    шаге 0 по `isLocalModelError` до обращения к `NetworkMonitor.isOnline` —
    локальная ошибка не может превратиться в
    `"No internet — check connection"` даже без сети. (`AppState.swift` тянет AppKit и в тестовую
    компоновку не входит; контракт `formattedTranscriptionError` закреплён через
    `isLocalModelError` и инвариант текстов, спека 01 §4.1.)

Поддержка ОС и LLM-изоляция (спека 01 §2.1, §4.8; 00 §4.14; ADR-0012):
15. **testRuntimeSupportRequiresMacOS15** `[new]` —
    `GigaAMModelCatalog.minimumMacOSMajorVersion == 15`;
    `isRuntimeSupported(osMajorVersion:)`: `13 → false`, `14 → false`, `15 → true`,
    `26 → true`; `unsupportedRuntimeMessage == "On-device GigaAM-v4 requires macOS 15 or newer."`
    и в нижнем регистре не содержит `"offline"` / `"network"`;
    `unsupportedRuntimeHint == "Requires macOS 15 or later"`. Свойство
    `isRuntimeSupported` (через `#available`) в тесте не утверждается — зависит
    от ОС раннера.
16. **testOnDeviceNoneIsolatesLLMCredentials** `[new]` —
    `AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .none) == nil`;
    `.onDevice` + `.gemini` → `.gemini`, `.onDevice` + `.openAICompatible` →
    `.openAICompatible`; `.gemini` / `.openAICompatible` при любом бэкенде → `self`;
    для всех 3 × 3 комбинаций `(effectiveLLMProvider != nil) == hasLLMBackend`.
    Синтетические «сохранённые» значения `apiKey = "gsk_test_groq"`,
    `transcriptionAPIKey = "AIza_test_gemini"`, `apiBaseURL = "https://llm.example.invalid/v1"`:
    `AIProvider.resolveLLMBaseURL(provider: nil, apiBaseURL: <custom>) == ""`,
    `resolveLLMBaseURL(provider: nil, apiBaseURL: "") == ""`,
    `resolveLLMAPIKey(provider: nil, …) == ""` (и при пустом, и при custom `apiBaseURL`),
    то же `""` для `provider: .onDevice` и для
    `provider: AIProvider.onDevice.effectiveLLMProvider(onDeviceLLMBackend: .none)`;
    гибрид и облако не сломаны: `resolveLLMBaseURL(provider: .gemini, apiBaseURL: "") ==
    AIProvider.geminiValidationBaseURL`, `resolveLLMAPIKey(provider: .gemini, apiBaseURL: "", …) ==
    "AIza_test_gemini"`, `resolveLLMBaseURL(provider: .openAICompatible, apiBaseURL: "") ==
    AIProvider.defaultLLMBaseURL`, `resolveLLMBaseURL(provider: .openAICompatible,
    apiBaseURL: " https://llm.example.invalid/v1 ") == "https://llm.example.invalid/v1"`,
    `resolveLLMAPIKey(provider: .openAICompatible, …) == "gsk_test_groq"`. Ключи —
    выдуманные строки, не секреты.

Загрузка WAV (`GigaAMMelExtractor.loadSamples(from:)`, спека 10 §8.1; регрессия EOF
`AVAudioFile`) `[new]`. Синтетические 16-bit PCM WAV (синус) пишет приватный хелпер
`writeSyntheticPCM16WAV(to:sampleRate:channels:frameCount:)` во временный каталог
`FileManager.default.temporaryDirectory/<UUID>` (удаляется в конце теста); чанк
чтения — `65_536` кадров:
17. **testLoadSamples16kMonoPCM16WAV** `[new]` — быстрый путь `loadSamples(from:)`
    (16 kHz mono) на WAV короче одного чанка (`24_000` кадров) и длиннее одного
    чанка (`70_000` кадров > `65_536`) отрабатывает без ошибки EOF: число сэмплов
    ровно `24_000` / `70_000`, каждое значение конечно и лежит в `[-1, 1]`, пик
    `> 0.4` (амплитуда синуса сохранена).
18. **testLoadSamplesResamples48kStereoPCM16WAV** `[new]` — путь `AVAudioConverter`:
    48 kHz stereo WAV (`48_000` и `72_000` кадров > `65_536`) ресемплируется в
    16 kHz mono без ошибки EOF: число сэмплов `≈ 16_000` / `≈ 24_000` (допуск
    `± 512`), каждое значение конечно, пик `> 0.2`.

---

## 12c. GigaAMLiveTranscriptionTests (спека 10 §2, §8.7–8.8, ADR-0013) `[new]`

Файл `Tests/GigaAMLiveTranscriptionTests.swift` `[new]`,
`enum GigaAMLiveTranscriptionTests` `[new]`; `run()` вызывает **12** детерминированных
тестов **без сети и без 483 МБ весов**, используя инъекцию
`GigaAMLiveTranscriptionService.SampleTranscriber` `[new]` и ускоренный
`TimingConfiguration` `[new]` (малые `pollInterval` и cooldown, чтобы прогон
занимал доли секунды, и прокачка `RunLoop.main` для проверки доставки на main queue):

1. **testBackendContractsAndDefaults** `[new]` —
   `AppSettingsDefaults.onDeviceLivePreviewEnabled == true`;
   `GigaAMLiveTranscriptionService.preferredInputSampleRate == 16_000` и
   `providesFinalTranscript == false`;
   `GigaAMLiveTranscriptionService.TimingConfiguration.default` имеет
   `minInitialSamples == 8_000`, `silenceRMSThreshold == 0.008` и
   `minSpeechOnsetFrames == 8` `[new]` (именно здесь проверяется новое поле
   `minSpeechOnsetFrames`, чтобы тесты № 11 и № 12 не обращались к нему и
   оставались компилируемыми на `f673d315` для честного TDD Fail-First);
   `GeminiLiveTranscriptionService` и `RealtimeTranscriptionService` наследуют
   дефолты `RealtimeTranscriptBackend`: `preferredInputSampleRate == 24_000` и
   `providesFinalTranscript == true`.
2. **testAppendPCM16DecodingAndGuards** `[new]` —
   `appendPCM16(_:)` корректно декодирует Int16 LE (`-32768 → -1.0`, `0 → 0.0`,
   `16384 → 0.5`, `32767 → 32767 / 32768.0`, все в `[-1.0, 1.0)`);
   пустые `Data()`, 1-байтовый чанк (`count < 2`) и нечётный хвостовой байт
   отбрасываются безопасно; вызовы до `start()` и после `cancel()` игнорируются
   (0 вызовов `SampleTranscriber` для отброшенных данных).
3. **testSingleFlightCoalescingDropsIntermediateChunks** `[new]` —
   при медленном in-flight вызове `SampleTranscriber` (управляемом через
   синхронизацию/шлюз) серия последующих чанков не запускает параллельные прогоны
   (`maxConcurrentCalls == 1`) и не копит очередь: после завершения медленного
   прогона выполняется **не более одного** догоняющего прогона по полному
   актуальному буферу.
4. **testSilenceFilterRunsOnceAfterSpeechThenSkips** `[new]` —
   после речевых чанков (`hasSpeechActivity(...) == true`,
   `activeTailFrames >= minTailFrames` выше `effectiveThreshold`) серия тихих
   чанков (`hasSpeechActivity(...) == false`, `activeTailFrames < minTailFrames`)
   вызывает ровно **один** завершающий прогон (`settledAfterSpeech = true`),
   затем дальнейшие тихие чанки дают **0** новых вызовов `SampleTranscriber` до
   прихода нового громкого чанка (`hasSpeechActivity(...) == true`,
   `activeTailFrames >= minTailFrames`), который снова пробуждает декодирование.
5. **testPartialUpdatesStabilizedOnMainQueue** `[new]` —
   `onPartialUpdate` всегда доставляется на `Thread.isMainThread == true`;
   повторный идентичный текст подавляется (без дубликатов); пустая/пробельная
   строка от `SampleTranscriber` не затирает уже опубликованное непустое превью.
6. **testWindowRolloverOver30Seconds** `[new]` —
   при накоплении `> 480_000` сэмплов (> 30 с) с тихим провалом (silence valley)
   в `400_000..<480_000` сервис разрезает буфер через
   `GigaAMMelExtractor.chunkRanges`, фиксирует префикс в `LiveTranscriptAccumulator`,
   укорачивает активное окно до `<= 480_000` сэмплов (следующие вызовы
   `SampleTranscriber` получают `samples.count <= 480_000`), сразу декодирует
   хвост (`>= 320`) и публикует склеенный текст `"<префикс> <новый хвост>"`.
7. **testCooperativeCancellationAndCommitReturnsEmpty** `[new]` —
   `cancel()` и `commitAndAwaitFinal()` (возвращает `""`) мгновенно прерывают
   in-flight `SampleTranscriber` (внутри замыкания наблюдается `Task.isCancelled == true`),
   идемпотентны при повторных вызовах и гарантируют **0** поздних `onPartialUpdate`
   после `cancel()`.
8. **testRuntimeTranscribeSamplesMissingModel** `[new]` —
   `GigaAMModelRuntime(modelDirectory: <пустой temp-каталог>).transcribeSamples(samples, computeMode: .cpuExact)`
   на поддерживаемой ОС (macOS 15+) бросает `TranscriptionError.localModelNotInstalled`
   без падения (на macOS < 15 — `TranscriptionError.localModelInvalid` с
   `GigaAMModelCatalog.unsupportedRuntimeMessage`).
9. **testSilentRolloverDropsEntireSettledWindowWithoutDuplication** `[new]` —
   регрессия дублирования слов на тихом rollover (`> 480_000` сэмплов после речи):
   после речевого фрагмента и завершающего прогона (`settledAfterSpeech == true`,
   результат лежит в `accumulator.currentSegment`) длинная тишина
   (`> 480_000` сэмплов) сбрасывает весь учтённый снимок окна целиком через
   `consumePrefixFromActiveWindow(state.samples.count)` с одним
   `accumulator.endSegment()` и **0** вызовами `SampleTranscriber`; при последующей
   новой речи `SampleTranscriber` получает только новые сэмплы (без остатка
   прежнего речевого хвоста), а опубликованный текст склеивает прежний и новый
   сегменты ровно один раз без повтора слов (отдельно чистая тишина с начала
   записи `> 480_000` сэмплов также сбрасывается целиком без вызовов CoreML).
10. **testActiveRolloverWithEmptyPrefixClearsStaleInterim** `[new]` —
    регрессия застревания устаревшего `currentSegment` при активном rollover с
    пустым текстом префикса: когда в `accumulator.currentSegment` уже лежит
    прежний interim-текст, а при переполнении `> 480_000` сэмплов декодирование
    отрезанного префикса `0..<cut` возвращает пустую строку `""`, сервис
    безусловно вызывает `accumulator.feedFinal("")` перед `accumulator.endSegment()`,
    очищая старый `currentSegment` вместо его фиксации в коммитнутой истории, и
    после декодирования остатка `workingSamples` старый interim-текст не
    дублируется в опубликованном превью.
11. **testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference** `[new]` —
    регрессия ложного первого слова на старте записи от щелчка клавиши хоткея,
    сигнала `Tink` и фонового комнатного шума (OMF-4): использует ускоренные
    `pollInterval: 0.005`, `minCooldownSeconds: 0.005`,
    `maxCooldownSeconds: 0.02` при дефолтных `minInitialSamples` (`8_000`),
    `minStepSamples` (`4_800`), `silenceRMSThreshold` (`0.008`) — тест **не**
    обращается к новому полю `minSpeechOnsetFrames` (оно проверяется в тесте № 1),
    чтобы при переносе на базовый коммит `f673d315` сьют компилировался и тест
    падал именно на проверке числа вызовов `sampleTranscriber` (TDD Fail-First):
    - стартовый клик/`Tink` (`60 мс` = 3 фрейма по 320 сэмплов) амплитудой
      `>= 0.1` RMS (`Int16(8_000)` ≈ `0.244`) и фоновый комнатный шум
      `≈ 0.004` RMS (`Int16(130)`) дают **0** вызовов `sampleTranscriber`;
    - после `>= 1.5 с` (`>= 24_000` сэмплов) того же комнатного шума `≈ 0.004`
      RMS (чтобы стартовый клик вышел за пределы окна `onsetLookbackFrames = 75`
      и `3 + 5 = 8` фреймов не сложились в одном окне) одиночный короткий стук
      (`100 мс` = 5 фреймов) амплитудой `>= 0.1` RMS (`Int16(8_000)`) и
      последующий комнатный шум также дают **0** вызовов `sampleTranscriber`;
    - последующая реальная речь амплитудой `>= 0.1` RMS (`Int16(8_000)`)
      длительностью `>= 12` фреймов (`>= 240 мс`) запускает `sampleTranscriber`,
      причём переданный буфер сохраняет накопленные сэмплы (при возврате `false`
      на `!hasSeenSpeech` сэмплы из `activeWindowSamples` не удаляются до silent
      rollover `> 480_000`, чтобы первый согласный звук не обрезался).
12. **testElevatedRoomNoiseSettlesAfterSpeechPause** `[new]` —
    регрессия адаптивной шумовой полки при повышенном комнатном шуме (OMF-4):
    использует те же ускоренные `pollInterval: 0.005`,
    `minCooldownSeconds: 0.005`, `maxCooldownSeconds: 0.02` при дефолтных
    `minInitialSamples`, `minStepSamples`, `silenceRMSThreshold` и **не**
    обращается к новому полю `minSpeechOnsetFrames` (проверяется в тесте № 1),
    чтобы при переносе на `f673d315` сьют компилировался и тест падал именно на
    проверке числа вызовов `sampleTranscriber` (TDD Fail-First):
    - на стационарном комнатном шуме `≈ 0.012` RMS (`Int16(393)` — выше и
      старого `0.002`, и нового статического `0.008`, чтобы проверялась именно
      адаптивная полка `3× p15`, `effectiveThreshold = max(silenceRMSThreshold,
      min(min(p15All, p15Recent), 0.020) * 3.0)`) сервис удерживает **0**
      вызовов `sampleTranscriber`;
    - последующая реальная речь амплитудой `>= 0.1` RMS (`Int16(8_000)`)
      запускает инференс;
    - последующие **6 шагов паузы** с тем же стационарным шумом `0.012` RMS
      вызывают ровно **1** завершающий прогон (`settledAfterSpeech = true`) и
      **0** лишних вызовов `sampleTranscriber`.

---

## 13. Матрица «сьют → продакшн-файл»

| Сьют | Тестирует (продакшн) | Спека |
|---|---|---|
| `SemanticVersionTests` | `Sources/SemanticVersion.swift` | 31 |
| `OverlayTextFitterTests` | `Sources/OverlayTextFit.swift` | 30 |
| `PasteGateTests` | `Sources/PasteGate.swift` | 00, ADR-0009 |
| `PasteboardPolicyTests` | `Sources/PasteboardPolicy.swift` | 00 §4.9, ADR-0011 |
| `ShortcutCoreTests` | `Sources/ShortcutCore/` (ShortcutMatcher, ShortcutModels, DictationShortcutSessionController, ShortcutValidation, ShortcutBinding) | 2x (шорткаты) |
| `TranscriptTextCoreTests` | `Sources/TranscriptTextCore.swift` | 2x |
| `ModelConfigurationTests` | `Sources/ModelConfiguration.swift` | 2x |
| `ModelListServiceTests` | `Sources/ModelListService.swift` | 30 |
| `AppContextServiceTests` | `Sources/AppContextService.swift` (+ModelConfiguration) | 2x |
| `GeminiTranscriptionTests` | `Sources/GeminiTranscription.swift` | 2x |
| `GeminiLiveTranscriptionTests` | `Sources/GeminiLiveTranscription.swift` | 2x |
| `LLMCooldownManagerTests` | `Sources/LLMCooldownManager.swift` (+PostProcessingService: circuit breaker / cooldown-skip) | 2x |
| `TranscriptionServiceTests` | `Sources/TranscriptionService.swift` (validateAPIKey / ValidateOutcome, 01 §4.1) | 2x |
| `LiveAudioLevelNormalizerTests` | `Sources/LiveAudioLevelNormalizer.swift` | 20 §9 |
| `LiveFinishDecisionTests` | `Sources/GeminiLiveTranscriptionService.swift` / `RealtimeTranscriptionService.swift` | 10, ADR-0002 |
| `LiveTranscriptAccumulatorTests` | `Sources/LiveTranscriptAccumulator.swift` | 10 §6.7 |
| `PostProcessingFallbackTests` | `Sources/PostProcessingService.swift` (fallback-матрицы, transport-инъекция) | 11 §4.5–4.7, §6 |
| `AppSettingsDefaultsTests` | `Sources/AppSettingsDefaults.swift` (читается AppState) | 00 §2.2 |
| `SpeechHeuristicsTests` | `Sources/SpeechHeuristics.swift` | 10 §7.3, ADR-0004 |
| `AIProviderTests` | `Sources/AIProvider.swift` (миграция/подстройка моделей/скип cleanup) | 30 §6.3 |
| `GigaAMTests` `[new]` | `Sources/GigaAMModelCatalog.swift`, `GigaAMMelExtractor.swift`, `GigaAMTokenizer.swift`, `GigaAMTranscriber.swift`, `GigaAMModelManager.swift` `[new]` (+ `AIProvider.swift`, `TranscriptionService.swift`, `ModelConfiguration.swift`: маршрутизация `onDevice`) | 10 §8, 22 §4a, ADR-0012 |
| `GigaAMLiveTranscriptionTests` `[new]` | `Sources/GigaAMLiveTranscriptionService.swift` `[new]`, `Sources/RealtimeTranscriptBackend.swift`, `Sources/GigaAMTranscriber.swift` (`transcribeSamples`), `Sources/AppSettingsDefaults.swift` | 10 §2, §8.7–8.8, ADR-0013 |

---

## Чек-лист реализации тестов

- [ ] TestMain `@main` вызывает 22 сьюта в фиксированном порядке (`OverlayTextFitterTests` — первым, `GigaAMTests` `[new]` и `GigaAMLiveTranscriptionTests` `[new]` — сразу после `GeminiTranscriptionTests`), печатает `OmniFlowTests passed`
- [ ] TestSupport: expect / expectEqual / expectApproximatelyEqual (accuracy 1e-6) на fatalError c #filePath/#line
- [ ] Каждый сьют — enum со static run() и приватными test-функциями
- [ ] SemanticVersion: 4 теста §2, включая каноническую цепочку prerelease
- [ ] ShortcutCore: 17 тестов §3 — lifecycle bare-Fn, specificity, side-specific Right Option, exact-modifier (прямые + через reducer), repeat-guard, copyAgain leading edge, backendReset, миграция/id, конфликты, 3 lifecycle контроллера, валидация `Paste Again`/Edit Mode (`ShortcutValidation`), `hasPressedShortcutInputs` (голые/составные `.modifierKey` и `permittedAdditionalExactMatchModifiers`)
- [ ] TranscriptTextCore: 9 тестов §4 — парсер JSON/fallback/invalid, подавление галлюцинаций по no_speech_prob, санитайзеры трёх режимов, instruction guard (5 кейсов), press-enter парсер (regex 00 §4.7, 9 кейсов)
- [ ] ModelConfiguration: алиасы, стабильные конфиги (4096/low/none), целостность списков, stripThinkTags
- [ ] AppContextService: summary = первые 2 предложения для Qwen, strip <think>, no-op для не-Qwen, отсутствие deprecated моделей, reasoning off
- [ ] GeminiTranscription: роутинг, подмена Groq-URL, smart/verbatim-mode тело, словарь (дедуп/кап 1000/omit пустого), парсер transcript, failureMessage с массив-обёрткой
- [ ] GeminiLive: роутинг без пересечений, socketURL fallback + drop query, setup-фрейм (models/, SMART/VERBATIM, vocabulary), 24 kHz mime, классификация серверных фреймов + junk
- [ ] LLMCooldownManager: дневной лимит приоритетен (179.56/true), durations, fallback 60 c, стабильный udKey, circuit breaker (effectivePrimary == nil при двух моделях в кулдауне), cooldown-skip возвращает raw transcript c `skippedCooldown == true`
- [ ] TranscriptionService: пустой ключ → `.invalidKey` без сети; статусы 200/401/403 → valid/invalidKey/invalidKey; 429/5xx → `.unavailable` c friendly-текстом; unreachableMessage различает таймаут
- [ ] LiveAudioLevelNormalizer: 13 констант, гейты (0/0.06), bump 0.12, атака 0.45 против релиза 0.12, ceiling-адаптация, reset (§10)
- [ ] PostProcessingFallback: cleanup 429/empty/suspected → fallback/raw, 500 не ретраится, circuit breaker без запросов; command — без guard и без флага skippedCooldown; translate — ретрай без записи кулдаунов (§11)
- [ ] AppSettingsDefaults: command mode `false`, manual modifier `option`, `onDeviceLivePreviewEnabled == true` `[new]` (§12)
- [ ] PasteboardPolicy: 4 теста §12a — маркеры Universal Clipboard, пропуск snapshot для remote и при отключённом preserveClipboard, фильтрация lazy file promises, 4 transient-маркера (§12a)
- [ ] AIProvider: миграция по модели, batch/live-подстройка при смене провайдера, skipsLLMCleanup по режиму smart/verbatim (§8d)
- [ ] `[new]` GigaAM: 18 тестов §12b — mel (`32_000 → 199`, `480_000 → 2999`, `< 320 → 0`, `[1, 64, 2999]`, Hann, 64 HTK, `ln(clamp)`), silence-valley chunking, токенайзер, жадный RNN-T на моке (blank / multi-symbol / кап 10 / strides), манифест 11 файлов `483_142_745` B, SHA-256 с отказом на 1 байте до компиляции, маршрутизация `onDevice` / `OnDeviceLLMBackend`, `TranscriptionService` без ключа и URL, `attempts == 1`, non-retryable локальные ошибки, защита от подмены на «No internet», `isRuntimeSupported(osMajorVersion:)` (`13/14 → false`, `15/26 → true`), `effectiveLLMProvider` и пустые LLM-URL/ключ при `onDevice + none`, загрузка синтетических PCM16 WAV через `GigaAMMelExtractor.loadSamples(from:)` без ошибки EOF (`testLoadSamples16kMonoPCM16WAV`: 16 kHz mono `24_000` / `70_000` кадров; `testLoadSamplesResamples48kStereoPCM16WAV`: 48 kHz stereo `48_000` / `72_000` кадров → 16 kHz mono)
- [ ] `[new]` GigaAMLiveTranscriptionTests: 12 тестов §12c — контракты `RealtimeTranscriptBackend` (`16_000`/`false` vs `24_000`/`true`), `TimingConfiguration.default` (`minInitialSamples == 8_000`, `silenceRMSThreshold == 0.008`, `minSpeechOnsetFrames == 8` `[new]`) и `AppSettingsDefaults.onDeviceLivePreviewEnabled == true`; `appendPCM16` (Int16 LE → Float32 `[-1, 1)`, пустые/нечётный байт/до start/после cancel); single-flight coalescing / drop-while-busy; фильтр тишины через `hasSpeechActivity(...)` (`activeTailFrames >= minTailFrames`: ровно 1 завершающий прогон после речи → 0 на тишине → пробуждение на голосе); стабилизация `onPartialUpdate` на main queue (без дублей и пустой перезаписи); rollover `> 480_000` через silence-valley + `LiveTranscriptAccumulator`; кооперативная отмена `cancel()` / `commitAndAwaitFinal() == ""` без поздних `onPartialUpdate`; `GigaAMModelRuntime.transcribeSamples(_:computeMode:)` (`localModelNotInstalled` на пустом каталоге); `testSilentRolloverDropsEntireSettledWindowWithoutDuplication` `[new]` (полный сброс settled-окна на тихом rollover без дублирования слов и 0 вызовов CoreML на тишине); `testActiveRolloverWithEmptyPrefixClearsStaleInterim` `[new]` (безусловный `feedFinal(prefixText)` перед `endSegment()` при пустом префиксе); `testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` `[new]` (0 вызовов на клике/`Tink` 60 мс и стуке 100 мс `Int16(8_000)`, разделённых `>= 1.5 с` шума `Int16(130)` ≈ 0.004 RMS, старт на речи `>= 240 мс` без обрезания сэмплов, без обращения к `minSpeechOnsetFrames` для TDD Fail-First на `f673d315`); `testElevatedRoomNoiseSettlesAfterSpeechPause` `[new]` (адаптивная полка `3× p15` на стационарном шуме `Int16(393)` ≈ 0.012 RMS: 0 ложных стартов на шуме, декодирование речи `Int16(8_000)` и ровно 1 завершающий прогон за 6 шагов паузы, без обращения к `minSpeechOnsetFrames` для TDD Fail-First на `f673d315`)
- [ ] Тесты без сети и без AppKit-зависимостей; компоновка только с TEST_PRODUCTION_SOURCES (спека 33)

---

## Новые сущности / New Entities

| Сущность | Раздел |
|---|---|
| `Tests/GigaAMLiveTranscriptionTests.swift`, `enum GigaAMLiveTranscriptionTests` (12 тестов, включая № 9 `testSilentRolloverDropsEntireSettledWindowWithoutDuplication` `[new]`, № 10 `testActiveRolloverWithEmptyPrefixClearsStaleInterim` `[new]`, № 11 `testStartupTransientClickAndRoomNoiseDoNotTriggerPrematureInference` `[new]` и № 12 `testElevatedRoomNoiseSettlesAfterSpeechPause` `[new]`), вызов `GigaAMLiveTranscriptionTests.run()` в `TestMain` `[new]` | §1.1, §12c, §13 |
| `AppSettingsDefaultsTests.testOnDeviceLivePreviewIsEnabledByDefault` (`AppSettingsDefaults.onDeviceLivePreviewEnabled == true`) `[new]` | §12 |
| проверяемые продакшн-сущности ADR-0013: `GigaAMLiveTranscriptionService`, `SampleTranscriber`, `TimingConfiguration` (включая `minSpeechOnsetFrames` `[new]`), константы `speechFrameSamples` `[new]`, `onsetLookbackFrames` `[new]`, `maxEstimatedNoiseFloorRMS` `[new]`, `noiseFloorMultiplier` `[new]`, `frameRMSValues(of:)` `[new]`, `hasSpeechActivity(in:tailCount:hasSeenSpeech:)` `[new]`, `RealtimeTranscriptBackend.preferredInputSampleRate` / `providesFinalTranscript`, `GigaAMModelRuntime.transcribeSamples(_:computeMode:)`, `AppSettingsDefaults.onDeviceLivePreviewEnabled` `[new]` | §12, §12c, §13 |
| `Tests/GigaAMTests.swift`, `enum GigaAMTests` (18 тестов, включая `testLoadSamples16kMonoPCM16WAV` и `testLoadSamplesResamples48kStereoPCM16WAV`), вызов `GigaAMTests.run()` в `TestMain` `[new]` | §1.1, §12b |
| тесты 15 `testRuntimeSupportRequiresMacOS15` и 16 `testOnDeviceNoneIsolatesLLMCredentials` `[new]` | §12b |
| тестовый двойник `MockGigaAMBackend: GigaAMCoreMLBackend` (private в `GigaAMTests.swift`) `[new]` | §12b |
| `static func GigaAMMelExtractor.hzToMelHTK(_ hz: Double) -> Double`, `static func GigaAMMelExtractor.melToHzHTK(_ mel: Double) -> Double` `[new]` (тест 4) | §12b |
| проверяемые продакшн-сущности: `GigaAMModelCatalog`, `GigaAMArtifactFile`, `GigaAMComputeMode`, `GigaAMMelExtractor`, `GigaAMMelFeatures`, `GigaAMTokenizer`, `GigaAMCoreMLBackend`, `GigaAMTranscriber`, `GigaAMModelManager` `[new]` | §12b, §13 |
| `AIProvider.onDevice`, `OnDeviceLLMBackend`, обязательный параметр `onDeviceLLMBackend` у `skipsLLMCleanup`, `TranscriptionError.local*`, `isLocalModelError`, `transcriptionAttempts(forModel:)`, `effectiveTimeoutSeconds(forModel:configuredSeconds:)`, `timeoutError(forModel:timeoutSeconds:)` `[new]` | §8d, §12b |
| `AIProvider.effectiveLLMProvider(onDeviceLLMBackend:)`, `AIProvider.defaultLLMBaseURL`, `AIProvider.resolveLLMBaseURL(provider:apiBaseURL:)`, `AIProvider.resolveLLMAPIKey(provider:apiBaseURL:apiKey:transcriptionAPIKey:)`, `GigaAMModelCatalog.minimumMacOSMajorVersion` / `isRuntimeSupported(osMajorVersion:)` / `unsupportedRuntimeMessage` / `unsupportedRuntimeHint` `[new]` | §12b |
