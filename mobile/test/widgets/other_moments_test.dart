import 'package:echo_app/models/memory.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:echo_app/widgets/memory_sections.dart';
import 'package:echo_app/widgets/your_day_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_memory_api.dart';

void main() {
  final at = DateTime(2026, 12, 21, 12);
  final kept = card('kept', startedAt: at, title: 'Career plans');
  final other = card('other', startedAt: at, title: 'Ok, ok.', relevant: false);

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ));

  Widget yourDay(List<ConversationCard> conversations) => YourDayPanel(
        loading: false,
        conversations: conversations,
        error: null,
        recording: false,
        onRetry: () {},
        onOpen: (_) {},
        onSeeAll: () {},
      );

  testWidgets('a day folds what is not worth finding again', (tester) async {
    final opened = <String>[];
    await show(
      tester,
      DayConversationsPanel(conversations: [kept, other], onOpen: opened.add),
    );
    expect(find.text('Career plans'), findsOneWidget);
    expect(find.text('Ok, ok.'), findsNothing);

    await tester.tap(find.text('Other moments · 1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ok, ok.'));
    expect(opened, ['other']);
  });

  testWidgets('your day shows only what matters', (tester) async {
    await show(tester, yourDay([kept, other]));
    expect(find.textContaining('1 conversation'), findsOneWidget);
    expect(find.text('Ok, ok.'), findsNothing);

    await show(tester, yourDay([other]));
    expect(find.text('Only short moments so far today.'), findsOneWidget);
  });
}
