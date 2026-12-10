import 'dart:io';

const _auditOverride = String.fromEnvironment('LIVE_AUDIT_PATH');

final String diagnosticLogPath = _auditOverride.isNotEmpty
    ? _auditOverride
    : Platform.isMacOS
    ? '${Platform.environment['HOME'] ?? Directory.systemTemp.path}/Library/Logs/AI Voice Dictator/diagnostic.log'
    : '${Directory.systemTemp.path}${Platform.pathSeparator}ai-voice-dictator-diagnostic.log';

void writeDiagnosticLog(String event, {Object? error, StackTrace? stack}) {
  try {
    final file = File(diagnosticLogPath);
    file.parent.createSync(recursive: true);
    if (file.existsSync() && file.lengthSync() > 512 * 1024) {
      file.writeAsStringSync('');
    }
    final details = error == null ? '' : ' error=${error.runtimeType}';
    final trace = stack == null ? '' : '\n$stack';
    file.writeAsStringSync(
      '${DateTime.now().toIso8601String()} $event$details$trace\n',
      mode: FileMode.append,
    );
  } on FileSystemException {
    return;
  }
}
