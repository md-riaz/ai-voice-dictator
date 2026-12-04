# Live transcription and reliability plan

This file is a task brief for a coding agent. It lists the problems found in a code review (December 2026) and the changes to make. Work through the phases in order. Each phase should end with a separate commit that passes `flutter analyze --no-pub` and the relevant `flutter test --no-pub` tests.

Read `AGENTS.md` first. In particular:

- Keep the native overlay (`windows/runner/flutter_window.cpp`) and the Flutter HUD (`lib/ui/floating_hud.dart`) consistent.
- Do not put API keys, transcripts, or audio in the repo, logs, or test fixtures.
- Tests use fakes. Live microphone, hotkey, and Gemini behaviour need manual verification on Windows. List what you could not verify in the PR description.

Line numbers below were taken at commit `8baeb46` and may have shifted.

---

## Product decisions (already made)

1. **Live mode moves to Gemini Transcribe Live** (`gemini-3.5-transcribe-live`) over the Live API WebSocket. The 3–4 second chunk-and-upload design in `lib/services/live_preview.dart` is retired.
2. **Live transcription does not use the system prompt.** Transcribe Live is a transcription model. It does not take the custom formatting prompt. Formatting is done by a separate text-only pass after stop (see Phase 3).
3. **Translation is not done by Transcribe Live.** When live mode and translate mode are both on, live shows the source-language text, then a text-only translation pass runs after stop (see Phase 4).
4. **Two separate model settings:** one for normal (batch) transcription and post-processing, one for live streaming.
5. **Free API keys must keep working.** Every default model must be free-tier. On free keys, Google uses submitted content to improve its products. The setup screen must say so.

---

## Facts from the Gemini docs (checked 2026-12-04)

Sources: `https://aistudio.google.com/docs/pricing`, `/docs/rate-limits`, `/docs/live-api/capabilities`, `/docs/live-api/live-transcribe`. Re-check these pages before you implement. Anything marked **verify** was not confirmed in the docs.

| Item | Value |
|---|---|
| Live model | `gemini-3.5-transcribe-live`, free tier "Free of charge" for input and output |
| Batch models (free) | `gemini-3.1-flash-lite` (current default), `gemini-3.5-flash-lite`, `gemini-3.5-transcribe` |
| Endpoint | `wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent` |
| Setup | model `models/gemini-3.5-transcribe-live`, `generationConfig.responseModalities: ["TEXT"]`, `inputAudioTranscription` |
| Options | `language_codes` (BCP-47 list, empty = auto-detect), `custom_vocabulary` (up to 1,000 terms, best at 100 or fewer), `mode` (`VERBATIM` default, or `SMART` with `source_text`), `automatic_activity_detection.disabled` |
| Responses | `server_content.interim_input_transcription` (partial), `server_content.input_transcription` (final segment) |
| Audio in | raw 16-bit PCM, 16 kHz, mono, little-endian, ~100 ms chunks, MIME `audio/pcm;rate=16000` |
| Session length | 10 minutes per live transcription session |
| Not supported | speaker diarization, word timestamps |
| Rate limits | Per project. Free-tier numbers are shown only in AI Studio and are "not guaranteed". Daily quota resets at midnight Pacific time. |
| Preview or stable | **verify**. The live-transcribe page has no label. Batch `gemini-3.5-transcribe` is labelled Stable. |

**Verify before coding:**

- The exact JSON shape of the setup message: where `language_codes`, `custom_vocabulary`, and `mode` go.
- The client audio message (expected `realtimeInput.audio` with `data` and `mimeType`) and how to signal end of audio.
- The camelCase names of the response fields in raw JSON.
- What `SMART` mode does. Do not enable it until the docs confirm it does not rewrite meaning.
- Whether the WebSocket accepts the key in an `x-goog-api-key` handshake header. The docs example uses `?key=`. Prefer the header. Fall back to the query string only if the header fails. Never log the URL either way.

---

## Phase 1: Reliability fixes (do first, independent of live mode)

These problems can leave the app stuck until restart, or waste paid requests.

