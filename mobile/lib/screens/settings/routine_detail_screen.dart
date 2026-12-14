import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/routine.dart';
import '../../models/routine_run.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/routines_api.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatting.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';
import '../../widgets/routine_run_sheet.dart';
import '../navigation.dart';

/// One routine, in full, in blocks: what Echo does (its title), when, how it tells you, the last
/// result, its history; then pause and delete. When and how change here when the API
/// can ([RoutineEditApi]).
class RoutineDetailScreen extends StatefulWidget {
  const RoutineDetailScreen({
    required this.routine,
    required this.api,
    this.clock = DateTime.now,
    this.onOpenResults,
    this.onOpenThread,
    super.key,
  });

  final Routine routine;
  final RoutinesApi api;
  final DateTime Function() clock;

  /// Ask → Routines on this routine; the screens above the tabs close first.
  final void Function(String routineId)? onOpenResults;

  /// Ask on the thread with Echo, after "Ask about this".
  final void Function(String sessionId)? onOpenThread;

  @override
  State<RoutineDetailScreen> createState() => _RoutineDetailScreenState();
}

class _RoutineDetailScreenState extends State<RoutineDetailScreen> {
  late Routine _routine = widget.routine;
  List<RoutineRun> _runs = const [];

  RoutineEditApi? get _edit => widget.api is RoutineEditApi ? widget.api as RoutineEditApi : null;

  @override
  void initState() {
    super.initState();
    unawaited(_loadRuns());
  }

  Future<void> _loadRuns() async {
    try {
      final page = await widget.api.listRoutineRuns(routineId: _routine.id, limit: 5);
      if (mounted) setState(() => _runs = page.items);
    } catch (_) {}
  }

