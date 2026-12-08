import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const _storeChannel = MethodChannel('ai_voice_dictator/keys');
bool _updateDismissedForSession = false;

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
  bool _dialogScheduled = false;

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

  Future<bool> _install(Uri listing) async {
    if (widget.canInstall?.call() == false) {
      _showMessage('Finish dictation before starting the update.');
      return false;
    }
    try {
      final outcome = await _storeChannel.invokeMethod<String>(
        'installStoreUpdate',
      );
      if (outcome == null) {
        await _openStore(listing);
        return false;
      }
      return outcome == 'completed';
    } on PlatformException catch (error) {
      debugPrint('Microsoft Store update failed: ${error.code}');
      if (mounted) {
        _showMessage('Could not install the update. Try Open Microsoft Store.');
      }
      return false;
    }
  }

  void _scheduleDialog(Uri listing) {
    if (_dialogScheduled) return;
    _dialogScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (mounted) await _showUpdateDialog(listing);
    });
  }

  Future<void> _showUpdateDialog(Uri listing) async {
    var installing = false;
    final dismissed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => PopScope(
          canPop: !installing,
          child: AlertDialog(
            insetPadding: const EdgeInsets.all(24),
            title: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.system_update_alt_rounded,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 16),
                const Expanded(child: Text('Update available')),
              ],
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: const Text(
                'A new version of AI Voice Dictator is available in Microsoft Store. Update now to get the latest improvements and fixes.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: installing
                    ? null
                    : () => Navigator.of(dialogContext).pop(true),
                child: const Text('Later'),
              ),
              OutlinedButton(
                onPressed: installing ? null : () => _openStore(listing),
                child: const Text('Open Store'),
              ),
              FilledButton.icon(
                onPressed: installing
                    ? null
                    : () async {
                        setDialogState(() => installing = true);
                        final completed = await _install(listing);
                        if (!dialogContext.mounted) return;
                        if (completed) {
                          Navigator.of(dialogContext).pop(true);
                        } else {
                          setDialogState(() => installing = false);
                        }
                      },
                icon: installing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_rounded, size: 18),
                label: Text(installing ? 'Updating...' : 'Update'),
              ),
            ],
          ),
        ),
      ),
    );
    if (dismissed == true) _updateDismissedForSession = true;
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Uri?>(
    future: widget.update,
    builder: (context, snapshot) {
      final listing = snapshot.data;
      if (listing != null && !_updateDismissedForSession) {
        _scheduleDialog(listing);
      }
      return const SizedBox.shrink();
    },
  );
}