### 1.1 Escape cannot cancel during processing
- `lib/app_module.dart:37`: `if (controller.processing) return;` drops every key event while processing, including `cancel`. Meanwhile the native hook swallows Escape (`windows/runner/flutter_window.cpp:296`), so the press is lost.
- `dictation_controller.dart:122` (cancel while processing) is unreachable from the keyboard.
- **Fix:** Let `cancel` through the filter while processing, and drop only start and toggle events. Add a test that goes through the `onKeyEvent` callback, not `handleShortcut` directly.

### 1.2 Escape swallowed while the result HUD is visible
- `flutter_window.cpp:296` swallows Escape whenever the HUD window is visible, including the 1.2–5 second success and error toasts.
- **Fix:** Swallow Escape only while recording or processing. Pass that state from Dart (the existing `setRecording` channel or a new state flag).

### 1.3 No overall timeouts
- `await dictation.start` (`dictation_controller.dart:187`) and `await dictation.finish()` (`:235`) have no deadline.
- Key events are chained on one future (`app_module.dart:38`), so one hang blocks all later shortcuts and blocks `close()`.
- Unbounded waits also exist at `audio_service.dart:322` (`_streamDone`), `live_preview.dart:165` (`await _queue`), and `dictation_service.dart:119` (password check inside deliver).
- **Fix:** Add `.timeout(...)` with clear user-facing errors (for example, 10 s for start, and request timeout plus a margin for finish). On timeout, run cancel cleanup and return the controller to idle.

### 1.4 Suspend can get stuck
- `dictation_controller.dart:95-106`: `_suspended` is cleared only after cleanup completes.
- **Fix:** Put a timeout on the cleanup, and always reset state in `finally`.

### 1.5 Retry storm and duplicate paid requests (`gemini_service.dart`)
- In non-live mode, a guardrail rejection from `sanitizeResponse` (`:322`) is caught (`:334`) and falls back to a unary request for the same audio. An empty 200 stream does the same.
- Both `break` paths (`:366`, `:372`, `:401`, `:406`) exit only the attempt loop. The model loop (`:234`) keeps going, so one dictation can make up to 6 requests.
- Retries use a fixed 600 ms delay and ignore `Retry-After`.
- **Fix:**
  - Rethrow `DictationException` from guardrails without falling back.
  - Treat 429 as final: no retry and no fallback model. Show the quota message.
  - Retry 500/503 once, with jitter, honouring `Retry-After`.
  - Allow at most 3 requests per dictation.

### 1.6 Discarded full transcription
- `dictation_service.dart:242-255` runs a full transcription even when `live.deliveryAttempted` is true, then throws at `:288-292` and discards the result.
- `:290` says "The complete transcript is on the clipboard" even when `clipboardSaved == false`.
- **Fix:** If live already typed text and failed, still run the full transcription, then put it on the clipboard and in history. Use an accurate message based on `clipboardSaved`. Do not discard a paid result.

### 1.7 Audio and HTTP resource leaks and races
- `audio_service.dart:287`: the `StreamSubscription` is discarded and never cancelled. Store it and cancel it on stop and dispose.
- `audio_service.dart:243-262`: concurrent `start()` calls can both pass the `_path` guard. Set a "starting" flag synchronously before the first await.
- `audio_service.dart:304`: if `_pcmSink.close()` throws, `_path` is never cleared. Use try/finally.
- `gemini_service.dart:266-271`: a non-200 streamed response body is never drained. Drain it or close the client.
- `gemini_service.dart:185-190`: the client leaks if `_checkCancelled()` throws before the `try`.
- `dictation_service.dart:69`: `start()` resets `_cancelled` while an older `finish()` may still be running. Use a session ID or generation counter, and ignore results from stale sessions.
- `audio_service.dart:343-353`: debug audio copies are never deleted. Delete them on the next start, or keep only the last N.

### 1.8 Clipboard clobbering
- The transcript always overwrites the clipboard, including typing mode. Nothing restores the previous contents.
- `test/dictation_flow_test.dart:224` is named "typing mode preserves clipboard" but asserts the transcript was copied.
- **Fix:** Add a setting "Restore previous clipboard after paste" (default on). Save text clipboard contents before paste, and restore them after a short delay (about 300–500 ms) once the paste is dispatched. Keep the transcript in history. Rename or fix the test.

---

## Phase 2: Settings for two models

