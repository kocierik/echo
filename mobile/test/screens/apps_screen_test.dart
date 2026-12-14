import 'package:echo_app/models/assistant.dart';
import 'package:echo_app/models/echo_app.dart';
import 'package:echo_app/models/memory.dart';
import 'package:echo_app/models/memory_items.dart';
import 'package:echo_app/models/routine.dart';
import 'package:echo_app/models/routine_run.dart';
import 'package:echo_app/screens/apps/apps_for_you.dart';
import 'package:echo_app/screens/apps/apps_screen.dart';
import 'package:echo_app/screens/apps/installed_app_screen.dart';
import 'package:echo_app/screens/apps/make_app_screen.dart';
import 'package:echo_app/screens/apps/your_apps_screen.dart';
import 'package:echo_app/screens/settings/assistant_editor_screen.dart';
import 'package:echo_app/services/api/apps_api.dart';
import 'package:echo_app/services/api/assistants_api.dart';
import 'package:echo_app/services/api/memory_items_api.dart';
import 'package:echo_app/services/api/routines_api.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/screenshot.dart';

Routine _routine(String id, Map<String, dynamic> schedule,
        {bool active = true, String instruction = 'x', String? app, String? title}) =>
    Routine.fromJson({
      if (app != null) ...{'assistant_id': app, 'assistant_name': 'Promises'},
      if (title != null) 'title': title,
      'id': id,
      'instruction': instruction,
      'schedule': schedule,
      'schedule_text': schedule['kind'] == 'after_conversation' ? 'After each conversation' : 'Every day at 18:00',
      'active': active,
      'next_run_at': schedule['kind'] == 'after_conversation'
          ? '9999-12-31T00:00:00Z'
          : DateTime(2026, 12, 5, 18).toUtc().toIso8601String(),
    });

EchoApp _promises({bool timedActive = true}) => EchoApp(
      id: 'a1',
      name: 'Promises',
      emoji: '🤝',
      summary: 'What you promised and were asked',
      instructions: 'You keep track of my promises.',
      catalogKey: 'promises',
      routines: [
        _routine('r1', const {'kind': 'after_conversation'}, instruction: 'List what I promised.', app: 'a1'),
        _routine('r2', const {'kind': 'daily', 'time': '18:00'}, active: timedActive, app: 'a1'),
      ],
    );

const _catalog = AppCatalog(categories: ['Work', 'Memory', 'Health', 'Learn'], apps: [
  CatalogApp(
    key: 'meeting_notes',
    name: 'Meeting notes',
    emoji: '📝',
    category: 'Work',
    summary: 'Decisions and to-dos, after every meeting',
    description: 'After a conversation with others, Echo writes down what was decided.',
    featured: true,
    parts: [
      AppPart(kind: 'after_conversation', when: 'After each conversation', text: 'List the decisions.'),
      AppPart(kind: 'chat', text: 'You keep my meeting notes.'),
    ],
    needs: ['Gmail, to send the notes'],
    example: ['Budget call · 3 to-dos', '• You: send the quote'],
  ),
  CatalogApp(
    key: 'promises',
    name: 'Promises',
    emoji: '🤝',
    category: 'Memory',
    summary: 'What you promised and were asked',
    description: 'After each conversation Echo notes what you promised.',
  ),
]);

final class _FakeApi implements AppsApi, RoutinesApi, AssistantsApi, DocumentsApi {
  List<EchoApp> mine = [];
  List<Routine> byVoice = [];
  final installed = <String>[];
  final created = <Map<String, Object?>>[];
  final updated = <Map<String, Object?>>[];
  final removed = <String>[];
  final active = <(String, bool)>[];

  @override
  Future<AppCatalog> appCatalog() async => _catalog;

  @override
  Future<List<EchoApp>> listApps() async => mine;

  @override
  Future<EchoApp> installApp(String key) async {
    installed.add(key);
    final app = _promises();
    mine = [app];
    return app;
  }

  @override
  Future<AppDraft> draftApp(String description) async => const AppDraft(
        name: 'Workout log',
        emoji: '🏋️',
        summary: 'Your training',
        instructions: 'You are a calm coach.',
        afterConversation: 'Note my workouts. If nothing, say nothing.',
        scheduledInstruction: 'Sum up my week.',
        schedule: {'kind': 'weekly', 'time': '19:00', 'days': [7]},
      );

