import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:record/record.dart';
import 'package:velora/velora.dart';

import '../services/gemini_service.dart';
import 'settings_service.dart';
import 'settings_store.dart';

class SettingsController extends VeloraController {
  SettingsController({
    required this.store,
    required this.service,
    required this.onShortcutChanged,
    this.getAutoStart,
    this.onAutoStartChanged,
    this.initialError,
  });
  final SettingsStore store;
  final SettingsService service;
  final Future<void> Function(String, String, String) onShortcutChanged;
  final Future<bool> Function()? getAutoStart;
  final Future<void> Function(bool)? onAutoStartChanged;
  final String? initialError;
  bool _closed = false;
  Completer<void>? _micOperation;
  Future<void>? _cleanup;
  void _updateState(void Function() fn) {
    if (!_closed) {
      fn();
      update();
    }
  }

  final key = TextEditingController();
  final target = TextEditingController();
  String transcriptionLanguage = 'auto';
  final modelInput = TextEditingController();
  final liveModelInput = TextEditingController();
  final systemPrompt = TextEditingController();
  String modelChoice = SettingsStore.defaultModel;
  static const knownModels = SettingsStore.knownBatchModels;
  List<String> batchModels = knownModels;
  List<String> liveModels = const [SettingsStore.defaultLiveModel];
  StreamSubscription<Uint8List>? samples;
  StreamSubscription<Amplitude>? amplitude;
  List<InputDevice> devices = [];
  List<HistoryEntry> history = [];
  DictationStats stats = const DictationStats.empty();
  String statsPeriod = 'all';
  int _statsVersion = 0;
  int historyRetention = 0;
  bool historyHasMore = false;
  bool historyLoadingMore = false;
  int _historyVersion = 0;
  String? device;
  bool typeText = false;
  bool restoreClipboard = false;
  bool streamPreview = true;
  String shortcut = 'Ctrl+Win';
  String translationShortcut = 'Ctrl+Win+Alt';
  String handsFreeKey = 'Space';
  String keyStatus = 'Key missing';
  String? pageError;
  bool pageLoading = true;
  bool needsSetup = true;
  bool _keySaved = false;
  int _keyCheckVersion = 0;
  // shortcut: Recheck after app restart, persist only if that costs quota in practice.
  static final _keyChecks =
      Expando<({String key, ModelCatalog catalog, DateTime checkedAt})>();
  bool testingMic = false;
  bool? autoStart;
  bool changingAutoStart = false;
  double level = 0;

  void initialize() {
    pageError = initialError;
    load();
  }

  Future<void> load() async {
    try {
      final key = await store.apiKey().timeout(const Duration(seconds: 8));
      List<InputDevice> devices;
      try {
        devices = await service.listDevices().timeout(
          const Duration(seconds: 3),
        );
      } catch (_) {
        devices = [];
      }
      List<HistoryEntry> history;
      var historyUnavailable = false;
      try {
        history = await store.history().timeout(const Duration(seconds: 8));
      } catch (_) {
        history = [];
        historyUnavailable = true;
      }
      DictationStats stats;
      try {
        stats = await store.stats().timeout(const Duration(seconds: 4));
      } catch (_) {
        stats = const DictationStats.empty();
      }
      bool? autoStart;
      if (getAutoStart != null && onAutoStartChanged != null) {
        try {
          autoStart = await getAutoStart!();
        } catch (_) {
          autoStart = null;
        }
      }
      if (_closed) return;
      _updateState(() {
        this.key.text = key;
        transcriptionLanguage = store.language();
        target.text = store.targetLanguage();
        final savedModel = store.model();
        modelChoice = knownModels.contains(savedModel) ? savedModel : 'custom';
        modelInput.text = savedModel;
        liveModelInput.text = store.liveModel();
        systemPrompt.text =
            store.systemPrompt() ?? kDictationSystemInstruction.trim();
        typeText = store.typeText();
        restoreClipboard = store.restoreClipboard();
        streamPreview = store.streamPreview();
        shortcut = store.shortcut();
        translationShortcut = store.translationShortcut();
        handsFreeKey = store.handsFreeKey();
        this.devices = devices;
        final savedDevice = store.deviceId();
        device = savedDevice;
        this.history = history;
        this.stats = stats;
        historyRetention = store.historyRetention();
        historyHasMore = history.length == 50 && history.last.id != null;
        if (historyUnavailable) pageError = 'Could not load dictation history.';
        this.autoStart = autoStart;
        keyStatus = key.isEmpty ? 'Key missing' : 'Checking saved key…';
        needsSetup = key.isEmpty;
        _keySaved = key.isNotEmpty;
        pageLoading = false;
      });
      if (key.isNotEmpty) {
        unawaited(_testKey(useCached: true));
      } else {
        _keyChecks[store] = null;
      }
    } catch (_) {
      if (!_closed) {
        _updateState(() {
          pageError = 'Could not load settings or microphone devices.';
          pageLoading = false;
        });
      }
    }
  }