### 2.1 Storage (`lib/settings/settings_store.dart`)
- Keep the existing `model` key for batch transcription (default `gemini-3.1-flash-lite`).
- Add `live_model` (default `gemini-3.5-transcribe-live`).
- Validate both with the existing `validModel` regex.
- Migrate silently: existing users keep their `model` value, and `live_model` gets the default.

### 2.2 UI (`lib/settings/settings_view.dart`)
- Add a **Transcription model** dropdown. It is used for batch transcription, formatting, and translation.
- Add a **Live model** dropdown, shown only when live mode is enabled.
- Fill both dropdowns from the existing `GET /v1beta/models` call (`settings_service.dart`). Filter on each model's `supportedGenerationMethods`:
  - `generateContent` for the batch list.
  - `bidiGenerateContent` for the live list (**verify** that this value appears for Transcribe Live).
- Keep the defaults if the call fails. Allow a custom model ID only after regex validation.
- Show a one-line note near the API key field: "Free keys: Google may use submitted audio and text to improve its products. Rate limits apply per project."

### 2.3 Fallbacks
- `gemini_service.dart:134` hard-codes `models`. Make the fallback list come from settings or constants that match the two settings.
- Never fall back from a live model to a batch model mid-stream. The batch fallback runs only at stop.

---

## Phase 3: Live transcription on Transcribe Live

### 3.1 New service: `lib/services/live_transcribe_service.dart`
- Connect with `dart:io` `WebSocket.connect(url, headers: {...})`. No new dependency is needed.
- Send the setup message, then wait for setup completion before sending audio.
- Stream PCM directly from `AudioService.startLive` in about 100 ms frames (3,200 bytes at 16 kHz mono 16-bit), base64 encoded.
- Emit two streams:
  - `interim(String)`: replaces the current partial line.
  - `finalSegment(String)`: appended to the committed text.
- Pass `language_codes` from a setting (empty means auto-detect) and `custom_vocabulary` from a new optional settings field (a list of terms, at most 100 in the UI).
- **Session rotation:** the 10-minute limit means you must open a new session at about 9 minutes 30 seconds. Buffer audio during the handover and send it to the new session. Do not lose or duplicate segments. If rotation fails, fall back to batch for the remaining audio.
- **Errors:** a close code or error event marks live as failed. Recording continues. At stop, the full WAV goes through the batch path (current behaviour). Treat a quota close as final: no reconnect loop.
- Use one reconnect attempt for transient network errors. Never reconnect in a loop.
- Do not write audio to temp files for live mode.

### 3.2 Delivery modes (new setting: "Live output")
Text typed into another app cannot be safely replaced later. That is why formatting and live typing conflict. Offer two modes:

| Mode | During speech | At stop | Formatting and system prompt |
|---|---|---|---|
| **Preview** (default) | Interim and final text shown in the overlay only | Run the post-process pass, then insert the result once (paste or type) | Yes |
| **Live typing** | Final segments are typed into the target as they arrive | Raw text goes to history. The formatted text goes to the clipboard. | No (raw text is already typed) |

- Preview mode keeps the custom prompt's formatting benefits. Its latency after stop is one text-only request (typically much faster than uploading audio).
- Live typing mode is for users who want text to appear immediately and accept raw, verbatim output.
- Keep the existing password guard, focus check, and target-window check before each typed segment (`dictation_service.dart:118-135`).

### 3.3 Post-process pass (new, in `gemini_service.dart`)
- `Future<String> formatTranscript(String raw, {String? targetLanguage})` makes a text-only `generateContent` call with the batch model and the user's system prompt.
- Guardrails:
  - Reject the output if it is empty.
  - Reject it if its length is outside 0.5×–2× the raw length (outside 0.3×–3× when translating).
  - Reject it if it looks like an answer to the text rather than a rewrite. Reuse `DictationGuardrails` where possible.
  - On rejection, use the raw text. Never block delivery on formatting.
- Add a setting "Format live transcript with system prompt" (default on). When it is off, preview mode inserts the raw text.
- Timeout: 10 s. On timeout, insert the raw text and log an audit line.

### 3.4 Overlay
- Show interim text in the native overlay (`flutter_window.cpp`) and in the Flutter HUD with the same wording. The native overlay is single-line with a 560 px maximum. Show the tail of the text and truncate from the left.
- Statuses: "Connecting…", "Listening", "Formatting…", "Translating…", "Live unavailable — will transcribe at stop". Use the same strings in both overlays.

