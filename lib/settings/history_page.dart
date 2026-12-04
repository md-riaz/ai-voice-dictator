part of 'settings_view.dart';

extension _HistoryPage on _SettingsViewState {
  List<Widget> _buildHistoryPage(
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _heading(
                    context,
                    Icons.history_rounded,
                    'Recent dictations',
                    'Your latest transcripts are stored locally. After stop includes preparation and waiting; Gemini request includes network and retries. Both exclude clipboard and paste.',
                  ),
                ),
                if (controller.history.isNotEmpty)
                  TextButton.icon(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Clear all history?'),
                          content: const Text(
                            'All saved transcripts will be permanently deleted from this device.',
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context, false),
                              child: const Text('Cancel'),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context, true),
                              child: const Text('Clear history'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await controller.clearHistory();
                      }
                    },
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Clear history'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Keep history'),
            Semantics(
              label: 'History retention',
              child: DropdownButton<int>(
                value: controller.historyRetention,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Keep all')),
                  DropdownMenuItem(value: 30, child: Text('30 days')),
                  DropdownMenuItem(value: 90, child: Text('90 days')),
                  DropdownMenuItem(value: 365, child: Text('1 year')),
                ],
                onChanged: (days) async {
                  if (days == null || days == controller.historyRetention) {
                    return;
                  }
                  if (days != 0) {
                    final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('Change history retention?'),
                        content: Text(
                          'When your next dictation is saved, entries older than $days days will be permanently deleted.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context, false),
                            child: const Text('Cancel'),
                          ),
                          TextButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('Confirm'),
                          ),
                        ],
                      ),
                    );
                    if (confirmed != true || !context.mounted) {
                      return;
                    }
                  }
                  await controller.setHistoryRetention(days);
                },
              ),
            ),
            Text(
              controller.historyRetention == 0
                  ? 'History is kept until you clear it.'
                  : 'Older entries are deleted when a new dictation is saved.',
            ),
            const SizedBox(height: 12),
            if (controller.history.isEmpty)
              Text(
                'No dictations yet.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            for (final entry in controller.history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  entry.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${_formatHistoryDate(entry.createdAt)} · Recording ${entry.duration.inSeconds}s · ${entry.wordCount} words\n${entry.capturedAudio == null || entry.submittedAudio == null ? 'Audio metrics unavailable' : 'Captured ${_formatAudioMetric(entry.capturedAudio!)} · Removed ${_formatAudioMetric(entry.capturedAudio! - entry.submittedAudio!)} · Submitted ${_formatAudioMetric(entry.submittedAudio!)}'}\n${_formatHistoryTiming(entry)}',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Processing details',
                      icon: const Icon(Icons.info_outline),
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('Processing details'),
                          content: SizedBox(
                            width: 520,
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text(
                                    'Times are measured from the start of each chunk, request, or stop phase. Network and server time are included.',
                                  ),
                                  const SizedBox(height: 12),
                                  if (entry.technicalDetails.isEmpty)
                                    const Text(
                                      'Detailed timing is unavailable for this entry.',
                                    )
                                  else
                                    for (final event in entry.technicalDetails)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 6,
                                        ),
                                        child: SelectableText(event),
                                      ),
                                ],
                              ),
                            ),
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Close'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copy',
                      icon: const Icon(Icons.copy),
                      onPressed: () async {
                        try {
                          await Clipboard.setData(
                            ClipboardData(
                              text: normalizeWindowsLineEndings(entry.text),
                            ),
                          );
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Copied to clipboard.'),
                            ),
                          );
                        } catch (_) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Could not copy to clipboard.'),
                            ),
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            if (controller.historyHasMore)
              TextButton(
                onPressed: controller.historyLoadingMore
                    ? null
                    : controller.loadMoreHistory,
                child: Text(
                  controller.historyLoadingMore
                      ? 'Loading…'
                      : 'Load older dictations',
                ),
              ),
          ],
        ),
      ),
    ];
  }

  String _formatHistoryDate(DateTime value) {
    final date = value.toLocal();
    final day = date.day.toString().padLeft(2, '0');
    final month = date.month.toString().padLeft(2, '0');
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour < 12 ? 'AM' : 'PM';
    return '$day/$month/${date.year} $hour:$minute $period';
  }

  String _formatHistoryTiming(HistoryEntry entry) {
    if (entry.afterStop == null) return 'Processing timing unavailable';
    final afterStop = _formatAudioMetric(entry.afterStop!);
    if (entry.geminiRequest == null) {
      return 'After stop: $afterStop · Gemini: live chunks';
    }
    final beforeRequest = entry.afterStop! - entry.geminiRequest!;
    return 'After stop: $afterStop · Before request: ${_formatAudioMetric(beforeRequest)} · Gemini request: ${_formatAudioMetric(entry.geminiRequest!)} (network and retries included)';
  }

  String _formatAudioMetric(Duration d) =>
      '${(d.inMicroseconds / 1000000).toStringAsFixed(2)}s';
}
