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
                          'Entries older than $days days will be permanently deleted now.',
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
                  : 'Entries older than the retention period are deleted automatically.',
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
                                    ..._buildTechnicalDetails(
                                      entry.technicalDetails,
                                      theme,
                                      colors,
                                    ),
                                  if (entry.technicalDetails.isNotEmpty)
                                    ExpansionTile(
                                      tilePadding: EdgeInsets.zero,
                                      title: const Text('Raw diagnostics'),
                                      children: [
                                        Align(
                                          alignment: Alignment.centerLeft,
                                          child: SelectableText(
                                            entry.technicalDetails.join('\n'),
                                            style: theme.textTheme.bodySmall,
                                          ),
                                        ),
                                      ],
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

  List<Widget> _buildTechnicalDetails(
    List<String> details,
    ThemeData theme,
    ColorScheme colors,
  ) {
    final widgets = <Widget>[];
    String? phase;
    for (final raw in details) {
      final event = _TechnicalEvent.parse(raw);
      if (event.phase != phase) {
        phase = event.phase;
        widgets.add(
          Padding(
            padding: EdgeInsets.only(top: widgets.isEmpty ? 0 : 12, bottom: 6),
            child: Text(
              phase,
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      }
      widgets.add(
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: SelectableText(
                      event.title,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (event.time != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      event.time!,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              if (event.values.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final value in event.values)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: SelectableText(
                          value,
                          style: theme.textTheme.labelMedium,
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );
    }
    return widgets;
  }
}

class _TechnicalEvent {
  const _TechnicalEvent(this.phase, this.title, this.time, this.values);

  final String phase;
  final String title;
  final String? time;
  final List<String> values;

  factory _TechnicalEvent.parse(String raw) {
    var phase = 'Processing';
    var message = raw;
    String? time;
    final live = RegExp(r'^Live \+(\d+)ms (.*)$').firstMatch(raw);
    if (live != null) {
      phase = 'Live transcription';
      time = _formatMilliseconds(int.parse(live.group(1)!));
      message = live.group(2)!;
    } else {
      for (final prefix in const {
        'Recording: ': 'Recording',
        'After stop: ': 'After recording',
        'Gemini full: ': 'Gemini request',
      }.entries) {
        if (message.startsWith(prefix.key)) {
          phase = prefix.value;
          message = message.substring(prefix.key.length);
          break;
        }
      }
      final trailingTime = RegExp(r'^(.*) (\d+)ms$').firstMatch(message);
      if (trailingTime != null) {
        message = trailingTime.group(1)!;
        time = _formatMilliseconds(int.parse(trailingTime.group(2)!));
      }
    }
    if (raw == 'Session started') {
      return const _TechnicalEvent('Session', 'Started', null, []);
    }
    final parts = message.split(' ');
    final valueStart = parts.indexWhere((part) => part.contains('='));
    final titleParts = valueStart < 0 ? parts : parts.take(valueStart);
    final values = valueStart < 0
        ? const <String>[]
        : parts.skip(valueStart).map(_formatTechnicalValue).toList();
    return _TechnicalEvent(
      phase,
      _humanize(titleParts.join(' ')),
      time,
      values,
    );
  }

  static String _formatMilliseconds(int milliseconds) => milliseconds < 1000
      ? '$milliseconds ms'
      : '${(milliseconds / 1000).toStringAsFixed(2)} s';

  static String _formatTechnicalValue(String value) {
    final separator = value.indexOf('=');
    if (separator < 0) return _humanize(value);
    var key = value.substring(0, separator);
    var content = value.substring(separator + 1);
    if (key.endsWith('Ms')) {
      key = key.substring(0, key.length - 2);
      content = '$content ms';
    } else if (key.endsWith('Seconds')) {
      key = key.substring(0, key.length - 7);
      content = '$content s';
    }
    content = switch (content) {
      'true' => 'Yes',
      'false' => 'No',
      'null' => 'Not available',
      _ => _humanize(content),
    };
    return '${_humanize(key)}: $content';
  }

  static String _humanize(String value) {
    final spaced = value
        .replaceAll('SendInput', 'Send input')
        .replaceAllMapped(
          RegExp(r'([a-z0-9])([A-Z])'),
          (match) => '${match.group(1)} ${match.group(2)}',
        )
        .replaceAll('_', ' ');
    if (spaced.isEmpty) return spaced;
    return '${spaced[0].toUpperCase()}${spaced.substring(1)}';
  }
}
