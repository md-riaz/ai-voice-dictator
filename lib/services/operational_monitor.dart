import 'dart:async';

import 'package:sentry_flutter/sentry_flutter.dart';

import 'diagnostic_log.dart';

final _lastReport = <String, DateTime>{};
const _reportInterval = Duration(minutes: 5);

String? operationalIssueCode(String event) {
  final value = event.toLowerCase();
  if (value.contains('socket upgrade failed')) return 'live_connection_failed';
  if (value.contains('setup timeout')) return 'live_setup_timeout';
  if (value.contains('socket error')) return 'live_socket_error';
  if (value.contains('provider error')) return 'live_provider_error';
  if (value.contains('drain timeout')) return 'live_response_timeout';
  if (value.contains('pause finalization failed')) {
    return 'live_pause_finalization_failed';
  }
  if (value.contains('live unavailable')) return 'live_unavailable';
  if (value.contains('retrying live connection')) {
    return 'live_connection_retry';
  }
  if (value.contains('typing #') && value.contains('failed at')) {
    return 'live_delivery_failed';
  }
  if (value.contains('stream failed')) return 'gemini_stream_failed';
  final http = RegExp(r'unary http (\d+)').firstMatch(value);
  if (http != null && int.parse(http.group(1)!) >= 400) {
    return 'gemini_http_error';
  }
  if (value.contains('model fallback')) return 'gemini_model_fallback';
  if (value.contains('recording unavailable')) return 'audio_recording_missing';
  if (value.contains('live silent')) return 'audio_no_speech';
  if (value.contains('live text processing failed')) {
    return 'live_processing_failed';
  }
  if (value.contains('full recovery needed')) return 'live_batch_recovery';
  return null;
}

void reportOperationalIssue(
  String code, {
  Object? error,
  StackTrace? stackTrace,
  Map<String, Object?> details = const {},
  List<String> audit = const [],
  SentryLevel level = SentryLevel.warning,
}) {
  final now = DateTime.now();
  final last = _lastReport[code];
  if (last != null && now.difference(last) < _reportInterval) return;
  _lastReport[code] = now;
  writeDiagnosticLog(
    'Operational issue: $code',
    error: error,
    stack: stackTrace,
  );
  if (!Sentry.isEnabled) return;
  final context = <String, Object?>{
    ...details,
    if (error != null) 'error_type': error.runtimeType.toString(),
    if (audit.isNotEmpty)
      'audit': audit
          .skip(audit.length > 80 ? audit.length - 80 : 0)
          .map((entry) => entry.length > 240 ? entry.substring(0, 240) : entry)
          .toList(),
  };
  unawaited(
    Sentry.captureEvent(
      SentryEvent(
        message: SentryMessage('Operational issue: $code'),
        logger: 'ai_voice_dictator.operational',
        level: level,
      ),
      stackTrace: stackTrace,
      withScope: (scope) async {
        await scope.setTag('issue_code', code);
        scope.setContexts('diagnostics', context);
      },
    ),
  );
}
