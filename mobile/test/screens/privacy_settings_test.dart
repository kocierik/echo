import 'package:echo_app/models/device_status.dart';
import 'package:echo_app/models/session_state.dart';
import 'package:echo_app/screens/settings/privacy_settings_screen.dart';
import 'package:echo_app/services/app/app_controller.dart';
import 'package:echo_app/services/app/spoken_language.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/screenshot.dart';

final class _Account implements RetentionApi {
  _Account(this.info);

  AccountInfo info;
  final chosen = <int?>[];

  @override
  Future<AccountInfo> me() async => info;

  @override
  Future<AccountInfo> setAudioRetention(int? days) async {
    chosen.add(days);
    return info = AccountInfo(
      email: info.email, language: info.language, audioRetentionDays: days,
      audioKeptHours: (days ?? 365) * 24, failedAudioKeptDays: info.failedAudioKeptDays,
    );
  }
}

void main() {
  Future<void> pump(WidgetTester tester, RetentionApi? account) async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(
      initialDevice: const DeviceStatus(connectionState: DeviceConnectionState.listening),
      deviceStates: const Stream.empty(),
      initialSession: const SessionState(SessionStatus.loggedIn),
      sessionStates: const Stream.empty(),
      preferences: SharedPreferencesAppPreferences(await SharedPreferences.getInstance()),
    );
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      home: PrivacySettingsScreen(appController: controller, account: account),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('the audio kept is what the server says, and the user chooses it', (tester) async {
    final account = _Account(const AccountInfo(
      email: 'a@b.c', language: 'it', audioKeptHours: 8760, failedAudioKeptDays: 365,
    ));
    await pump(tester, account);
    await screenshot(tester, 'privacy');

    expect(find.text('1 year'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('privacy-completed-audio')));
    await tester.pumpAndSettle();
    expect(find.text('Keep transcribed audio for'), findsOneWidget);
    await tester.tap(find.byKey(const Key('retention-7')));
    await tester.pumpAndSettle();

    expect(account.chosen, [7]);
    expect(find.text('1 week'), findsOneWidget);
    expect(find.text('1 year'), findsOneWidget); // incomplete audio, the server's
  });

  testWidgets('without the account the rows say nothing and do not open', (tester) async {
    await pump(tester, null);
    expect(find.text('—'), findsNWidgets(2));
    await tester.tap(find.byKey(const Key('privacy-completed-audio')));
    await tester.pumpAndSettle();
    expect(find.text('Keep transcribed audio for'), findsNothing);
  });
}
