import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../models/action_models.dart';
import '../models/assistant.dart';
import '../models/device_status.dart';
import '../models/memory.dart';
import '../models/plan.dart';
import '../models/routine_run.dart';
import '../models/task_item.dart';
import '../models/today_insights.dart';
import '../models/today_layout.dart';
import '../services/api/api_exception.dart';
import '../services/api/api_service.dart';
import '../services/app/app_runtime.dart';
import '../services/app/today_layout_store.dart';
import '../services/device/firmware_update.dart';
import '../services/phone/phone_actions.dart';
import '../widgets/coming_up_today.dart';
import '../widgets/echo_tile.dart';
import '../widgets/echo_large_title.dart';
import '../widgets/routine_run_sheet.dart';
import '../widgets/tip_card.dart';
import '../widgets/today_sections.dart';
import '../widgets/panel.dart';
import '../widgets/today_start_panel.dart';
import '../widgets/your_day_panel.dart';
import '../widgets/today_top_card.dart';
import '../utils/formatting.dart';
import '../services/memory/memories_controller.dart';
import 'apps/apps_for_you.dart';
import 'apps/apps_screen.dart';
import 'conversation_detail_screen.dart';
import 'day_screen.dart';
import 'edit_today_screen.dart';
import 'navigation.dart';
import 'settings/plan_screen.dart';
import 'settings/voice_settings_screen.dart';
import 'task_editing.dart';

/// Today: the day and a greeting, the search over the whole memory, one card for the
/// moment (something to confirm, an event within the hour, the conversation going on,
/// or the day so far), what today's routines found, what to do, a quiet line near and past the speech budget and the day.
/// Who came up, what was saved and the days before live in Library. Empty sections are left out. The wearable shows up only when something is wrong with it.
final class HomeScreen extends StatefulWidget {
  const HomeScreen({
    required this.deviceStatus,
    required this.onOpenTasks,
    this.onReconnect,
    this.onPair,
    this.onAsk,
    this.api,
    this.phoneActions,
    this.segmentUploadedStream,
    this.openConversation,
    this.onOpenChat,
    this.firmwareUpdate,
    this.onOpenDevice,
    this.headerAction,
    this.accountAction,
    this.workingPollInterval = const Duration(seconds: 5),
    this.clock = DateTime.now,
    this.phoneEvents,
    this.memories,
    this.routineRunsChanged,
    this.onOpenThread,
    this.onOpenAssistant,
    this.onAppsChanged,
    this.onOpenAppResults,
    this.layoutStore,
    super.key,
  });

  final DeviceStatus deviceStatus;
  final Future<void> Function()? onReconnect;

  /// Opens pairing when no Echo is paired.
  final VoidCallback? onPair;
  final VoidCallback onOpenTasks;
  final AskCallback? onAsk;
  final TodayApi? api;

  /// Reminders and Calendar on this iPhone; the app's, unless injected.
  final PhoneActionsService? phoneActions;
  final Stream<Object?>? segmentUploadedStream;
  final ConversationOpener? openConversation;

  /// Opens the chat an answer goes to (null: the Voice requests chat).
  final void Function(String? sessionId)? onOpenChat;

  /// A newer wearable firmware is announced once per version, with the way to the Echo
  /// screen, where it is installed.
  final FirmwareUpdateController? firmwareUpdate;
  final VoidCallback? onOpenDevice;

  /// The device pill, in the top right.
  final Widget? headerAction;

  /// The user's circle, beside the pill.
  final Widget? accountAction;

  /// How often "Echo is working on it" is checked while something is working.
  final Duration workingPollInterval;
  final DateTime Function() clock;

  /// The phone calendar's events of the next hour (the app's, unless injected); none
  /// without a calendar, and then no "coming up" card.
  final Future<List<Map<String, Object?>>> Function()? phoneEvents;

  /// The memory (every conversation by day); its own unless injected.
  final MemoriesController? memories;

  /// Counts up when new routine runs arrive: "From your apps" reloads.
  final ValueListenable<int>? routineRunsChanged;

  /// Opens Ask on the thread with Echo (its session id), where "Ask about this" just put
  /// a run.
  final void Function(String sessionId)? onOpenThread;

  /// Where the user's order and hidden sections are kept; the phone's preferences.
  /// Ask on an app's chat, from the Apps store.
  final void Function(ChatAssistant assistant)? onOpenAssistant;

