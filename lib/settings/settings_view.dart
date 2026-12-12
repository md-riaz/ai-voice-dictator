import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:velora_ui/velora_ui.dart';

import '../dictation_controller.dart';
import '../services/desktop_service.dart' show normalizeWindowsLineEndings;
import '../ui/store_update_alert.dart';
import 'settings_controller.dart';
import 'settings_store.dart';

part 'home_page.dart';
part 'stats_page.dart';
part 'history_page.dart';
part 'setup_page.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({
    super.key,
    required this.controller,
    this.dictation,
    this.storeUpdate,
  });
  final SettingsController controller;
  final DictationController? dictation;
  final Future<Uri?>? storeUpdate;
  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> {
  final _playground = TextEditingController();
  final _packageInfo = PackageInfo.fromPlatform();
  int _page = 0;
  bool _setupPageChosen = false;
  bool _wasSetupRequired = false;
  SettingsController get controller => widget.controller;

  Future<void> _openApiKeys() async {
    try {
      if (await launchUrl(
        Uri.parse('https://aistudio.google.com/api-keys'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not open Google AI Studio. Visit aistudio.google.com/api-keys in your browser.',
          ),
        ),
      );
    }
  }

  Future<void> _updatePrompt({bool reset = false}) async {
    try {
      if (reset) {
        await controller.resetSystemPrompt();
      } else {
        await controller.saveSystemPrompt();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(reset ? 'Default prompt restored.' : 'Prompt saved.'),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the prompt.')),
        );
      }
    }
  }

  Future<void> _saveModel() async {
    try {
      await controller.saveModel();
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Gemini model saved.')));
      }
    } on FormatException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter a model ID using lowercase letters, numbers, dots or hyphens (up to 100 characters).',
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save the Gemini model.')),
        );
      }
    }
  }

  Future<void> _saveLiveModel({required bool reset}) async {
    var message = reset ? 'Live model reset to default.' : 'Live model saved.';
    try {
      await controller.saveLiveModel(reset: reset);
    } on FormatException {
      message = 'Enter a live model ID, not a URL or a models/ path.';
    } catch (_) {
      message = 'Could not save the Gemini live model.';
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Widget _modelPicker() {
    final choice = controller.modelChoice;
    final options = {...controller.batchModels, if (choice != 'custom') choice};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(choice),
          initialValue: choice,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Transcription model'),
          items: [
            for (final model in options)
              DropdownMenuItem(value: model, child: Text(model)),
            const DropdownMenuItem(
              value: 'custom',
              child: Text('Custom model ID'),
            ),
          ],
          onChanged: (value) {
            if (value != null) controller.chooseModel(value);
          },
        ),
        if (choice == 'custom') ...[
          const SizedBox(height: 14),
          TextField(
            controller: controller.modelInput,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              labelText: 'Custom transcription model ID',
            ),
            onSubmitted: (_) => _saveModel(),
          ),
        ],
        const SizedBox(height: 14),
        VeloraButton(
          label: 'Save model',
          size: VeloraButtonSize.small,
          onPressed: _saveModel,
        ),
      ],
    );
  }

  Future<void> _saveTarget(String value) async {
    try {
      await controller.setTarget(SettingsStore.validateTargetLanguage(value));
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Target language saved.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is FormatException
                  ? error.message
                  : 'Could not save target language.',
            ),
          ),
        );
      }
    }
  }

  void _refresh() {
    if (mounted) {
      setState(() {
        if (!controller.pageLoading && !_setupPageChosen) {
          _page = controller.needsSetup ? 3 : 0;
          _wasSetupRequired = controller.needsSetup;
          _setupPageChosen = true;
        } else if (_wasSetupRequired && !controller.needsSetup) {
          _page = 0;
          _wasSetupRequired = false;
        }
      });
    }
  }

  @override
  void initState() {
    super.initState();
    controller.addListener(_refresh);
    widget.dictation?.insertPlayground = (text) {
      if (!mounted || widget.dictation?.playgroundFocused != true) return false;
      final value = _playground.value;
      final selection = value.selection.isValid
          ? value.selection
          : TextSelection.collapsed(offset: value.text.length);
      final next = value.text.replaceRange(
        selection.start,
        selection.end,
        text,
      );
      _playground.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(
          offset: selection.start + text.length,
        ),
      );
      return true;
    };
    controller.initialize();
  }

  @override
  void dispose() {
    if (widget.dictation != null) {
      widget.dictation!.playgroundFocused = false;
      widget.dictation!.insertPlayground = null;
    }
    _playground.dispose();
    controller.removeListener(_refresh);
    controller.onClose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      body: controller.pageLoading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Row(
                children: [
                  Theme(
                    data: theme.copyWith(
                      colorScheme: colors.copyWith(
                        surface: colors.surfaceContainerLow,
                      ),
                    ),
                    child: VeloraNavRail(
                      leading: Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 12),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(11),
                          child: Image.asset(
                            'assets/app_icon.png',
                            width: 40,
                            height: 40,
                            excludeFromSemantics: true,
                          ),
                        ),
                      ),
                      destinations: const [
                        VeloraNavDestination(
                          icon: Icons.mic_none_rounded,
                          label: 'Home',
                        ),
                        VeloraNavDestination(
                          icon: Icons.insights_rounded,
                          label: 'Stats',
                        ),
                        VeloraNavDestination(
                          icon: Icons.history_rounded,
                          label: 'History',
                        ),
                        VeloraNavDestination(
                          icon: Icons.tune_rounded,
                          label: 'Setup',
                        ),
                      ],
                      trailing: FutureBuilder<PackageInfo>(
                        future: _packageInfo,
                        builder: (context, snapshot) {
                          final info = snapshot.data;
                          if (info == null) return const SizedBox.shrink();
                          return Tooltip(
                            message:
                                'AI Voice Dictator ${info.version} (${info.buildNumber})',
                            child: Semantics(
                              label:
                                  'App version ${info.version}, build ${info.buildNumber}',
                              child: Text(
                                'v${info.version}\nbuild ${info.buildNumber}',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      selectedIndex: _page,
                      onDestinationSelected: (value) {
                        if (controller.needsSetup && value != 3) return;
                        if (value == 1) controller.refreshStats();
                        if (value == 2) controller.refreshHistory();
                        FocusScope.of(context).unfocus();
                        setState(() => _page = value);
                      },
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 880),
                        child: ListView(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 28,
                          ),
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        [
                                          'Your workspace',
                                          'Dictation statistics',
                                          'Dictation history',
                                          'Connection & audio',
                                        ][_page],
                                        style: theme.textTheme.headlineSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        [
                                          'Speak naturally, wherever you work.',
                                          'See how much time voice dictation saves you.',
                                          'Your recent dictations, saved on this device.',
                                          'Manage your connection and microphone.',
                                        ][_page],
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: colors.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 24),
                            if (widget.storeUpdate case final storeUpdate?)
                              StoreUpdateAlert(
                                update: storeUpdate,
                                canInstall: () =>
                                    widget.dictation?.canStartStoreUpdate ??
                                    true,
                              ),
                            if (controller.pageError != null) ...[
                              Semantics(
                                liveRegion: true,
                                child: VeloraAlert(
                                  message: controller.pageError!,
                                  status: VeloraStatus.error,
                                ),
                              ),
                              const SizedBox(height: 16),
                            ],
                            if (_page == 0)
                              ..._buildHomePage(context, theme, colors),
                            if (_page == 1)
                              ..._buildStatsPage(context, theme, colors),
                            if (_page == 2)
                              ..._buildHistoryPage(context, theme, colors),
                            if (_page == 3)
                              ..._buildSetupPage(context, theme, colors),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _heading(
    BuildContext context,
    IconData icon,
    String title,
    String description,
  ) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: theme.colorScheme.primary, size: 22),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
