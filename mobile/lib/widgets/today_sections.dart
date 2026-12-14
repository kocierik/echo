import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/action_models.dart';
import '../models/plan.dart';
import '../models/device_status.dart';
import '../models/memory.dart';
import '../models/task_item.dart';
import '../models/today_insights.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import 'action_card.dart';
import 'device_readings.dart';
import 'echo_grouped.dart';
import 'panel.dart';

/// Tasks for Today: overdue and due today first, then the ones created today
/// (so a misheard one can be dropped while it is fresh).
List<TaskItem> todayTasks(List<TaskItem> open, DateTime now) {
  // Promises are added by [todayTodo]
  open = open.where((t) => !t.isPromise).toList();
  final today = dayOf(now);
  bool due(TaskItem t) => t.dueDate != null && !dayOf(t.dueDate!).isAfter(today);
  bool createdToday(TaskItem t) => t.createdAt != null && dayOf(t.createdAt!) == today;
  final dueTasks = open.where(due).toList()
    ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
  final fresh = open.where((t) => !due(t) && createdToday(t)).toList();
  return [...dueTasks, ...fresh];
}

/// A promise without a date this old is not kept yet: it goes to the top.
const stalePromise = Duration(days: 3);

/// Open promises: the stale ones without a date first, then by due date, then the rest.
List<TaskItem> openPromises(List<TaskItem> open, DateTime now) {
  bool stale(TaskItem t) =>
      t.dueDate == null && t.createdAt != null && now.difference(t.createdAt!) > stalePromise;
  final promises = open.where((t) => t.isPromise && !t.done).toList();
  final old = promises.where(stale).toList();
  final dated = promises.where((t) => t.dueDate != null).toList()
    ..sort((a, b) => a.dueDate!.compareTo(b.dueDate!));
  final rest = promises.where((t) => t.dueDate == null && !stale(t)).toList();
  return [...old, ...dated, ...rest];
}

/// "To do today": the promises that are due, waiting too long or made today,
/// then today's tasks. The other promises wait on the Tasks page.
List<TaskItem> todayTodo(List<TaskItem> open, DateTime now) {
  final today = dayOf(now);
  bool forToday(TaskItem t) {
    final due = t.dueDate;
    if (due != null) return !dayOf(due).isAfter(today);
    final created = t.createdAt;
    return created != null &&
        (dayOf(created) == today || now.difference(created) > stalePromise);
  }

  return [...openPromises(open, now).where(forToday), ...todayTasks(open, now)];
}

/// Today's conversations (and one still going), newest first.
List<ConversationCard> todayConversations(List<ConversationCard> all, DateTime now) {
  final today = dayOf(now);
  return all.where((c) => c.isOpen || dayOf(c.startedAt) == today).toList();
}

/// "3 conversations, 1 h 5 min".
String dayTotals(List<ConversationCard> conversations) {
  final count = conversations.length;
  final total = conversations.fold(Duration.zero, (sum, c) => sum + c.duration);
  return [
    count == 1 ? '1 conversation' : '$count conversations',
    if (total.inMinutes > 0) formatDuration(total),
  ].join(', ');
}

/// "With Ada, Marco, Luca +2" (null when nobody was named).
String? peopleLine(List<ConversationCard> conversations) {
  final people = <String>[];
  for (final c in conversations) {
    for (final name in c.people) {
      if (!people.contains(name)) people.add(name);
    }
  }
  if (people.isEmpty) return null;
  final more = people.length > 3 ? ' +${people.length - 3}' : '';
  return 'With ${people.take(3).join(', ')}$more';
}

/// What is wrong with the wearable, and the way to fix it. Nothing while it
/// works: the pill in the header says how it is.
final class DeviceProblemPanel extends StatelessWidget {
  const DeviceProblemPanel({
    required this.state,
    this.pendingBytes = 0,
    this.onAction,
    this.busy = false,
    this.error,
    super.key,
  });

  final DeviceConnectionState state;

  /// Speech still on the wearable.
  final int pendingBytes;
  final VoidCallback? onAction;
  final bool busy;
  final String? error;

  static bool shows(DeviceConnectionState state) => switch (state) {
        DeviceConnectionState.offline ||
        DeviceConnectionState.error ||
        DeviceConnectionState.bluetoothOff ||
        DeviceConnectionState.unpaired =>
          true,
        _ => false,
      };

