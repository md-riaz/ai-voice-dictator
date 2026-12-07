import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:velora_ui/velora_ui.dart';

const _storeChannel = MethodChannel('ai_voice_dictator/keys');

Future<Uri?> checkStoreUpdate() async {
  try {
    final family = await _storeChannel.invokeMethod<String>('checkStoreUpdate');
    if (family != null) {
      return Uri(
        scheme: 'ms-windows-store',
        host: 'pdp',
        path: '/',
        queryParameters: {'PFN': family},
      );
    }
  } on MissingPluginException {
    return null;
  } on PlatformException catch (error) {
    debugPrint('Microsoft Store update check failed: ${error.code}');
  }
  return null;
}

class StoreUpdateAlert extends StatefulWidget {
  const StoreUpdateAlert({super.key, required this.update, this.canInstall});

  final Future<Uri?> update;
  final bool Function()? canInstall;

  @override
  State<StoreUpdateAlert> createState() => _StoreUpdateAlertState();
}

class _StoreUpdateAlertState extends State<StoreUpdateAlert> {
  bool _dismissed = false;
  bool _installing = false;

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openStore(Uri listing) async {
    try {
      if (await launchUrl(listing, mode: LaunchMode.externalApplication)) {
        return;
      }
    } on PlatformException catch (error) {
      debugPrint('Could not open Microsoft Store: ${error.code}');
    }
    if (mounted) _showMessage('Could not open Microsoft Store.');
  }

  Future<void> _install(Uri listing) async {
    if (_installing) return;
    if (widget.canInstall?.call() == false) {
      _showMessage('Finish dictation before starting the update.');
      return;
    }
    setState(() => _installing = true);
    try {
      final outcome = await _storeChannel.invokeMethod<String>(
        'installStoreUpdate',
      );
      if (!mounted) return;
      if (outcome == null) {
        await _openStore(listing);
      } else if (outcome == 'completed') {
        setState(() => _dismissed = true);
      }
    } on PlatformException catch (error) {
      debugPrint('Microsoft Store update failed: ${error.code}');
      if (mounted) {
        _showMessage('Could not install the update. Try Open Microsoft Store.');
      }
    } finally {
      if (mounted) setState(() => _installing = false);
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uri?>(
    future: widget.update,
    builder: (context, snapshot) {
      final listing = snapshot.data;
      if (listing == null || _dismissed) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: VeloraAlert(
                message: 'An update is available in Microsoft Store.',
                status: VeloraStatus.info,
                onClose: _installing
                    ? null
                    : () => setState(() => _dismissed = true),
              ),
            ),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: _installing ? null : () => _install(listing),
                  child: Text(_installing ? 'Updating…' : 'Update now'),
                ),
                TextButton(
                  onPressed: _installing ? null : () => _openStore(listing),
                  child: const Text('Open Microsoft Store'),
                ),
              ],
            ),
          ],
        ),
      );
    },
  );
}
