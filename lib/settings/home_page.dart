part of 'settings_view.dart';

extension _HomePage on _SettingsViewState {
  String _shortcutLabel(String shortcut) => shortcut.replaceAll('Win', 'Win/Cmd');

  List<Widget> _buildHomePage(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    return [
      VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'SIGNAL DESK  /  DICTATION',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.secondary,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Speak. Review. Deliver.',
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Hold your shortcut anywhere. Use this desk to practise and inspect the result.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'HOLD',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
                for (final key in controller.shortcut.split('+'))
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: colors.outlineVariant),
                      color: colors.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      _shortcutLabel(key),
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                Text(
                  'RELEASE TO DELIVER',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 28),
            Text(
              'TRANSCRIPT',
              style: theme.textTheme.labelMedium?.copyWith(
                color: colors.secondary,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 8),
            Focus(
              onFocusChange: (focused) {
                if (widget.dictation != null) {
                  widget.dictation!.playgroundFocused = focused;
                }
              },
              child: Semantics(
                label: 'Dictation playground',
                child: TextField(
                  key: const ValueKey('dictation-playground'),
                  controller: _playground,
                  autofocus: true,
                  minLines: 5,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: 'Your words arrive here.',
                  ),
                ),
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
              Icons.keyboard_rounded,
              'Keyboard shortcuts',
              'Dictate wherever you are working.',
            ),
            const SizedBox(height: 20),
            DropdownButtonFormField<String>(
              key: ValueKey(
                'hold:${controller.shortcut}:${controller.pageError}',
              ),
              initialValue: controller.shortcut,
              decoration: const InputDecoration(
                labelText: 'Dictation shortcut',
              ),
              items: [
                for (final base in SettingsStore.shortcutBases)
                  DropdownMenuItem(
                    value: base,
                    child: Text(_shortcutLabel(base).replaceAll('+', ' + ')),
                  ),
              ],
              onChanged: (base) {
                if (base == null) return;
                final available = SettingsStore.shortcutModifiers.where(
                  (m) => !base.split('+').contains(m),
                );
                final current = controller.translationShortcut.split('+').last;
                final extra = available.contains(current)
                    ? current
                    : available.first;
                controller.changeShortcuts(base, '$base+$extra');
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(
                'translation:${controller.shortcut}:${controller.translationShortcut}:${controller.pageError}',
              ),
              initialValue: controller.translationShortcut.split('+').last,
              decoration: const InputDecoration(
                labelText: 'Additional key for translation',
              ),
              items: [
                for (final modifier in SettingsStore.shortcutModifiers.where(
                  (m) => !controller.shortcut.split('+').contains(m),
                ))
                  DropdownMenuItem(
                    value: modifier,
                    child: Text(_shortcutLabel(modifier)),
                  ),
              ],
              onChanged: (modifier) {
                if (modifier != null) {
                  controller.changeShortcuts(
                    controller.shortcut,
                    '${controller.shortcut}+$modifier',
                  );
                }
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(
                'handsFree:${controller.handsFreeKey}:${controller.pageError}',
              ),
              initialValue: controller.handsFreeKey,
              decoration: const InputDecoration(labelText: 'Hands-free key'),
              items: [
                for (final key in SettingsStore.handsFreeKeys)
                  DropdownMenuItem(value: key, child: Text(key)),
              ],
              onChanged: (key) {
                if (key != null) {
                  controller.changeShortcuts(
                    controller.shortcut,
                    controller.translationShortcut,
                    key: key,
                  );
                }
              },
            ),
            const SizedBox(height: 12),
            Text(
              '${_shortcutLabel(controller.shortcut).replaceAll('+', ' + ')}  ·  Hold to dictate; release to finish',
            ),
            const SizedBox(height: 8),
            Text(
              '${_shortcutLabel(controller.translationShortcut).replaceAll('+', ' + ')}  ·  Hold to translate; release to finish',
            ),
            const SizedBox(height: 8),
            Text(
              '${_shortcutLabel(controller.shortcut).replaceAll('+', ' + ')} + ${controller.handsFreeKey}  ·  Press to start or finish hands-free',
            ),
            const SizedBox(height: 8),
            const Text('Esc  ·  Cancel dictation'),
            const SizedBox(height: 16),
            Text(
              'Recording limit: 12 MiB (about 6.5 minutes at 16 kHz mono). Longer recordings may be rejected; the limit depends on the audio format.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      const SizedBox(height: 16),
    ];
  }
}
