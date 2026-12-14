import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/assistant.dart';
import '../../models/echo_app.dart';
import '../../models/routine.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/api_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';
import '../settings/new_routine_screen.dart';
import '../settings/routine_detail_screen.dart';
import 'app_tile.dart';
import 'apps_screen.dart';
import 'installed_app_screen.dart';
import 'make_app_screen.dart';

/// What an app is doing, in a few words: "On · new today", "On · next tomorrow 07:00",
/// "On · after each conversation", "Off", "Chat only".
String appStatus(EchoApp app, DateTime now) {
  if (app.routines.isEmpty) return 'Chat only';
  final on = [for (final r in app.routines) if (r.active) r];
  if (on.isEmpty) return 'Off';
  bool today(DateTime? t) =>
      t != null && t.year == now.year && t.month == now.month && t.day == now.day;
  if (on.any((r) => r.lastStatus == 'reported' && today(r.lastRunAt))) return 'On · new today';
  final timed = [for (final r in on) if (!r.afterConversation) r]
    ..sort((a, b) => a.nextRunAt.compareTo(b.nextRunAt));
  if (timed.isEmpty) return 'On · after each conversation';
  return 'On · ${routineNextText(timed.first, now)}';
}

/// Library → Apps: the user's apps, then the routines made by voice ("every morning at 7,
/// the weather"), each on or off. Get more apps opens the store; + makes an app.
class YourAppsScreen extends StatefulWidget {
  const YourAppsScreen({
    this.apps,
    this.routines,
    this.onOpenChat,
    this.onChanged,
    this.onOpenResults,
    this.onOpenThread,
    this.clock = DateTime.now,
    super.key,
  });

  /// Injected in tests; the app's API otherwise.
  final AppsApi? apps;
  final RoutinesApi? routines;
  final void Function(ChatAssistant assistant)? onOpenChat;

  /// An app or a routine changed (Ask's assistant list reloads).
  final VoidCallback? onChanged;

  /// Ask → From your apps on one routine.
  final void Function(String routineId)? onOpenResults;
  final void Function(String sessionId)? onOpenThread;
  final DateTime Function() clock;

  @override
  State<YourAppsScreen> createState() => _YourAppsScreenState();
}

class _YourAppsScreenState extends State<YourAppsScreen> {
  ApiService? _own;
  late final AppsApi _apps = widget.apps ?? (_own ??= ApiService());
  late final RoutinesApi _routines = widget.routines ?? (_own ??= ApiService());
  List<EchoApp>? _mine;
  List<Routine> _byVoice = const [];
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final apps = await _apps.listApps();
      final routines = await _routines.listRoutines();
      if (!mounted) return;
      setState(() {
        _mine = apps;
        _byVoice = [for (final routine in routines) if (routine.assistant == null) routine];
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = userMessage(error, 'Could not load your apps.'));
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _push(Widget page, {bool dialog = false}) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(fullscreenDialog: dialog, builder: (_) => page));
    if (mounted) await _load();
  }

  Future<void> _openApp(EchoApp app) => _push(InstalledAppScreen(
        app: app,
        apps: _apps,
        routines: _routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
        clock: widget.clock,
      ));

  Future<void> _store() => _push(AppsScreen(
        apps: _apps,
        routines: _routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
      ));

  Future<void> _make() async {
    final made = await Navigator.of(context).push<EchoApp>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => MakeAppScreen(apps: _apps),
    ));
    if (made == null || !mounted) return;
    widget.onChanged?.call();
    await _load();
    if (mounted) await _openApp(made);
  }

  Future<void> _newRoutine() async {
    final api = _routines;
    if (api is! RoutineEditApi) return;
    await _push(NewRoutineScreen(api: api as RoutineEditApi), dialog: true);
  }

  Future<void> _setActive(Routine routine, bool on) async {
    try {
      await _routines.setRoutineActive(routine.id, on);
      await _load();
    } catch (_) {
      if (mounted) _say(on ? 'Could not turn it on.' : 'Could not turn it off.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final mine = _mine;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: const Text('Your apps'),
        actions: [
          IconButton(
            key: const Key('your-apps-make'),
            tooltip: 'Make an app',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => unawaited(_make()),
          ),
        ],
      ),
      body: mine == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, style: TextStyle(color: palette.text2)),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _load, child: const Text('Retry')),
                    ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                // Pushed over the tab bar: its height is in the bottom padding
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Material(
                      color: palette.accentSoft,
                      borderRadius: BorderRadius.circular(14),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        key: const Key('your-apps-store'),
                        leading: Icon(Icons.storefront_outlined, color: palette.onAccentSoft),
                        title: Text('Get more apps',
                            style: TextStyle(color: palette.onAccentSoft, fontWeight: FontWeight.w600)),
                        subtitle: Text('Meeting notes, a coach, your morning…',
                            style: TextStyle(color: palette.onAccentSoft)),
                        onTap: () => unawaited(_store()),
                      ),
                    ),
                  ),
                  // Each block says what its kind is: the difference was never written anywhere
                  const BlockLabel('Apps · you chat with them, and they work on their own'),
                  if (mine.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text('None yet: get one, or make your own with +.',
                          style: textTheme.bodyMedium?.copyWith(color: palette.text2)),
                    )
                  else
                    for (final (index, app) in mine.indexed)
                      PanelListRow(
                        index: index,
                        count: mine.length,
                        child: ListTile(
                          key: Key('your-app-${app.id}'),
                          leading: AppIcon(emoji: app.emoji, size: 40),
                          title: Text(app.name),
                          subtitle: Text(
                            appStatus(app, widget.clock()),
                            style: TextStyle(
                              color: app.routines.any((r) => r.active) ? palette.green : palette.text2,
                            ),
                          ),
                          trailing: Icon(Icons.chevron_right_rounded, color: palette.text2),
                          onTap: () => unawaited(_openApp(app)),
                        ),
                      ),
                  // Not only by voice: the New routine form and Ask make them too
                  const BlockLabel('Routines · one thing Echo does when you choose'),
                  for (final (index, routine) in _byVoice.indexed)
                    PanelListRow(
                      index: index,
                      count: _byVoice.length + 1,
                      child: InkWell(
                        key: Key('voice-routine-${routine.id}'),
                        onTap: () => unawaited(_push(RoutineDetailScreen(
                          routine: routine,
                          api: _routines,
                          clock: widget.clock,
                          onOpenResults: widget.onOpenResults,
                          onOpenThread: widget.onOpenThread,
                        ))),
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(routine.label,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: textTheme.bodyLarge),
                                    const SizedBox(height: 2),
                                    Text(routine.scheduleText,
                                        style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                                  ],
                                ),
                              ),
                              // Named for VoiceOver: "Weather in Milan, switch, on"
                              Semantics(
                                label: routine.label,
                                child: Switch.adaptive(
                                  key: Key('voice-routine-switch-${routine.id}'),
                                  value: routine.active,
                                  onChanged: (on) => unawaited(_setActive(routine, on)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  PanelListRow(
                    index: _byVoice.length,
                    count: _byVoice.length + 1,
                    child: ListTile(
                      key: const Key('voice-routine-new'),
                      leading: Icon(Icons.add_rounded, color: palette.accent),
                      title: Text('New routine', style: TextStyle(color: palette.accent)),
                      onTap: _routines is RoutineEditApi ? () => unawaited(_newRoutine()) : null,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(32, 10, 32, 0),
                    child: Text(
                      'Or just say it: "Hey Echo, every morning at 7 tell me the weather." '
                      'It shows up here.',
                      style: textTheme.bodySmall?.copyWith(color: palette.text2, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