  /// An app was got, made, changed or removed in the store.
  final VoidCallback? onAppsChanged;

  /// Ask → From your apps: every result, as short cards.
  final VoidCallback? onOpenAppResults;

  final TodayLayoutStore? layoutStore;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

final class _HomeScreenState extends State<HomeScreen> with TaskEditing {
  late final TodayApi _api;
  ApiService? _ownedApi;
  StreamSubscription<Object?>? _uploadSubscription;

  // Reconnecting the wearable
  bool _deviceBusy = false;
  String? _deviceError;

  // Sections: each loads on its own, so one failure never blanks the screen.
  // Today's conversations come from the memory; the phone's copy of today's shows until it has answered
  late final MemoriesController _memories;
  late final bool _ownsMemories;
  List<ConversationCard> _cachedToday = const [];
  String? _openId;

  List<TaskItem> _openTasks = const [];
  bool _tasksLoading = true;
  String? _tasksError;
  int _tasksGeneration = 0;

  /// The server recognises voices but has not got the user's own yet.
  bool _ownVoiceMissing = false;

  List<WorkingItem> _working = const [];
  Timer? _workingTimer;

  List<PendingAction> _pending = const [];
  final Set<String> _pendingBusy = {};

  /// The actions and the busy ones, for the "+N more" page while it is open.
  final _pendingView = ValueNotifier<(List<PendingAction>, Set<String>)>((const [], const {}));

  /// The event within the hour and what was said last time, for the agenda.
  ComingUp? _comingUp;

  /// Today's appointments still to come, from the phone's calendar.
  List<TodayEvent> _events = const [];

  /// The user's order and hidden sections (Edit Today).
  late final TodayLayoutStore _layoutStore = widget.layoutStore ?? TodayLayoutStore();
  TodayLayout _layout = TodayLayout.defaults;

  /// Read once at start; no section shows before it, so a hidden one never flashes.
  late final Future<void> _layoutRead;
  bool _layoutReady = false;

  late final AppLifecycleListener _lifecycle;

  /// A rebuild a minute: the live conversation's time, an appointment that ends.
  Timer? _minuteTimer;

  /// The last lines heard in the conversation going on, (who, what), oldest first.
  List<(String, String)> _liveLines = const [];

  /// While a conversation goes on: its last lines again every few seconds.
  Timer? _liveTimer;
  static const _livePoll = Duration(seconds: 5);
  static const _liveLineCount = 3;

  /// The plan, for the line near and past the speech budget.
  PlanInfo? _plan;

  /// Today's routine runs, for "From your apps".
  List<RoutineRun> _runs = const [];

  @override
  MemoryApi get taskApi => _api;

  @override
  void initState() {
    super.initState();
    _api = widget.api ?? (_ownedApi = ApiService());
    _ownsMemories = widget.memories == null;
    _memories = widget.memories ?? MemoriesController(api: _api);
    _memories.addListener(_onMemories);
    unawaited(_memories.initialize());
    _subscribeToUploads();
    widget.routineRunsChanged?.addListener(_onRoutineRuns);
    // Back in the app (often the next morning): what depends on the time of day
    _lifecycle = AppLifecycleListener(onResume: () {
      unawaited(_loadAgenda());
      unawaited(_loadRuns());
    });
    _layoutRead = _loadLayout();
    _minuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_prefillFromPhone());
    unawaited(_refreshAll());
  }

