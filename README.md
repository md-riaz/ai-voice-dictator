# AI Voice Dictator

Windows 10/11 Flutter desktop dictation using a personal Gemini API key and Velora. Audio is sent to Google's Gemini API for processing. Transcripts are stored locally in SQLite; the API key is stored with Windows secure storage.

[Explore the landing page](https://md-riaz.github.io/ai-voice-dictator/)

## Preview

The workspace includes a playground for dictation and shortcut settings.

![Workspace with the dictation playground and shortcut settings.](docs/images/workspace.png)

The statistics screen shows dictation activity, typing-time savings, speaking pace, and audio duration coverage.

![Dictation statistics with activity and productivity insights.](docs/images/stats.png)

The detailed view breaks down daily volume and explains how the productivity estimates are calculated.

![Daily dictation chart and productivity insights.](docs/images/stats-details.png)

History stays on the device and shows transcript, recording length, processing timing, and whether Live or Batch handled the request.

![Local dictation history with timing details.](docs/images/history.png)

Setup manages the Gemini connection, model, and microphone. Under **Language**, leave **Transcription language** on **Auto** to preserve mixed-language dictation in both Batch and Live, or choose a preferred language. Batch instructs Gemini to transcribe only that language; Live uses it as a recognition hint, not a hard filter. The translation shortcut uses its own target language.

![Setup screen showing the Gemini connection and model settings.](docs/images/setup.png)

Language and microphone controls let you preserve mixed-language speech, choose a translation target, select an input device, and test its level.

![Language, translation target, and microphone settings.](docs/images/setup-language.png)

Live transcription previews speech in the HUD and types confirmed phrases. Advanced settings also let you override or reset the Live model ID without waiting for a new app release.

![Live transcription and advanced Live model settings.](docs/images/setup-live.png)

You can also dictate in other applications with the global shortcuts while a small floating overlay shows recording and processing progress. The completed transcript is copied to the clipboard and saved in local history.

### Floating HUD in action

**Listening:** The HUD shows the recording time and microphone activity. In Live mode, it also previews partial speech while the app waits for confirmed text to type.

![Floating HUD listening while recording audio.](docs/images/hud-listening.png)

**Processing:** The spinner shows that speech is being converted to text.

![Floating HUD processing the recording.](docs/images/hud-processing.png)

**Done:** The HUD confirms that processing has finished.

![Floating HUD showing the completed state.](docs/images/hud-complete.png)

## Download

Get the Windows x64 setup executable from [Releases](https://github.com/md-riaz/ai-voice-dictator/releases).

The Microsoft Store edition checks for updates at startup. You can choose **Later**, **Update** to ask the Store to install the update, or **Open Store** to update from the listing. The app does not install updates automatically or change your Store settings. The Store may close the app to finish an update.

## Build

On Windows, install Flutter 3.47.9 (the version used by the release workflow), Visual Studio with the **Desktop development with C++** workload, and the Windows SDK. From the repository root, run:

```powershell
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
dart run custom_lint
flutter run -d windows --no-pub
```

To make a release build, run `flutter build windows --release`. The application executable and required runtime files are in `build/windows/x64/runner/Release/`. Distribute the entire directory. To build the installer, use the release workflow described below.

Automated tests use test doubles for Gemini and do not need an API key. A live dictation test needs a Gemini API key configured in the app, a microphone, network access, and permission for desktop apps to use the microphone. Avoid sharing keys, private transcripts, or recordings in logs, issues, or screenshots.

Raw audio debug copies are off by default. To troubleshoot with synthetic speech, use `flutter run -d windows --dart-define=SAVE_DEBUG_AUDIO=true`. This opt-in debug build retains the latest batch recording before normalization, including cancelled recordings, in the `ai_voice_dictator_debug_audio` folder under the system temporary directory. Delete that copy when done. Live and release builds never create it.

The app's Dart entry point is `lib/main.dart`; `lib/dictation_controller.dart` coordinates dictation, `lib/services/` contains audio, Gemini, and desktop integrations, and `lib/settings/` contains the setup and playground UI. The Windows shortcut hook and overlay live in `windows/runner/flutter_window.cpp`. See [AGENTS.md](AGENTS.md) for implementation and verification guidance.

### Windows release checklist

Update `version` in `pubspec.yaml`. Build and smoke-test the same revision you intend to publish. Run `flutter build windows --release`, then use Inno Setup with `.github/windows-installer.iss` (see the packaging command in `.github/workflows/windows-release.yml`). Install the resulting Setup EXE on a test Windows desktop. With a temporary Gemini test key and non-private speech, check:

- Press the physical dictation shortcut and speak immediately; the first word appears in Playground.
- With live transcription enabled, speak, pause, and speak again; confirmed text arrives during recording and the final text is complete after Stop.
- With live transcription off, start in one test editor and move focus to another before batch delivery; only the focused editor receives the text.
- Press Esc during recording and during processing; there is no later insertion or new history entry for an attempt cancelled before delivery.

After these checks pass, push the tested revision and run **Windows release** from the repository's Actions tab. The version before the `+` build number becomes the Git tag. Published versions are not overwritten; bump the version for a new build.

### Live transcription latency benchmark

Use a short **synthetic speech** clip (ideally 5–10 seconds with no leading silence). The benchmark sends the clip to Gemini through the app's live service at real-time speed. It reports audio start to first text (interim or final), including connection setup, and clip end to confirmed finalization. It does not measure the microphone, hotkey, UI, paste, formatting, or batch fallback.

Set `GEMINI_API_KEY` in your shell to a separate test key. The benchmark does not read saved app credentials or print the transcript. Supply raw 16 kHz mono signed 16-bit little-endian PCM (up to 30 seconds). For example, if you already have FFmpeg and a synthetic Bengali WAV outside the repository:

```powershell
ffmpeg -i "$env:TEMP\synthetic-bengali.wav" -ar 16000 -ac 1 -f s16le "$env:TEMP\synthetic-bengali.pcm"
dart tool/live_transcription_benchmark.dart "$env:TEMP\synthetic-bengali.pcm" gemini-3.5-transcribe-live bn-BD
```

Run it a few times to see how latency varies. An incomplete live session exits nonzero instead of reporting a misleading time; live requests may consume Gemini quota.

### Live transcription integration test

Use a synthetic English clip saying “The purple elephant is walking,” followed by two seconds of silence, then “The silver bicycle is outside,” followed by at least one second of silence. Set `GEMINI_LIVE_TEST_PCM` to the absolute path of the raw 16 kHz mono s16le PCM file. Use a separate, temporary Gemini key; the test does not read the app's saved key or print the transcript.

```powershell
$key = Read-Host 'Temporary Gemini API key' -AsSecureString
try {
    $env:GEMINI_API_KEY = [System.Net.NetworkCredential]::new('', $key).Password
    flutter test --no-pub -d windows integration_test/live_transcription_test.dart
} finally {
    Remove-Item Env:GEMINI_API_KEY -ErrorAction SilentlyContinue
    $key.Dispose()
}
```

The test skips unless both environment variables are set. It checks that the live typing transport commits the first phrase before stop and returns both phrases at completion. It does not test microphone capture, shortcuts, or UI insertion. It can consume Gemini quota.

### Live transcription diagnostics

For a separate developer log, close any running copy, then start a diagnostic build from PowerShell:

```powershell
$audit = (Join-Path $env:TEMP "voice-dictator-live-$(Get-Date -Format yyyyMMdd-HHmmss).log").Replace('\', '/')
flutter run -d windows --no-pub "--dart-define=LIVE_AUDIT_PATH=$audit"
```

The app also keeps a bounded privacy-safe diagnostic log at `%TEMP%\ai-voice-dictator-diagnostic.log`, including modifier state, target-window changes, and `SendInput` counts. In Playground, speak, pause, then speak again a few times. The log records setup, retries, pause finalization, response flags, and fallback timings, not audio, transcript text, window titles, or API keys. A drain timeout with `socketState=1` means the socket was still open; check `waitingFor` and the preceding `drain frame` lines to see which completion condition was missing. To follow the file from another PowerShell session, use `Get-Content -LiteralPath <log-path> -Wait` after the first attempt creates it. Delete the temporary log when done.

On macOS, enable Accessibility permission for the app in System Settings. Dictation is blocked if the focused field cannot be verified or is a secure text field; some applications may not expose a verifiable text field. A non-activating floating HUD shows dictation status and live preview.

On macOS, the default diagnostic log is `~/Library/Logs/AI Voice Dictator/diagnostic.log`. After reproducing a problem, run `tail -n 80 "$HOME/Library/Logs/AI Voice Dictator/diagnostic.log"` to inspect the latest shortcut events, startup stages, and error types. Review the log before sharing it; do not share API keys, transcripts, or recordings.

## Use

On first launch, open Setup, save a Gemini API key, and select and test a microphone. Home includes a playground: click its text box before dictating. Hold Ctrl+Win to dictate and release to finish. With Live transcription on, confirmed phrases are sent as Unicode input while the shortcut remains held. Hold Ctrl+Win+Alt to translate, or press Ctrl+Win+Space to start or finish hands-free. Esc cancels recording or processing. A separate non-activating overlay shows progress while the main window stays open. Use the close button or tray menu to keep the app in the system tray, reopen it, pause/resume, or exit.

Audio processing automatically shortens detected low-energy pauses over 1.5 seconds while retaining 400 ms after and 250 ms before speech. Low-contrast audio is left unchanged. Energy detection cannot reliably distinguish quiet speech from noise and may remove quiet speech. Processing happens locally; the resulting audio is sent to Gemini through the existing transcription flow.

Setup has one Live transcription switch, off by default unless you previously turned it on. Off inserts the transcript after you stop. On types each final segment as it arrives while you hold the shortcut and saves the raw transcript in history. If live transcription fails, the app transcribes the full recording after you stop. If typing already began, the recovery transcript goes to history and the clipboard to avoid inserting duplicate text. Cancelling stops delivery and deletes the temporary recording when capture ends.

If Gemini changes its Live transcription model ID, use Setup → Advanced → Live model ID to save a compatible replacement. It applies to the next recording and does not change the batch model. Reset to default removes the override.

With live transcription enabled, the translation shortcut previews the source language and inserts the translation after you stop. If text translation fails, the batch model can translate the full recording.

### Recording and request limits

Batch mode sends up to **12 MiB** of audio per recording, about **6.5 minutes** at 16 kHz, mono, 16-bit PCM. Live mode rotates its streaming connection before Gemini's 10-minute session limit. If the app cannot confirm that Gemini transcribed the end of the live audio, it sends the full recording at stop for recovery. Recordings over 12 MiB use Gemini Files for the recovery upload. The app attempts to delete the uploaded audio after use, and Gemini expires any remaining upload after 48 hours.

Connecting to Gemini has a 25-second timeout. The initial response and non-streaming requests use a duration-based timeout of 30–300 seconds; a streaming response times out after 20 seconds without data. Retries and fallback models can make the total wait longer.

Stats provide weekly, monthly and all-time totals, a 181-day activity view, a current streak, and a daily word chart (the latest 7 days for this week or 30 days for other periods). Dictation and translation modes are recorded with each session. Stats use retained local history and change when that history is deleted. Time saved compares recording duration with typing at 40 WPM and excludes processing and paste time. Word counts use whitespace-separated text and can be less representative for languages that do not use spaces.

History shows the time from stopping the recording until the transcript is ready, including local preparation and any live finalization. The Gemini request time includes preparation, upload, network, response, and retries for batch or recovery, or the text request for live translation. These timings exclude clipboard, history storage, and paste. Live dictation types finalized segments without a separate formatting request or transcript preview in the HUD. Older entries do not have these timings.

Gemini can make mistakes. Review inserted text, especially numbers and technical terms. Transcripts remain in local history. By default, the transcript stays on the clipboard; turn on **Restore previous clipboard after paste** to preserve the old clipboard when pasting. If an app ignores the paste, try **Type text instead of pasting** under **Troubleshooting** in Setup. If delivery fails before insertion, the transcript can be copied to the clipboard for manual paste.