  void _say(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setActive(bool active) async {
    final before = _routine;
    setState(() => _routine = _routine.copyWith(active: active));
    try {
      final saved = await widget.api.setRoutineActive(before.id, active);
      if (mounted) setState(() => _routine = saved);
    } catch (_) {
      if (!mounted) return;
      setState(() => _routine = before);
      _say(active ? 'Could not resume the routine.' : 'Could not pause the routine.');
    }
  }

  Future<void> _setMode(String mode) async {
    final edit = _edit;
    if (edit == null || mode == _routine.mode) return;
    final before = _routine;
    setState(() => _routine = _routine.copyWith(mode: mode));
    try {
      final saved = await edit.updateRoutine(before.id, mode: mode);
      if (mounted) setState(() => _routine = saved);
    } catch (error) {
      if (!mounted) return;
      setState(() => _routine = before);
      _say(error is ApiException ? error.message : 'Could not change it.');
    }
  }

  Future<void> _changeWhen() async {
    final edit = _edit;
    if (edit == null) return;
    var schedule = {..._routine.schedule};
    final save = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('When', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              RoutineWhenPicker(
                schedule: schedule,
                onChanged: (value) => setSheet(() => schedule = value),
              ),
              const SizedBox(height: 20),
              FilledButton(
                key: const Key('when-save'),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      ),
    );
    if (save != true || !mounted) return;
    try {
      final saved = await edit.updateRoutine(_routine.id, schedule: schedule);
      if (mounted) setState(() => _routine = saved);
    } catch (error) {
      if (mounted) _say(error is ApiException ? error.message : 'Could not change when it runs.');
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete this routine?'),
            content: Text('Echo will stop: "${_routine.instruction}".'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await widget.api.deleteRoutine(_routine.id);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) _say('Could not delete the routine.');
    }
  }

  Future<void> _openRun(RoutineRun run, {bool ownRun = true}) {
    final open = widget.onOpenThread;
    return showRoutineRunSheet(
      context,
      run,
      onAskAbout: !ownRun || open == null ? null : () => _askAbout(run, open),
    );
  }

  /// The last result in full: its run, or what the routine kept from before runs.
  Future<void> _openLast() async {
    final latest = _runs.firstOrNull;
    await _openRun(
      latest ??
          RoutineRun(
            id: '',
            routineId: _routine.id,
            instruction: _routine.instruction,
            mode: _routine.mode,
            scheduleText: _routine.scheduleText,
            ranAt: _routine.lastRunAt ?? widget.clock(),
            status: _routine.lastStatus ?? 'reported',
            text: _routine.lastAnswer,
          ),
      ownRun: latest != null,
    );
  }

  Future<void> _askAbout(RoutineRun run, void Function(String) open) async {
    try {
      final thread = await widget.api.askAboutRoutineRun(run.id);
      if (!mounted) return;
      popToTabs(context);
      open(thread);
    } catch (_) {
      if (mounted) _say('Could not open it in Ask.');
    }
  }

  void _allResults() {
    final open = widget.onOpenResults;
    if (open == null) return;
    popToTabs(context);
    open(_routine.id);
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final routine = _routine;
    final now = widget.clock();
    final section = routineSection(routine);
    final last = routineLastText(routine);
    final status = !routine.active
        ? ('Paused', palette.text2)
        : (['On', if (routineNextText(routine, now) case final next?) next].join(' · '), palette.green);
    Widget block(Widget child, {EdgeInsets padding = const EdgeInsets.all(14)}) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Panel(padding: padding, child: child),
        );
    Widget row(String label, String value, {Key? key, VoidCallback? onTap, Color? color}) => InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                children: [
                  Expanded(child: Text(label, style: textTheme.bodyLarge)),
                  Flexible(
                    child: Text(
                      value,
                      textAlign: TextAlign.end,
                      style: textTheme.bodyMedium?.copyWith(color: color ?? palette.text2),
                    ),
                  ),
                  if (onTap != null) Icon(Icons.chevron_right_rounded, color: palette.text2),
                ],
              ),
            ),
          ),
        );
    final runStatus = {
      'reported': 'Reported',
      'nothing': 'Checked, nothing new',
      'failed': 'Could not run',
      'skipped': 'Missed, Echo was offline',
    };
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(),
      body: ListView(
        // Pushed over the tab bar: its height is in the bottom padding
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Row(
              children: [
                RoutineIcon(section, size: 48),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Its name, as the list shows it; the instruction under it, when it has one
                      Text(
                        routine.label,
                        key: Key(routine.title == null ? 'routine-instruction' : 'routine-title'),
                        style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, height: 1.2),
                      ),
                      if (routine.title != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          routine.instruction,
                          key: const Key('routine-instruction'),
                          style: textTheme.bodyMedium?.copyWith(color: palette.text2),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(status.$1, key: const Key('routine-status'),
                          style: textTheme.bodySmall?.copyWith(color: status.$2)),
                      if (routine.assistant != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Runs as ${routine.assistant!.label}',
                          key: const Key('routine-assistant'),
                          style: textTheme.bodySmall?.copyWith(color: palette.text2),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const BlockLabel('When'),
          block(
            row('Runs', routine.scheduleText,
                key: const Key('routine-when'), onTap: _edit == null ? null : () => unawaited(_changeWhen())),
            padding: EdgeInsets.zero,
          ),
          const BlockLabel('How it tells you'),
          block(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SegmentedButton<String>(
                key: const Key('routine-mode'),
                showSelectedIcon: false,
                segments: [
                  for (final (mode, short, _) in routineModes)
                    ButtonSegment(value: mode, label: Text(short)),
                ],
                selected: {routine.mode},
                onSelectionChanged: _edit == null ? null : (picked) => unawaited(_setMode(picked.first)),
              ),
              const SizedBox(height: 8),
              Text(
                routineModes.firstWhere((m) => m.$1 == routine.mode, orElse: () => routineModes.first).$3,
                style: textTheme.bodySmall?.copyWith(color: palette.text2),
              ),
            ],
          ), padding: const EdgeInsets.all(12)),
          if (last != null) ...[
            BlockLabel(routine.lastRunAt == null
                ? 'Last result'
                : 'Last result · ${dayLabel(routine.lastRunAt!, now)} ${formatTime(routine.lastRunAt!)}'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Panel(
                key: const Key('routine-last'),
                onTap: () => unawaited(_openLast()),
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        last,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          color: routine.lastStatus == 'failed' ? palette.red : palette.text,
                          height: 1.35,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded, color: palette.text2),
                  ],
                ),
              ),
            ),
          ],
          if (_runs.isNotEmpty || widget.onOpenResults != null) ...[
            const BlockLabel('History'),
            for (final (index, run) in _runs.indexed)
              PanelListRow(
                index: index,
                count: _runs.length + (widget.onOpenResults == null ? 0 : 1),
                child: row(
                  '${dayLabel(run.ranAt, now)} ${formatTime(run.ranAt)}',
                  runStatus[run.status] ?? run.status,
                  color: run.status == 'skipped' ? palette.amber : null,
                  onTap: () => unawaited(_openRun(run)),
                ),
              ),
            if (widget.onOpenResults != null)
              PanelListRow(
                index: _runs.length,
                count: _runs.length + 1,
                child: ListTile(
                  key: Key('routine-results-${routine.id}'),
                  title: Text('See all results', style: TextStyle(color: palette.accent)),
                  onTap: _allResults,
                ),
              ),
          ],
          const SizedBox(height: 24),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    key: const Key('routine-pause'),
                    onPressed: () => unawaited(_setActive(!routine.active)),
                    style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    child: Text(routine.active ? 'Pause' : 'Resume'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton(
                    key: const Key('routine-delete'),
                    onPressed: () => unawaited(_delete()),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: palette.red,
                    ),
                    child: const Text('Delete'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
