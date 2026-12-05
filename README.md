<p align="center">
  <img src="Resources/AppIcon-Source.png" width="128" height="128" alt="OmniFlow icon">
</p>

<h1 align="center">OmniFlow</h1>

<p align="center">
  Free and open source alternative to <a href="https://wisprflow.ai">Wispr Flow</a>, <a href="https://superwhisper.com">Superwhisper</a>, and <a href="https://monologue.to">Monologue</a>.
</p>

<p align="center">
  <a href="https://github.com/nick8cyber/OmniFlow/releases/latest/download/OmniFlow.dmg"><b>⬇ Download OmniFlow.dmg</b></a> ·
  <a href="https://github.com/nick8cyber/OmniFlow/releases/latest/download/OmniFlow.exe"><b>⬇ Download OmniFlow.exe</b></a><br>
  <sub>macOS (Apple Silicon + Intel) · Windows 10/11 x64 — one project, one repository</sub>
</p>

---

<p align="center">
  <img src="Resources/demo.gif" alt="OmniFlow demo" width="600">
</p>

<p align="center">
  <i>Thank you to <a href="https://github.com/marcbodea">@marcbodea</a> for maintaining OmniFlow!</i>
</p>

## Overview

OmniFlow is a free dictation app inspired by [Wispr Flow](https://wisprflow.ai/), [Superwhisper](https://superwhisper.com/), and [Monologue](https://www.monologue.to/). It gives you fast AI transcription, context-aware cleanup, and voice-driven text editing without a monthly subscription.

- **macOS** — this repository root (Swift/AppKit, `Sources/`)
- **Windows** — `windows/` (C#/.NET 8 WinForms tray app; spec in [`windows/README.md`](windows/README.md))

## Quick Start

1. Download the app from above or [click here](https://github.com/nick8cyber/OmniFlow/releases/latest/download/OmniFlow.dmg)
2. Either get a free Gemini API key from [aistudio.google.com](https://aistudio.google.com/apikey) (or a Groq key from [groq.com](https://groq.com/)), **or** choose **On-Device (GigaAM-v4)** in Settings → AI Provider and download the built-in `GigaAM-v4` model (~483 MB, macOS 15+) for fully offline dictation with no API key required
3. Hold `Fn` to talk, or tap `Command-Fn` to start and stop dictation, and have whatever you say pasted into the current text field

## Features

- **Custom shortcuts:** Customize both hold-to-talk and toggle dictation shortcuts. If your toggle shortcut extends your hold shortcut, you can start in hold mode and press the extra modifier keys to latch into tap mode without stopping the recording.
- **Explicit provider choice:** pick **On-Device (GigaAM-v4)**, **Google Gemini**, or a **Groq / OpenAI-compatible** endpoint in Settings — the fields, key validation and Processing options adapt. With Gemini (Smart mode) or On-Device (`None (100% on-device)`), there is no separate cleanup step.
- **On-device CoreML dictation (GigaAM-v4):** offline Russian & English dictation on macOS 15+ with built-in punctuation and capitalization, a live 16 kHz streaming preview in the overlay card while you speak (`Live preview while recording`), selectable `CPU (exact)` or `Neural Engine (faster)` performance profiles, and an optional `LLM Backend` for cleanup, translation, and Edit Mode.
- **Context-aware cleanup:** OmniFlow can read nearby app context so names, terms, and phrases are spelled correctly when you dictate into email, terminals, docs, and other apps.
- **Custom vocabulary:** Add names, jargon, and project-specific words that OmniFlow should preserve during cleanup.
- **OpenAI-compatible providers:** Use Groq by default, or configure a custom model and API URL in settings.
- **Gemini Live streaming:** `gemini-*-transcribe-live` streams the interim transcript into the overlay while you speak; the adaptive finish waits for the server-side tail refinement and falls back to file transcription when the live session produced nothing but the microphone heard speech. Transcription retries transient failures (3 attempts) before giving up.
- **Paste Last Recording:** if transcription fails, the recording is kept — a menu-bar item re-transcribes and pastes it.
- **Dictation overlay card:** a compact dark card (Windows-parity design) with an animated equalizer, the live transcript on two lines and the paste destination, top-center under the menu bar.
- **Redesigned settings & onboarding:** a 7-tab settings window (General / Dictation / AI Provider / Processing / Macros / History, plus a dev-only Debug tab), a trimmed quick-action menu-bar menu, and a 7-step setup wizard instead of 14.

## Edit Mode

Edit Mode lets you highlight existing text and transform it with a spoken instruction, like "make this shorter" or "turn this into bullets." Enable it in settings, then use your normal dictation shortcut on selected text, or choose Manual mode to require an extra modifier key.

## Design Decisions

Significant architecture and product decisions are recorded as short ADRs in [docs/adr/](docs/adr/) — from the cleanroom rewrite, the Gemini Live adaptive finish, the provider fork (no LLM cleanup for Gemini), and the 0.5.0 settings redesign to on-device `GigaAM-v4` CoreML dictation ([ADR-0012](docs/adr/0012-on-device-gigaam-v4-coreml.md)) and local live overlay preview ([ADR-0013](docs/adr/0013-on-device-gigaam-live-preview.md)). The decision tree in [docs/adr/decision-tree.md](docs/adr/decision-tree.md) maps every runtime branch to its ADR. Detailed behavior lives in the numbered specs under [docs/spec/](docs/spec/).

## Privacy

There is no OmniFlow server, so OmniFlow does not store or retain your data. In **On-Device (GigaAM-v4)** mode with **LLM Backend** set to `None (100% on-device)`, neither audio nor text ever leaves your Mac — zero network traffic occurs after the one-time model download. When using a cloud provider or an optional cloud LLM backend, the only information that leaves your computer is API calls to your configured provider.

## Custom Cleanup

If you'd rather keep cleanup more literal and less context-aware, you can paste this simpler prompt into the custom system prompt setting:

<details>
  <summary>Simple post-processing prompt</summary>

  <pre><code>You are a dictation post-processor. You receive raw speech-to-text output and return clean text ready to be typed into an application.

Your job:
- Remove filler words (um, uh, you know, like) unless they carry meaning.
- Fix spelling, grammar, and punctuation errors.
- When the transcript already contains a word that is a close misspelling of a name or term from the context or custom vocabulary, correct the spelling. Never insert names or terms from context that the speaker did not say.
- Preserve the speaker's intent, tone, and meaning exactly.

Output rules:
- Return ONLY the cleaned transcript text, nothing else. So NEVER output words like "Here is the cleaned transcript text:"
- If the transcription is empty, return exactly: EMPTY
- Do not add words, names, or content that are not in the transcription. The context is only for correcting spelling of words already spoken.
- Do not change the meaning of what was said.

Example:
RAW_TRANSCRIPTION: "hey um so i just wanted to like follow up on the meating from yesterday i think we should definately move the dedline to next friday becuz the desine team still needs more time to finish the mock ups and um yeah let me know if that works for you ok thanks"

Then your response would be ONLY the cleaned up text, so here your response is ONLY:
"Hey, I just wanted to follow up on the meeting from yesterday. I think we should definitely move the deadline to next Friday because the design team still needs more time to finish the mockups. Let me know if that works for you. Thanks."</code></pre>
</details>

## Using Gemini Transcribe

Google's Gemini transcription models are available alongside the Whisper
options. They are not OpenAI-compatible, so OmniFlow talks to Google directly
rather than through the provider URL. Both accept your custom vocabulary as
recognition biasing, and both honor the **transcription mode** switch in
Settings → AI Provider:

- **smart** (default) — the model trims filler words and false starts and
  repairs punctuation on its own; nothing else runs afterwards
- **verbatim** — every word as spoken, profanity included; the result then
  goes through the cleanup pipeline configured on the Processing tab (system
  prompt, guard, vocabulary), which fixes spelling without touching meaning

There are two models, and the difference that matters for daily dictation is
quota, not quality:

| Model | API | Free-tier quota |
| --- | --- | --- |
| `gemini-3.5-transcribe` | file upload after recording | ~25 requests per day |
| `gemini-3.5-transcribe-live` | streams while you speak | limited by tokens per minute |

At roughly one request per dictation, the batch model's daily allowance runs out
quickly. The live model is limited by audio throughput instead, which a single
speaker will not reach, so prefer it unless you have a paid tier. Check your own
limits in [AI Studio](https://aistudio.google.com/rate-limit).

To use the live model, open settings and:

1. Set the transcription API key to a [Google AI Studio](https://aistudio.google.com/apikey) key.
   Leave the transcription API URL empty; OmniFlow routes Gemini to Google for you.
2. Enable realtime streaming and set the realtime model to
   `gemini-3.5-transcribe-live`.
3. Optionally set the transcription model to `gemini-3.5-transcribe`, which is
   then used only as the fallback if the socket fails mid-dictation.

To use the batch model on its own, set the transcription model to
`gemini-3.5-transcribe` and leave realtime streaming off.

In **smart** mode the transcript arrives already cleaned, so a separate
cleanup pass would be redundant — **preserve exact wording** lets you skip the
cleanup model entirely and get a one-call dictation. In **verbatim** mode the
cleanup pass runs as configured on the Processing tab, so names, terms, and
spelling get fixed without the model rephrasing your words.

One limit is worth knowing: the batch model auto-detects the language rather
than pinning it. The transcription-language setting therefore has no effect on
the Gemini batch path (the live path does send a language hint).

## Using a Local Model

### Built-in On-Device Dictation (`GigaAM-v4` CoreML, macOS 15+)

OmniFlow includes native CoreML support for `GigaAM-v4` E2E RNN-T (with built-in punctuation and capitalization) on **macOS 15+** — no external server or API key required (the app itself keeps macOS 13+ support for cloud providers).

1. Open **Settings → AI Provider** and select **On-Device (GigaAM-v4)**.
2. In the **On-Device Model** card (`GigaAM-v4 (~483 MB)`), click **Download**. OmniFlow downloads 11 pinned artifacts (~483 MB), verifies each file's size and SHA-256 checksum, and compiles the CoreML models locally into `~/Library/Application Support/OmniFlow/Models/gigaam-v4-e2e-rnnt`.
3. Adjust on-device options as needed:
   - **Performance:** choose `CPU (exact)` for reference-accurate decoding or `Neural Engine (faster)` for lower latency.
   - **Live preview while recording:** stream live 16 kHz interim transcripts into the overlay card while you speak.
   - **LLM Backend:** keep `None (100% on-device)` for zero network traffic, or choose `Google Gemini` or `Groq / OpenAI-compatible` to send only the transcribed text to a cloud LLM for cleanup, Edit Mode, translation, and context.

### Self-Hosted OpenAI-Compatible Servers (`Ollama`, `LM Studio`, etc.)

OmniFlow can also use OpenAI-compatible local or self-hosted providers instead of Groq. In settings, configure the API base URL and model IDs for your local LLM provider, such as Ollama, LM Studio, or another OpenAI-compatible server. If your transcription backend uses a different endpoint from your LLM backend, set the transcription API URL separately.

Local models are often slower than hosted providers, especially on cold start, long recordings, or busy hardware.

<details>
  <summary>Configure longer timeouts for local models</summary>

  OmniFlow keeps the default network timeout at 20 seconds, but you can extend it with macOS defaults:

```bash
defaults write com.nick8cyber.omniflow transcription_timeout_seconds -float 120
defaults write com.nick8cyber.omniflow post_processing_timeout_seconds -float 120
defaults write com.nick8cyber.omniflow context_request_timeout_seconds -float 120
```

The timeout keys are:

- `transcription_timeout_seconds`: audio transcription requests
- `post_processing_timeout_seconds`: transcript cleanup and edit mode requests
- `context_request_timeout_seconds`: nearby app context requests

Only positive values are used. Remove a custom timeout to return to the 20-second default:

```bash
defaults delete com.nick8cyber.omniflow transcription_timeout_seconds
defaults delete com.nick8cyber.omniflow post_processing_timeout_seconds
defaults delete com.nick8cyber.omniflow context_request_timeout_seconds
```

</details>

## License

Licensed under the MIT license.
