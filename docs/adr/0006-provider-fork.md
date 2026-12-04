# ADR-0006: Провайдер — первичная развилка (Gemini ⇄ OpenAI-compatible)

- Статус: accepted (2026-11-03; уточнён ADR-0010: пропуск LLM-cleanup —
  только в режиме транскрипции `smart`, при `verbatim` cleanup OmniFlow
  работает; пункты ниже про «у Gemini нет LLM-постобработки» читать в этой
  оговорке; расширен ADR-0012 (2026-12-04): развилка получила третий,
  локальный режим `onDevice` `[new]` — GigaAM-v4 через CoreML с опциональным
  LLM-бэкендом `OnDeviceLLMBackend` `[new]`; текст решения ниже описывает
  исходную двухвариантную развилку и не переписывается)
- Контекст: выбор провайдера был неявным (по имени модели), поля API свалены в
  одну кучу; для Gemini отдельный LLM-постпроцессинг избыточен — модель возвращает
  готовый чистый текст, а лишний запрос ест 20k TPM (см. ADR-0003).

## Решение

- Явная настройка `ai_provider`: `gemini` | `openAICompatible` (карточки в
  Settings → AI Provider и в шаге 2 мастера); первичная миграция по
  `transcription_model`.
- Поля, валидация ключа (Gemini — через OpenAI-совместимый эндпоинт Google
  `generativelanguage.googleapis.com/v1beta/openai`) и состав вкладки Processing
  зависят от провайдера: Cleanup/System Prompt/Safety — только OpenAI-compatible.
- Пайплайн: `AIProvider.skipsLLMCleanup` — у Gemini LLM-cleanup не запускается,
  outcome `.builtInProviderCleanup`; макросы не затронуты.
- LLM-зависимые пути (Edit Mode, перевод Output language, контекст) идут через
  OpenAI-совместимый эндпоинт Google (`geminiValidationBaseURL`) с тем же
  ключом; модели постобработки/контекста согласуются при смене провайдера
  (`adjustedLLMModel`, дефолт `gemini-3.1-flash-lite`; устаревшие
  `gemini-2.x` id при запуске мигрируют на текущий дефолт — Google
  deprecated 2.5 с 02.11.2026, роутит `gemini-2.5-flash` на
  `gemini-3.5-flash-lite`). LLM-дропдауны в настройках подмешивают реальный
  каталог провайдера (`GET {llmBaseURL}/models`,
  `AppState.availableLLMModels`) поверх зашитых списков.
- Переключение провайдера согласует модели (`adjustedBatchModel` /
  `adjustedLiveModel`), live-модель при уходе с Gemini сбрасывается в дефолт.

## Последствия

Минус один LLM-запрос на каждую диктовку; UI показывает только осмысленные поля.
Windows-версия: семантика развилки нативна с самого начала (cleanup — опция
только Groq-режима); 2026-11-04 страница настроек переименована в соответствие
с мак-IA (Windows 0.5.1, вин-репо `691d987`, см. parity-таблицу в
`windows/README.md`).

Уточнение 2026-12-04 (ADR-0012): третья ветка `AIProvider.onDevice` `[new]`
распознаёт речь локально и не требует ключа; `skipsLLMCleanup` учитывает
`OnDeviceLLMBackend` `[new]` (при `none` cleanup не запускается, в гибриде
LLM-пути идут через выбранный бэкенд по правилам этого ADR). Windows-версию
расширение не затрагивает.

## Новые сущности / New Entities

- `AIProvider.onDevice` `[new]` — третий режим развилки (ADR-0012).
- `enum OnDeviceLLMBackend` `[new]` — опциональный LLM-бэкенд локального режима.
