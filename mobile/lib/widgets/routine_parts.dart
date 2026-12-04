import 'package:flutter/material.dart';

import '../models/routine.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';

/// The groups the routines list is ordered in, in this order.
enum RoutineSection {
  mornings('Mornings'),
  day('During the day'),
  evenings('Evenings'),
  afterConversations('After each conversation'),
  weekly('Weekly and monthly'),
  paused('Paused');

  const RoutineSection(this.label);
  final String label;
}

RoutineSection routineSection(Routine routine) {
  if (!routine.active) return RoutineSection.paused;
  if (routine.afterConversation) return RoutineSection.afterConversations;
  final kind = routine.schedule['kind'];
  if (kind == 'weekly' || kind == 'monthly') return RoutineSection.weekly;
  final hour = routineHour(routine) ?? routine.nextRunAt.hour;
  if (hour < 12) return RoutineSection.mornings;
  if (hour < 18) return RoutineSection.day;
  return RoutineSection.evenings;
}

int? routineHour(Routine routine) {
  final time = routine.schedule['time'];
  return time is String ? int.tryParse(time.split(':').first) : null;
}

/// The section's icon and its colour, so the list reads at a glance.
(IconData, Color) routineIcon(RoutineSection section, EchoPalette palette) => switch (section) {
      RoutineSection.mornings => (Icons.wb_sunny_outlined, palette.amber),
      RoutineSection.day => (Icons.schedule_rounded, palette.accent),
      RoutineSection.evenings => (Icons.nightlight_outlined, palette.accent),
      RoutineSection.afterConversations => (Icons.forum_outlined, palette.green),
      RoutineSection.weekly => (Icons.calendar_month_outlined, palette.text),
      RoutineSection.paused => (Icons.pause_circle_outline_rounded, palette.text2),
    };

/// A rounded tile with the section's icon.
final class RoutineIcon extends StatelessWidget {
  const RoutineIcon(this.section, {this.size = 34, super.key});

  final RoutineSection section;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final (icon, color) = routineIcon(section, palette);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Color.alphaBlend(color.withValues(alpha: 0.16), palette.surface),
        borderRadius: BorderRadius.circular(size * 0.27),
      ),
      child: Icon(icon, size: size * 0.58, color: color),
    );
  }
}

/// When it runs next, in a few words: "next tomorrow 07:00"; null when paused or run
/// after conversations.
String? routineNextText(Routine routine, DateTime now) {
  if (!routine.active || routine.afterConversation) return null;
  final day = dayLabel(routine.nextRunAt, now);
  final near = day == 'Today' || day == 'Tomorrow';
  return 'next ${near ? day.toLowerCase() : day} ${formatTime(routine.nextRunAt)}';
}

/// The last run in a line: what it found, or that it checked, failed or was missed.
String? routineLastText(Routine routine) => switch (routine.lastStatus) {
      'reported' => routine.lastAnswer,
      'nothing' => 'Checked, nothing new',
      'failed' => 'Could not run',
      'skipped' => 'Missed while Echo was offline',
      _ => null,
    };

/// A muted label over a block, as Settings shows it.
final class BlockLabel extends StatelessWidget {
  const BlockLabel(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 20, 32, 6),
      child: Semantics(
        header: true,
        child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2)),
      ),
    );
  }
}

// --- When it runs -----------------------------------------------------------------------

const _kinds = [
  ('daily', 'Every day'),
  ('weekdays', 'Weekdays'),
  ('weekly', 'Weekly'),
  ('after_conversation', 'After each conversation'),
];
const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// The schedule in words, as the server says it ("Weekdays at 07:00").
String scheduleText(Map<String, dynamic> schedule) {
  final at = schedule['time'] as String? ?? '';
  return switch (schedule['kind']) {
    'after_conversation' => 'After each conversation',
    'weekdays' => 'Weekdays at $at',
    'weekly' => 'Every ${[
        for (final d in (schedule['days'] as List? ?? const [7])) _weekdays[(d as int) - 1],
      ].join(', ')} at $at',
    'monthly' => 'Monthly on day ${schedule['day_of_month']} at $at',
    _ => 'Every day at $at',
  };
}

/// Picks when a routine runs: how often, the days of a weekly one, the time.
final class RoutineWhenPicker extends StatelessWidget {
  const RoutineWhenPicker({
    required this.schedule,
    required this.onChanged,
    this.afterConversation = true,
    super.key,
  });

  final Map<String, dynamic> schedule;
  final ValueChanged<Map<String, dynamic>> onChanged;

  /// Offers "After each conversation" (an app's timed part does not).
  final bool afterConversation;

  String get _kind => schedule['kind'] as String? ?? 'daily';
  String get _time => schedule['time'] as String? ?? '07:00';
  List<int> get _days => [for (final d in (schedule['days'] as List? ?? const [7])) d as int];

  void _set(String kind) => onChanged({
        'kind': kind,
        if (kind != 'after_conversation') 'time': _time,
        if (kind == 'weekly') 'days': _days,
        if (kind == 'monthly') 'day_of_month': schedule['day_of_month'] ?? 1,
      });

  void _toggleDay(int day) {
    final days = {..._days};
    if (!days.remove(day)) days.add(day);
    if (days.isEmpty) return; // a weekly routine runs on one day at least
    onChanged({...schedule, 'days': days.toList()..sort()});
  }

  Future<void> _pickTime(BuildContext context) async {
    final [h, m] = _time.split(':').map(int.parse).toList();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: h, minute: m),
    );
    if (picked == null) return;
    String two(int n) => n.toString().padLeft(2, '0');
    onChanged({...schedule, 'time': '${two(picked.hour)}:${two(picked.minute)}'});
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (kind, label) in [
              for (final k in _kinds)
                if (afterConversation || k.$1 != 'after_conversation') k,
              if (_kind == 'monthly') ('monthly', 'Monthly'),
            ])
              ChoiceChip(
                key: Key('when-$kind'),
                label: Text(label),
                selected: _kind == kind,
                onSelected: (_) => _set(kind),
              ),
          ],
        ),
        if (_kind == 'weekly') ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var day = 1; day <= 7; day++)
                FilterChip(
                  key: Key('when-day-$day'),
                  label: Text(_weekdays[day - 1]),
                  selected: _days.contains(day),
                  onSelected: (_) => _toggleDay(day),
                ),
            ],
          ),
        ],
        if (_kind != 'after_conversation') ...[
          const SizedBox(height: 12),
          Material(
            color: palette.surface2,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              key: const Key('when-time'),
              borderRadius: BorderRadius.circular(12),
              onTap: () => _pickTime(context),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    children: [
                      Expanded(child: Text('At', style: textTheme.bodyLarge)),
                      Text(_time, style: textTheme.bodyLarge?.copyWith(color: palette.accent)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ] else ...[
          const SizedBox(height: 8),
          Text(
            'Runs when a conversation ends, on what was said in it.',
            style: textTheme.bodySmall?.copyWith(color: palette.text2),
          ),
        ],
      ],
    );
  }
}
