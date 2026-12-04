import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/routine.dart';
import '../models/routine_run.dart';
import '../services/api/routines_api.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import '../widgets/routine_run_sheet.dart';
import '../widgets/sections.dart';

/// Ask → Routines: what the routines found, by day, newest first, each in full with its
/// sources and "Ask about this"; quiet and missed runs as one muted line. Chips filter on
/// one routine; earlier results load at the end.
final class RoutineRunsView extends StatefulWidget {
  const RoutineRunsView({
    required this.api,
    required this.onFilter,
    required this.onAskAbout,
    this.routineId,
    this.changes,
    this.openLink,
    this.onBrowseCatalog,
    super.key,
  });

  final RoutinesApi api;

  /// Opens the Apps store ("+ Add"); no button without it.
  final VoidCallback? onBrowseCatalog;

  /// The routine shown; null: all of them.
  final String? routineId;
  final ValueChanged<String?> onFilter;
  final Future<void> Function(RoutineRun run) onAskAbout;

  /// Counts up when new runs arrive: the list reloads.
  final ValueListenable<int>? changes;

  /// Opens a link in a result; the browser by default.
  final Future<void> Function(Uri)? openLink;

  @override
  State<RoutineRunsView> createState() => _RoutineRunsViewState();
}

final class _RoutineRunsViewState extends State<RoutineRunsView> {
  List<Routine> _routines = const [];
  List<RoutineRun> _runs = const [];
  DateTime? _nextBefore;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_reload);
    unawaited(_load(first: true));
    unawaited(_loadRoutines());
  }

  @override
  void didUpdateWidget(covariant RoutineRunsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.changes != widget.changes) {
      oldWidget.changes?.removeListener(_reload);
      widget.changes?.addListener(_reload);
    }
    if (oldWidget.routineId != widget.routineId) unawaited(_load());
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_reload);
    _generation++;
    super.dispose();
  }

  void _reload() {
    unawaited(_load());
    unawaited(_loadRoutines());
  }

  Future<void> _loadRoutines() async {
    try {
      final routines = await widget.api.listRoutines();
      if (mounted) setState(() => _routines = routines);
    } catch (_) {}
  }

  Future<void> _load({bool first = false}) async {
    final generation = ++_generation;
    if (!first) {
      setState(() {
        _loading = _runs.isEmpty;
        _error = null;
      });
    }
    try {
      final page = await widget.api.listRoutineRuns(routineId: widget.routineId);
      if (!mounted || generation != _generation) return;
      setState(() {
        _runs = page.items;
        _nextBefore = page.nextBefore;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the results.';
      });
    }
  }

  Future<void> _loadMore() async {
    final before = _nextBefore;
    if (before == null || _loadingMore) return;
    final generation = _generation;
    setState(() => _loadingMore = true);
    try {
      final page = await widget.api.listRoutineRuns(routineId: widget.routineId, before: before);
      if (!mounted || generation != _generation) return;
      setState(() {
        _runs = [..._runs, ...page.items];
        _nextBefore = page.nextBefore;
      });
    } catch (_) {
      // The button stays: another tap tries again
    } finally {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// A routine in a few words: its app, or what it does.
  String _label(String id) {
    final routine = _routines.where((r) => r.id == id).firstOrNull;
    if (routine == null) return 'one routine';
    return routine.assistant?.label ?? routine.instruction;
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final rows = <Widget>[];
    DateTime? day;
    for (final run in _runs) {
      final runDay = dayOf(run.ranAt);
      if (runDay != day) {
        day = runDay;
        rows.add(_DayLabel(dayLabel(run.ranAt, now)));
      }
      rows.add(_RunEntry(
        run: run,
        onOpen: () => unawaited(showRoutineRunSheet(
          context,
          run,
          onAskAbout: () => widget.onAskAbout(run),
          openLink: widget.openLink,
        )),
      ));
    }
    return ListView(
      key: const Key('routine-runs'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        // A filter set from elsewhere can always be cleared, even on a routine now gone
        // Filtered from a routine's page: one chip says on what, and clears it
        if (widget.routineId case final id?)
          _Filter(
            label: _label(id),
            onClear: () => widget.onFilter(null),
          ),
        if (_loading)
          const SectionLoading(label: 'Loading results')
        else if (_error != null)
          SectionError(
            message: _error!,
            retryKey: const Key('routines-retry'),
            onRetry: () => unawaited(_load()),
          )
        else if (_runs.isEmpty) ...[
          const SectionEmpty(message: 'What your apps find shows up here.'),
          if (widget.onBrowseCatalog case final browse?)
            Center(
              child: FilledButton.tonal(
                key: const Key('routines-browse'),
                onPressed: browse,
                child: const Text('Browse apps'),
              ),
            ),
        ]
        else ...[
          ...rows,
          if (_nextBefore != null)
            Center(
              child: TextButton(
                key: const Key('routines-more'),
                onPressed: _loadingMore ? null : () => unawaited(_loadMore()),
                child: const Text('Show earlier'),
              ),
            ),
        ],
      ],
    );
  }
}

final class _Filter extends StatelessWidget {
  const _Filter({required this.label, required this.onClear});

  final String label;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: InputChip(
          key: const Key('routines-filter'),
          label: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 240),
            child: Text('Only $label', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          onDeleted: onClear,
          deleteButtonTooltipMessage: 'Show all',
          onPressed: onClear,
        ),
      ),
    );
  }
}

final class _DayLabel extends StatelessWidget {
  const _DayLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: EchoPalette.of(context).text2,
            ),
      ),
    );
  }
}

/// A result as a card: the app it is from, when, and its first point; a tap opens it all.
final class _RunEntry extends StatelessWidget {
  const _RunEntry({required this.run, required this.onOpen});

  final RoutineRun run;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final muted = textTheme.bodySmall?.copyWith(color: palette.text2);
    final time = formatTime(run.ranAt);
    if (run.status == 'nothing') {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Text('$time · ${run.title}: nothing new', style: muted),
      );
    }
    if (run.status == 'skipped') {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Text('${routineMissedLine(run)} (${run.title})', style: muted),
      );
    }
    final failed = run.status == 'failed';
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: Key('routine-entry-${run.id}'),
          onTap: onOpen,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RunAppIcon(run, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(run.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.titleSmall),
                          ),
                          const SizedBox(width: 8),
                          Text(time, style: muted),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        failed ? run.text ?? 'Could not run' : run.preview,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(color: failed ? palette.red : null),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
