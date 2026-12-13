import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../guardrails.dart';
import '../settings/settings_store.dart';
import 'audio_service.dart';
import 'pause_trimmer.dart';
import 'diagnostic_log.dart';
import 'desktop_service.dart';
import 'gemini_service.dart';
import 'live_transcribe_service.dart';
import 'operational_monitor.dart';
import 'password_guard.dart';

typedef Transcribe = Future<String> Function(
  File file,
  int durationSeconds,
  String apiKey,
  DictationLanguageMode mode,
  String targetLanguage,
  String model,
  String transcriptionLanguage,
);

typedef FormatTranscript = Future<String> Function(
  String raw, {
  String? targetLanguage,
});

class _LiveDictation {
  _LiveDictation(this.transport, {required this.typing});

  final LiveTranscribeService transport;
  final bool typing;
  String text = '';
  Future<void> delivery = Future.value();
  bool deliveryAttempted = false;
  bool deliveryFailed = false;
}

class DictationService {
  DictationService(
    this.settings,
    this.audio,
    this.desktop, {
    Transcribe? transcribe,
    this.formatTranscript,
    this.createLiveTransport,
    this.canPaste,
    this.playgroundActive,
    this.insertPlayground,
    this.passwordCheck,
  }) : _transcribe = transcribe; // ignore: prefer_initializing_formals
  final SettingsStore settings;
  final AudioService audio;
  final DesktopService desktop;
  final Transcribe? _transcribe;
  final FormatTranscript? formatTranscript;
  final LiveTranscribeService Function(void Function(String) onStatus)?
  createLiveTransport;
  final bool Function()? canPaste;
  final bool Function()? playgroundActive;
  final bool Function(String)? insertPlayground;
  final Future<PasswordFieldStatus> Function()? passwordCheck;
  bool _translate = false;
  String _transcriptionLanguage = 'auto';
  bool historySaveFailed = false;
  void Function(String)? onLivePreview;
  _LiveDictation? _livePreview;
  _LiveDictation? _finishingLive;
  GeminiDictationService? _gemini;
  int _generation = 0;

  void cancelProcessing() {
    _generation++;
    _livePreview?.transport.stop();
    _finishingLive?.transport.stop();
    _gemini?.cancel();
    _livePreview = null;
    _finishingLive = null;
    _gemini = null;
  }

  void _checkCancelled(int generation) {
    if (generation != _generation) {
      throw const DictationException('cancelled', 'Dictation cancelled.');
    }
  }

  final List<String> _audit = [];
  final Set<String> _reportedIssues = {};
  String? _targetApplication;

  void _reportIssue(
    String code, {
    Object? error,
    StackTrace? stackTrace,
    Map<String, Object?> details = const {},
  }) {
    if (!_reportedIssues.add(code)) return;
    reportOperationalIssue(
      code,
      error: error,
      stackTrace: stackTrace,
      details: {
        ...details,
        if (_targetApplication != null)
          'target_application': _targetApplication,
      },
      audit: _audit,
    );
  }

  void _recordAudit(String event) {
    if (_audit.length < 500) _audit.add(event);
    writeDiagnosticLog(event);
    final issue = operationalIssueCode(event);
    if (issue != null) _reportIssue(issue, details: {'event': event});
  }

