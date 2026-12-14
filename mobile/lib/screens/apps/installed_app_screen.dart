import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/assistant.dart';
import '../../models/echo_app.dart';
import '../../models/routine.dart';
import '../../models/routine_run.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/apps_api.dart';
import '../../services/api/assistants_api.dart';
import '../../services/api/memory_items_api.dart';
import '../../services/api/routines_api.dart';
import '../../theme/app_theme.dart';
import '../../utils/formatting.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';
import '../../widgets/routine_run_sheet.dart';
import '../navigation.dart';
import '../settings/assistant_editor_screen.dart';
import '../settings/routine_detail_screen.dart';
import 'app_tile.dart';
import 'make_app_screen.dart';

/// One of the user's apps: its chat, each part on or off (a tap opens the routine in
/// full), what it found recently, its chat's notes and documents; Edit and Remove.
class InstalledAppScreen extends StatefulWidget {
  const InstalledAppScreen({
    required this.app,
    required this.apps,
    required this.routines,
    this.onOpenChat,
    this.onChanged,
    this.onOpenResults,
    this.clock = DateTime.now,
    super.key,
  });

  final EchoApp app;
  final AppsApi apps;
  final RoutinesApi routines;
  final void Function(ChatAssistant assistant)? onOpenChat;
  final VoidCallback? onChanged;
  final void Function(String routineId)? onOpenResults;
  final DateTime Function() clock;

  @override
  State<InstalledAppScreen> createState() => _InstalledAppScreenState();
}

class _InstalledAppScreenState extends State<InstalledAppScreen> {
  late EchoApp _app = widget.app;
  List<RoutineRun> _found = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_loadFound());
  }

  Future<void> _reload() async {
    try {
      final fresh = (await widget.apps.listApps()).where((a) => a.id == _app.id).firstOrNull;
      if (fresh != null && mounted) setState(() => _app = fresh);
    } catch (_) {}
    await _loadFound();
  }

  /// The latest results of its routines, newest first.
  Future<void> _loadFound() async {
    try {
      final pages = await Future.wait([
        for (final routine in _app.routines) widget.routines.listRoutineRuns(routineId: routine.id, limit: 3),
      ]);
      final runs = [for (final page in pages) ...page.items.where((r) => r.status == 'reported')]
        ..sort((a, b) => b.ranAt.compareTo(a.ranAt));
      if (mounted) setState(() => _found = runs.take(5).toList());
    } catch (_) {}
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _setActive(Routine routine, bool active) async {
    try {
      await widget.routines.setRoutineActive(routine.id, active);
      await _reload();
    } catch (_) {
      if (mounted) _say(active ? 'Could not turn it on.' : 'Could not turn it off.');
    }
  }

  void _chat() {
    final open = widget.onOpenChat;
    if (open == null) return;
    popToTabs(context);
    open(_app.assistant);
  }

  Future<void> _edit() async {
    final saved = await Navigator.of(context).push<EchoApp>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => MakeAppScreen(apps: widget.apps, app: _app),
    ));
    if (saved == null || !mounted) return;
    setState(() => _app = saved);
    widget.onChanged?.call();
  }

  Future<void> _remove() async {
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Remove ${_app.name}?'),
            content: const Text('Its routines stop. Its chats stay, with plain Echo.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove')),
            ],
          ),
        ) ??
        false;
    if (!confirmed || !mounted) return;
    try {
      await widget.apps.removeApp(_app.id);
      widget.onChanged?.call();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) _say(error is ApiException ? error.message : 'Could not remove the app.');
    }
  }

  /// Its chat's notes and documents, in the assistant editor (the API has both).
  Future<void> _openNotes() async {
    final api = widget.apps as AssistantsApi;
    try {
      final assistant = (await api.listAssistants()).where((a) => a.id == _app.id).firstOrNull;
      if (assistant == null || !mounted) return;
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => AssistantEditorScreen(api: api, documents: widget.apps as DocumentsApi, assistant: assistant),
      ));
      if (saved != true || !mounted) return;
      widget.onChanged?.call();
      await _reload();
    } catch (_) {
      if (mounted) _say('Could not open its notes.');
    }
  }

  Future<void> _openRoutine(Routine routine) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => RoutineDetailScreen(
        routine: routine,
        api: widget.routines,
        clock: widget.clock,
        onOpenResults: widget.onOpenResults,
      ),
    ));
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final app = _app;
    final now = widget.clock();
    final running = app.routines.where((r) => r.active).length;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        actions: [
          TextButton(key: const Key('app-edit'), onPressed: () => unawaited(_edit()), child: const Text('Edit')),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          // Pushed over the tab bar: its height is in the bottom padding
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Row(
                children: [
                  AppIcon(emoji: app.emoji, size: 56),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(app.name,
                            key: const Key('app-name'),
                            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(
                          app.routines.isEmpty
                              ? 'Chat only'
                              : running == 0
                                  ? 'Off'
                                  : 'On · $running of ${app.routines.length} running',
                          style: textTheme.bodySmall?.copyWith(
                            color: running == 0 ? palette.text2 : palette.green,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (app.summary.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(app.summary, style: textTheme.bodyMedium),
              ),
            if (widget.onOpenChat != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                child: FilledButton.tonalIcon(
                  key: const Key('app-chat'),
                  onPressed: _chat,
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                  icon: const Icon(Icons.chat_bubble_outline_rounded, size: 18),
                  label: Text('Ask ${app.name}'),
                ),
              ),
            if (app.routines.isNotEmpty) ...[
              const BlockLabel('What it does'),
              for (final (index, routine) in app.routines.indexed)
                PanelListRow(
                  index: index,
                  count: app.routines.length,
                  child: InkWell(
                    key: Key('app-part-${routine.id}'),
                    onTap: () => unawaited(_openRoutine(routine)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(routine.scheduleText, style: textTheme.bodyLarge),
                                const SizedBox(height: 2),
                                Text(
                                  routine.instruction,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: textTheme.bodySmall?.copyWith(color: palette.text2),
                                ),
                              ],
                            ),
                          ),
                          // Named for VoiceOver: which part this switch turns on
                          Semantics(
                            label: routine.label,
                            child: Switch.adaptive(
                              key: Key('app-part-switch-${routine.id}'),
                              value: routine.active,
                              onChanged: (on) => unawaited(_setActive(routine, on)),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
            if (_found.isNotEmpty) ...[
              const BlockLabel('Found recently'),
              for (final (index, run) in _found.indexed)
                PanelListRow(
                  index: index,
                  count: _found.length,
                  child: ListTile(
                    title: Text(run.text ?? '', maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text('${dayLabel(run.ranAt, now)} ${formatTime(run.ranAt)}'),
                    onTap: () => unawaited(showRoutineRunSheet(context, run, onAskAbout: null)),
                  ),
                ),
            ],
            if (widget.apps is AssistantsApi && widget.apps is DocumentsApi) ...[
              const BlockLabel('In chat'),
              PanelListRow(
                index: 0,
                count: 1,
                child: ListTile(
                  key: const Key('app-notes'),
                  leading: Icon(Icons.description_outlined, color: palette.accent),
                  title: const Text('Notes & documents'),
                  subtitle: const Text('What it knows when you ask it'),
                  trailing: Icon(Icons.chevron_right_rounded, color: palette.text2),
                  onTap: () => unawaited(_openNotes()),
                ),
              ),
            ],
            const SizedBox(height: 28),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: OutlinedButton(
                key: const Key('app-remove'),
                onPressed: () => unawaited(_remove()),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: palette.red,
                ),
                child: const Text('Remove app'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