  void keyChanged(String value) {
    _updateState(() {
      _keyCheckVersion++;
      _keySaved = false;
      keyStatus = value.trim().isEmpty ? 'Key missing' : 'Unsaved key';
      batchModels = knownModels;
      liveModels = const [SettingsStore.defaultLiveModel];
    });
  }

  Future<void> refreshHistory() async {
    final version = ++_historyVersion;
    try {
      final entries = await store.history();
      final currentStats = await store.stats(
        daysCount: statsPeriod == 'week' ? 7 : 30,
        period: statsPeriod,
      );
      if (version != _historyVersion) return;
      _updateState(() {
        history = entries;
        stats = currentStats;
        historyHasMore = entries.length == 50 && entries.last.id != null;
        historyLoadingMore = false;
      });
    } catch (_) {
      _updateState(() => pageError = 'Could not load dictation history.');
    }
  }

  Future<void> refreshStats({String? period}) async {
    if (period != null) statsPeriod = period;
    final version = ++_statsVersion;
    final selected = statsPeriod;
    _updateState(() {});
    try {
      final currentStats = await store.stats(
        daysCount: selected == 'week' ? 7 : 30,
        period: selected,
      );
      if (version != _statsVersion) return;
      _updateState(() => stats = currentStats);
    } catch (_) {
      _updateState(() => pageError = 'Could not load statistics.');
    }
  }

  Future<void> loadMoreHistory() async {
    if (!historyHasMore || historyLoadingMore || history.isEmpty) return;
    final beforeId = history.last.id;
    if (beforeId == null) return;
    final version = _historyVersion;
    _updateState(() => historyLoadingMore = true);
    try {
      final entries = await store.historyPage(beforeId: beforeId);
      if (version != _historyVersion) return;
      _updateState(() {
        history.addAll(entries);
        historyHasMore = entries.length == 50 && entries.last.id != null;
      });
    } catch (_) {
      if (version == _historyVersion) {
        _updateState(() => pageError = 'Could not load more history.');
      }
    } finally {
      if (version == _historyVersion) {
        _updateState(() => historyLoadingMore = false);
      }
    }
  }

  Future<void> setStreamPreview(bool value) async {
    try {
      await store.setStreamPreview(value);
      _updateState(() => streamPreview = value);
    } catch (_) {
      _updateState(
        () => pageError = 'Could not save streaming preview setting.',
      );
    }
  }

  Future<void> setHistoryRetention(int days) async {
    try {
      await store.setHistoryRetention(days);
      _updateState(() => historyRetention = days);
      await refreshHistory();
    } catch (_) {
      _updateState(() => pageError = 'Could not save history retention.');
    }
  }

  Future<void> clearHistory() async {
    try {
      await store.clearHistory();
    } catch (_) {
      await refreshHistory();
      _updateState(() => pageError = 'Could not clear dictation history.');
      return;
    }
    await refreshHistory();
  }

