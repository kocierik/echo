import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/routine.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';
import '../../widgets/tip_card.dart';
import '../apps/apps_screen.dart';
import 'new_routine_screen.dart';
import 'routine_detail_screen.dart';

/// Profile → Routines: what Echo does on its own, grouped by when (mornings, after each
/// conversation, weekly, paused), one short row each. A row opens the routine in full;
/// New makes one in three choices; the catalog adds a ready-made one.
class RoutinesScreen extends StatefulWidget {
  const RoutinesScreen({
    this.api,
    this.clock = DateTime.now,
    this.onOpenResults,
    this.onOpenThread,
    this.preferences,
    super.key,
  });

  /// Injected API (not disposed by the screen); a private one is created when omitted.
  final RoutinesApi? api;
  final DateTime Function() clock;

  /// Ask → Routines on one routine (its id); this screen closes first.
  final void Function(String routineId)? onOpenResults;

  /// Ask on the thread with Echo (its session id), after "Ask about this".
  final void Function(String sessionId)? onOpenThread;

  /// Where the explanation remembers it was closed; the app's preferences otherwise.
  final Future<SharedPreferences> Function()? preferences;

  @override
  State<RoutinesScreen> createState() => _RoutinesScreenState();
}

const _explainedKey = 'routines_three_things';

class _RoutinesScreenState extends State<RoutinesScreen> {
  ApiService? _own;
  late final RoutinesApi _api = widget.api ?? (_own = ApiService());
  List<Routine> _routines = const [];
  bool _loading = true;
  String? _error;
  bool _explained = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    unawaited(_readExplained());
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  Future<SharedPreferences> _prefs() => (widget.preferences ?? SharedPreferences.getInstance)();

  Future<void> _readExplained() async {
    try {
      final seen = (await _prefs()).getBool(TipCard.seenKey(_explainedKey)) ?? false;
      if (mounted) setState(() => _explained = seen);
    } catch (_) {}
  }

  Future<void> _closeExplanation() async {
    setState(() => _explained = true);
    try {
      await (await _prefs()).setBool(TipCard.seenKey(_explainedKey), true);
    } catch (_) {}
  }

  Future<void> _load() async {
    setState(() {
      _loading = _routines.isEmpty;
      _error = null;
    });
    try {
      final routines = await _api.listRoutines();
      if (!mounted) return;
      setState(() {
        _routines = routines;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is ApiException ? error.message : 'Could not load your routines.';
      });
    }
  }

  Future<void> _open(Routine routine) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => RoutineDetailScreen(
        routine: routine,
        api: _api,
        clock: widget.clock,
        onOpenResults: widget.onOpenResults,
        onOpenThread: widget.onOpenThread,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _new() async {
    final made = await Navigator.of(context).push<Routine>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => NewRoutineScreen(api: _api as RoutineEditApi),
    ));
    if (!mounted) return;
    await _load();
    if (made != null && mounted) {
      final fresh = _routines.where((r) => r.id == made.id).firstOrNull ?? made;
      await _open(fresh);
    }
  }

  Future<void> _browse(AppsApi apps) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AppsScreen(apps: apps, routines: _api, onOpenResults: widget.onOpenResults),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: const Text('Routines'),
        actions: [
          if (_api is RoutineEditApi)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: FilledButton.icon(
                key: const Key('routines-new'),
                onPressed: () => unawaited(_new()),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('New'),
              ),
            ),
        ],
      ),
      body: _body(palette),
    );
  }

  Widget _body(EchoPalette palette) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, style: TextStyle(color: palette.text2)),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }
    final textTheme = Theme.of(context).textTheme;
    final now = widget.clock();
    final groups = <RoutineSection, List<Routine>>{};
    for (final routine in _routines) {
      (groups[routineSection(routine)] ??= []).add(routine);
    }
    final api = _api;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        // Pushed over the tab bar: its height is in the bottom padding
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
        children: [
          if (!_explained || _routines.isEmpty) _Explanation(onClose: _routines.isEmpty ? null : _closeExplanation),
          for (final section in RoutineSection.values)
            if (groups[section] case final routines?) ...[
              BlockLabel(section.label),
              for (final (index, routine) in routines.indexed)
                PanelListRow(
                  index: index,
                  count: routines.length,
                  child: _RoutineRow(
                    routine: routine,
                    section: section,
                    now: now,
                    onTap: () => unawaited(_open(routine)),
                  ),
                ),
            ],
          if (api is AppsApi) ...[
            const SizedBox(height: 20),
            PanelListRow(
              index: 0,
              count: 1,
              child: ListTile(
                key: const Key('routines-browse-catalog'),
                leading: Icon(Icons.grid_view_rounded, color: palette.accent),
                title: Text('Browse apps', style: TextStyle(color: palette.accent)),
                onTap: () => unawaited(_browse(api as AppsApi)),
              ),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 12, 32, 0),
            child: Text(
              "Or just say it: 'Hey Echo, every morning at 7 tell me the weather in Milan.' "
              'Results arrive as a notification while Echo is running on this phone, '
              'otherwise when you next open it.',
              style: textTheme.bodySmall?.copyWith(color: palette.text2, height: 1.35),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a routine is, in three parts; closed for good once read (always shown with none).
final class _Explanation extends StatelessWidget {
  const _Explanation({required this.onClose});

  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    Widget part(String title, String text) => Expanded(
          child: Text.rich(
            TextSpan(children: [
              TextSpan(text: '$title\n', style: TextStyle(color: palette.onAccentSoft, fontWeight: FontWeight.w700)),
              TextSpan(text: text),
            ]),
            style: textTheme.bodySmall?.copyWith(color: palette.text, height: 1.3),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Panel(
        key: const Key('routines-explanation'),
        color: palette.accentSoft,
        padding: const EdgeInsets.fromLTRB(14, 6, 6, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('A routine is three things', style: textTheme.titleSmall)),
                if (onClose != null)
                  IconButton(
                    key: const Key('routines-explanation-close'),
                    tooltip: 'Close',
                    onPressed: onClose,
                    icon: Icon(Icons.close_rounded, size: 20, color: palette.text2),
                  )
                else
                  const SizedBox(height: 40),
              ],
            ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                part('1 What', 'Echo looks something up or sums up your day'),
                const SizedBox(width: 10),
                part('2 When', 'At a time, or after you talk'),
                const SizedBox(width: 10),
                part('3 How', 'Always, or only when it matters'),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One routine in a line or two: what, when, and the last result.
final class _RoutineRow extends StatelessWidget {
  const _RoutineRow({
    required this.routine,
    required this.section,
    required this.now,
    required this.onTap,
  });

  final Routine routine;
  final RoutineSection section;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final when = [
      routine.scheduleText,
      if (routineNextText(routine, now) case final next?) next,
    ].join(' · ');
    final last = routineLastText(routine);
    return InkWell(
      key: Key('routine-${routine.id}'),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 60),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
          child: Row(
            children: [
              RoutineIcon(section),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      routine.instruction,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      when,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(color: palette.text2),
                    ),
                    if (last != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        last,
                        key: Key('routine-last-${routine.id}'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          color: switch (routine.lastStatus) {
                            'reported' => palette.text,
                            'failed' => palette.red,
                            _ => palette.text2,
                          },
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: palette.text2),
            ],
          ),
        ),
      ),
    );
  }
}