  @override
  Future<EchoApp> createApp({
    required String name,
    required String emoji,
    required String summary,
    required String instructions,
    required List<AppRoutineInput> routines,
  }) async {
    created.add({'name': name, 'emoji': emoji, 'routines': [for (final r in routines) r.toJson()]});
    return EchoApp(id: 'new', name: name, emoji: emoji, instructions: instructions);
  }

  @override
  Future<EchoApp> updateApp(
    String id, {
    String? name,
    String? emoji,
    String? summary,
    String? instructions,
    List<AppRoutineInput>? routines,
  }) async {
    updated.add({'id': id, 'name': name, 'routines': [for (final r in routines ?? const []) r.toJson()]});
    return EchoApp(id: id, name: name ?? '', emoji: emoji ?? '');
  }

  @override
  Future<void> removeApp(String id) async => removed.add(id);

  @override
  Future<List<Routine>> listRoutines() async => [for (final a in mine) ...a.routines, ...byVoice];

  @override
  Future<Routine> setRoutineActive(String id, bool on) async {
    active.add((id, on));
    if (id.startsWith('v')) {
      byVoice = [for (final r in byVoice) r.id == id ? _routine(id, r.schedule, active: on, instruction: r.instruction) : r];
      return byVoice.firstWhere((r) => r.id == id);
    }
    mine = [_promises(timedActive: on)];
    return mine.first.routines.last;
  }

  @override
  Future<void> deleteRoutine(String id) async {}

  @override
  Future<RoutineRunPage> listRoutineRuns({
    String? routineId,
    DateTime? since,
    DateTime? before,
    int limit = 30,
  }) async =>
      RoutineRunPage(items: [
        if (routineId == 'r1')
          RoutineRun(
            id: 'run1',
            routineId: 'r1',
            instruction: 'List what I promised.',
            mode: 'only_if',
            scheduleText: 'After each conversation',
            ranAt: DateTime(2026, 12, 4, 10),
            status: 'reported',
            text: 'You promised the quote by Friday.',
          ),
      ]);

  @override
  Future<String> askAboutRoutineRun(String runId) async => 'thread';

  @override
  Future<List<Assistant>> listAssistants() async => const [
        Assistant(id: 'a1', name: 'Promises', emoji: '🤝', instructions: 'You keep track.', notes: 'Rent', documentIds: []),
      ];

  @override
  Future<Assistant> updateAssistant(String id, AssistantDraft draft) => throw UnimplementedError();

  @override
  Future<String> improveInstructions({required String name, required String instructions}) =>
      throw UnimplementedError();

  @override
  Future<List<UserDocument>> listDocuments() async => const [];

  @override
  Future<UserDocument> uploadDocument(String filename, List<int> bytes) => throw UnimplementedError();

  @override
  Future<UserDocument> getDocument(String id) => throw UnimplementedError();

  @override
  Future<void> deleteDocument(String id) async {}
}

void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 4200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Widget _app(Widget home) => MaterialApp(theme: AppTheme.light, home: home);

