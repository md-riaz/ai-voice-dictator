// ignore_for_file: deprecated_member_use
import 'dart:ffi' hide Size;
import 'dart:io';
import 'dart:async';
import 'dart:convert';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nativeapi/nativeapi.dart' as nativeapi;
import 'package:nativeapi_flutter/nativeapi_flutter.dart' show ImageAsset;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:window_manager/legacy.dart';
import 'package:velora_desktop/velora_desktop.dart';

import 'desktop_platform.dart';
import 'operational_monitor.dart';

String normalizeWindowsLineEndings(String text) =>
    const WindowsDesktopPlatform().normalizeClipboardText(text);

@visibleForTesting
String? safeApplicationName(String path) {
  final name = path.trim().split(RegExp(r'[\\/]')).last.trim();
  return name.isEmpty ? null : name;
}

@visibleForTesting
bool isTrayActivation(nativeapi.TrayIconEvent event) =>
    event is nativeapi.TrayIconClickedEvent ||
    event is nativeapi.TrayIconDoubleClickedEvent;

const _microphoneDiagnosticKeys = {
  'permission_result',
  'permission_result_code',
  'package_identity',
  'package_identity_status_code',
  'package_status',
  'package_status_hresult',
  'native_hresult',
  'native_hresult_decimal',
};

@visibleForTesting
Map<String, Object?> microphonePermissionDiagnostics(Object? value) {
  if (value is! Map) return const {};
  return {
    for (final entry in value.entries)
      if (entry.key is String &&
          _microphoneDiagnosticKeys.contains(entry.key) &&
          (entry.value == null ||
              entry.value is String ||
              entry.value is num ||
              entry.value is bool))
        entry.key as String: entry.value,
  };
}

@visibleForTesting
bool microphonePermissionDenied(Object? value) =>
    value == false || (value is Map && value['allowed'] != true);

class _TrayPort implements VeloraDesktopTrayPort {
  _TrayPort(this.owner);
  final DesktopService owner;
  nativeapi.TrayIcon? _icon;
  nativeapi.Menu? _menu;
  nativeapi.ListenerId? _listener;
  final _items = <nativeapi.MenuItem>[];
  nativeapi.MenuItem? _cancelItem;
  final _itemListeners = <nativeapi.ListenerId?>[];

  @override
  Future<bool> setup({
    required VeloraTrayConfig config,
    required void Function() onActivate,
    required void Function() onShow,
    required void Function() onQuit,
  }) async {
    _icon = nativeapi.TrayIcon.create();
    if (_icon == null) return false;
    try {
      await setIcon(config.iconAsset);
      await setTooltip(config.tooltip ?? 'AI Voice Dictator');
      _icon!.setContextMenuTrigger(nativeapi.ContextMenuTrigger.rightClicked);
      _listener = _icon!.addListener((event) {
        if (isTrayActivation(event)) owner.onSettings();
      });
      await updatePaused(false);
      if (!_icon!.setVisible(true)) {
        await dispose();
        return false;
      }
      return true;
    } catch (_) {
      await dispose();
      rethrow;
    }
  }

  bool _cancelEnabled = false;

  Future<void> updatePaused(bool paused) => setMenuItems(
    showLabel: 'Settings',
    quitLabel: 'Exit',
    items: [
      VeloraTrayMenuItem(
        id: 'pause',
        label: paused ? 'Resume dictation' : 'Pause dictation',
        onTap: () {
          final paused = owner.onPause();
          unawaited(
            Future<void>(() => updatePaused(paused)).catchError((Object error) {
              debugPrint('Could not update the tray menu: $error');
            }),
          );
        },
      ),
      VeloraTrayMenuItem(
        id: cancelItemId,
        label: 'Cancel dictation',
        enabled: _cancelEnabled,
        onTap: () => owner.onCancel?.call(),
      ),
    ],
    onShow: owner.onSettings,
    onQuit: owner.onExit,
  );

  static const cancelItemId = 'cancel';

