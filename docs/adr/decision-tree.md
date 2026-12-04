# Дерево принятия решений

Точки, где поведение выбирается явно, со ссылками на ADR и спеки.

## Рантайм-путь диктовки

```mermaid
flowchart TD
    S[Хоткей сработал] --> G{Гейт пустой записи<br/>ADR-0004}
    G -- "тап / тишина / <0.3 c речи" --> L[Локально: Nothing to transcribe<br/>без сети, <1 c]
    G -- речь есть --> P{ai_provider<br/>ADR-0006}
    P -- gemini --> LIVE{Live включён?}
    P -- openai-compatible --> RT[OpenAI Realtime / батч<br/>спека 10 §3, §5]
    P -- "onDevice [new]" --> LOC["GigaAM-v4 CoreML локально<br/>live-превью 16 кГц (ADR-0013) + финал из WAV<br/>без WebSocket, 1 попытка<br/>ADR-0012, спека 10 §8"]
    LOC --> OB{"OnDeviceLLMBackend [new]"}
    OB -- none --> OUTL["Вставка как есть<br/>.builtInProviderCleanup<br/>без контекста/Edit/перевода"]
    OB -- "gemini / openAICompatible" --> M
    LIVE -- да --> LF[Адаптивный финиш<br/>ADR-0002]
    LIVE -- нет --> B[Gemini batch<br/>спека 10 §4]
    LF --> R{Live дал текст?}
    R -- да --> C{skipsLLMCleanup?<br/>gemini + smart}
    R -- нет --> B
    B --> C
    RT --> C
    C -- "gemini + smart" --> OUT[Вставка как есть<br/>.builtInProviderCleanup]
    C -- "иначе / verbatim" --> M{Макрос?}
    M -- да --> OUTM[Payload без LLM]
    M -- нет --> CL{preserve_exact_wording?}
    CL -- да --> OUTW[Дословно / перевод verbatim]
    CL -- нет --> LLM[LLM cleanup + guard<br/>спека 11]
    LLM -- 429/4xx --> FF[Fail fast + cooldown<br/>ADR-0003]
    FF --> RECOVER[История: Retry / Paste Last Recording]
    LLM -- ok --> OUT2[Вставка очищенного]
    OUT --> PB["Буфер .currentHostOnly<br/>без чтения Handoff, ADR-0011"]
    OUTL --> PB
    OUT2 --> PB
    PB --> GATE{Гейт цели вставки<br/>ADR-0009}
    GATE -- "фокус на месте / выделение совпало" --> V[Cmd+V / Ctrl+V]
    GATE -- "фокус ушёл / выделение изменилось" --> SKIP[Отмена: транскрипт на буфере<br/>ручная вставка]
```

## Выбор решения по вопросу

| Вопрос | ADR | Короткий ответ |
|---|---|---|
| Форк или переписка? | 0001 | Переписка, спеки — источник правды |
| Ждать ли turnComplete от Gemini Live? | 0002 | Нет — адаптивный финиш по тишине interim |
| Ретраить ли 429 с аудио? | 0003 | Никогда; только транзиентные ошибки ×3 |
| Звать ли провайдера для пустой записи? | 0004 | Нет — локальный гейт |
| Какой оверлей показывать? | 0005 | Один, карточка 480×64 |
| Прогонять ли Gemini-транскрипт через LLM? | 0006 / 0010 | В smart — нет (cleanup встроен); в verbatim — да, через OmniFlow cleanup |
| Куда класть новую настройку? | 0007 | Вкладка по ментальной модели, не General |
| Показывать ли GitHub-промо/звёзды в UI? | 0008 | Нет |
| Вставлять ли вслепую? | 0009 | Нет — гейт цели: фокус + выделение перечитываются перед нажатием |
| Синхронизировать ли временный буфер диктовки через Handoff? | 0011 | Нет — .currentHostOnly + writeObjects; remote Universal Clipboard и lazy promises не снэпшотятся |
| Можно ли диктовать без ключа и сети? `[new]` | 0012 | Да — `AIProvider.onDevice` `[new]`: GigaAM-v4 через CoreML на Mac, аудио не уходит с машины |
| Прогонять ли локальный транскрипт через LLM? `[new]` | 0012 | Только при `OnDeviceLLMBackend` `[new]` = `gemini` / `openAICompatible`; при `none` — нет, пунктуация и регистр встроены в модель |
| Что делают Edit Mode / Output Language / Context без LLM-бэкенда? `[new]` | 0012 / 0009 | Edit Mode — сразу ошибка без сети и без вставки; перевод пропускается (фолбэк на исходник); контекст не снимается |
| Ставить ли веса без проверки целостности? `[new]` | 0012 | Нет — размер + SHA-256 всех 11 файлов (`483_142_745` B) до `MLModel.compileModel(at:)` |
| CPU или Neural Engine? `[new]` | 0012 | Дефолт `GigaAMComputeMode.cpuExact` `[new]`; `.neuralEngine` — только энкодер, голова RNN-T всегда на CPU |
| Показывать ли локальное live-превью во время диктовки на GigaAM-v4? `[new]` | 0013 | Да (дефолт `on_device_live_preview_enabled = true` `[new]`) — `GigaAMLiveTranscriptionService` `[new]` (16 кГц PCM16, single-flight, без сети); финал всегда по WAV (`providesFinalTranscript == false` `[new]`) |

## Новые сущности / New Entities

- `AIProvider.onDevice` `[new]` — ветка `onDevice` диаграммы (ADR-0012).
- `enum OnDeviceLLMBackend` `[new]` — узел выбора LLM-бэкенда.
- `enum GigaAMComputeMode` `[new]` — профиль CPU / Neural Engine.
- `GigaAMLiveTranscriptionService` `[new]` — локальное live-превью 16 кГц во время записи (`on_device_live_preview_enabled` `[new]`, `providesFinalTranscript == false` `[new]`, ADR-0013).