  Future<void> saveKey() async {
    final savedKey = key.text.trim();
    try {
      await store.saveApiKey(savedKey);
      if (_keyChecks[store]?.key != savedKey) _keyChecks[store] = null;
      if (!_closed && key.text.trim() == savedKey) {
        _updateState(() {
          pageError = null;
          _keySaved = savedKey.isNotEmpty;
          if (savedKey.isEmpty) needsSetup = true;
        });
        if (savedKey.isEmpty) {
          _updateState(() => keyStatus = 'Key missing');
        } else {
          await _testKey(useCached: true);
        }
      }
    } catch (error) {
      final operation = savedKey.isEmpty ? 'delete' : 'write';
      final status = error is PlatformException && error.details is int
          ? ' status=${error.details}'
          : '';
      debugPrint(
        'API key secure storage $operation failed: '
        'type=${error.runtimeType}$status',
      );
      if (!_closed) {
        _updateState(() => pageError = 'Could not save the API key securely.');
      }
    }
  }

  Future<void> testKey() => _testKey();

  Future<void> _testKey({bool useCached = false}) async {
    final key = this.key.text.trim();
    final version = ++_keyCheckVersion;
    if (key.isEmpty) {
      _updateState(() => keyStatus = 'Key missing');
      return;
    }
    final cached = useCached && _keySaved ? _keyChecks[store] : null;
    final age = cached == null
        ? null
        : DateTime.now().difference(cached.checkedAt);
    final reuse =
        cached?.key == key &&
        age != null &&
        !age.isNegative &&
        age < const Duration(hours: 24);
    if (!reuse) {
      _updateState(() {
        keyStatus = _keySaved ? 'Checking saved key…' : 'Checking key…';
      });
    }
    try {
      final catalog = reuse ? cached!.catalog : await service.validateKey(key);
      final statusCode = catalog.statusCode;
      if (!_closed &&
          version == _keyCheckVersion &&
          this.key.text.trim() == key) {
        if (!reuse && _keySaved) {
          _keyChecks[store] = const [200, 400, 401, 403].contains(statusCode)
              ? (key: key, catalog: catalog, checkedAt: DateTime.now())
              : null;
        }
        _updateState(() {
          keyStatus = statusCode == 200
              ? (_keySaved ? 'Connected' : 'Valid — save key')
              : 'Validation failed (HTTP $statusCode)';
          if (statusCode == 200) {
            if (_keySaved) needsSetup = false;
            batchModels = {
              SettingsStore.defaultModel,
              ...(catalog.batchModels.isEmpty
                  ? knownModels
                  : catalog.batchModels),
            }.toList();
            liveModels = {
              SettingsStore.defaultLiveModel,
              ...catalog.liveModels,
            }.toList();
          }
        });
      }
    } catch (_) {
      if (!_closed &&
          version == _keyCheckVersion &&
          this.key.text.trim() == key) {
        if (_keySaved) _keyChecks[store] = null;
        _updateState(() => keyStatus = 'Could not check connection');
      }
    }
  }

  Future<void> changeShortcuts(
    String primary,
    String translation, {
    String? key,
  }) async {
    final newKey = key ?? handsFreeKey;
    try {
      if (!SettingsStore.validShortcuts(primary, translation) ||
          !SettingsStore.handsFreeKeys.contains(newKey)) {
        throw const FormatException('Choose a valid shortcut combination.');
      }
      await onShortcutChanged(primary, translation, newKey);
      try {
        await store.setShortcuts(primary, translation, newKey);
      } catch (_) {
        await onShortcutChanged(shortcut, translationShortcut, handsFreeKey);
        rethrow;
      }
      if (!_closed) {
        _updateState(() {
          shortcut = primary;
          translationShortcut = translation;
          handsFreeKey = newKey;
          pageError = null;
        });
      }
    } catch (e) {
      if (!_closed) {
        _updateState(() => pageError = 'Shortcut could not be registered: $e');
      }
    }
  }