  /// The phone's copy of the last answers, shown at once while the server answers;
  /// whatever arrives from the server replaces it.
  Future<void> _prefillFromPhone() async {
    final api = _api;
    if (api is! ApiService) return;
    final cached = api.cacheView();
    try {
      final all = await cached.listConversations(limit: 30);
      // Still loading: the server has not answered yet
      if (mounted && _memories.state.loading) {
        setState(() => _cachedToday = todayConversations(all, widget.clock()));
      }
    } catch (_) {}
    try {
      final open = await cached.listTasks(done: false);
      if (mounted && _tasksLoading) {
        setState(() {
          _openTasks = open;
          _tasksLoading = false;
        });
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.segmentUploadedStream != widget.segmentUploadedStream) {
      unawaited(_uploadSubscription?.cancel());
      _subscribeToUploads();
    }
    if (oldWidget.routineRunsChanged != widget.routineRunsChanged) {
      oldWidget.routineRunsChanged?.removeListener(_onRoutineRuns);
      widget.routineRunsChanged?.addListener(_onRoutineRuns);
    }
    if (oldWidget.deviceStatus.connectionState != widget.deviceStatus.connectionState &&
        _deviceError != null) {
      setState(() => _deviceError = null);
    }
  }

  @override
  void dispose() {
    widget.routineRunsChanged?.removeListener(_onRoutineRuns);
    _lifecycle.dispose();
    _minuteTimer?.cancel();
    _pendingView.dispose();
    _memories.removeListener(_onMemories);
    if (_ownsMemories) _memories.dispose();
    _tasksGeneration++;
    _workingTimer?.cancel();
    _liveTimer?.cancel();
    unawaited(_uploadSubscription?.cancel());
    _ownedApi?.dispose();
    super.dispose();
  }

  void _subscribeToUploads() {
    // New speech changes today's conversations and, after analysis, the tasks
    _uploadSubscription = widget.segmentUploadedStream?.listen((_) {
      unawaited(_memories.refresh());
      unawaited(_loadTasks());
      // A segment may hold "Echo, …": show it as soon as it is being answered
      unawaited(_loadWorking());
    });
  }

  /// Today's conversations: the memory's, or the phone's copy while it loads.
  List<ConversationCard> get _today {
    final state = _memories.state;
    if (state.loading && _cachedToday.isNotEmpty) return _cachedToday;
    return todayConversations(state.conversations, widget.clock());
  }

  void _onMemories() {
    if (!mounted) return;
    setState(() {});
    final open = _today.where((c) => c.isOpen).firstOrNull?.id;
    if (open != _openId) {
      _openId = open;
      unawaited(_loadLastLine(_today));
      _liveTimer?.cancel();
      _liveTimer = open == null
          ? null
          : Timer.periodic(_livePoll, (_) => unawaited(_loadLastLine(_today)));
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _memories.refresh(),
      _loadTasks(),
      _loadPending(),
      _loadWorking(),
      _loadOwnVoice(),
      _loadAgenda(),
      _loadPlan(),
      _loadRuns(),
    ]);
  }

  void _onRoutineRuns() => unawaited(_loadRuns());

  Future<void> _loadRuns() async {
    final api = _api;
    if (api is! RoutinesApi) return;
    try {
      final page = await (api as RoutinesApi).listRoutineRuns(since: dayOf(widget.clock()));
      if (mounted) setState(() => _runs = page.items);
    } catch (_) {}
  }

  Future<void> _openRun(RoutineRun run) async {
    final api = _api;
    await showRoutineRunSheet(context, run, onAskAbout: () async {
      try {
        final thread = await (api as RoutinesApi).askAboutRoutineRun(run.id);
        widget.onOpenThread?.call(thread);
      } catch (_) {
        if (mounted) _snack('Could not open it in Ask.');
      }
    });
  }

  Future<void> _loadPlan() async {
    final api = _api;
    if (api is! PlanApi) return;
    try {
      final plan = await (api as PlanApi).getPlan();
      if (mounted) setState(() => _plan = plan);
    } catch (_) {}
  }

