import 'package:echo_app/models/routine.dart';
import 'package:echo_app/models/routine_run.dart';
import 'package:echo_app/screens/settings/new_routine_screen.dart';
import 'package:echo_app/screens/settings/routine_detail_screen.dart';
import 'package:echo_app/screens/settings/routines_screen.dart';
import 'package:echo_app/services/api/routines_api.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 10, 22, 12);

Routine _routine({
  String id = 'r1',
  bool active = true,
  String? lastStatus,
  String? lastAnswer,
  String mode = 'always',
  String instruction = 'dimmi che tempo fa a Milano',
  Map<String, dynamic> schedule = const {'kind': 'daily', 'time': '07:00'},
  Map<String, dynamic> extra = const {},
}) =>
    Routine.fromJson({
      ...extra,
      'id': id,
      'mode': mode,
      'instruction': instruction,
      'schedule': schedule,
      'schedule_text': schedule['kind'] == 'after_conversation'
          ? 'After each conversation'
          : 'Every day at ${schedule['time']}',
      'active': active,
      'next_run_at': schedule['kind'] == 'after_conversation'
          ? '9999-12-31T00:00:00Z'
          : DateTime(2026, 10, 23, 7).toUtc().toIso8601String(),
      'last_run_at': lastStatus == null ? null : DateTime(2026, 10, 22, 7).toUtc().toIso8601String(),
      'last_status': lastStatus,
      'last_answer': lastAnswer,
    });

final class _FakeRoutinesApi implements RoutinesApi, RoutineEditApi {
  _FakeRoutinesApi(this.routines);

  List<Routine> routines;
  final changes = <(String, bool)>[];
  final deletes = <String>[];
  final updates = <(String, Map<String, dynamic>?, String?)>[];
  final created = <(String, Map<String, dynamic>, String)>[];
  List<RoutineRun> runs = const [];
  final runRequests = <(String?, int)>[];
  final asked = <String>[];

  Routine _find(String id) => routines.firstWhere((r) => r.id == id);

  @override
  Future<List<Routine>> listRoutines() async => routines;

  @override
  Future<Routine> setRoutineActive(String id, bool active) async {
    changes.add((id, active));
    return _find(id).copyWith(active: active);
  }

  @override
  Future<void> deleteRoutine(String id) async {
    deletes.add(id);
    routines = routines.where((r) => r.id != id).toList();
  }

  @override
  Future<RoutineRunPage> listRoutineRuns({
    String? routineId,
    DateTime? since,
    DateTime? before,
    int limit = 30,
  }) async {
    runRequests.add((routineId, limit));
    return RoutineRunPage(items: runs);
  }

  @override
  Future<String> askAboutRoutineRun(String runId) async {
    asked.add(runId);
    return 'thread-1';
  }

  @override
  Future<Routine> createRoutine({
    required String instruction,
    required Map<String, dynamic> schedule,
    String mode = 'always',
  }) async {
    created.add((instruction, schedule, mode));
    final routine = _routine(id: 'new', instruction: instruction, schedule: schedule, mode: mode);
    routines = [routine, ...routines];
    return routine;
  }

  @override
  Future<Routine> updateRoutine(String id, {Map<String, dynamic>? schedule, String? mode}) async {
    updates.add((id, schedule, mode));
    final old = _find(id);
    return _routine(id: id, instruction: old.instruction, schedule: schedule ?? old.schedule, mode: mode ?? old.mode);
  }
}

final _opened = <String>[];

Widget _app(Widget home) => MaterialApp(theme: AppTheme.light, home: home);

/// A tall phone, so the blocks below the first screen are built too.
void _tall(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 4200);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
}

Future<void> _show(WidgetTester tester, RoutinesApi api) async {
  _tall(tester);
  _opened.clear();
  await tester.pumpWidget(_app(RoutinesScreen(
    api: api,
    clock: () => _now,
    onOpenResults: (id) => _opened.add('results $id'),
    onOpenThread: (id) => _opened.add('thread $id'),
  )));
  await tester.pumpAndSettle();
}

