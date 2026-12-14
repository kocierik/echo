import 'package:echo_app/models/action_models.dart';
import 'package:echo_app/screens/action_log_screen.dart';
import 'package:echo_app/services/api/api_service.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/screenshot.dart';

final class _FakeApi extends ApiService {
  _FakeApi(this.entries);

  final List<ActionLogEntry> entries;

  @override
  Future<List<ActionLogEntry>> getActionLog({int limit = 50}) async => entries;

  @override
  void dispose() {}
}

ActionLogEntry _entry(String tool, {String? error, String outcome = 'ok'}) =>
    ActionLogEntry(
      tool: tool,
      toolkit: 'gmail',
      argumentsSummary: 'args of $tool',
      outcome: outcome,
      error: error,
      createdAt: DateTime.utc(2026, 10, 13, 10),
    );

Future<void> _pump(WidgetTester tester, List<ActionLogEntry> entries) async {
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: ActionLogScreen(api: _FakeApi(entries)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists entries newest first with errors in red', (tester) async {
    await _pump(tester, [
      _entry('GMAIL_SEND_EMAIL', error: 'boom', outcome: 'failed'),
      _entry('SLACK_POST'),
    ]);
    await screenshot(tester, 'activity');

    expect(find.text('Activity'), findsOneWidget);
    expect(find.text('args of GMAIL_SEND_EMAIL'), findsOneWidget);
    expect(find.text('args of SLACK_POST'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Send email')).dy,
      lessThan(tester.getTopLeft(find.text('Slack post')).dy),
    );
    final errorText = tester.widget<Text>(find.text('boom'));
    expect(errorText.style?.color, EchoPalette.light.red);
  });

  test('an entry in words: the tool without its app, the first value', () {
    final entry = ActionLogEntry(
      tool: 'TODOIST_CREATE_PROJECT2',
      toolkit: 'todoist',
      argumentsSummary: 'name=Bug, fix, view_style=list',
      outcome: 'ok',
      error: null,
      createdAt: DateTime.utc(2026, 12, 3),
    );
    expect(entry.label, 'Create project');
    expect(entry.subject, 'Bug, fix');
  });

  testWidgets('shows an empty state', (tester) async {
    await _pump(tester, const []);

    expect(find.text('No actions yet.'), findsOneWidget);
  });
}
