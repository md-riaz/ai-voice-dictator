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
            ],
            const SizedBox(height: 12),
            const Text(
              '1. Open Google AI Studio and sign in.\n'
              '2. Use an existing Google Cloud project, or create one if needed. Import an existing project if it is not listed.\n'
              '3. Create or select an API key, copy only the key (not the project ID), then paste and save it below.',
            ),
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
            if (controller.streamPreview) ...[
              const SizedBox(height: 20),
              _modelPicker(live: true),
            ],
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
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _heading(
              context,
              Icons.translate_rounded,
              'Language',
              'Choose the target for the translation shortcut.',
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
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Type text instead of pasting'),
          subtitle: const Text(
            'Try this for fields that block paste. Check the focused field; typing and paste cannot be verified in every app.',
          ),
          value: controller.typeText,
          onChanged: controller.setTypeText,
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Restore previous clipboard after paste'),
          value: controller.restoreClipboard,
          onChanged: controller.setRestoreClipboard,
        ),
      ),
      const SizedBox(height: 16),
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(24),
        child: SwitchListTile(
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
              Icons.mic_outlined,
              'Live transcription',
              'See the transcript while you speak.',
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable live transcription'),
              subtitle: const Text(
                'Streams audio to Gemini while you speak. Use hands-free mode in other apps.',
              ),
              value: controller.streamPreview,
              onChanged: controller.setStreamPreview,
            ),
            if (controller.streamPreview) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<bool>(
                initialValue: controller.liveTyping,
                decoration: const InputDecoration(labelText: 'Live output'),
                items: const [
                  DropdownMenuItem(value: false, child: Text('Preview')),
                  DropdownMenuItem(value: true, child: Text('Live typing')),
                ],
                onChanged: (value) {
                  if (value != null) {
                    controller.setLiveTyping(value);
                  }
                },
              ),
              const SizedBox(height: 8),
              const Text(
                'The translation shortcut always previews the source text and inserts the translation after you stop.',
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Format live transcript with system prompt'),
                subtitle: const Text(
                  'In live typing, the formatted version goes to the clipboard.',
                ),
                value: controller.formatLive,
                onChanged: controller.setFormatLive,
              ),
              TextField(
                controller: controller.liveLanguagesInput,
                autocorrect: false,
                enableSuggestions: false,
                decoration: const InputDecoration(
                  labelText: 'Live language codes',
                  helperText: 'Optional, e.g. bn-BD, en-US. Leave blank to detect automatically.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller.vocabularyInput,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Live vocabulary',
                  helperText:
                      'Optional. Enter one term per line, up to 100 terms.',
                ),
              ),
              const SizedBox(height: 12),
              VeloraButton(
                label: 'Save languages and vocabulary',
                size: VeloraButtonSize.small,
                onPressed: _saveLiveVocabulary,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
    ];
  }
}
