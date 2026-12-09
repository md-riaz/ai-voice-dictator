part of 'settings_view.dart';

extension _SetupPage on _SettingsViewState {
  List<Widget> _buildSetupPage(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    return [
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.key_rounded,
              'Gemini connection',
              'Connect your API key to start dictating.',
            ),
            const SizedBox(height: 12),
            Semantics(
              liveRegion: true,
              child: VeloraBadge(
                label: controller.keyStatus,
                status: controller.keyStatus == 'Connected'
                    ? VeloraStatus.success
                    : controller.keyStatus.startsWith('Validation failed') ||
                          controller.keyStatus == 'Could not check connection'
                    ? VeloraStatus.error
                    : VeloraStatus.info,
              ),
            ),
            if (controller.needsSetup) ...[
              const SizedBox(height: 12),
              const Text('Save and validate your Gemini API key to continue.'),
              const SizedBox(height: 12),
              const Text(
                '1. Open Google AI Studio and sign in.\n'
                '2. Use an existing Google Cloud project, or create one if needed. Import an existing project if it is not listed.\n'
                '3. Create or select an API key, copy only the key (not the project ID), then paste and save it below.',
              ),
            ] else ...[
              const SizedBox(height: 12),
              Text(
                'Connection is ready. Change the key only when switching Google projects.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            TextButton.icon(
              onPressed: _openApiKeys,
              icon: const Icon(Icons.open_in_new),
              label: const Text('Open Google AI Studio API keys'),
            ),
            const SizedBox(height: 12),
            Text('Gemini API key', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Semantics(
              label: 'Gemini API key',
              child: TextField(
                controller: controller.key,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: controller.keyChanged,
                decoration: InputDecoration(
                  hintText: 'Enter your API key',
                  prefixIcon: const Icon(Icons.vpn_key_outlined),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                VeloraButton(
                  label: 'Save key',
                  size: VeloraButtonSize.small,
                  onPressed: controller.saveKey,
                ),
                VeloraButton(
                  label: 'Test connection',
                  size: VeloraButtonSize.small,
                  variant: VeloraButtonVariant.outline,
                  onPressed: controller.testKey,
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Your key is stored securely on this device. Audio is sent to Gemini, and transcripts are saved in local history. On free keys, Google may use submitted audio and text to improve its products. Rate limits apply per project.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: const Icon(Icons.bolt_rounded),
          title: const Text('Live transcription'),
          subtitle: const Text(
            'On: confirmed phrases appear while you speak. Off: the complete transcript is formatted and inserted when you release the shortcut.',
          ),
          value: controller.streamPreview,
          onChanged: controller.setStreamPreview,
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.translate_rounded,
              'Language',
              'Choose how dictation recognizes speech and where translation goes.',
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              key: ValueKey(controller.transcriptionLanguage),
              initialValue: controller.transcriptionLanguage,
              isExpanded: true,
              menuMaxHeight: 320,
              decoration: const InputDecoration(
                labelText: 'Transcription language',
                helperText: 'Auto preserves mixed-language speech.',
              ),
              items: [
                for (final language
                    in SettingsStore.transcriptionLanguages.entries)
                  DropdownMenuItem(
                    value: language.key,
                    child: Text(
                      language.value,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) async {
                if (value == null) return;
                try {
                  await controller.setTranscriptionLanguage(value);
                } catch (_) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Could not save transcription language.'),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 20),
            Text(
              'Translation target language',
              style: theme.textTheme.labelLarge,
            ),
            const SizedBox(height: 8),
            Semantics(
              label: 'Translation target language',
              child: TextField(
                controller: controller.target,
                onSubmitted: _saveTarget,
              ),
            ),
            const SizedBox(height: 10),
            VeloraButton(
              label: 'Save target language',
              size: VeloraButtonSize.small,
              icon: Icons.check_rounded,
              variant: VeloraButtonVariant.secondary,
              onPressed: () => _saveTarget(controller.target.text),
            ),
          ],
        ),
      ),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.mic_none_rounded,
              'Microphone',
              'Select an input and check your audio level.',
            ),
            const SizedBox(height: 8),
            Text(
              'Recordings are limited to 12 MiB before encoding (about 6.5 minutes at 16 kHz mono). Gemini requests are limited to 20 MB including the prompt.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Processing requests can wait 30–300 seconds depending on recording length; retries may take longer.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 20),
            Text('Microphone', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Semantics(
              label: 'Microphone',
              child: DropdownButtonFormField<String>(
                initialValue: controller.device,
                isExpanded: true,
                items: [
                  const DropdownMenuItem(
                    value: null,
                    child: Text('System default'),
                  ),
                  if (controller.device != null &&
                      !controller.devices.any((d) => d.id == controller.device))
                    DropdownMenuItem(
                      value: controller.device,
                      child: const Text('Selected microphone unavailable'),
                    ),
                  ...controller.devices.map(
                    (d) => DropdownMenuItem(
                      value: d.id,
                      child: Text(d.label, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
                onChanged: controller.testingMic ? null : controller.setDevice,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                VeloraButton(
                  size: VeloraButtonSize.small,
                  label: controller.testingMic
                      ? 'Stop microphone test'
                      : 'Test microphone',
                  variant: VeloraButtonVariant.outline,
                  onPressed: controller.toggleMic,
                ),
                SizedBox(
                  width: 180,
                  child: Semantics(
                    label: 'Microphone level',
                    value: '${(controller.level * 100).round()} percent',
                    child: LinearProgressIndicator(
                      value: controller.level,
                      minHeight: 6,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.desktop_windows_outlined,
              'Windows behavior',
              'Choose how the app starts and handles your clipboard.',
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Launch at sign-in'),
              subtitle: Text(
                controller.autoStart == null
                    ? 'Unavailable on this device.'
                    : 'Start AI Voice Dictator when you sign in to Windows.',
              ),
              value: controller.autoStart ?? false,
              onChanged:
                  controller.autoStart == null || controller.changingAutoStart
                  ? null
                  : controller.setAutoStart,
            ),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Restore previous clipboard after paste'),
              subtitle: const Text(
                'Off: keep the latest transcript on the clipboard.',
              ),
              value: controller.restoreClipboard,
              onChanged: controller.setRestoreClipboard,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.auto_awesome_outlined,
              'Gemini model',
              'Choose a model or enter a model ID supported by your API key.',
            ),
            const SizedBox(height: 20),
            _modelPicker(),
          ],
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: Theme(
          data: theme.copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 12, bottom: 4),
            shape: const Border(),
            collapsedShape: const Border(),
            leading: const Icon(Icons.tune_rounded),
            title: const Text('Dictation prompt'),
            subtitle: const Text(
              'View or customize how Gemini formats your speech.',
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'The translation shortcut uses the target language.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: controller.systemPrompt,
                minLines: 6,
                maxLines: 12,
                maxLength: 5000,
                decoration: const InputDecoration(labelText: 'System prompt'),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  VeloraButton(
                    label: 'Save prompt',
                    size: VeloraButtonSize.small,
                    onPressed: _updatePrompt,
                  ),
                  const SizedBox(width: 12),
                  VeloraButton(
                    label: 'Restore default',
                    size: VeloraButtonSize.small,
                    variant: VeloraButtonVariant.outline,
                    onPressed: () => _updatePrompt(reset: true),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
        child: ExpansionTile(
          tilePadding: EdgeInsets.zero,
          shape: const Border(),
          collapsedShape: const Border(),
          title: const Text('Advanced'),
          childrenPadding: const EdgeInsets.only(top: 12, bottom: 8),
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: controller.liveModelInput,
              decoration: const InputDecoration(
                labelText: 'Live model ID',
                helperText:
                    'Use a Live transcription model supported by your API key.',
                helperMaxLines: 2,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                VeloraButton(
                  label: 'Save live model',
                  onPressed: () => _saveLiveModel(reset: false),
                ),
                VeloraButton(
                  label: 'Reset to default',
                  variant: VeloraButtonVariant.outline,
                  onPressed: () => _saveLiveModel(reset: true),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const Divider(),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Type text instead of pasting'),
              subtitle: const Text('Try this if an app ignores pasted text.'),
              value: controller.typeText,
              onChanged: controller.setTypeText,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
    ];
  }
}