  Future<void> _openPlan() async {
    final api = _api;
    if (api is! PlanApi) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => PlanScreen(api: api as PlanApi, initial: _plan),
    ));
    if (mounted) await _loadPlan();
  }

  Future<void> _loadLayout() async {
    final layout = await _layoutStore.load();
    if (!mounted) return;
    setState(() {
      _layout = layout;
      _layoutReady = true;
    });
  }

  /// What is still to come today on the phone's calendar, and what was said last time
  /// for the event within the hour; nothing without a calendar.
  Future<void> _loadAgenda() async {
    await _layoutRead;
    // Hidden: no calendar read, no recap asked for
    if (!mounted || _layout.isHidden(TodaySection.comingUp)) return;
    final now = widget.clock();
    final endOfDay = DateTime(now.year, now.month, now.day + 1);
    final read = widget.phoneEvents ??
        () async => await _phoneActions?.upcomingEvents(within: endOfDay.difference(now)) ??
            const <Map<String, Object?>>[];
    try {
      final events = await read();
      if (mounted) setState(() => _events = TodayEvent.fromPhone(events, now));
      final api = _api;
      if (api is! ComingUpApi) return;
      final soon = [
        for (final event in events)
          if (DateTime.tryParse(event['start'] as String? ?? '')?.toLocal() case final start?
              when !start.isBefore(now) && start.difference(now) <= const Duration(hours: 1))
            event,
      ];
      final recap = soon.isEmpty ? null : await (api as ComingUpApi).comingUp(soon);
      if (mounted) setState(() => _comingUp = recap);
    } catch (_) {}
  }

  /// The last lines heard in the conversation going on, for Your day's live row: who
  /// said each (a segment where several spoke, turn by turn).
  Future<void> _loadLastLine(List<ConversationCard> today) async {
    final open = today.where((c) => c.isOpen).firstOrNull;
    if (open == null) {
      if (_liveLines.isNotEmpty && mounted) setState(() => _liveLines = const []);
      return;
    }
    try {
      final detail = await _api.getConversation(open.id);
      final said = <(String, String)>[
        for (final line in detail.lines)
          if (line.turns.isNotEmpty)
            for (final turn in line.turns) (turn.speakerLabel, turn.text)
          else if (line.text != null)
            (line.speakerLabel, cleanTranscript(line.text!)),
      ].where((entry) => entry.$2.isNotEmpty).toList();
      final last = said.sublist(said.length > _liveLineCount ? said.length - _liveLineCount : 0);
      if (mounted) setState(() => _liveLines = last);
    } catch (_) {}
  }

  Future<void> _loadTasks({bool showLoading = false}) async {
    final generation = ++_tasksGeneration;
    if (showLoading) {
      setState(() {
        _tasksLoading = true;
        _tasksError = null;
      });
    }
    try {
      final open = await _api.listTasks(done: false);
      if (!mounted || generation != _tasksGeneration) return;
      setState(() {
        _openTasks = open;
        _tasksLoading = false;
        _tasksError = null;
        resetTaskEdits();
      });
    } catch (error) {
      if (!mounted || generation != _tasksGeneration) return;
      setState(() {
        _tasksLoading = false;
        _tasksError = userMessage(error, 'Could not load tasks.');
      });
    }
  }

  /// Requests being answered: checked again while there are any; when one finishes,
  /// what it may have changed (actions to confirm, tasks) is reloaded.
  Future<void> _loadWorking() async {
    final api = _api;
    if (api is! VoiceWorkingApi) return;
    _workingTimer?.cancel();
    List<WorkingItem> items;
    try {
      items = await (api as VoiceWorkingApi).getVoiceWorking();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    final finished = _working.any((old) => !items.any((now) => now.key == old.key));
    setState(() => _working = items);
    if (finished) {
      unawaited(_loadPending());
      unawaited(_loadTasks());
    }
    if (items.isNotEmpty) {
      _workingTimer = Timer(widget.workingPollInterval, () => unawaited(_loadWorking()));
    }
  }

  Future<void> _loadOwnVoice() async {
    final api = _api;
    if (api is! VoiceApi) return;
    try {
      final voices = await (api as VoiceApi).getVoiceProfiles();
      if (mounted) {
        setState(() => _ownVoiceMissing = voices.fingerprintsEnabled && voices.own == null);
      }
    } catch (_) {}
  }

  Future<void> _recordVoice() async {
    final api = _api;
    if (api is! VoiceApi) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => VoiceSettingsScreen(api: api as VoiceApi),
    ));
    if (mounted) unawaited(_loadOwnVoice());
  }

  PhoneActionsService? get _phoneActions =>
      widget.phoneActions ?? AppRuntime.maybeCoordinator?.phoneActions;

  /// Pending actions are optional: a failure just shows none.
  Future<void> _loadPending() async {
    try {
      final pending = await _api.listPendingActions();
      if (mounted) _setPending(() => _pending = pending);
    } catch (_) {
      if (mounted) _setPending(() => _pending = const []);
    }
  }

  Future<void> _confirm(PendingAction action) async {
    if (_pendingBusy.contains(action.id)) return;
    _setPending(() => _pendingBusy.add(action.id));
    try {
      final result = await _api.confirmPendingAction(action.id);
      if (!mounted) return;
      _replacePending(action.copyWith(status: result.status));
      _snack(result.message);
    } catch (error) {
      if (!mounted) return;
      _snack(userMessage(error, 'Could not confirm this action.'));
      unawaited(_loadPending()); // it may have expired or been handled elsewhere
    } finally {
      if (mounted) _setPending(() => _pendingBusy.remove(action.id));
    }
  }

  Future<void> _cancel(PendingAction action) async {
    if (_pendingBusy.contains(action.id)) return;
    _setPending(() => _pendingBusy.add(action.id));
    try {
      await _api.cancelPendingAction(action.id);
      if (!mounted) return;
      _replacePending(action.copyWith(status: 'cancelled'));
    } catch (error) {
      if (!mounted) return;
      _snack(userMessage(error, 'Could not cancel this action.'));
      unawaited(_loadPending());
    } finally {
      if (mounted) _setPending(() => _pendingBusy.remove(action.id));
    }
  }

  void _replacePending(PendingAction changed) {
    _setPending(() {
      _pending = [for (final a in _pending) a.id == changed.id ? changed : a];
    });
  }

  void _setPending(VoidCallback change) {
    setState(change);
    _pendingView.value = (_pending, {..._pendingBusy});
  }

  /// "+N more": every action waiting, on a page of its own.
  Future<void> _openPending() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => Scaffold(
        appBar: AppBar(title: const Text('Needs you')),
        body: ValueListenableBuilder<(List<PendingAction>, Set<String>)>(
          valueListenable: _pendingView,
          builder: (context, view, _) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              NeedsYouSection(
                actions: view.$1,
                busyIds: view.$2,
                onConfirm: (a) => unawaited(_confirm(a)),
                onCancel: (a) => unawaited(_cancel(a)),
              ),
            ],
          ),
        ),
      ),
    ));
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openConversation(ConversationCard conversation) async {
    final opener = widget.openConversation;
    if (opener != null) {
      await opener(context, conversation.id);
    } else {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ConversationDetailScreen(
            conversationId: conversation.id,
            api: _api,
            onAsk: widget.onAsk,
            clock: widget.clock,
          ),
        ),
      );
    }
    if (mounted) await _refreshAll();
  }

  /// A day (today, or one Today links to): its digest, then its conversations.
  Future<void> _openDay(List<ConversationCard> conversations) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DayScreen(
        day: dayOf(conversations.isEmpty ? widget.clock() : conversations.first.startedAt),
        conversations: conversations,
        api: _api,
        onAsk: widget.onAsk,
        openConversation: widget.openConversation,
        clock: widget.clock,
      ),
    ));
  }

  Future<void> _reconnect() async {
    final reconnect = widget.onReconnect;
    if (reconnect == null || _deviceBusy) return;
    setState(() {
      _deviceBusy = true;
      _deviceError = null;
    });
    try {
      await reconnect();
    } catch (_) {
      if (!mounted) return;
      setState(() => _deviceError = 'Echo could not start reconnecting.');
    } finally {
      if (mounted) setState(() => _deviceBusy = false);
    }
  }

  VoidCallback? _deviceAction(DeviceConnectionState state) {
    return switch (state) {
      DeviceConnectionState.unpaired => widget.onPair,
      DeviceConnectionState.offline ||
      DeviceConnectionState.error =>
        widget.onReconnect == null ? null : () => unawaited(_reconnect()),
      _ => null,
    };
  }

  /// One section of Today, empty when it has nothing to show.
  List<Widget> _section(
    TodaySection section, {
    required DateTime now,
    required List<TaskItem> todo,
    required List<ConversationCard> today,
    required bool todayLoading,
    required String? todayError,
  }) {
    final device = widget.deviceStatus;
    final api = _api;
    final upcoming = _layout.isHidden(TodaySection.comingUp)
        ? const <TodayEvent>[]
        : [for (final event in _events) if (event.isLeftOn(now)) event];
    return switch (section) {
      // The timeline and the tiles below show these; alone only without the timeline
      TodaySection.routines || TodaySection.todo => const [],
      TodaySection.comingUp => [
          if (_layout.isHidden(TodaySection.yourDay))
            ComingUpTodayPanel(
              events: [for (final event in _events) if (event.isLeftOn(now)) event],
              recap: _comingUp,
              now: now,
            ),
        ],
      TodaySection.yourDay => [
          if (todayLoading || todayError != null || today.isNotEmpty || upcoming.isNotEmpty) ...[
            YourDayPanel(
              loading: todayLoading,
              conversations: today,
              error: todayError,
              recording: device.connectionState == DeviceConnectionState.listening,
              onRetry: () => unawaited(_memories.refresh()),
              onOpen: (c) => unawaited(_openConversation(c)),
              onSeeAll: () => unawaited(_openDay(today)),
              loadPhoto: api is PhotoApi ? (api as PhotoApi).photoImage : null,
              now: now,
              liveLines: _liveLines,
              upcoming: upcoming,
              recap: _comingUp,
            ),
          ],
        ],
    };
  }

  /// Nothing on Today at all, and nothing still loading or failed: what will come, and
  /// what to do now.
  bool _nothingYet(DateTime now, List<ConversationCard> today, bool loading, String? error) =>
      _layoutReady &&
      !loading &&
      error == null &&
      today.isEmpty &&
      _runs.isEmpty &&
      _pending.isEmpty &&
      !_tasksLoading &&
      _tasksError == null &&
      _openTasks.isEmpty &&
      !_events.any((event) => event.isLeftOn(now));

  /// Under the timeline, in the style of Library: to do and what the apps found, in the
  /// user's order (who was there and the day's totals are on the timeline already).
  List<Widget> _tiles(List<TaskItem> todo) {
    Widget? tileFor(TodaySection section) => switch (section) {
          TodaySection.todo => EchoTile(
              key: const Key('tile-todo'),
              icon: CupertinoIcons.checkmark_circle,
              title: 'To do',
              subtitle: todo.isNotEmpty
                  ? '${todo.length} due today'
                  : _openTasks.isEmpty
                      ? 'Nothing open'
                      : 'Nothing due today',
              onTap: widget.onOpenTasks,
            ),
          TodaySection.routines => EchoTile(
              key: const Key('tile-routines'),
              icon: CupertinoIcons.sparkles,
              title: 'From your apps',
              subtitle: _runs.isEmpty
                  ? 'Nothing new today'
                  : _runs.length == 1
                      ? '1 new today'
                      : '${_runs.length} new today',
              onTap: _runs.isEmpty
                  ? _browseCatalog
                  : widget.onOpenAppResults ?? () => unawaited(_openRun(_runs.first)),
            ),
          _ => null,
        };
    return [
      for (final section in _layout.visible)
        if (tileFor(section) case final tile?) tile,
    ];
  }

  /// The Apps store, from Today's empty state.
  VoidCallback? get _browseCatalog {
    final api = _api;
    if (api is! AppsApi || api is! RoutinesApi) return null;
    return () async {
      await Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => AppsScreen(
          apps: api as AppsApi,
          routines: api as RoutinesApi,
          onOpenChat: widget.onOpenAssistant,
          onChanged: widget.onAppsChanged,
        ),
      ));
      if (mounted) await _loadRuns();
    };
  }

  /// Edit Today: every change is shown at once and kept on this phone.
  Future<void> _editToday() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => EditTodayScreen(
        layout: _layout,
        onChanged: (layout) {
          final shown = {
            for (final section in TodaySection.values)
              if (_layout.isHidden(section) && !layout.isHidden(section)) section,
          };
          if (mounted) setState(() => _layout = layout);
          unawaited(_layoutStore.save(layout));
          // What a hidden section did not load
          if (shown.contains(TodaySection.comingUp)) unawaited(_loadAgenda());
        },
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final device = widget.deviceStatus;
    final now = widget.clock();
    final todo = editedTasks(todayTodo(_openTasks, now));
    final memory = _memories.state;
    final today = _today;
    final todayLoading = memory.loading && _cachedToday.isEmpty;
    // A failure shows only when there is nothing to show instead
    final todayError = memory.conversations.isEmpty && _cachedToday.isEmpty ? memory.error : null;
    final moment = pickMoment(pending: _pending);
    final nothingYet = _nothingYet(now, today, todayLoading, todayError);
    // The getting-started steps are for someone who never had a conversation: a quiet
    // day (Echo not connected yet this morning) is not a new account
    final firstDays = nothingYet && !memory.loading && memory.conversations.isEmpty;

    Widget inset(Widget child, {double vertical = 4}) => Padding(
          padding: EdgeInsets.symmetric(horizontal: 16, vertical: vertical),
          child: child,
        );

    return EchoLargeTitlePage(
      key: const Key('today'),
      title: '${_weekdays[now.weekday - 1]} ${now.day} ${_months[now.month - 1]}',
      onRefresh: _refreshAll,
      trailing: widget.accountAction,
      slivers: [
        // The pendant pill under the title, then what is wrong with it
        if (widget.headerAction != null)
          SliverToBoxAdapter(
            child: Align(
              alignment: Alignment.centerLeft,
              child: inset(widget.headerAction!),
            ),
          ),
        SliverList.list(children: [
          // Not paired in the first days: the start panel below already offers Pair
          if (DeviceProblemPanel.shows(device.connectionState) &&
              !(firstDays && device.connectionState == DeviceConnectionState.unpaired))
            inset(DeviceProblemPanel(
              state: device.connectionState,
              pendingBytes: device.bufferBytes,
              onAction: _deviceAction(device.connectionState),
              busy: _deviceBusy,
              error: _deviceError,
            )),
          // The getting-started list has this step of its own
          if (_ownVoiceMissing && !firstDays)
            inset(TipCard(
              tipKey: 'record_voice',
              text: 'Record your voice once, so Echo knows when you are the one speaking.',
              actionLabel: 'Record my voice',
              onAction: () => unawaited(_recordVoice()),
            )),
          if (widget.firmwareUpdate != null)
            ValueListenableBuilder<FirmwareUpdateState>(
              valueListenable: widget.firmwareUpdate!,
              builder: (context, update, _) {
                final release = update.release;
                if (update.phase != FirmwareUpdatePhase.available || release == null) {
                  return const SizedBox.shrink();
                }
                return inset(TipCard(
                  key: ValueKey('firmware-tip-${release.version}'),
                  tipKey: 'firmware_${release.version}',
                  text: 'A new firmware for Echo (${release.version}) is ready. '
                      'Installing it takes about a minute.',
                  actionLabel: 'Open Echo',
                  onAction: widget.onOpenDevice,
                ));
              },
            ),
          if (moment != null)
            TodayTopCard(
              moment: moment,
              busyIds: _pendingBusy,
              onConfirm: (a) => unawaited(_confirm(a)),
              onCancel: (a) => unawaited(_cancel(a)),
              onMore: () => unawaited(_openPending()),
            ),
          // Near and past the speech budget: why the day may come in later
          if (PlanLine.shows(_plan)) inset(PlanLine(plan: _plan!, onOpen: () => unawaited(_openPlan()))),
          for (final section in _layoutReady ? _layout.visible : const <TodaySection>[])
            ..._section(
              section,
              now: now,
              todo: todo,
              today: today,
              todayLoading: todayLoading,
              todayError: todayError,
            ),
          if (_layoutReady && !nothingYet)
            if (_tiles(todo) case final tiles when tiles.isNotEmpty)
              inset(EchoTileGrid(tiles: tiles), vertical: 8),
          // The catalog's apps not got yet; the first days have their own "Try an app"
          if (_layoutReady && !firstDays)
            if (_api case final AppsApi apps when apps is RoutinesApi)
              AppsForYou(
                apps: apps,
                routines: apps as RoutinesApi,
                onOpenChat: widget.onOpenAssistant,
                onChanged: widget.onAppsChanged,
              ),
          if (nothingYet && !firstDays)
            inset(Panel(
              key: const Key('today-quiet'),
              child: Text(
                'Nothing yet today. Your day fills in as you talk with Echo on.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            ), vertical: 8),
          if (firstDays)
            inset(TodayStartPanel(
              voiceDone: !_ownVoiceMissing,
              onRecordVoice: () => unawaited(_recordVoice()),
              onPair: device.connectionState == DeviceConnectionState.unpaired
                  ? widget.onPair
                  : null,
              onBrowse: _browseCatalog,
              onAsk: widget.onAsk == null ? null : () => widget.onAsk!('What can you do?'),
            ), vertical: 8),
          Center(
            child: TextButton.icon(
              key: const Key('today-edit'),
              onPressed: () => unawaited(_editToday()),
              icon: const Icon(CupertinoIcons.slider_horizontal_3, size: 18),
              label: const Text('Edit Today'),
            ),
          ),
        ]),
      ],
    );
  }
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