  @override
  Widget build(BuildContext context) {
    final (title, body, action) = switch (state) {
      DeviceConnectionState.unpaired => (
          'No Echo paired',
          'Pair your Echo and it starts remembering your day.',
          'Pair Echo',
        ),
      DeviceConnectionState.bluetoothOff => (
          'Bluetooth is off',
          'Turn it on in Control Center to reach Echo.',
          null,
        ),
      _ => (
          'Echo is offline',
          'What it hears stays on Echo and arrives when it reconnects.',
          'Reconnect Echo',
        ),
    };
    if (!shows(state)) return const SizedBox.shrink();
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final waiting = pendingSpeechLabel(pendingBytes);
    return Panel(
      key: const Key('device-problem'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(title, style: textTheme.titleMedium),
          ),
          const SizedBox(height: 4),
          Text(body, style: textTheme.bodyMedium?.copyWith(color: palette.text2)),
          if (waiting != null) ...[
            const SizedBox(height: 4),
            Text(waiting, style: textTheme.bodySmall),
          ],
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error!, style: textTheme.bodyMedium?.copyWith(color: palette.red)),
          ],
          if (action != null && onAction != null) ...[
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('device-action'),
              onPressed: busy ? null : onAction,
              child: Text(action),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Needs you": a panel per action waiting for a Confirm.
final class NeedsYouSection extends StatelessWidget {
  const NeedsYouSection({
    required this.actions,
    required this.busyIds,
    required this.onConfirm,
    required this.onCancel,
    super.key,
  });

  final List<PendingAction> actions;
  final Set<String> busyIds;
  final void Function(PendingAction action) onConfirm;
  final void Function(PendingAction action) onCancel;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return Column(
      key: const Key('needs-you'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final action in actions)
          _NeedsYouPanel(
            action: action,
            busy: busyIds.contains(action.id),
            onConfirm: () => onConfirm(action),
            onCancel: () => onCancel(action),
          ),
      ],
    );
  }
}

final class _NeedsYouPanel extends StatelessWidget {
  const _NeedsYouPanel({
    required this.action,
    required this.busy,
    required this.onConfirm,
    required this.onCancel,
  });

  final PendingAction action;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;

  bool get _pending => action.status == null || action.status == 'pending';

  /// "Gmail, asked by voice".
  String? get _caption {
    final parts = [
      if (action.app case final app?) app,
      if (action.source == 'voice') 'asked by voice',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final label = ActionCard.statusLabel(action.status);
    return EchoGroup(
      key: Key('action-card-${action.id}'),
      header: 'Needs you',
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                action.summary,
                style: textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (_caption case final caption?) ...[
                const SizedBox(height: 3),
                Text(caption, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
              ],
              const SizedBox(height: 12),
              if (_pending)
                // Wraps on narrow screens with large text instead of overflowing
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _DoneChip(
                      key: Key('action-confirm-${action.id}'),
                      onTap: busy
                          ? null
                          : () {
                              HapticFeedback.lightImpact();
                              onConfirm();
                            },
                    ),
                    TextButton(
                      key: Key('action-cancel-${action.id}'),
                      onPressed: busy ? null : onCancel,
                      style: TextButton.styleFrom(
                        foregroundColor: palette.text2,
                        minimumSize: const Size(44, 44),
                      ),
                      child: const Text('Cancel'),
                    ),
                    if (busy)
                      SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
                      ),
                  ],
                )
              else if (label != null)
                Text(
                  label,
                  key: Key('action-status-${action.id}'),
                  style: textTheme.labelLarge?.copyWith(
                    color: switch (action.status) {
                      'executed' => palette.green,
                      'failed' => palette.red,
                      'unknown' => palette.amber,
                      _ => palette.text2,
                    },
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The accent chip that confirms an action: 44 pt tall.
final class _DoneChip extends StatelessWidget {
  const _DoneChip({required this.onTap, super.key});

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      excludeSemantics: true,
      // Confirm, as in Ask: it runs the action (sends the email); Done is what it says after
      label: 'Confirm',
      onTap: onTap,
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Material(
          color: palette.accent,
          borderRadius: BorderRadius.circular(22),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Text(
                  'Confirm',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.onAccent, fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The last row of a group: an accent link, a 44 pt target.
final class WorkingSection extends StatelessWidget {
  const WorkingSection({required this.items, this.onOpen, super.key});

  final List<WorkingItem> items;
  final void Function(WorkingItem item)? onOpen;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      key: const Key('working-section'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final item in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Panel(
              key: Key('working-${item.key}'),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              onTap: onOpen == null ? null : () => onOpen!(item),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: palette.accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      workingLabel(item),
                      style: textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// "📷 Taking a photo: che pianta è?" / "Working on: che impegni ho domani?".
String workingLabel(WorkingItem item) {
  if (item.isPhoto) {
    return item.text.isEmpty ? '📷 Taking a photo…' : '📷 Taking a photo: ${item.text}';
  }
  return 'Working on: ${item.text}';
}

/// Today's quiet line about the speech budget: before it runs out (four fifths used) and
/// once it is used, what Echo does until it starts again. Nothing otherwise.
final class PlanLine extends StatelessWidget {
  const PlanLine({required this.plan, required this.onOpen, super.key});

  final PlanInfo plan;
  final VoidCallback onOpen;

  static bool shows(PlanInfo? plan) => plan != null && (plan.overBudget || plan.nearBudget);

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final text = plan.overBudget
        ? 'Echo is transcribing ${plan.dailyAllowance} a day until '
            '${dayAndMonth(plan.resetsOn)}.'
        : '${speechAmount(plan.usedSeconds)} of this month\'s '
            '${speechAmount(plan.monthlySeconds)} of speech used.';
    return InkWell(
      key: const Key('plan-line'),
      borderRadius: BorderRadius.circular(8),
      onTap: onOpen,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.data_usage_rounded, size: 16, color: palette.text2),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: palette.text2),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Today with nothing on it yet (a new account, a quiet morning): the steps left before
/// the day fills in, then ready-made routines and a question to start from.
