import 'package:echo_app/screens/settings/notification_settings_screen.dart';
import 'package:echo_app/services/app/notification_scheduler.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../support/screenshot.dart';

void main() {
  testWidgets('switches are saved and reschedule', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    var changes = 0;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: NotificationSettingsScreen(
        preferences: preferences,
        onChanged: () => changes++,
      ),
    ));

    Switch at(String key) => tester.widget<Switch>(find.byKey(Key(key)));
    expect(at(NotificationPreferences.briefingsKey).value, isTrue);
    expect(at(NotificationPreferences.promisesKey).value, isTrue);
    expect(at(NotificationPreferences.eveningKey).value, isFalse);
    // The briefings switch covers who is in front of you too
    expect(find.textContaining('a voice you named starts talking'), findsOneWidget);

    await tester.tap(find.byKey(const Key(NotificationPreferences.eveningKey)));
    await tester.pumpAndSettle();
    await screenshot(tester, 'notifications');

    expect(preferences.getBool(NotificationPreferences.eveningKey), isTrue);
    expect(at(NotificationPreferences.eveningKey).value, isTrue);
    expect(changes, 1);
  });

  Future<void> pump(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      home: NotificationSettingsScreen(preferences: preferences, onChanged: () {}),
    ));
  }

  testWidgets('the iPhone has the Live Activity switch', (tester) async {
    await pump(tester);

    expect(find.byKey(const Key(NotificationPreferences.liveActivityKey)), findsOneWidget);
    expect(find.textContaining('Dynamic Island'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Android explains the status notification instead', (tester) async {
    await pump(tester);

    expect(find.byKey(const Key(NotificationPreferences.liveActivityKey)), findsNothing);
    expect(find.textContaining('keep Echo connected'), findsOneWidget);
    expect(find.textContaining('iPhone'), findsNothing);
  });
}
