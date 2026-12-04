# ADR — Architecture Decision Records

Каталог значимых архитектурных и продуктовых решений OmniFlow. Формат —
короткие иммутабельные записи (Status / Context / Decision / Consequences);
живые детали остаются в `docs/spec/*`, здесь — «почему так».

| ADR | Статус | Решение |
|---|---|---|
| [0001](0001-cleanroom-rewrite.md) | accepted | Чистовая переписка OmniFlow с нуля вместо форка апстрима |
| [0002](0002-gemini-live-first.md) | accepted | Live-канал включается сразу; адаптивный финиш без turnComplete |
| [0003](0003-rate-limits-fail-fast.md) | accepted | 429/4xx — fail fast, ретраи только транзиентных ошибок |
| [0004](0004-empty-recording-gate.md) | accepted | Гейт пустой записи до провайдера (длительность/речь/пик) |
| [0005](0005-overlay-single-card.md) | accepted | Один оверлей-карточка (порт OverlayForm.cs), стили удалены |
| [0006](0006-provider-fork.md) | accepted | Провайдер — явная развилка; у Gemini нет LLM-постобработки |
| [0007](0007-settings-ia-redesign.md) | accepted | Настройки: 7 вкладок, UI-кит, меню — быстрые действия, мастер 7 шагов |
| [0008](0008-branding.md) | accepted | Новая иконка «волна → текст», GitHub-промо убрано из UI |
| [0009](0009-paste-target-gate.md) | accepted | Верификация цели вставки перед Cmd+V/Ctrl+V; упавший Edit-трансформ не вставляет |
| [0010](0010-gemini-transcription-mode.md) | accepted | Режим транскрипции Gemini smart/verbatim настраиваемый; verbatim идёт в OmniFlow cleanup |
| [0011](0011-local-pasteboard-handoff-isolation.md) | accepted | Временная запись и откат буфера диктовки изолированы на текущем Mac (.currentHostOnly), remote Universal Clipboard и file promises не вычитываются |
| [0012](0012-on-device-gigaam-v4-coreml.md) | accepted | Локальное распознавание речи GigaAM-v4 E2E RNN-T (CoreML) как третий режим провайдера onDevice с опциональным OnDeviceLLMBackend и SHA-256 проверкой весов |
| [0013](0013-on-device-gigaam-live-preview.md) | accepted | Локальное потоковое live-превью в оверлее для On-Device (GigaAM-v4) через 16 кГц PCM16 и single-flight CoreML с финалом по WAV |
Дерево принятия решений: [decision-tree.md](decision-tree.md).

Правило: новое значимое решение → новый файл `NNNN-kebab-title.md` + строка
в индексе + ссылка из дерева. Изменение решения → новый ADR, ссылающийся на
старый (старый получает статус superseded by NNNN), история не переписывается.