  /// Updates the existing item in place, so a menu that is open stays valid.
  void setCancelEnabled(bool enabled) {
    _cancelEnabled = enabled;
    _cancelItem?.isEnabled = enabled;
  }

  @override
  Future<void> dispose() async {
    final icon = _icon;
    if (icon != null) {
      if (_listener != null) icon.removeListener(_listener!);
      icon.setContextMenu(null);
      icon.dispose();
    }
    _icon = null;
    _listener = null;
    _disposeMenu();
  }

  @override
  Future<void> setIcon(String assetPath) async {
    _icon?.icon = ImageAsset.fromAsset(assetPath);
  }

  @override
  Future<void> setTooltip(String? tooltip) async => _icon?.setTooltip(tooltip);

  @override
  Future<void> setMenuItems({
    required String showLabel,
    required String quitLabel,
    required List<VeloraTrayMenuItem> items,
    required void Function() onShow,
    required void Function() onQuit,
  }) async {
    final icon = _icon;
    if (icon == null) return;
    final menu = nativeapi.Menu.create();
    if (menu == null) throw StateError('Could not create tray menu.');
    final newItems = <nativeapi.MenuItem>[];
    final listeners = <nativeapi.ListenerId?>[];
    try {
      void add(
        String label,
        VoidCallback? callback, {
        bool enabled = true,
        bool? checked,
      }) {
        final item = nativeapi.MenuItem.createWithLabelAndType(
          label,
          checked == null
              ? nativeapi.MenuItemType.normal
              : nativeapi.MenuItemType.checkbox,
        );
        if (item == null) throw StateError('Could not create tray menu item.');
        newItems.add(item);
        item.isEnabled = enabled;
        if (checked != null) {
          item.state = checked
              ? nativeapi.MenuItemState.checked
              : nativeapi.MenuItemState.unchecked;
        }
        listeners.add(
          callback == null
              ? null
              : item.addListener((event) {
                  if (event is nativeapi.MenuItemClickedEvent) callback();
                }),
        );
        menu.addItem(item);
      }

      add(showLabel, owner.onSettings);
      nativeapi.MenuItem? cancelItem;
      for (final item in items) {
        add(
          item.label,
          item.onTap,
          enabled: item.enabled,
          checked: item.checked,
        );
        if (item.id == cancelItemId) cancelItem = newItems.last;
      }
      add(quitLabel, owner.onExit);
      icon.setContextMenu(menu);
      _disposeMenu();
      _menu = menu;
      _cancelItem = cancelItem;
      _items.addAll(newItems);
      _itemListeners.addAll(listeners);
    } catch (_) {
      for (var i = 0; i < newItems.length; i++) {
        if (i < listeners.length && listeners[i] != null) {
          newItems[i].removeListener(listeners[i]!);
        }
        newItems[i].dispose();
      }
      menu.dispose();
      rethrow;
    }
  }

  void _disposeMenu() {
    for (var i = 0; i < _items.length; i++) {
      if (_itemListeners[i] != null) {
        _items[i].removeListener(_itemListeners[i]!);
      }
    }
    _menu?.dispose();
    for (final item in _items) {
      item.dispose();
    }
    _menu = null;
    _cancelItem = null;
    _items.clear();
    _itemListeners.clear();
  }
}

final class _MouseInput extends Struct {
  @Int32()
  external int dx;
  @Int32()
  external int dy;
  @Uint32()
  external int mouseData;
  @Uint32()
  external int flags;
  @Uint32()
  external int time;
  @UintPtr()
  external int extraInfo;
}

final class _KeyboardInput extends Struct {
  @Uint16()
  external int key;
  @Uint16()
  external int scan;
  @Uint32()
  external int flags;
  @Uint32()
  external int time;
  @UintPtr()
  external int extraInfo;
}

final class _InputUnion extends Union {
  external _MouseInput mouse;
  external _KeyboardInput keyboard;
}

final class _Input extends Struct {
  @Uint32()
  external int type;
  external _InputUnion data;
}