void main() {
  test('an app says in a few words what it is doing', () {
    final now = DateTime(2026, 12, 4, 12);
    EchoApp app(List<Routine> routines) =>
        EchoApp(id: 'a', name: 'A', emoji: 'A', routines: routines);
    final after = _routine('r1', const {'kind': 'after_conversation'});
    final timed = _routine('r2', const {'kind': 'daily', 'time': '18:00'});
    final reported = Routine.fromJson({
      'id': 'r3',
      'instruction': 'x',
      'schedule': const {'kind': 'after_conversation'},
      'active': true,
      'next_run_at': '9999-12-31T00:00:00Z',
      'last_run_at': DateTime(2026, 12, 4, 9).toUtc().toIso8601String(),
      'last_status': 'reported',
    });

    expect(appStatus(app(const []), now), 'Chat only');
    expect(appStatus(app([timed.copyWith(active: false)]), now), 'Off');
    expect(appStatus(app([after]), now), 'On · after each conversation');
    expect(appStatus(app([after, timed]), now), 'On · next tomorrow 18:00');
    expect(appStatus(app([reported, timed]), now), 'On · new today');
  });

  testWidgets('the store shows the featured app, the categories and Get', (tester) async {
    _tall(tester);
    final api = _FakeApi();
    await tester.pumpWidget(_app(AppsScreen(apps: api, routines: api)));
    await tester.pumpAndSettle();
    await screenshot(tester, 'apps-store');

    expect(find.byKey(const Key('apps-featured')), findsOneWidget);
    expect(find.text('All apps'), findsOneWidget);
    expect(find.byKey(const Key('app-row-promises')), findsOneWidget);

    await tester.tap(find.byKey(const Key('apps-category-Work')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('app-row-promises')), findsNothing);
    expect(find.byKey(const Key('app-row-meeting_notes')), findsOneWidget);

    await tester.tap(find.byKey(const Key('apps-category-All')));
    await tester.pumpAndSettle();
    expect(find.text('All apps'), findsOneWidget);
    expect(find.byKey(const Key('app-row-promises')), findsOneWidget);
  });

  testWidgets('Get installs the app and opens it; then it reads Open', (tester) async {
    _tall(tester);
    final api = _FakeApi();
    await tester.pumpWidget(_app(AppsScreen(apps: api, routines: api)));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('app-get-promises')));
    await tester.pumpAndSettle();

    expect(api.installed, ['promises']);
    expect(find.byKey(const Key('app-name')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byKey(const Key('app-get-promises')), matching: find.text('Open')),
        findsOneWidget);
  });

  testWidgets('a store page says what each part does, with an example', (tester) async {
    _tall(tester);
    final api = _FakeApi();
    await tester.pumpWidget(_app(AppsScreen(apps: api, routines: api)));
    await tester.pumpAndSettle();
    await screenshot(tester, 'app-page');

    await tester.tap(find.byKey(const Key('app-row-meeting_notes')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('app-page-example')), findsOneWidget);
    expect(find.text('List the decisions.'), findsOneWidget);
    expect(find.text('Gmail'), findsOneWidget);
    expect(find.byKey(const Key('app-page-get')), findsOneWidget);
  });

  group('an installed app', () {
    Future<_FakeApi> show(WidgetTester tester, {List<ChatAssistant>? chats}) async {
      _tall(tester);
      final api = _FakeApi()..mine = [_promises()];
      await tester.pumpWidget(_app(InstalledAppScreen(
        app: _promises(),
        apps: api,
        routines: api,
        onOpenChat: chats?.add,
        clock: () => DateTime(2026, 12, 4, 12),
      )));
      await tester.pumpAndSettle();
      return api;
    }

    testWidgets('turns a part off, and shows what it found', (tester) async {
      final api = await show(tester);
      expect(find.text('On · 2 of 2 running'), findsOneWidget);
      expect(find.text('You promised the quote by Friday.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('app-part-switch-r2')));
      await tester.pumpAndSettle();
      await screenshot(tester, 'installed-app');

      expect(api.active, [('r2', false)]);
      expect(find.text('On · 1 of 2 running'), findsOneWidget);
    });

    testWidgets('opens its chat in Ask', (tester) async {
      final chats = <ChatAssistant>[];
      await show(tester, chats: chats);

      await tester.tap(find.byKey(const Key('app-chat')));
      await tester.pumpAndSettle();

      expect(chats.single.id, 'a1');
    });

    testWidgets("opens its chat's notes and documents", (tester) async {
      await show(tester);

      await tester.tap(find.byKey(const Key('app-notes')));
      await tester.pumpAndSettle();

      expect(find.byType(AssistantEditorScreen), findsOneWidget);
      expect(find.text('Rent'), findsOneWidget);
    });

    testWidgets('is removed only after asking', (tester) async {
      final api = await show(tester);

      await tester.tap(find.byKey(const Key('app-remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.removed, isEmpty);

      await tester.tap(find.byKey(const Key('app-remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(api.removed, ['a1']);
    });
  });

  testWidgets('Write it fills in an app from a sentence, then Create makes it', (tester) async {
    _tall(tester);
    final api = _FakeApi();
    await tester.pumpWidget(_app(MakeAppScreen(apps: api)));
    expect(tester.widget<TextButton>(find.byKey(const Key('make-save'))).onPressed, isNull);

    await tester.enterText(find.byKey(const Key('make-sentence')), 'Track my workouts');
    await tester.pump();
    await tester.tap(find.byKey(const Key('make-write')));
    await tester.pumpAndSettle();
    await screenshot(tester, 'make-an-app');

    expect(find.text('Workout log'), findsOneWidget);
    expect(find.text('Sum up my week.'), findsOneWidget);
    await tester.tap(find.byKey(const Key('make-save')));
    await tester.pumpAndSettle();

    final routines = api.created.single['routines']! as List;
    expect(api.created.single['name'], 'Workout log');
    expect(routines, [
      {'instruction': 'Note my workouts. If nothing, say nothing.', 'schedule': {'kind': 'after_conversation'},
       'mode': 'only_if', 'active': true},
      {'instruction': 'Sum up my week.', 'schedule': {'kind': 'weekly', 'time': '19:00', 'days': [7]},
       'mode': 'always', 'active': true},
    ]);
  });

  testWidgets('a part turned off in Edit stays, paused', (tester) async {
    _tall(tester);
    final api = _FakeApi();
    await tester.pumpWidget(_app(MakeAppScreen(apps: api, app: _promises())));
    expect(find.byKey(const Key('make-sentence')), findsNothing);

    await tester.tap(find.byKey(const Key('make-timed-switch')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('make-save')));
    await tester.pumpAndSettle();

    final routines = api.updated.single['routines']! as List;
    expect([for (final r in routines) ((r as Map)['id'], r['active'])], [('r1', true), ('r2', false)]);
  });

  test('a conversation carries what its apps found', () {
    final detail = ConversationDetail.fromJson({
      'id': 'c1',
      'started_at': '2026-12-04T10:00:00Z',
      'transcriptions': const [],
      'entities': const [],
      'app_results': const [
        {'run_id': 'x', 'app_id': 'a1', 'app_name': 'Promises', 'app_emoji': '🤝', 'text': 'The quote.'},
      ],
    });
    expect(detail.appResults.single.appName, 'Promises');
  });

  testWidgets('Your apps: the installed ones, then the routines made by voice', (tester) async {
    _tall(tester);
    final api = _FakeApi()
      ..mine = [_promises()]
      ..byVoice = [
        _routine('v1', const {'kind': 'daily', 'time': '07:00'},
            instruction: 'every morning tell me the weather in Milan', title: 'Weather in Milan'),
      ];
    await tester.pumpWidget(_app(
        YourAppsScreen(apps: api, routines: api, clock: () => DateTime(2026, 12, 4, 12))));
    await tester.pumpAndSettle();
    await screenshot(tester, 'your-apps');

    expect(find.byKey(const Key('your-app-a1')), findsOneWidget);
    expect(find.text('On · next tomorrow 18:00'), findsOneWidget);
    // The app's own routines are not "made by voice"
    expect(find.byKey(const Key('voice-routine-r1')), findsNothing);
    expect(find.text('Weather in Milan'), findsOneWidget);

    await tester.tap(find.byKey(const Key('voice-routine-switch-v1')));
    await tester.pumpAndSettle();
    expect(api.active, [('v1', false)]);

    await tester.tap(find.byKey(const Key('your-apps-store')));
    await tester.pumpAndSettle();
    expect(find.byType(AppsScreen), findsOneWidget);
  });

  testWidgets('Apps for you offers only what is not installed, and Get installs it', (tester) async {
    _tall(tester);
    // An app the user made has no catalog key: it hides no catalog app
    final api = _FakeApi()..mine = [_promises(), const EchoApp(id: 'own', name: 'Workout log', emoji: '🏋️')];
    await tester.pumpWidget(_app(Scaffold(body: AppsForYou(apps: api, routines: api))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('apps-for-you-meeting_notes')), findsOneWidget);
    expect(find.byKey(const Key('apps-for-you-promises')), findsNothing);

    await tester.tap(find.byKey(const Key('apps-for-you-get-meeting_notes')));
    await tester.pumpAndSettle();
    expect(api.installed, ['meeting_notes']);
    expect(find.byType(InstalledAppScreen), findsOneWidget);
  });

  testWidgets('Apps for you shows nothing when every app is installed', (tester) async {
    final api = _FakeApi()..mine = [_promises(), const EchoApp(id: 'm', name: 'Meeting notes', emoji: '📝', catalogKey: 'meeting_notes')];
    await tester.pumpWidget(_app(Scaffold(body: AppsForYou(apps: api, routines: api))));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('apps-for-you')), findsNothing);
  });
}
