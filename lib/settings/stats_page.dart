part of 'settings_view.dart';

extension _StatsPage on _SettingsViewState {
  List<Widget> _buildStatsPage(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    return [
      _buildStatsSection(context, theme, colors),
      const SizedBox(height: 16),
    ];
  }

  Widget _buildStatsSection(
    BuildContext context,
    ThemeData theme,
    ColorScheme colors,
  ) {
    final stats = controller.stats;
    if (stats.totalSessions == 0 && stats.activity.isEmpty) {
      return VeloraCard(
        elevated: false,
        color: colors.surfaceContainerLowest,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 40),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.insights_rounded, size: 48, color: colors.primary),
              const SizedBox(height: 16),
              Text(
                'No dictation stats yet',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 440),
                child: Text(
                  'Your stats show up here as you dictate. Speak naturally in any app using your shortcut or test in the playground.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final periodControls = Wrap(
      spacing: 8,
      children: [
        for (final (value, label) in [
          ('week', 'This week'),
          ('month', 'This month'),
          ('all', 'All time'),
        ])
          ChoiceChip(
            label: Text(label),
            selected: controller.statsPeriod == value,
            onSelected: (_) => controller.refreshStats(period: value),
          ),
        IconButton(
          tooltip: 'Refresh statistics',
          onPressed: () => controller.refreshStats(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    );
    final maxWords = stats.days.fold<int>(
      1,
      (max, day) => day.words > max ? day.words : max,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 560;
        final cards = [
          _buildMetricCard(
            theme,
            colors,
            icon: Icons.chat_bubble_outline_rounded,
            value: _formatNumber(stats.totalWords),
            label: 'Words dictated',
            badge: '${stats.totalSessions} sessions',
          ),
          _buildMetricCard(
            theme,
            colors,
            icon: Icons.bolt_rounded,
            value: _formatDuration(stats.timeSaved),
            label: 'Time saved',
            badge: 'vs ~40 WPM typing',
          ),
          _buildMetricCard(
            theme,
            colors,
            icon: Icons.speed_rounded,
            value: '${stats.speakingWpm} WPM',
            label: 'Speaking pace',
            badge: '${stats.speedMultiplier.toStringAsFixed(1)}x typing pace',
          ),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VeloraCard(
              elevated: false,
              color: colors.surfaceContainerLowest,
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${stats.streak}-day streak',
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Consecutive active days through today or yesterday',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 3,
                    runSpacing: 3,
                    children: [
                      for (final day in stats.activity)
                        Tooltip(
                          message:
                              '${_formatHistoryDate(day.date).split(' ').first}: ${day.sessions} sessions',
                          child: Semantics(
                            label:
                                '${_formatHistoryDate(day.date).split(' ').first}, ${day.sessions} sessions',
                            child: Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(
                                color: day.sessions == 0
                                    ? colors.surfaceContainerHighest
                                    : colors.primary.withValues(
                                        alpha: day.sessions >= 4
                                            ? 1
                                            : .25 + day.sessions * .18,
                                      ),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Active on ${stats.activity.where((day) => day.sessions > 0).length} of the last 181 days',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            periodControls,
            const SizedBox(height: 16),
            Text(
              '${stats.activeDays} active days in selected period',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            if (isNarrow)
              Column(
                children: [
                  cards[0],
                  const SizedBox(height: 12),
                  cards[1],
                  const SizedBox(height: 12),
                  cards[2],
                ],
              )
            else
              Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[1]),
                  const SizedBox(width: 12),
                  Expanded(child: cards[2]),
                ],
              ),
            const SizedBox(height: 16),
            VeloraCard(
              elevated: false,
              color: colors.surfaceContainerLowest,
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Dictate and translate',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 12),
                  if (stats.totalWords > 0)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: Row(
                        children: [
                          if (stats.dictationWords > 0)
                            Expanded(
                              flex: stats.dictationWords,
                              child: Container(
                                height: 10,
                                color: colors.primary,
                              ),
                            ),
                          if (stats.translationWords > 0)
                            Expanded(
                              flex: stats.translationWords,
                              child: Container(
                                height: 10,
                                color: colors.tertiary,
                              ),
                            ),
                          if (stats.unknownWords > 0)
                            Expanded(
                              flex: stats.unknownWords,
                              child: Container(
                                height: 10,
                                color: colors.outline,
                              ),
                            ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'Dictate: ${_formatNumber(stats.dictationWords)} words   |   Translate: ${_formatNumber(stats.translationWords)} words${stats.unknownWords > 0 ? '   |   Unclassified: ${_formatNumber(stats.unknownWords)} words' : ''}',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    stats.unknownWords > 0
                        ? 'Colors: dictate, translate and unclassified.'
                        : 'Colors: dictate and translate.',
                    style: theme.textTheme.bodySmall,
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
                    Icons.bar_chart_rounded,
                    stats.days.length == 7 ? 'Words per week' : 'Words per day',
                    'Last ${stats.days.length} days in the selected period. Colors show dictation and translation.',
                  ),
                  const SizedBox(height: 24),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: SizedBox(
                      width:
                          stats.days.length * 52.0 > constraints.maxWidth - 48
                          ? stats.days.length * 52.0
                          : constraints.maxWidth - 48,
                      height: 160,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final day in stats.days) ...[
                            Expanded(
                              child: _buildBarColumn(
                                theme,
                                colors,
                                day: day,
                                maxWords: maxWords,
                              ),
                            ),
                            if (day != stats.days.last)
                              const SizedBox(width: 8),
                          ],
                        ],
                      ),
                    ),
                  ),
                  ExpansionTile(
                    title: const Text('Show daily table'),
                    children: [
                      for (final day in stats.days)
                        ListTile(
                          dense: true,
                          title: Text(
                            '${day.dayLabel} ${day.date.day}/${day.date.month}/${day.date.year}',
                          ),
                          subtitle: Text(
                            'Dictate ${day.dictationWords} / Translate ${day.translationWords}${day.words - day.dictationWords - day.translationWords > 0 ? ' / Unclassified ${day.words - day.dictationWords - day.translationWords}' : ''}',
                          ),
                          trailing: Text('${day.words} words'),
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
                    Icons.lightbulb_outline_rounded,
                    'Productivity insights',
                    'How voice dictation compares with keyboard typing.',
                  ),
                  const SizedBox(height: 16),
                  _buildInsightRow(
                    theme,
                    colors,
                    icon: Icons.timer_outlined,
                    title: 'Total recording time',
                    detail: _formatAudioTime(stats.totalDuration),
                  ),
                  const Divider(height: 20),
                  _buildInsightRow(
                    theme,
                    colors,
                    icon: Icons.graphic_eq,
                    title:
                        'Audio durations (${stats.measuredSessions}/${stats.totalSessions} sessions)',
                    detail: stats.measuredSessions == 0
                        ? 'Audio duration unavailable'
                        : 'Captured ${_formatAudioMetric(stats.capturedAudio)} · Removed ${_formatAudioMetric(stats.capturedAudio - stats.submittedAudio)} · Submitted ${_formatAudioMetric(stats.submittedAudio)}',
                  ),
                  const Divider(height: 20),
                  _buildInsightRow(
                    theme,
                    colors,
                    icon: Icons.short_text_rounded,
                    title: 'Average dictation size',
                    detail:
                        '${(stats.totalWords / (stats.totalSessions == 0 ? 1 : stats.totalSessions)).round()} words / session',
                  ),
                  const Divider(height: 20),
                  _buildInsightRow(
                    theme,
                    colors,
                    icon: Icons.info_outline_rounded,
                    title: 'Time saved calculation',
                    detail: 'Speaking pace uses the recording time, including pauses. Time saved is an estimate compared with typing at 40 WPM. Both exclude transcription and paste time.',
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildMetricCard(
    ThemeData theme,
    ColorScheme colors, {
    required IconData icon,
    required String value,
    required String label,
    required String badge,
  }) {
    return VeloraCard(
      elevated: false,
      color: colors.surfaceContainerLowest,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 20, color: colors.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  badge,
                  textAlign: TextAlign.end,
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.onSurface,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBarColumn(
    ThemeData theme,
    ColorScheme colors, {
    required DayStat day,
    required int maxWords,
  }) {
    final heightRatio = maxWords > 0
        ? (day.words / maxWords).clamp(0.0, 1.0)
        : 0.0;
    final now = DateTime.now();
    final isToday =
        day.date.year == now.year &&
        day.date.month == now.month &&
        day.date.day == now.day;

    return Semantics(
      label: '${day.dayLabel}: ${day.words} words',
      child: Column(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          Text(
            day.words > 0 ? '${day.words}' : '0',
            style: theme.textTheme.labelSmall?.copyWith(
              color: day.words > 0 ? colors.onSurface : colors.onSurfaceVariant,
              fontWeight: day.words > 0 ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                height: 110 * heightRatio > 6 ? 110 * heightRatio : 6,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: day.words == 0
                    ? null
                    : Column(
                        children: [
                          if (day.translationWords > 0)
                            Expanded(
                              flex: day.translationWords,
                              child: Container(color: colors.tertiary),
                            ),
                          if (day.dictationWords > 0)
                            Expanded(
                              flex: day.dictationWords,
                              child: Container(color: colors.primary),
                            ),
                          if (day.words -
                                  day.translationWords -
                                  day.dictationWords >
                              0)
                            Expanded(
                              flex:
                                  day.words -
                                  day.translationWords -
                                  day.dictationWords,
                              child: Container(color: colors.outline),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            day.dayLabel,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
              color: isToday ? colors.primary : colors.onSurfaceVariant,
            ),
          ),
          Text(
            '${day.date.month}/${day.date.day}',
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInsightRow(
    ThemeData theme,
    ColorScheme colors, {
    required IconData icon,
    required String title,
    required String detail,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colors.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _formatNumber(int n) {
    return n.toString().replaceAllMapped(
      RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
      (m) => '${m[1]},',
    );
  }

  String _formatDuration(Duration d) {
    if (d.inSeconds <= 0) return '0 min';
    if (d.inMinutes < 1) {
      return '${d.inSeconds} sec';
    } else if (d.inHours < 1) {
      return '${d.inMinutes} min';
    } else {
      final hours = d.inMinutes / 60.0;
      return '${hours.toStringAsFixed(1)} hrs';
    }
  }

  String _formatAudioTime(Duration d) {
    if (d.inSeconds < 60) {
      return '${d.inSeconds}s';
    }
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    return '${mins}m ${secs}s';
  }
}
