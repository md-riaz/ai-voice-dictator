import 'dart:async';

import 'package:ai_voice_dictator/services/password_guard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ai_voice_dictator/keys');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'macOS focus status fails closed for unknown and channel errors',
    () async {
      var response = 'password';
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            expect(call.method, 'focusedFieldStatus');
            if (response == 'error') throw PlatformException(code: 'failed');
            return response;
          });
      expect(await checkMacOsPasswordField(), PasswordFieldStatus.password);
      response = 'other';
      expect(await checkMacOsPasswordField(), PasswordFieldStatus.other);
      response = 'unexpected';
      expect(await checkMacOsPasswordField(), PasswordFieldStatus.unknown);
      response = 'error';
      expect(await checkMacOsPasswordField(), PasswordFieldStatus.unknown);
    },
  );

  test('a changed foreground rejects an otherwise safe result', () async {
    var foreground = 1;
    final result = Completer<PasswordFieldStatus>();
    final guard = PasswordGuard(
      foreground: () => foreground,
      query: (_) => result.future,
    );
    final check = guard.check();
    foreground = 2;
    result.complete(PasswordFieldStatus.other);
    expect(await check, PasswordFieldStatus.unknown);
  });

  test(
    'a timed-out query does not spawn repeated background workers',
    () async {
      var calls = 0;
      final result = Completer<PasswordFieldStatus>();
      final guard = PasswordGuard(
        foreground: () => 1,
        timeout: const Duration(milliseconds: 10),
        query: (_) {
          calls++;
          return result.future;
        },
      );
      expect(await guard.check(), PasswordFieldStatus.unknown);
      expect(await guard.check(), PasswordFieldStatus.unknown);
      expect(calls, 1);
      result.complete(PasswordFieldStatus.other);
      await result.future;
      await Future<void>.delayed(Duration.zero);
      expect(await guard.check(), PasswordFieldStatus.other);
      expect(calls, 2);
    },
  );
}
