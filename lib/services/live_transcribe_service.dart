import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class LiveTranscribeService {
  LiveTranscribeService({
    required String apiKey,
    required this.model,
    this.languageCodes = const [],
    this.customVocabulary = const [],
    this.manualActivity = false,
    this.splitOnPauses = false,
    this.onStatus,
    this.onAudit,
    Future<WebSocket> Function()? connect,
    this.connectionTimeout = const Duration(seconds: 5),
    this.drainTimeout = const Duration(seconds: 10),
    this.rotationInterval = const Duration(minutes: 9, seconds: 30),
  }) : assert(!splitOnPauses || manualActivity),
       _connect = connect ?? (() => _openSocket(apiKey, connectionTimeout));

  static const connecting = 'Connecting…';
  static const listening = 'Listening';
  static const unavailable = 'Live transcription unavailable';
  static const _frameBytes = 3200;
  static const _maxBufferedBytes = _frameBytes * 200;
  static const _path =
      '/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

  final String model;
  final List<String> languageCodes;
  final List<String> customVocabulary;
  final bool manualActivity;
  final bool splitOnPauses;
  final void Function(String)? onStatus;
  final void Function(String)? onAudit;
  final Future<WebSocket> Function() _connect;
  final Duration connectionTimeout;
  final Duration drainTimeout;
  final Duration rotationInterval;
  final _interim = StreamController<String>.broadcast(sync: true);
  final _final = StreamController<String>.broadcast(sync: true);
  final _pending = BytesBuilder();

  _Connection? _connection;
  Future<void>? _transition;
  Future<void>? _finishOperation;
  Timer? _rotateTimer;
  Future<void>? _pause;
  bool _started = false;
  bool _acceptAudio = false;
  bool _ending = false;
  bool _closed = false;
  bool _retried = false;
  bool _failed = false;
  bool _quotaExceeded = false;
  bool _hasFinalTranscript = false;

  Stream<String> get interim => _interim.stream;
  Stream<String> get finalSegment => _final.stream;
  bool get failed => _failed;
  bool get quotaExceeded => _quotaExceeded;

  void start() {
    if (_started || _closed) return;
    _started = true;
    _transition = _open();
  }

  void add(Uint8List bytes) {
    if (!_started || _ending || _closed) return;
    if (_pending.length + bytes.length > _maxBufferedBytes) {
      _unavailable();
      return;
    }
    _pending.add(bytes);
    if (_acceptAudio && _pending.length >= _frameBytes) _flush(_connection!);
  }

  Future<void> finish() => _finishOperation ??= _finish();

  Future<void> _finish() async {
    _ending = true;
    _rotateTimer?.cancel();
    await _transition;
    if (_pause case final pause?) await pause;
    final connection = _connection;
    if (connection != null && !await _drain(connection)) _unavailable();
    stop();
  }

  void stop() {
    if (_closed) return;
    _closed = true;
    _rotateTimer?.cancel();
    _pending.clear();
    _detach();
    scheduleMicrotask(() {
      unawaited(_interim.close());
      unawaited(_final.close());
    });
  }

  Future<void> _open() async {
    if (_closed) return;
    if (!failed) onStatus?.call(connecting);
    onAudit?.call('socket connecting');
    var abandoned = false;
    final WebSocket socket;
    try {
      socket = await _connect()
          .then((socket) {
            if (abandoned || _closed) unawaited(_closeSocket(socket));
            return socket;
          })
          .timeout(
            connectionTimeout,
            onTimeout: () {
              abandoned = true;
              throw TimeoutException('Live connection timed out.');
            },
          );
    } catch (error) {
      final status = error is WebSocketException ? error.httpStatusCode : null;
      onAudit?.call(
        'socket upgrade failed type=${error.runtimeType} httpStatus=$status',
      );
      if (status == 429) _quotaExceeded = true;
      await _retryOrStop(
        transient:
            error is SocketException ||
            error is TimeoutException ||
            status == 408 ||
            (status != null && status >= 500),
      );
      return;
    }
    if (_closed) return;

    final connection = _Connection(socket);
    _connection = connection;
    connection.subscription = socket.listen(
      (message) => _receive(connection, message),
      onError: (Object error) {
        if (_connection != connection) return;
        onAudit?.call('socket error type=${error.runtimeType}');
        _quotaExceeded |=
            (error is WebSocketException && error.httpStatusCode == 429) ||
            _isQuota(socket.closeReason);
        _disconnected(connection, transient: true);
      },
      onDone: () {
        if (_connection != connection) return;
        final code = socket.closeCode;
        onAudit?.call('socket closed code=$code');
        _quotaExceeded |= _isQuota(socket.closeReason);
        _disconnected(
          connection,
          transient:
              code == null ||
              const {1005, 1006, 1011, 1012, 1013}.contains(code),
        );
      },
    );
    _send(connection, {
      'setup': {
        'model': 'models/$model',
        'generationConfig': {
          'responseModalities': ['TEXT'],
        },
        if (manualActivity)
          'realtimeInputConfig': {
            'automaticActivityDetection': {'disabled': true},
          },
        'inputAudioTranscription': {
          'languageCodes': languageCodes,
          if (customVocabulary.isNotEmpty) 'customVocabulary': customVocabulary,
        },
      },
    });

    if (!await connection.ready.future.timeout(
      connectionTimeout,
      onTimeout: () {
        onAudit?.call('setup timeout socketState=${socket.readyState}');
        return false;
      },
    )) {
      _detach();
      await _retryOrStop(transient: connection.mayRetry);
      return;
    }
    if (_connection != connection) return;

    _acceptAudio = true;
    _flush(connection);
    if (_connection != connection) return;
    if (!failed) onStatus?.call(listening);
    onAudit?.call('socket ready');
    if (!_ending) {
      _rotateTimer = Timer(rotationInterval, () {
        _transition = _rotate(connection);
      });
    }
  }

  Future<void> _retryOrStop({required bool transient}) async {
    if (_closed) return;
    if (transient && !_quotaExceeded && !_retried && !_ending) {
      _retried = true;
      onAudit?.call('retrying live connection');
      await _open();
    } else {
      _unavailable();
    }
  }

  Future<void> _rotate(_Connection connection) async {
    connection.rotating = true;
    if (_pause case final pause?) await pause;
    if (_closed || _connection != connection) return;
    final drained = await _drain(connection);
    if (_closed) return;
    _detach();
    if (!drained) {
      _unavailable();
    } else if (!_ending || _pending.isNotEmpty) {
      await _open();
    }
  }

  Future<bool> _drain(_Connection connection) async {
    _acceptAudio = false;
    _flush(connection, partial: true);
    if (_connection != connection) return false;
    if (!connection.sentAudio) return true;
    return _endActivity(connection);
  }

  Future<bool> _endActivity(_Connection connection) async {
    final drained = connection.drained = Completer<bool>();
    onAudit?.call(
      'sent ${manualActivity ? 'activityEnd' : 'audioStreamEnd'} '
      'audioMs=${connection.sentBytes ~/ 32} interimPending=${connection.interimPending}',
    );
    _send(connection, {
      'realtimeInput': manualActivity
          ? {'activityEnd': <String, Object>{}}
          : {'audioStreamEnd': true},
    });
    _checkDrain(connection);
    return drained.future.timeout(
      drainTimeout,
      onTimeout: () {
        onAudit?.call(
          'drain timeout socketState=${connection.socket.readyState} '
          'frames=${connection.drainFrames} finalSeen=${connection.hasDrainTranscript} '
          'completionAccepted=${connection.activityFinalized} interimPending=${connection.interimPending} '
          'finalEndSeconds=${connection.finalEndSeconds} '
          'waitingFor=${connection.interimPending
              ? 'interimResolution'
              : !manualActivity
              ? 'finalAudioCoverage'
              : !connection.hasDrainTranscript
              ? 'freshFinalText'
              : 'generationComplete'}',
        );
        if (_ending &&
            manualActivity &&
            !connection.interimPending &&
            !connection.hasDrainTranscript &&
            _hasFinalTranscript) {
          onAudit?.call('finish accepted empty trailing activity');
          return true;
        }
        return false;
      },
    );
  }

  Future<void> _finishPause(_Connection connection) async {
    onAudit?.call('pause detected; requesting final');
    if (!await _endActivity(connection)) {
      onAudit?.call('pause finalization failed');
      if (!_closed) _unavailable();
      return;
    }
    onAudit?.call('pause finalized');
    connection.drained = null;
    connection.drainFrames = 0;
    connection.sentBytes = 0;
    connection.quietBytes = 0;
    connection.activeBytes = 0;
    connection.hasDrainTranscript = false;
    connection.activityFinalized = false;
    _pause = null;
    if (!_ending && !connection.rotating && _connection == connection) {
      _acceptAudio = true;
      _flush(connection);
    }
  }

  void _checkDrain(_Connection connection) {
    final drained = connection.drained;
    if (drained == null || drained.isCompleted || connection.interimPending) {
      return;
    }
    // At 16 kHz PCM16, 32 bytes are one millisecond. Turn boundaries can
    // precede final input transcripts, so require coverage of the sent audio.
    if (manualActivity
        ? connection.activityFinalized && connection.hasDrainTranscript
        : (connection.finalEndSeconds ?? 0) * 32000 >= connection.sentBytes) {
      onAudit?.call('drain confirmed frames=${connection.drainFrames}');
      drained.complete(true);
    }
  }

  void _flush(_Connection connection, {bool partial = false}) {
    final bytes = _pending.takeBytes();
    var offset = 0;
    var pause = false;
    while (_connection == connection && bytes.length - offset >= 2) {
      final remaining = bytes.length - offset;
      if (!partial && remaining < _frameBytes) break;
      final length = remaining >= _frameBytes ? _frameBytes : remaining & ~1;
      final end = offset + length;
      if (splitOnPauses) {
        // shortcut: split on low PCM peaks; use a calibrated VAD for noisy rooms.
        final samples = ByteData.sublistView(bytes, offset, end);
        var quiet = true;
        for (var index = 0; index < length; index += 2) {
          if (samples.getInt16(index, Endian.little).abs() > 64) {
            quiet = false;
            break;
          }
        }
        if (quiet && !connection.sentAudio) {
          offset = end;
          continue;
        }
        connection.quietBytes = quiet ? connection.quietBytes + length : 0;
        if (!quiet) connection.activeBytes += length;
      }
      if (manualActivity && !connection.sentAudio) {
        _send(connection, {
          'realtimeInput': {'activityStart': <String, Object>{}},
        });
        if (_connection != connection) break;
      }
      connection.sentBytes += length;
      _send(connection, {
        'realtimeInput': {
          'audio': {
            'data': base64Encode(Uint8List.sublistView(bytes, offset, end)),
            'mimeType': 'audio/pcm;rate=16000',
          },
        },
      });
      offset = end;
      if (!partial &&
          splitOnPauses &&
          connection.quietBytes >= _frameBytes * 6 &&
          (connection.activeBytes >= _frameBytes * 3 ||
              connection.interimPending)) {
        pause = true;
        break;
      }
    }
    if (!_closed && offset < bytes.length) {
      _pending.add(Uint8List.sublistView(bytes, offset));
    }
    if (pause && _connection == connection) {
      _acceptAudio = false;
      _pause = _finishPause(connection);
    }
  }

  void _send(_Connection connection, Map<String, Object> json) {
    try {
      connection.socket.add(jsonEncode(json));
    } catch (_) {
      _disconnected(connection, transient: true);
    }
  }

  void _receive(_Connection connection, Object? message) {
    if (_connection != connection) return;
    final Object? json;
    try {
      json = jsonDecode(
        message is String ? message : utf8.decode(message as List<int>),
      );
    } catch (_) {
      _disconnected(connection, transient: false);
      return;
    }
    if (json is! Map<String, dynamic>) {
      _disconnected(connection, transient: false);
      return;
    }
    if (json['error'] case final Map<String, dynamic> error) {
      final code = error['code'];
      onAudit?.call('provider error code=${code is int ? code : 'unknown'}');
      _quotaExceeded |=
          error['code'] == 429 ||
          error['code'] == 8 ||
          _isQuota(error['status']) ||
          _isQuota(error['message']);
      _disconnected(connection, transient: false);
      return;
    }
    if (json.containsKey('setupComplete') && !connection.ready.isCompleted) {
      connection.ready.complete(true);
    }
    final serverContent = json['serverContent'];
    if (onAudit != null && connection.drained?.isCompleted == false) {
      connection.drainFrames++;
      if (serverContent is Map<String, dynamic>) {
        final finalText = serverContent['inputTranscription'];
        final hasFinal =
            finalText is Map &&
            finalText['text'] is String &&
            (finalText['text'] as String).trim().isNotEmpty;
        onAudit?.call(
          'drain frame #${connection.drainFrames} '
          'interim=${serverContent.containsKey('interimInputTranscription')} '
          'finalField=${finalText is Map} finalText=$hasFinal '
          'generationComplete=${serverContent['generationComplete'] == true} '
          'turnComplete=${serverContent['turnComplete'] == true} '
          'interrupted=${serverContent['interrupted'] == true}',
        );
      } else {
        onAudit?.call(
          'drain frame #${connection.drainFrames} without serverContent',
        );
      }
    }
    if (serverContent case final Map<String, dynamic> content) {
      if (content['interimInputTranscription'] case {
        'text': final String text,
      }) {
        connection.interimPending = text.trim().isNotEmpty;
        _interim.add(text);
      }
      if (content['inputTranscription']
          case final Map<String, dynamic> finalText
          when _connection == connection && finalText['text'] is String) {
        connection.interimPending = false;
        final text = finalText['text'] as String;
        if (manualActivity &&
            connection.drained != null &&
            text.trim().isNotEmpty) {
          connection.hasDrainTranscript = true;
        }
        final offset = finalText['endOffset'];
        if (offset is String && offset.endsWith('s')) {
          final seconds = double.tryParse(
            offset.substring(0, offset.length - 1),
          );
          if (seconds != null &&
              seconds.isFinite &&
              seconds > (connection.finalEndSeconds ?? 0)) {
            connection.finalEndSeconds = seconds;
          }
        }
        if (!failed && text.trim().isNotEmpty) {
          _hasFinalTranscript = true;
          _final.add(text);
        }
      }
      if (content['generationComplete'] == true &&
          connection.drained?.isCompleted == false) {
        connection.activityFinalized = true;
      }
      _checkDrain(connection);
    }
  }

  void _disconnected(_Connection connection, {required bool transient}) {
    if (_connection != connection) return;
    connection.mayRetry = transient;
    final opening = !connection.ready.isCompleted;
    final draining = connection.drained != null;
    _detach();
    if (opening || draining) return;
    if (connection.sentAudio) _markFailed();
    _transition = _retryOrStop(transient: transient);
  }

  void _markFailed() {
    if (_failed) return;
    _failed = true;
    onStatus?.call(unavailable);
    onAudit?.call('live unavailable');
  }

  void _unavailable() {
    _markFailed();
    stop();
  }

  void _detach() {
    _acceptAudio = false;
    _rotateTimer?.cancel();
    final connection = _connection;
    _connection = null;
    if (connection == null) return;
    if (!connection.ready.isCompleted) connection.ready.complete(false);
    final drained = connection.drained;
    if (drained != null && !drained.isCompleted) drained.complete(false);
    unawaited(connection.subscription?.cancel().catchError((Object _) {}));
    unawaited(_closeSocket(connection.socket));
  }

  static bool _isQuota(Object? reason) =>
      reason is String &&
      RegExp(
        r'\b429\b|quota|resource.exhausted|rate limit',
        caseSensitive: false,
      ).hasMatch(reason);

  static Future<WebSocket> _openSocket(String key, Duration timeout) async {
    final url = Uri(
      scheme: 'wss',
      host: 'generativelanguage.googleapis.com',
      path: _path,
    );
    final client = HttpClient()..connectionTimeout = timeout;
    var timedOut = false;
    Future<WebSocket> open(Uri url, {Map<String, String>? headers}) async {
      final socket = await WebSocket.connect(
        url.toString(),
        headers: headers,
        customClient: client,
        maxPayloadLength: 1024 * 1024,
      );
      if (timedOut) {
        unawaited(_closeSocket(socket));
      } else {
        socket.pingInterval = const Duration(seconds: 10);
      }
      return socket;
    }

    try {
      return await (() async {
        try {
          return await open(url, headers: {'x-goog-api-key': key});
        } on WebSocketException catch (error) {
          // Dart's networking timeline records the full URL when enabled.
          if (HttpClient.enableTimelineLogging ||
              !const {400, 401, 403}.contains(error.httpStatusCode)) {
            rethrow;
          }
          return open(url.replace(queryParameters: {'key': key}));
        }
      })().timeout(
        timeout,
        onTimeout: () {
          timedOut = true;
          throw TimeoutException('Live connection timed out.');
        },
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> _closeSocket(WebSocket socket) async {
    try {
      await socket.close(WebSocketStatus.normalClosure);
    } catch (_) {
      // A socket that has already failed can throw while closing.
    }
  }
}

class _Connection {
  _Connection(this.socket);

  final WebSocket socket;
  final ready = Completer<bool>();
  Completer<bool>? drained;
  StreamSubscription<dynamic>? subscription;
  int sentBytes = 0;
  int quietBytes = 0;
  int activeBytes = 0;
  int drainFrames = 0;
  double? finalEndSeconds;
  bool get sentAudio => sentBytes != 0;
  bool mayRetry = true;
  bool rotating = false;
  bool interimPending = false;
  bool hasDrainTranscript = false;
  bool activityFinalized = false;
}
