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