  Future<void> toggleMic() async {
    if (_closed || _micOperation != null) return;
    _micOperation = Completer<void>();
    try {
      if (testingMic) {
        await stopMic();
        return;
      }
      try {
        if (!await service.hasPermission()) {
          throw StateError('Microphone permission denied.');
        }
        final selected = devices.where((d) => d.id == device).firstOrNull;
        if (device != null && selected == null) {
          if (!_closed) {
            _updateState(
              () => pageError =
                  'Selected microphone unavailable. Choose another input.',
            );
          }
          return;
        }
        final stream = await service.startMic(selected);
        samples = stream.listen(
          (_) {},
          onError: (_) {
            if (!_closed) {
              _updateState(() => pageError = 'Microphone test failed.');
            }
          },
        );
        amplitude = service.levels().listen((a) {
          if (!_closed) {
            _updateState(() => level = ((a.current + 60) / 60).clamp(0, 1));
          }
        });
        if (!_closed) {
          _updateState(() {
            testingMic = true;
            pageError = null;
          });
        }
      } catch (_) {
        if (!_closed) {
          _updateState(() => pageError = 'Could not start microphone test.');
        }
      }
    } finally {
      _micOperation?.complete();
      _micOperation = null;
    }
  }

  Future<void> stopMic() async {
    await amplitude?.cancel();
    await service.stopMic();
    await samples?.cancel();
    if (!_closed) {
      _updateState(() {
        testingMic = false;
        level = 0;
      });
    }
  }

  void chooseModel(String value) {
    _updateState(() => modelChoice = value);
  }

  Future<void> saveModel() async {
    final model = modelChoice == 'custom'
        ? modelInput.text.trim()
        : modelChoice;
    if (!SettingsStore.validModel(model) || model == 'custom') {
      throw const FormatException('Use a Gemini model ID, not a URL or path.');
    }
    await store.setModel(model);
    _updateState(() => modelInput.text = model);
  }

  Future<void> saveLiveModel({required bool reset}) async {
    final model = reset
        ? SettingsStore.defaultLiveModel
        : liveModelInput.text.trim();
    if (!SettingsStore.validModel(model)) {
      throw const FormatException('Invalid Gemini live model ID.');
    }
    await store.setLiveModel(model);
    _updateState(() => liveModelInput.text = store.liveModel());
  }

  Future<void> saveSystemPrompt() async {
    final value = systemPrompt.text.trim();
    await store.setSystemPrompt(
      value == kDictationSystemInstruction.trim() ? null : value,
    );
    _updateState(
      () => systemPrompt.text =
          store.systemPrompt() ?? kDictationSystemInstruction.trim(),
    );
  }

  Future<void> setTypeText(bool value) async {
    await store.setTypeText(value);
    _updateState(() => typeText = value);
  }

  Future<void> setRestoreClipboard(bool value) async {
    await store.setRestoreClipboard(value);
    _updateState(() => restoreClipboard = value);
  }

  Future<void> resetSystemPrompt() async {
    await store.setSystemPrompt(null);
    _updateState(() => systemPrompt.text = kDictationSystemInstruction.trim());
  }

  Future<void> setTranscriptionLanguage(String value) async {
    await store.setLanguage(value);
    _updateState(() => transcriptionLanguage = value);
  }

  Future<void> setTarget(String value) async {
    if (value.trim().isNotEmpty) await store.setTargetLanguage(value.trim());
  }

  Future<void> setDevice(String? value) async {
    await store.setDeviceId(value);
    _updateState(() => device = value);
  }

  Future<void> setAutoStart(bool value) async {
    if (changingAutoStart || autoStart == null || onAutoStartChanged == null) {
      return;
    }
    _updateState(() => changingAutoStart = true);
    try {
      await onAutoStartChanged!(value);
      _updateState(() {
        autoStart = value;
        pageError = null;
      });
    } catch (_) {
      _updateState(() => pageError = 'Could not update launch at sign-in.');
    } finally {
      _updateState(() => changingAutoStart = false);
    }
  }

  Future<void> closeResources() => _cleanup ??= _closeResources();
  Future<void> _closeResources() async {
    _closed = true;
    await _micOperation?.future;
    await amplitude?.cancel();
    await samples?.cancel();
    await service.dispose();
  }

  @override
  void onClose() {
    unawaited(closeResources());
    key.dispose();
    target.dispose();
    modelInput.dispose();
    liveModelInput.dispose();
    systemPrompt.dispose();
    super.onClose();
  }
}