### 3.5 Retire the old chunk path
- Remove the `LivePreview` chunking (`live_preview.dart`) and the `live: true` branch in `gemini_service.dart` once the new service is in place and tested.
- Remove the live-only prompt `'Transcribe the audio.'` (`gemini_service.dart:222`).

---

## Phase 4: Translation

Transcribe Live returns source-language text only. Rules:

| Live mode | Translate mode | Behaviour |
|---|---|---|
| Off | On | Unchanged: the audio goes to the batch model with the translation prompt. |
| On | On | Live shows source text in the overlay. At stop, `formatTranscript(raw, targetLanguage: …)` translates the text and the result is inserted. Live typing mode is **not allowed** with translate (the target app would receive source-language text first, and that text cannot be swapped for the translation later). Force preview mode and show a short note in settings. |
| On | Off | Phase 3 behaviour. |

- If the text translation fails, fall back to sending the full WAV to the batch model with the translation prompt (current path).
- Validate `targetLanguage` (`settings_store.dart:256`): trim it, cap it at 40 characters, and allow only letters, spaces, `-` and `()`. It goes into the prompt.
- Do not use `gemini-4-live-translate` or the other Live Translate models. Their pricing lists audio output, so they are built for speech-to-speech, not text dictation.

---

## Phase 5: Settings, storage and CI hygiene

- `settings_controller.dart:143` makes a live key check on every Settings open, which uses quota. Cache the result with a timestamp and recheck only after the key changes or 24 hours pass.
- Retention: apply the purge immediately when the setting changes (`settings_store.dart:222-227`), not only on the next insert.
- `clearHistory` (`settings_store.dart:367`): run `VACUUM` after the delete so deleted transcript text does not stay on disk.
- `stats()` (`settings_store.dart:383-394`) loads every row. Compute the aggregates in SQL.
- The `language` preference is stored but never used (`settings_store.dart:210, 252`). Wire it to `language_codes` (Phase 3.1) or remove it.
- `setSystemPrompt` checks length before trimming (`settings_store.dart:231`). Trim first.
- Split `settings_view.dart` (1,955 lines; one `build()` of about 1,150 lines) into `setup_page.dart`, `home_page.dart`, `history_page.dart` and `stats_page.dart`. Do this as a separate, behaviour-neutral commit.
- CI (`.github/workflows/windows-release.yml`) runs only on `workflow_dispatch`. Add a workflow for `push` and `pull_request` on `windows-latest` that runs `flutter pub get`, `flutter analyze --no-pub`, `dart run custom_lint` and `flutter test --no-pub`. Pin the Actions to commit SHAs.
- Unify the HUD strings: the native and Flutter overlays disagree for "Preparing", "Writing" and errors (`flutter_window.cpp:462-466` vs `floating_hud.dart:20-32`). Pick one wording per state.

---

## Tests to add (fakes only)

- Escape during processing reaches `cancel()` through `onKeyEvent`.
- Timeouts on start and finish return the controller to idle.
- 429: exactly one request, no model fallback. 503: at most one retry.
- Guardrail rejection does not trigger a second request.
- Live failure after delivery: the full transcript is saved to the clipboard and history.
- Live service with a fake WebSocket:
  - Interim, then final segment order.
  - Session rotation without lost or duplicate segments.
  - A quota close does not reconnect.
  - A network error reconnects once.
- Preview mode: format pass success, rejection (raw used), and timeout (raw used).
- Translate with live on forces preview mode, translates the text, and falls back to audio on failure.
- Settings: `live_model` default and migration, `targetLanguage` validation, and the immediate retention purge.
- Clipboard restore after paste.

## Manual verification on Windows (list results in the PR)

- Free AI Studio key: live session connects, interim text appears, and the final text inserts in Notepad, a browser text area, and an Electron app.
- A session longer than 10 minutes rotates without a gap.
- Quota exhaustion (429 or close) shows a clear message, with no retry loop.
- Escape cancels during recording and during processing, and works normally in other apps after the result toast.
- Password fields in Win32, browser and Electron apps refuse dictation.
- `flutter build windows --release` succeeds.

## Out of scope

- Paid-only models and features.
- Speaker diarization and timestamps (not supported by Transcribe Live).
- Replacing typed text in the target app after delivery.