@visibleForTesting
bool isUsableWindowBounds(WindowBounds bounds) =>
    bounds.x.isFinite &&
    bounds.y.isFinite &&
    bounds.x > -32000 &&
    bounds.y > -32000 &&
    bounds.width.isFinite &&
    bounds.height.isFinite &&
    bounds.width >= 600 &&
    bounds.height >= 400;

class _WindowAdapter extends WindowManagerAdapter {
  bool Function()? _onCloseRequested;
  bool _attached = false;

  @override
  Future<bool> attach({required bool Function() onCloseRequested}) async {
    _onCloseRequested = onCloseRequested;
    return _attached = await super.attach(onCloseRequested: onCloseRequested);
  }

  Future<void> retryAttach() async {
    final onCloseRequested = _onCloseRequested;
    if (!_attached && onCloseRequested != null) {
      await attach(onCloseRequested: onCloseRequested);
    }
  }

  @override
  Future<WindowBounds?> getBounds() async {
    if (await windowManager.isMinimized()) return null;
    final bounds = await super.getBounds();
    return bounds != null && isUsableWindowBounds(bounds) ? bounds : null;
  }

  @override
  Future<void> setBounds(WindowBounds bounds) async {
    if (isUsableWindowBounds(bounds)) await super.setBounds(bounds);
  }
}

class PasteNotDispatched implements Exception {
  const PasteNotDispatched();
}

@visibleForTesting
VeloraDesktopConfig desktopConfigForPlatform(
  DesktopPlatformBoundary platform,
  List<String> launchArguments,
) => VeloraDesktopConfig(
  appId: 'com.mdriaz.aivoicedictator',
  appName: 'AI Voice Dictator',
  launchArguments: launchArguments,
  tray: platform.supportsWindowsInput
      ? const VeloraTrayConfig(iconAsset: 'assets/tray_icon.png')
      : null,
  closeToTray: platform.supportsWindowsInput,
  singleInstance: true,
);

class DesktopService {
  DesktopService({
    required this.onHotkey,
    required this.onTranslate,
    required this.onSettings,
    required this.onSettingsClosed,
    required this.onPause,
    required this.onSuspend,
    required this.onResume,
    required this.onExit,
    this.onKeyEvent,
    this.onCancel,
    DesktopPlatformBoundary? platform,
  }) : _platform = platform ?? currentDesktopPlatform();
  final VoidCallback onHotkey;
  final VoidCallback onTranslate;
  final VoidCallback onSettings;
  final VoidCallback onSettingsClosed;
  final bool Function() onPause;
  final VoidCallback onSuspend;
  final VoidCallback onResume;
  final VoidCallback onExit;
  final void Function(String)? onKeyEvent;

  /// Cancels the current dictation, including one that is being transcribed.
  final VoidCallback? onCancel;
  final DesktopPlatformBoundary _platform;
  static const _keyChannel = MethodChannel('ai_voice_dictator/keys');
  late final _user32 = DynamicLibrary.open('user32.dll');
  late final _kernel32 = DynamicLibrary.open('kernel32.dll');
  int _macTarget = 0;
  bool hotkeysAvailable = false;
  late final VeloraDesktopCoordinator _desktop;
  final _window = _WindowAdapter();
  late final SharedPreferencesStorageAdapter _storage;
  _TrayPort? _tray;
  StreamSubscription<VeloraDesktopEvent>? _desktopEvents;