Future<void> _detail(WidgetTester tester, _FakeRoutinesApi api, {Routine? routine}) async {
  _tall(tester);
  _opened.clear();
  await tester.pumpWidget(_app(RoutineDetailScreen(
    routine: routine ?? api.routines.first,
    api: api,
    clock: () => _now,
    onOpenResults: (id) => _opened.add('results $id'),
    onOpenThread: (id) => _opened.add('thread $id'),
  )));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('the list', () {
    testWidgets('groups routines by when, one short row each', (tester) async {
      await _show(tester, _FakeRoutinesApi([
        _routine(lastStatus: 'reported', lastAnswer: 'Oggi a Milano sole, 19 °C.'),
        _routine(id: 'r2', instruction: 'ricordami cosa ho promesso',
            schedule: const {'kind': 'after_conversation'}, lastStatus: 'failed'),
        _routine(id: 'r3', instruction: 'notizie di tecnologia', active: false),
      ]));

      expect(find.text('Mornings'), findsOneWidget);
      expect(find.text('After each conversation'), findsWidgets);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('dimmi che tempo fa a Milano'), findsOneWidget);
      expect(find.text('Every day at 07:00 · next tomorrow 07:00'), findsOneWidget);
      expect(find.text('Oggi a Milano sole, 19 °C.'), findsOneWidget);
      expect(find.text('Could not run'), findsOneWidget);
      // Switches and bins live in the routine, not in the list
      expect(find.byType(Switch), findsNothing);
    });

    testWidgets('explains a routine once, and remembers it was closed', (tester) async {
      await _show(tester, _FakeRoutinesApi([_routine()]));
      expect(find.byKey(const Key('routines-explanation')), findsOneWidget);

      await tester.tap(find.byKey(const Key('routines-explanation-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('routines-explanation')), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await _show(tester, _FakeRoutinesApi([_routine()]));
      expect(find.byKey(const Key('routines-explanation')), findsNothing);
    });

    testWidgets('with none, it explains them and says how to ask for one', (tester) async {
      await _show(tester, _FakeRoutinesApi([]));

      expect(find.byKey(const Key('routines-explanation')), findsOneWidget);
      expect(find.textContaining('Hey Echo, every morning at 7'), findsOneWidget);
    });

    testWidgets('a row opens the routine in full', (tester) async {
      await _show(tester, _FakeRoutinesApi([_routine()]));

      await tester.tap(find.byKey(const Key('routine-r1')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('routine-instruction')), findsOneWidget);
      expect(find.text('How it tells you'), findsOneWidget);
    });

    testWidgets('New makes a routine in three choices, then opens it', (tester) async {
      final api = _FakeRoutinesApi([]);
      await _show(tester, api);

      await tester.tap(find.byKey(const Key('routines-new')));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(find.byKey(const Key('new-create'))).onPressed, isNull);

      await tester.tap(find.byKey(const Key('new-idea-Promises I made')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('new-mode-only_new')));
      await tester.tap(find.byKey(const Key('new-mode-only_new')));
      await tester.pumpAndSettle();
      expect(
        find.text('After each conversation, Echo will: “Remind me of what I promised and what I '
            'was asked”. It tells you only what is new.'),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('new-create')));
      await tester.pumpAndSettle();

      final (what, schedule, how) = api.created.single;
      expect(what, 'Remind me of what I promised and what I was asked');
      expect(schedule, {'kind': 'after_conversation'});
      expect(how, 'only_new');
      expect(find.byKey(const Key('routine-instruction')), findsOneWidget);
    });
  });

  group('one routine', () {
    testWidgets('says when it runs next and as whom', (tester) async {
      await _detail(tester, _FakeRoutinesApi([
        _routine(extra: const {'assistant_id': 'a1', 'assistant_name': 'Dieta', 'assistant_emoji': '🥗'}),
      ]));

      expect(find.text('On · next tomorrow 07:00'), findsOneWidget);
      expect(find.text('Runs as 🥗 Dieta'), findsOneWidget);
      expect(find.text('A notification every time it runs'), findsOneWidget);
    });

    testWidgets('how it tells you changes in one tap', (tester) async {
      final api = _FakeRoutinesApi([_routine()]);
      await _detail(tester, api);

      await tester.tap(find.text('Only new'));
      await tester.pumpAndSettle();

      expect(api.updates, [('r1', null, 'only_new')]);
      expect(find.text('Skips what it already told you'), findsOneWidget);
    });

    testWidgets('when it runs changes in a sheet', (tester) async {
      final api = _FakeRoutinesApi([_routine()]);
      await _detail(tester, api);

      await tester.tap(find.byKey(const Key('routine-when')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('when-after_conversation')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('when-save')));
      await tester.pumpAndSettle();

      final (id, schedule, mode) = api.updates.single;
      expect((id, mode), ('r1', null));
      expect(schedule, {'kind': 'after_conversation'});
      expect(find.text('After each conversation'), findsWidgets);
    });

    testWidgets('pauses and resumes', (tester) async {
      final api = _FakeRoutinesApi([_routine()]);
      await _detail(tester, api);

      await tester.ensureVisible(find.byKey(const Key('routine-pause')));
      await tester.tap(find.byKey(const Key('routine-pause')));
      await tester.pumpAndSettle();

      expect(api.changes, [('r1', false)]);
      expect(find.text('Paused'), findsOneWidget);
      expect(find.text('Resume'), findsOneWidget);
    });

    testWidgets('delete asks first', (tester) async {
      final api = _FakeRoutinesApi([_routine()]);
      await _detail(tester, api);

      await tester.ensureVisible(find.byKey(const Key('routine-delete')));
      await tester.tap(find.byKey(const Key('routine-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.deletes, isEmpty);

      await tester.tap(find.byKey(const Key('routine-delete')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(api.deletes, ['r1']);
    });

    testWidgets('the last result opens in full, and can be asked about', (tester) async {
      final long = 'Oggi a Milano sole, 19 °C, vento debole da nord-est e niente pioggia. ' * 8;
      final api = _FakeRoutinesApi([_routine(lastStatus: 'reported', lastAnswer: long)])
        ..runs = [
          RoutineRun(
            id: 'run-1',
            routineId: 'r1',
            instruction: 'dimmi che tempo fa a Milano',
            mode: 'always',
            scheduleText: 'Every day at 07:00',
            ranAt: DateTime(2026, 10, 22, 7),
            status: 'reported',
            text: long,
          ),
        ];
      await _detail(tester, api);
      expect(api.runRequests, [('r1', 5)]);

      await tester.tap(find.byKey(const Key('routine-last')));
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(find.text(long.trim())).maxLines, isNull);
      // The sheet scrolls up to the whole screen, and on to its end
      await tester.scrollUntilVisible(
        find.byKey(const Key('run-ask-about')),
        300,
        scrollable: find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('run-ask-about')));
      await tester.pumpAndSettle();

      expect(api.asked, ['run-1']);
      expect(_opened, ['thread thread-1']);
    });

    testWidgets('a quiet or missed run says so in the history', (tester) async {
      RoutineRun run(String id, String status, int day) => RoutineRun(
            id: id,
            routineId: 'r1',
            instruction: 'x',
            mode: 'always',
            scheduleText: 'Every day at 07:00',
            ranAt: DateTime(2026, 10, day, 7),
            status: status,
          );
      final api = _FakeRoutinesApi([_routine(lastStatus: 'nothing')])
        ..runs = [run('a', 'nothing', 22), run('b', 'skipped', 21)];
      await _detail(tester, api);

      expect(find.text('Checked, nothing new'), findsWidgets);
      expect(find.text('Missed, Echo was offline'), findsOneWidget);
    });

    testWidgets('See all results opens Ask on that routine', (tester) async {
      await _detail(tester, _FakeRoutinesApi([_routine()]));

      await tester.ensureVisible(find.byKey(const Key('routine-results-r1')));
      await tester.tap(find.byKey(const Key('routine-results-r1')));
      await tester.pumpAndSettle();

      expect(_opened, ['results r1']);
    });
  });

  testWidgets('New routine checks nothing is missing before it creates', (tester) async {
    final api = _FakeRoutinesApi([]);
    _tall(tester);
    await tester.pumpWidget(_app(NewRoutineScreen(api: api)));

    await tester.enterText(find.byKey(const Key('new-what')), 'Dimmi il meteo a Nizza');
    await tester.tap(find.byKey(const Key('when-weekly')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('when-day-1')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Every Mon, Sun at 07:00, Echo will'), findsOneWidget);
    await tester.tap(find.byKey(const Key('new-create')));
    await tester.pumpAndSettle();
    final (what, schedule, how) = api.created.single;
    expect((what, how), ('Dimmi il meteo a Nizza', 'always'));
    expect(schedule, {'kind': 'weekly', 'time': '07:00', 'days': [1, 7]});
  });
}