  Future<void> start({bool translate = false}) async {
    final generation = ++_generation;
    _audit.clear();
    _reportedIssues.clear();
    _targetApplication = null;
    final startupClock = Stopwatch()..start();
    _recordAudit('Session started');
    _recordAudit('Recording: setup started 0ms');
    _recordAudit('Recording: focus check started');
    await _checkPasswordField();
    _recordAudit('Recording: focus check completed');
    _checkCancelled(generation);
    historySaveFailed = false;
    _recordAudit('Recording: API key lookup started');
    final key = await settings.apiKey();
    _recordAudit('Recording: API key lookup completed');
    _checkCancelled(generation);
    if (key.isEmpty) {
      throw const DictationException(
        'key_missing',
        'Please set your Gemini API key in Settings.',
      );
    }
    _recordAudit(
      'Recording: setup checks complete ${startupClock.elapsedMilliseconds}ms',
    );
    _translate = translate;
    _transcriptionLanguage = translate ? 'auto' : settings.language();
    final preview = onLivePreview;
    if (preview == null) {
      try {
        await audio.start(deviceId: settings.deviceId());
      } catch (error, stackTrace) {
        _reportIssue(
          'recording_start_failed',
          error: error,
          stackTrace: stackTrace,
          details: {'live_mode': false},
        );
        rethrow;
      }
      await _checkCapture(generation);
      _recordAudit(
        'Recording: microphone started ${startupClock.elapsedMilliseconds}ms',
      );
    } else {
      final playground = playgroundActive?.call() == true;
      final target = playground ? 0 : desktop.captureTarget();
      if (target != 0) {
        unawaited(
          desktop
              .targetApplication(target)
              .then((application) {
                if (generation == _generation) _targetApplication = application;
              })
              .catchError((Object _) {}),
        );
      }
      void liveAudit(String event) {
        if (generation != _generation) return;
        _recordAudit('Live +${startupClock.elapsedMilliseconds}ms $event');
      }

      void update(String message) {
        if (generation == _generation) preview(message);
      }

      final typing = !translate;
      liveAudit(
        'start mode=${typing ? 'dictation' : 'translation'} target=${playground ? 'playground' : 'external'}',
      );
      final transport =
          createLiveTransport?.call(update) ??
          LiveTranscribeService(
            apiKey: key,
            model: settings.liveModel(),
            languageCodes: [
              if (_transcriptionLanguage != 'auto') _transcriptionLanguage,
            ],
            customVocabulary: settings.liveVocabulary(),
            manualActivity: true,
            splitOnPauses: typing,
            onStatus: update,
            onAudit: liveAudit,
          );
      final live = _LiveDictation(transport, typing: typing);
      var finals = 0;
      var totalWords = 0;
      var firstInterim = true;
      transport.interim.listen((partial) {
        if (transport.failed) return;
        if (firstInterim && partial.trim().isNotEmpty) {
          firstInterim = false;
          liveAudit('first interim received');
        }
        if (typing) {
          if (identical(_livePreview, live)) {
            update(
              partial.trim().isEmpty
                  ? LiveTranscribeService.listening
                  : partial,
            );
          }
        } else {
          update(live.text.isEmpty ? partial : '${live.text} $partial');
        }
      });
      transport.finalSegment.listen((segment) {
        if (generation != _generation || segment.trim().isEmpty) return;
        final sequence = ++finals;
        final words = segment.trim().split(RegExp(r'\s+')).length;
        totalWords += words;
        liveAudit('final #$sequence words=$words totalWords=$totalWords');
        final delta = live.text.isEmpty ? segment.trim() : ' ${segment.trim()}';
        live.text += delta;
        if (!live.typing) {
          update(live.text);
          return;
        }
        if (identical(_livePreview, live) && !transport.failed) {
          update(LiveTranscribeService.listening);
        }
        live.delivery = live.delivery.then((_) async {
          if (generation != _generation) return;
          if (live.deliveryFailed) {
            liveAudit(
              'typing #$sequence skipped after earlier delivery failure',
            );
            return;
          }
          var stage = 'focus check';
          liveAudit('typing #$sequence checking target');
          try {
            await _checkPasswordField();
            if (generation != _generation) return;
            if (canPaste?.call() == false) {
              throw StateError('Text field lost focus.');
            }
            if (playground) {
              if (playgroundActive?.call() != true) {
                throw StateError('Playground lost focus.');
              }
              live.deliveryAttempted = true;
              stage = 'playground insertion';
              liveAudit('typing #$sequence started words=$words');
              if (insertPlayground?.call(delta) != true) {
                throw StateError('Playground lost focus.');
              }
            } else {
              if (target == 0 || desktop.captureTarget() != target) {
                throw StateError('Target window changed.');
              }
              live.deliveryAttempted = true;
              stage = 'Windows input dispatch';
              liveAudit('typing #$sequence started words=$words');
              await desktop.typeText(
                delta,
                target,
                active: () => generation == _generation,
                onAudit: (event) => liveAudit('typing #$sequence $event'),
                allowHeldModifiers: true,
              );
            }
            liveAudit(
              'typing #$sequence ${playground ? 'inserted' : 'dispatched'} words=$words',
            );
          } catch (error, stackTrace) {
            live.deliveryFailed = true;
            _reportIssue(
              'live_delivery_failed',
              error: error,
              stackTrace: stackTrace,
              details: {'stage': stage, 'sequence': sequence, 'words': words},
            );
            final reason = switch (error) {
              DictationException(:final code) => code,
              StateError(:final message)
                  when message ==
                      'Release the shortcut keys to type the transcript.' =>
                'modifiers held',
              _ => error.runtimeType.toString(),
            };
            liveAudit('typing #$sequence failed at $stage: $reason');
          }
        });
      });
      _livePreview = live;
      try {
        transport.start();
        var firstAudio = true;
        await audio.startLive((bytes) {
          if (firstAudio) {
            firstAudio = false;
            final delayMs = startupClock.elapsedMilliseconds;
            _recordAudit('Recording: first audio captured ${delayMs}ms');
            if (delayMs > 1000) {
              _reportIssue(
                'audio_capture_start_delayed',
                details: {'delay_ms': delayMs},
              );
            }
          }
          transport.add(bytes);
        }, deviceId: settings.deviceId());
        await _checkCapture(generation);
        if (!transport.failed) update(LiveTranscribeService.listening);
        _recordAudit(
          'Recording: microphone started ${startupClock.elapsedMilliseconds}ms',
        );
      } catch (error, stackTrace) {
        _reportIssue(
          'recording_start_failed',
          error: error,
          stackTrace: stackTrace,
          details: {'live_mode': true},
        );
        transport.stop();
        if (identical(_livePreview, live)) _livePreview = null;
        rethrow;
      }
    }
  }

