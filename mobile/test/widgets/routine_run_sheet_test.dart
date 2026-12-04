import 'package:echo_app/models/routine_run.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:echo_app/widgets/routine_run_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

RoutineRun _run({
  String status = 'reported',
  String? text = 'Domani piove dalle 15.',
  List<RoutineSource> sources = const [],
}) =>
    RoutineRun(
      id: 'r1',
      routineId: 'rt1',
      instruction: 'dimmi se piove domani',
      mode: 'only_if',
      scheduleText: 'Every day at 07:00',
      ranAt: DateTime(2026, 10, 28, 7),
      status: status,
      text: text,
      sources: sources,
    );

void main() {
  late int asked;
  late List<Uri> opened;

  Future<void> open(WidgetTester tester, RoutineRun run) async {
    asked = 0;
    opened = [];
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showRoutineRunSheet(
              context,
              run,
              onAskAbout: () async => asked++,
              openLink: (uri) async => opened.add(uri),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('the whole text, the routine, its mode and time', (tester) async {
    final long = 'Domani a Milano piove dalle 15 alle 21, porta l’ombrello. ' * 35;
    await open(tester, _run(text: long));

    expect(long.length, greaterThan(2000));
    // Markdown drops the trailing space
    expect(find.text(long.trim()), findsOneWidget);
    expect(tester.widget<Text>(find.text(long.trim())).maxLines, isNull);
    // A routine made by voice: what it does is its title
    expect(find.text('dimmi se piove domani'), findsOneWidget);
    expect(find.textContaining('07:00'), findsWidgets);
  });

  testWidgets('a first sentence is the headline; the app is the title', (tester) async {
    await open(
      tester,
      RoutineRun.fromJson(const {
        'id': 'r9', 'routine_id': 'rt', 'instruction': 'List my open to-dos', 'mode': 'always',
        'schedule_text': 'Fridays at 17:00', 'ran_at': '2026-12-04T16:00:00Z',
        'status': 'reported', 'text': 'Two to-dos are still open.\n- The quote\n- The dentist',
        'app_name': 'Meeting notes', 'app_emoji': '📝',
      }),
    );

    expect(find.text('Meeting notes'), findsOneWidget);
    expect(find.text('Two to-dos are still open.'), findsOneWidget);
    expect(find.text('List my open to-dos'), findsOneWidget); // under "What it does"
  });

  testWidgets('a link in what it found opens; each found thing on its own line',
      (tester) async {
    await open(
      tester,
      _run(text: 'Nuove posizioni:\n• Job 1 — Milano https://x.io/1\n• Job 2 — Roma https://x.io/2'),
    );

    await tester.tapOnText(find.textRange.ofSubstring('https://x.io/2'));

    expect(opened, [Uri.parse('https://x.io/2')]);
    final shown = tester.widget<RichText>(find.byWidgetPredicate(
      (widget) => widget is RichText && widget.text.toPlainText().contains('Job 2'),
    ));
    expect(shown.text.toPlainText(), contains('https://x.io/1\n• Job 2'));
  });

  testWidgets('its sources are listed', (tester) async {
    await open(
      tester,
      _run(sources: [
        RoutineSource(title: 'Meteo Milano', url: Uri.parse('https://meteo.it/milano')),
        const RoutineSource(title: 'No link'),
      ]),
    );

    expect(find.text('Meteo Milano'), findsOneWidget);
    expect(find.text('meteo.it'), findsOneWidget);
    expect(find.text('No link'), findsOneWidget);
  });

  testWidgets('Ask about this closes the sheet and asks once', (tester) async {
    await open(tester, _run());

    await tester.tap(find.byKey(const Key('run-ask-about')));
    await tester.pumpAndSettle();

    expect(asked, 1);
    expect(find.text('dimmi se piove domani'), findsNothing);
  });

  testWidgets('a missed run says so, with nothing to ask about', (tester) async {
    await open(tester, _run(status: 'skipped', text: null));

    expect(find.text("Missed at 07:00: Echo's server was off"), findsOneWidget);
    expect(find.byKey(const Key('run-ask-about')), findsNothing);
  });

  testWidgets('a quiet run says it checked, with nothing to ask about', (tester) async {
    await open(tester, _run(status: 'nothing', text: null));

    expect(find.text('Checked, nothing new'), findsOneWidget);
    expect(find.byKey(const Key('run-ask-about')), findsNothing);
  });

  testWidgets('a failed run is red, with nothing to ask about', (tester) async {
    await open(tester, _run(status: 'failed', text: 'Non sono riuscito.'));

    final failed = tester.widget<Text>(find.text('Non sono riuscito.'));
    expect(failed.style?.color, AppTheme.light.extension<EchoPalette>()!.red);
    expect(find.byKey(const Key('run-ask-about')), findsNothing);
  });
}