  Future<void> initialize({List<String> launchArguments = const []}) async {
    await windowManager.ensureInitialized();
    try {
      await windowManager.waitUntilReadyToShow(
        const WindowOptions(skipTaskbar: true),
      );
      await windowManager.hide();
    } catch (error, stackTrace) {
      reportOperationalIssue(
        'desktop_window_prepare_failed',
        error: error,
        stackTrace: stackTrace,
      );
      debugPrint('Could not prepare the desktop window: ${error.runtimeType}');
    }
    _storage = SharedPreferencesStorageAdapter(
      await SharedPreferences.getInstance(),
    );
    _desktop = VeloraDesktopCoordinator(
      config: desktopConfigForPlatform(_platform, launchArguments),
      window: _window,
      tray: _tray = _platform.supportsWindowsInput ? _TrayPort(this) : null,
      singleInstance: _platform.supportsSingleInstance
          ? WindowsSingleInstanceAdapter()
          : null,
      autoStart: _platform.supportsAutoStart
          ? NativeApiAutoStartAdapter()
          : null,
      power: _platform.supportsWindowsInput ? PowerStateMonitorAdapter() : null,
      storage: _storage,
    );
    await _desktop.initialize();
    if (!_desktop.capabilities.window || !_desktop.capabilities.tray) {
      debugPrint(
        'Desktop initialization degraded: ${_desktop.capabilities.problems}',
      );
    }
    if (_platform.supportsNativeKeyChannel) {
      _keyChannel.setMethodCallHandler((call) async {
        final arguments = call.arguments;
        if (_platform.supportsMacOsInput && arguments is Map) {
          _macTarget = arguments['target'] as int? ?? _macTarget;
        }
        onKeyEvent?.call(call.method);
      });
      hotkeysAvailable =
          await _keyChannel.invokeMethod<bool>('available') == true;
    }
    debugPrint(
      'Global shortcuts: ${hotkeysAvailable ? 'ready' : 'unavailable'}',
    );
    _desktopEvents = _desktop.events.listen((event) {
      if (event.type == VeloraDesktopEventType.closeRequested &&
          event.data['hidden'] == true) {
        unawaited(_saveBounds());
        onSettingsClosed();
      }
      if (event.type == VeloraDesktopEventType.secondaryLaunch) onSettings();
      if (event.type == VeloraDesktopEventType.suspending) onSuspend();
      if (event.type == VeloraDesktopEventType.resumed) onResume();
    });
  }

  bool get trayAvailable => _desktop.capabilities.tray;

  /// Enables the tray's cancel item while a dictation can be cancelled.
  void setCancelAvailable(bool available) {
    try {
      _tray?.setCancelEnabled(available);
    } catch (error) {
      debugPrint('Could not update the tray menu: $error');
    }
  }

  bool get singleInstanceAvailable => _desktop.capabilities.singleInstance;
  bool get singleInstanceExpected => _platform.supportsSingleInstance;
  bool get autoStartAvailable => _desktop.capabilities.autoStart;
  String get hotkeyUnavailableMessage => _platform.hotkeyUnavailableMessage;
  Future<bool> isAutoStartEnabled() => _desktop.isAutoStartEnabled();
  Future<void> setAutoStart(bool enabled) => _desktop.setAutoStart(enabled);

  Future<void> _saveBounds() async {
    try {
      final bounds = await _window.getBounds();
      if (bounds != null) {
        await _storage.set(
          VeloraDesktopCoordinator.boundsKey,
          jsonEncode(bounds.toJson()),
        );
      }
    } catch (_) {
      // Window closing must not depend on saving its bounds.
    }
  }

  Future<void> setRecording(bool active) => _platform.supportsNativeKeyChannel
      ? _keyChannel.invokeMethod<void>('setRecording', active)
      : Future<void>.value();

  Future<void> requestMicrophonePermission() async {
    if (!_platform.supportsNativeKeyChannel) return;
    try {
      final result = await _keyChannel.invokeMethod<Object?>(
        'requestMicrophonePermission',
      );
      if (microphonePermissionDenied(result)) {
        reportOperationalIssue(
          'microphone_permission_not_allowed',
          details: microphonePermissionDiagnostics(result),
        );
      }
    } on MissingPluginException {
      // Native permission requests are unavailable in tests and unsupported builds.
    } on PlatformException catch (error, stackTrace) {
      reportOperationalIssue(
        'microphone_permission_request_failed',
        error: error,
        stackTrace: stackTrace,
        details: {
          'platform_code': error.code,
          ...microphonePermissionDiagnostics(error.details),
        },
      );
      debugPrint('Could not request microphone permission: ${error.code}');
    }
  }

