# ADR-0011: Изоляция буфера диктовки от Universal Clipboard (Handoff)

- Статус: accepted (2026-11-29)
- Контекст: когда пользователь копирует данные на другом устройстве Apple под
  тем же iCloud-аккаунтом, macOS помещает на `NSPasteboard.general` ленивые
  метаданные Universal Clipboard (`com.apple.is-remote-clipboard`), не скачивая
  сам контент до первого обращения к данным. Прежний `PreservedPasteboardSnapshot`
  в `Sources/AppState.swift` безусловно обращался к `pasteboard.pasteboardItems`
  и вычитывал `string(forType:)`, `propertyList(forType:)` и `data(forType:)` для
  каждого типа на главном потоке. При каждой диктовке или `Paste Again` это
  принудительно запускало синхронную загрузку с другого Mac («Вставка с ...
  Подключение...») и вешало UI. Вдобавок `writeTranscriptToPasteboard` и
  отложенный откат `restore(to:)` через 1.0 с использовали `clearContents()` /
  `declareTypes(_:owner:)` без `.currentHostOnly`: 4 маркера
  `org.nspasteboard.*` / `de.petermaurer.TransientPasteboardType` скрывают запись
  только от локальных clipboard-менеджеров и игнорируются Handoff, поэтому
  временные транскрипты и восстановленный буфер перепрыгивали на соседний Mac
  и возвращались обратно новым `com.apple.is-remote-clipboard`.

## Решение

1. **Чистая политика без AppKit**: в `Sources/PasteboardPolicy.swift` выделен
   `enum PasteboardPolicy` (`remoteClipboardTypeRawValues`,
   `lazyPromiseTypeRawValues`, `transientMarkerTypeRawValues`,
   `isRemoteClipboard(typeRawValues:)`, `shouldSnapshotClipboard(...)`,
   `shouldSkipSnapshotType(_:)`), покрытый 4 детерминированными юнит-тестами
   в `Tests/PasteboardPolicyTests.swift`.
2. **Проверка типов до чтения `pasteboardItems`**: `PreservedPasteboardSnapshot.init?(pasteboard:)`
   сначала читает только `pasteboard.types` и проверяет
   `PasteboardPolicy.shouldSnapshotClipboard(...)`. При обнаружении remote
   Universal Clipboard на уровне доски или отдельного `item` снимок отменяется
   (`nil` + безопасный статичный лог `clipboard snapshot skipped (remote or
   promised pasteboard)` без пользовательских данных и путей), не вызывая
   Handoff-загрузку. Если непустой локальный буфер после фильтрации ленивых типов
   не дал ни одного безопасного представления, `init?` также возвращает `nil`
   (предотвращая затирание содержимого пустым откатом).
3. **Пропуск lazy file promises**: `PreservedPasteboardItem.init(item:)`
   отфильтровывает `com.apple.is-remote-clipboard`, `com.apple.remote-clipboard*`,
   `com.apple.pasteboard.promised-*`, `com.apple.NSFilePromiseItemMetaData`,
   `Apple files promise pasteboard type` и `NSFilesPromisePboardType`.
4. **Локальность для текущего Mac (`.currentHostOnly`)**: и
   `writeTranscriptToPasteboard`, и `PreservedPasteboardSnapshot.restore(to:)`
   вызывают `pasteboard.prepareForNewContents(with: .currentHostOnly)` и пишут
   данные через `NSPasteboardItem` + `pasteboard.writeObjects(...)` (без
   `declareTypes(_:owner:)`, который эквивалентен `clearContents()` и сбрасывает
   `.currentHostOnly`). При `keepDictationInClipboardHistory == false` все 4
   transient-маркера записываются на тот же `NSPasteboardItem`.
5. **Явные действия копирования не ограничены**: кнопки Copy в UI (`UITheme.swift`),
   меню истории (`MenuBarView.swift`), `retryItemSucceeded` и вставка в словарь
   (`AppState+AddVocabularyButton.swift`) намеренно остаются глобальными;
   `copyLastTranscriptToPasteboard` (`Paste Again`) использует
   `writeTranscriptToPasteboard` и наследует локальную изоляцию.

## Последствия и откат

- Содержимое Universal Clipboard с другого устройства перед диктовкой не
  сохраняется и не восстанавливается после вставки — осознанный компромисс,
  чтобы никогда не запускать сетевую/Bluetooth-передачу Handoff в момент
  диктовки. Локальный буфер по-прежнему восстанавливается через 1.0 с при
  неизменном `changeCount`.
- Временные транскрипты и локальные откаты больше не уходят по Continuity на
  другие устройства Apple.
- Откат: изменения кода сосредоточены в коммите `b388ce4`
  (`git revert b388ce4`).
- Синхронизированные спеки: `00-architecture.md` (§1.7, §4.9, §5),
  `01-contracts.md` (§1, §2.1), `32-tests.md` (§1, §12a, §13), `33-build.md`
  (§1).
