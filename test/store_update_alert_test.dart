import 'package:ai_voice_dictator/main.dart' show buildVoiceTheme;
import 'package:ai_voice_dictator/ui/store_update_alert.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('ai_voice_dictator/keys');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  testWidgets('confirmed update links to the app in Microsoft Store', (
    tester,
  ) async {
    var installCalls = 0;
    var canInstall = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'installStoreUpdate') {
        installCalls++;
        return installCalls == 1 ? 'cancelled' : 'completed';
      }
      expect(call.method, 'checkStoreUpdate');
      return 'AlphaNet.AIVoiceDictator_example';
    });
    final update = checkStoreUpdate();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildVoiceTheme(Brightness.light),
        home: Scaffold(
          body: StoreUpdateAlert(update: update, canInstall: () => canInstall),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      (await update).toString(),
      'ms-windows-store://pdp/?PFN=AlphaNet.AIVoiceDictator_example',
    );
    expect(
      find.text('An update is available in Microsoft Store.'),
      findsOneWidget,
    );
    expect(find.text('Open Microsoft Store'), findsOneWidget);
    final updateButton = find.text('Update now');
    expect(installCalls, 0);
    await tester.tap(updateButton);
    await tester.pumpAndSettle();
    expect(installCalls, 0);
    expect(
      find.text('Finish dictation before starting the update.'),
      findsOneWidget,
    );

    canInstall = true;
    await tester.tap(updateButton);
    await tester.pumpAndSettle();
    expect(installCalls, 1);
    expect(updateButton, findsOneWidget);
    await tester.tap(updateButton);
    await tester.pumpAndSettle();
    expect(installCalls, 2);
    expect(updateButton, findsNothing);
  });

  for (final failed in [false, true]) {
    testWidgets(
      'hides the alert when the check ${failed ? 'fails' : 'finds no update'}',
      (tester) async {
        messenger.setMockMethodCallHandler(channel, (_) async {
          if (failed) {
            throw PlatformException(code: 'store_update_check_failed');
          }
          return null;
        });
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(body: StoreUpdateAlert(update: checkStoreUpdate())),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Open Microsoft Store'), findsNothing);
      },
    );
  }
}