  Future<void> registerShortcuts(
    String primary,
    String translation,
    String handsFreeKey,
  ) async {
    if (!hotkeysAvailable) {
      throw StateError('Global shortcuts are unavailable.');
    }
    final accepted = await _keyChannel.invokeMethod<bool>(
      'configureShortcuts',
      {
        'hold': primary,
        'translation': translation,
        'handsFree': '$primary+$handsFreeKey',
      },
    );
    if (accepted != true) {
      throw StateError('Could not configure shortcuts.');
    }
  }

  int captureTarget() => _platform.supportsMacOsInput
      ? _macTarget
      : _platform.supportsWindowsInput
      ? _user32.lookupFunction<IntPtr Function(), int Function()>(
          'GetForegroundWindow',
        )()
      : 0;

  Future<String?> targetApplication(int target) async {
    if (target == 0) return null;
    if (_platform.supportsMacOsInput) {
      return _keyChannel.invokeMethod<String>('targetApplication', target);
    }
    if (!_platform.supportsWindowsInput) return null;
    final processId = calloc<Uint32>();
    try {
      _user32.lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId')(target, processId);
      if (processId.value == 0) return null;
      final openProcess = _kernel32
          .lookupFunction<
            IntPtr Function(Uint32, Int32, Uint32),
            int Function(int, int, int)
          >('OpenProcess');
      final handle = openProcess(0x1000, 0, processId.value);
      if (handle == 0) return null;
      try {
        final buffer = calloc<Uint16>(32768);
        final size = calloc<Uint32>()..value = 32768;
        try {
          final query = _kernel32
              .lookupFunction<
                Int32 Function(
                  IntPtr,
                  Uint32,
                  Pointer<Uint16>,
                  Pointer<Uint32>,
                ),
                int Function(int, int, Pointer<Uint16>, Pointer<Uint32>)
              >('QueryFullProcessImageNameW');
          if (query(handle, 0, buffer, size) == 0) return null;
          return safeApplicationName(
            buffer.cast<Utf16>().toDartString(length: size.value),
          );
        } finally {
          calloc.free(size);
          calloc.free(buffer);
        }
      } finally {
        _kernel32.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
          'CloseHandle',
        )(handle);
      }
    } finally {
      calloc.free(processId);
    }
  }

  bool isAppForeground() {
    if (_platform.supportsMacOsInput) return captureTarget() == pid;
    if (!_platform.supportsWindowsInput) {
      return _platform.assumesAppForeground;
    }
    final target = captureTarget();
    if (target == 0) return false;
    final processId = calloc<Uint32>();
    try {
      _user32.lookupFunction<
        Uint32 Function(IntPtr, Pointer<Uint32>),
        int Function(int, Pointer<Uint32>)
      >('GetWindowThreadProcessId')(target, processId);
      return processId.value == pid;
    } finally {
      calloc.free(processId);
    }
  }

  Future<void> copyTranscript(String text) => Clipboard.setData(
    ClipboardData(text: _platform.normalizeClipboardText(text)),
  );

  Future<void> typeText(
    String text,
    int target, {
    bool Function()? active,
    void Function(String)? onAudit,
    bool allowHeldModifiers = false,
  }) async {
    if (text.isEmpty) throw StateError('No text to type.');
    if (_platform.supportsMacOsInput) {
      if (active?.call() == false) return;
      final typed = await _keyChannel.invokeMethod<bool>('typeText', {
        'text': _platform.normalizeClipboardText(text),
        'target': target,
      });
      if (typed != true) {
        throw StateError(
          'macOS could not type the transcript into the target app.',
        );
      }
      return;
    }
    if (!_platform.supportsWindowsInput) {
      throw UnsupportedError(
        'Automatic text insertion is not available on this platform yet.',
      );
    }
    final keyState = _user32
        .lookupFunction<Int16 Function(Int32), int Function(int)>(
          'GetAsyncKeyState',
        );
    const modifierKeys = {
      0xa0: 'LeftShift',
      0xa1: 'RightShift',
      0xa2: 'LeftCtrl',
      0xa3: 'RightCtrl',
      0xa4: 'LeftAlt',
      0xa5: 'RightAlt',
      0x5b: 'LeftWin',
      0x5c: 'RightWin',
    };
    List<int> heldModifierKeys() => [
      for (final key in modifierKeys.keys)
        if ((keyState(key) & 0x8000) != 0) key,
    ];
    String heldModifiers() => heldModifierKeys()
        .map((key) => modifierKeys[key])
        .whereType<String>()
        .join('+');

    var modifiers = heldModifiers();
    onAudit?.call(
      'input target=$target foreground=${captureTarget()} '
      'units=${text.codeUnits.length} modifiers=${modifiers.isEmpty ? 'none' : modifiers}',
    );
    if (!allowHeldModifiers) {
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while (modifiers.isNotEmpty && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        modifiers = heldModifiers();
      }
      if (active?.call() == false) return;
      if (modifiers.isNotEmpty) {
        onAudit?.call('input blocked modifiers=$modifiers');
        throw StateError('Release the shortcut keys to type the transcript.');
      }
      onAudit?.call('input modifiers cleared');
    }
    if (active?.call() == false) return;
    final send = _user32
        .lookupFunction<
          Uint32 Function(Uint32, Pointer<_Input>, Int32),
          int Function(int, Pointer<_Input>, int)
        >('SendInput');
    final units = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .codeUnits;
    // shortcut: SendInput cannot confirm field acceptance; use UI Automation when reliable.
    var requestedTotal = 0;
    var sentTotal = 0;
    for (var offset = 0; offset < units.length;) {
      final foreground = captureTarget();
      if (target == 0 || foreground != target) {
        onAudit?.call(
          'input target changed expected=$target foreground=$foreground offset=$offset',
        );
        throw StateError(
          'The target window changed. Text may be partially typed.',
        );
      }
      const count = 1;
      final inputs = calloc<_Input>(count * 2);
      try {
        for (var i = 0; i < count; i++) {
          inputs[2 * i].type = 1;
          final unit = units[offset + i];
          final virtualKey = unit == 10 ? 0x0d : (unit == 32 ? 0x20 : 0);
          inputs[2 * i].data.keyboard.key = virtualKey;
          inputs[2 * i].data.keyboard.scan = virtualKey == 0 ? unit : 0;
          inputs[2 * i].data.keyboard.flags = virtualKey == 0 ? 4 : 0;
          inputs[2 * i + 1].type = 1;
          inputs[2 * i + 1].data.keyboard.key = virtualKey;
          inputs[2 * i + 1].data.keyboard.scan = virtualKey == 0 ? unit : 0;
          inputs[2 * i + 1].data.keyboard.flags = virtualKey == 0 ? 6 : 2;
        }
        final requested = count * 2;
        final sent = send(requested, inputs, sizeOf<_Input>());
        requestedTotal += requested;
        sentTotal += sent;
        if (sent != requested) {
          throw StateError(
            'Windows could not type everything. Text may be partial.',
          );
        }
      } finally {
        calloc.free(inputs);
      }
      offset += count;
      await Future<void>.delayed(
        Duration(milliseconds: units[offset - 1] == 32 ? 12 : 1),
      );
    }
    onAudit?.call(
      'SendInput units=${units.length} requested=$requestedTotal sent=$sentTotal paced=true',
    );
    onAudit?.call('input dispatch complete units=${units.length}');
  }

  Future<void> paste(
    String text,
    int target, {
    bool restoreClipboard = false,
    bool Function()? active,
  }) async {
    if (text.isEmpty) throw StateError('No text to paste.');
    if (_platform.supportsMacOsInput) {
      if (active?.call() == false) return;
      final pasted = await _keyChannel.invokeMethod<bool>('pasteText', {
        'text': _platform.normalizeClipboardText(text),
        'target': target,
        'restoreClipboard': restoreClipboard,
      });
      if (pasted != true) throw const PasteNotDispatched();
      return;
    }
    if (!_platform.supportsWindowsInput) {
      throw UnsupportedError(
        'Automatic text insertion is not available on this platform yet.',
      );
    }
    final keyState = _user32
        .lookupFunction<Int16 Function(Int32), int Function(int)>(
          'GetAsyncKeyState',
        );
    bool modifiersHeld() => [
      0x10,
      0x11,
      0x12,
      0x5b,
      0x5c,
    ].any((key) => (keyState(key) & 0x8000) != 0);
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (modifiersHeld() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
    if (active?.call() == false) return;
    if (modifiersHeld()) {
      throw StateError('Release the shortcut keys to paste the transcript.');
    }
    if (target == 0 || captureTarget() != target) {
      throw StateError('The target window changed.');
    }
    try {
      if (restoreClipboard) {
        final prepared = await _keyChannel.invokeMethod<bool>(
          'preparePasteClipboard',
          normalizeWindowsLineEndings(text),
        );
        if (prepared != true) throw const PasteNotDispatched();
      } else {
        await copyTranscript(text);
      }
    } catch (_) {
      throw const PasteNotDispatched();
    }
    try {
      if (active?.call() == false) return;
      _sendPaste(target);
    } finally {
      if (restoreClipboard) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
        for (var attempt = 0; attempt < 5; attempt++) {
          if (await _keyChannel.invokeMethod<bool>('restorePasteClipboard') ==
              true) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
    }
  }

  void _sendPaste(int target) {
    if (captureTarget() != target) {
      throw StateError('The target window changed.');
    }
    final inputs = calloc<_Input>(4);
    try {
      for (var i = 0; i < 4; i++) {
        inputs[i].type = 1;
        inputs[i].data.keyboard.key = (i == 0 || i == 3) ? 0x11 : 0x56;
        inputs[i].data.keyboard.flags = i >= 2 ? 2 : 0;
      }
      final send = _user32
          .lookupFunction<
            Uint32 Function(Uint32, Pointer<_Input>, Int32),
            int Function(int, Pointer<_Input>, int)
          >('SendInput');
      final sent = send(4, inputs, sizeOf<_Input>());
      if (sent == 0) throw const PasteNotDispatched();
      if (sent != 4) {
        throw StateError('Windows could not paste the complete transcript.');
      }
    } finally {
      calloc.free(inputs);
    }
  }

  Future<void> updateHud(String state, String message, int seconds) =>
      _platform.supportsNativeKeyChannel
      ? _keyChannel.invokeMethod<void>('updateHud', {
          'state': state,
          'message': message,
          'seconds': seconds,
        })
      : Future<void>.value();

  Future<void> updateHudLevel(double level) =>
      _platform.supportsNativeKeyChannel
      ? _keyChannel.invokeMethod<void>('updateHudLevel', {'level': level})
      : Future<void>.value();

  Future<void> showHud() => _platform.supportsNativeKeyChannel
      ? _keyChannel.invokeMethod<void>('showHud')
      : Future<void>.value();

  Future<void> hideHud() => _platform.supportsNativeKeyChannel
      ? _keyChannel.invokeMethod<void>('hideHud')
      : Future<void>.value();

  Future<void> showSettings() async {
    try {
      await _window.retryAttach();
    } catch (error, stackTrace) {
      reportOperationalIssue(
        'desktop_window_attach_failed',
        error: error,
        stackTrace: stackTrace,
      );
      debugPrint('Could not attach the desktop window: ${error.runtimeType}');
    }
    await windowManager.setTitleBarStyle(TitleBarStyle.normal);
    await windowManager.setBackgroundColor(Colors.white);
    await windowManager.setAlwaysOnTop(false);
    await windowManager.setSkipTaskbar(false);
    if (await windowManager.isMinimized()) await windowManager.restore();
    if (_platform.supportsNativeKeyChannel) {
      await _keyChannel.invokeMethod<void>('ensureWindowVisible');
    }
    await windowManager.show();
    await windowManager.focus();
  }

  Future<void> dispose() async {
    await _saveBounds();
    await _desktopEvents?.cancel();
    await _desktop.dispose();
  }
}