  Future<void> _checkCapture(int generation) async {
    if (generation == _generation) return;
    final recording = await audio.stop();
    if (recording != null) await recording.file.delete();
    _checkCancelled(generation);
  }

  Future<void> finish({void Function(String)? onChunk}) async {
    final generation = _generation;
    final afterStopClock = Stopwatch()..start();
    void audit(String stage) {
      final message =
          'After stop: $stage ${afterStopClock.elapsedMilliseconds}ms';
      if (generation == _generation) _recordAudit(message);
      if (kDebugMode) debugPrint(message);
    }

    audit('begin');
    historySaveFailed = false;
    final live = _livePreview;
    _finishingLive = live;
    _livePreview = null;
    RecordedAudioResult? recording;
    int? historyId;
    try {
      recording = await audio.stop();
      audit('audio stopped');
      _checkCancelled(generation);
      await live?.transport.finish();
      await live?.delivery;
      _checkCancelled(generation);
      audit('live queue complete');
    } catch (error, stackTrace) {
      _reportIssue(
        'recording_finish_failed',
        error: error,
        stackTrace: stackTrace,
        details: {
          'live_mode': live != null,
          if (recording != null) 'duration_ms': recording.durationMs,
        },
      );
      live?.transport.stop();
      if (generation == _generation) {
        _finishingLive = null;
        _gemini = null;
      }
      if (recording != null && await recording.file.exists()) {
        await recording.file.delete();
      }
      rethrow;
    }
    if (recording == null) {
      _reportIssue('audio_empty', details: {'live_mode': live != null});
      throw const DictationException(
        'audio_empty',
        'No audio captured. Wait for “Speak now”, then try again.',
      );
    }
    try {
      _checkCancelled(generation);
      await _checkPasswordField();
      _checkCancelled(generation);
      final recordingAvailable = await recording.file.exists();
      final liveText = live?.text.trim() ?? '';
      if (!recordingAvailable && liveText.isEmpty) {
        throw const DictationException(
          'audio_missing',
          'The recording became unavailable. Please try again.',
        );
      }
      if (recordingAvailable) {
        DictationGuardrails.validateAudio(recording.file, recording.durationMs);
      } else {
        audit('recording unavailable; using live text');
      }
      if (live != null && !live.transport.failed && live.text.trim().isEmpty) {
        audit('live silent');
        throw const DictationException(
          'audio_silent',
          'No speech detected. Speak louder or check your microphone.',
        );
      }
      final liveComplete =
          live != null && !live.transport.failed && liveText.isNotEmpty;
      final liveTextAvailable = liveComplete || !recordingAvailable;
      audit(
        liveComplete
            ? 'live complete'
            : liveTextAvailable
            ? 'live text recovery'
            : 'full recovery needed',
      );
      Duration? submittedAudio;
      final mode = _translate
          ? DictationLanguageMode.translate
          : DictationLanguageMode.auto;
      final key = await settings.apiKey();
      _checkCancelled(generation);
      final model = settings.model();
      final service = GeminiDictationService(
        key,
        model: model,
        systemPrompt: settings.systemPrompt(),
        onModelFallback: (fallbackModel) async {
          try {
            await settings.setModel(fallbackModel);
            audit('model fallback saved');
          } catch (_) {
            audit('model fallback save failed');
          }
        },
        onAudit: (event) {
          if (generation == _generation) _recordAudit(event);
        },
      );
      _gemini = service;
      Duration? geminiRequest;
      var text = liveTextAvailable ? liveText : '';
      var needsBatch = !liveTextAvailable;
      var requestLimit = geminiMaxRequests;
      final target = settings.targetLanguage();
      if (liveTextAvailable) {
        if (_translate) {
          final requestClock = Stopwatch()..start();
          onLivePreview?.call('Translating…');
          requestLimit--;
          try {
            final translated =
                await (formatTranscript ?? service.formatTranscript)(
                  text,
                  targetLanguage: target,
                );
            _checkCancelled(generation);
            text = translated;
          } catch (error) {
            _checkCancelled(generation);
            if (error is DictationException && error.code == 'quota_exceeded') {
              rethrow;
            }
            needsBatch = recordingAvailable;
            audit('live text processing failed (${error.runtimeType})');
          }
          geminiRequest = requestClock.elapsed;
        }
      }
      if (needsBatch) {
        if (live != null) onLivePreview?.call('Transcribing full recording…');
        if (recording.file.lengthSync() <=
            GeminiDictationService.maxAudioBytes) {
          await shortenInternalPauses(recording.file);
        }
        try {
          submittedAudio = await normalizedWavDuration(recording.file);
        } catch (_) {
          submittedAudio = recording.submittedAudio;
        }
        audit('audio preparation complete');
        _checkCancelled(generation);
        final requestClock = Stopwatch()..start();
        audit('full request start');
        final transcribe = _transcribe;
        text = transcribe != null
            ? await transcribe(
                recording.file,
                recording.durationSec,
                key,
                mode,
                target,
                model,
                _transcriptionLanguage,
              )
            : await service.transcribe(
                recording.file,
                recording.durationSec,
                mode: mode,
                targetLanguage: target,
                transcriptionLanguage: _transcriptionLanguage,
                onChunk: onChunk,
                requestLimit: requestLimit,
                allowFileUpload: live != null,
              );
        geminiRequest = (geminiRequest ?? Duration.zero) + requestClock.elapsed;
        audit('full request complete');
      }
      _checkCancelled(generation);
      final afterStop = afterStopClock.elapsed;
      final restoreClipboard = settings.restoreClipboard();
      bool active() => generation == _generation;
      var clipboardSaved = false;
      Future<bool> saveClipboard() async {
        if (clipboardSaved) return true;
        _checkCancelled(generation);
        try {
          await desktop.copyTranscript(text);
          clipboardSaved = true;
        } catch (_) {
          clipboardSaved = false;
        }
        return clipboardSaved;
      }

      Future<DictationException>
      clipboardFallback() async => DictationException(
        'clipboard_fallback',
        await saveClipboard()
            ? 'Could not paste automatically. Your text is copied to clipboard!'
            : 'Transcript saved in history. Clipboard unavailable.',
      );

      if (!restoreClipboard) await saveClipboard();
      _checkCancelled(generation);
      try {
        historyId = await settings.addHistory(
          text,
          Duration(milliseconds: recording.durationMs),
          capturedAudio: recording.capturedAudio,
          submittedAudio: submittedAudio,
          afterStop: afterStop,
          geminiRequest: geminiRequest,
          technicalDetails: List.of(_audit),
          mode: _translate ? 'translate' : 'dictate',
        );
      } catch (error, stackTrace) {
        if (generation == _generation) historySaveFailed = true;
        _reportIssue(
          'history_save_failed',
          error: error,
          stackTrace: stackTrace,
        );
      }
      _checkCancelled(generation);
      audit('history attempted');
      if (historySaveFailed) {
        await saveClipboard();
        _checkCancelled(generation);
      }
      if (liveComplete && live.typing && !live.deliveryFailed) return;
      if (live?.deliveryAttempted == true || live?.deliveryFailed == true) {
        final copied = await saveClipboard();
        _checkCancelled(generation);
        throw DictationException(
          'live_delivery_fallback',
          copied
              ? historySaveFailed
                    ? 'Copied to clipboard; history save failed.'
                    : 'Full transcript copied to clipboard.'
              : historySaveFailed
              ? 'Could not save or copy the full transcript.'
              : 'Full transcript saved to history only.',
        );
      }
      await _checkPasswordField();
      _checkCancelled(generation);
      if (canPaste != null && !canPaste!()) {
        throw await clipboardFallback();
      }
      if (playgroundActive?.call() == true) {
        if (insertPlayground?.call(text) != true) {
          throw await clipboardFallback();
        }
      } else {
        final target = desktop.captureTarget();
        if (target == 0) {
          throw await clipboardFallback();
        }
        try {
          _targetApplication ??= await desktop.targetApplication(target);
        } catch (_) {
          // Diagnostics must never block transcript delivery.
        }
        if (settings.typeText() || (!restoreClipboard && !clipboardSaved)) {
          await desktop.typeText(text, target, active: active);
        } else {
          try {
            await desktop.paste(
              text,
              target,
              restoreClipboard: restoreClipboard && !historySaveFailed,
              active: active,
            );
          } on PasteNotDispatched {
            await desktop.typeText(text, target, active: active);
          }
        }
      }
    } catch (error, stackTrace) {
      audit('delivery or processing failed: ${error.runtimeType}');
      final code = error is DictationException
          ? error.code
          : 'dictation_processing_failed';
      if (!const {
        'cancelled',
        'password_field',
        'key_missing',
      }.contains(code)) {
        _reportIssue(
          code,
          error: error,
          stackTrace: stackTrace,
          details: {
            'live_mode': live != null,
            'live_failed': live?.transport.failed ?? false,
            'delivery_failed': live?.deliveryFailed ?? false,
            'duration_ms': recording.durationMs,
          },
        );
      }
      rethrow;
    } finally {
      if (generation == _generation) {
        _finishingLive = null;
        _gemini = null;
      }
      audit('processing finished');
      if (historyId != null && generation == _generation) {
        try {
          await settings.updateTechnicalDetails(historyId, List.of(_audit));
        } catch (error, stackTrace) {
          if (generation == _generation) historySaveFailed = true;
          _reportIssue(
            'history_details_update_failed',
            error: error,
            stackTrace: stackTrace,
          );
        }
      }
      if (await recording.file.exists()) await recording.file.delete();
      audit('complete');
    }
  }

  Future<void> _checkPasswordField() async {
    final status = await passwordCheck?.call().timeout(
      const Duration(seconds: 5),
      onTimeout: () => PasswordFieldStatus.unknown,
    );
    if (status == PasswordFieldStatus.password) {
      throw const DictationException(
        'password_field',
        'Voice input is unavailable in password fields.',
      );
    }
    if (status == PasswordFieldStatus.unknown) {
      throw const DictationException(
        'focus_check_unavailable',
        'Could not check the focused field. Try again.',
      );
    }
  }

  Future<void> cancel() async {
    cancelProcessing();
    final recording = await audio.stop();
    if (recording != null && await recording.file.exists()) {
      await recording.file.delete();
    }
  }

  Future<void> dispose() {
    cancelProcessing();
    return audio.dispose();
  }
}
