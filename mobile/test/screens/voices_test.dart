import 'dart:async';
import 'dart:typed_data';

import 'package:echo_app/models/memory.dart';
import 'package:echo_app/models/person.dart';
import 'package:echo_app/models/voice.dart';
import 'package:echo_app/screens/conversation_detail_screen.dart';
import 'package:echo_app/screens/settings/voice_settings_screen.dart';
import 'package:echo_app/services/api/api_exception.dart';
import 'package:echo_app/services/api/api_service.dart';
import 'package:echo_app/services/phone/natural_voice.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_memory_api.dart';
import '../support/screenshot.dart';

final class _VoiceMemoryApi extends FakeMemoryApi implements VoiceApi {
  _VoiceMemoryApi({super.details});

  final named = <(String, bool, String?, String?)>[];
  final rejected = <String>[];
  final deleted = <String>[];
  final enrollments = <String>[];
  VoiceProfiles profiles =
      const VoiceProfiles(fingerprintsEnabled: true, items: []);

  @override
  Future<VoiceProfiles> getVoiceProfiles() async => profiles;

  @override
  Future<VoiceEnrollment> enrollOwnVoice(
      DateTime startedAt, DateTime endedAt) async {
    final status = enrollments.isEmpty ? 'waiting' : 'done';
    enrollments.add(status);
    return VoiceEnrollment(status: status, segments: status == 'done' ? 3 : 0);
  }

  @override
  Future<void> deleteVoiceProfile(String id) async {
    deleted.add(id);
    profiles = VoiceProfiles(
      fingerprintsEnabled: true,
      items: profiles.items.where((v) => v.id != id).toList(),
    );
  }

  @override
  Future<int> nameVoice(String segmentId,
      {bool isSelf = false,
      String? personId,
      String? name,
      int? turn,
      bool wholeVoice = false}) async {
    named.add((segmentId, isSelf, personId, name));
    namedTurns.add(turn);
    if (wholeVoice) wholeVoices.add(segmentId);
    return 2;
  }

  /// The namings meant for every line of the voice.
  final wholeVoices = <String>[];

  @override
  Future<Uint8List> voiceSample(String segmentId, {int? turn}) async {
    if (audioGone) {
      throw const ApiException(
          statusCode: 404, code: 'not_found', message: 'gone', retryable: false);
    }
    samples.add((segmentId, turn));
    return Uint8List(0);
  }

  final dismissed = <(String, int)>[];

  @override
  Future<void> dismissVoiceQuestion(String conversationId, int group) async =>
      dismissed.add((conversationId, group));

  bool audioGone = false;
  final samples = <(String, int?)>[];

  /// The turn each naming was for (null: the whole segment).
  final namedTurns = <int?>[];

  @override
  Future<void> rejectVoice(String segmentId) async => rejected.add(segmentId);

  /// What the wearable's transcription has so far, newest checks see more.
  List<String> heard = const [];

  @override
  Future<List<String>> heardSince(DateTime since) async => heard;
}

/// Plays until stopped.
final class _Playback implements AudioPlayback {
  Completer<void>? _playing;
  int played = 0;

  @override
  Future<void> play(Uint8List mp3) {
    played++;
    return (_playing = Completer<void>()).future;
  }

  @override
  Future<void> stop() async {
    _playing?.complete();
    _playing = null;
  }
}

TranscriptLine _line(String id,
        {String? speaker, String? name, String? match}) =>
    TranscriptLine(
      segmentId: id,
      recordedAt: DateTime(2026, 10, 14, 12, 30),
      status: 'completed',
      text: '[Others] Ti mando il preventivo.',
      speaker: speaker ?? 'other',
      speakerName: name,
      voiceMatch: match,
    );

void main() {
  test('a line is labelled with the recognised voice', () {
    expect(_line('a', speaker: 'self').speakerLabel, 'You');
    expect(_line('a').speakerLabel, 'Other');
    expect(_line('a', name: 'Marco', match: 'auto').speakerLabel, 'Marco');
    expect(
        _line('a', name: 'Marco', match: 'suggested').speakerLabel, 'Marco?');
    expect(_line('a', name: 'Marco', match: 'suggested').isSuggestion, isTrue);
  });

  group('transcript', () {
    late _VoiceMemoryApi api;
    late _Playback playback;

    setUp(() {
      playback = _Playback();
      api = _VoiceMemoryApi(details: {
        'c1': ConversationDetail(
          card: card('c1', startedAt: DateTime(2026, 10, 14, 12, 30)),
          lines: [
            _line('s1', name: 'Marco', match: 'suggested'),
            _line('s2'),
          ],
          entities: const [],
        ),
      })
        ..people = [const PersonSummary(id: 'p1', name: 'Ada Lovelace')];
    });

    Future<void> openTranscript(WidgetTester tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ConversationDetailScreen(
            conversationId: 'c1', api: api, playback: playback),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
    }

    testWidgets('a suggested voice is confirmed or rejected', (tester) async {
      await openTranscript(tester);
      expect(find.text('Marco?'), findsOneWidget);

      await tester.tap(find.byKey(const Key('voice-yes-s1')));
      await tester.pumpAndSettle();
      expect(api.named.single, ('s1', false, null, 'Marco'));
      expect(find.text('Also recognised in 2 more lines.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('voice-no-s1')));
      await tester.pumpAndSettle();
      expect(api.rejected, ['s1']);
    });

    testWidgets('who is speaking: a person, me, or a new name', (tester) async {
      await openTranscript(tester);

      await tester.tap(find.byKey(const Key('speaker-s2')));
      await tester.pumpAndSettle();
      expect(find.text('Who is speaking?'), findsOneWidget);
      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s2', false, 'p1', null));

      await tester.tap(find.byKey(const Key('speaker-s2')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('voice-me')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s2', true, null, null));

      await tester.tap(find.byKey(const Key('speaker-s2')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('voice-new-name')), 'Giulia');
      await tester.pump();
      await tester.tap(find.byKey(const Key('voice-save-name')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s2', false, null, 'Giulia'));
    });

    testWidgets('several voices in a line: each block is named by itself', (tester) async {
      api.details['c1'] = ConversationDetail(
        card: card('c1', startedAt: DateTime(2026, 10, 14, 12, 30)),
        lines: [
          TranscriptLine(
            segmentId: 's3',
            recordedAt: DateTime(2026, 10, 14, 12, 31),
            status: 'completed',
            text: '[You] Hai i numeri? Sì, eccoli.',
            speaker: 'self',
            turns: const [
              Turn(speaker: 'self', text: 'Hai i numeri?'),
              Turn(speaker: 'other', text: 'Sì, eccoli.'),
            ],
          ),
        ],
        entities: const [],
      );
      await openTranscript(tester);

      // The second block: someone nobody named yet
      await tester.tap(find.byKey(const Key('turn-speaker-s3-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s3', false, 'p1', null));
      expect(api.namedTurns.last, 1);

      // The name on top is the first block's
      await tester.tap(find.byKey(const Key('speaker-s3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('voice-me')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s3', true, null, null));
      expect(api.namedTurns.last, 0);
    });

    testWidgets('who was there: one tap names every line of an unknown voice',
        (tester) async {
      TranscriptLine said(String id, String text, int? group, {String speaker = 'other'}) =>
          TranscriptLine(
            segmentId: id,
            recordedAt: DateTime(2026, 10, 14, 12, 31),
            status: 'completed',
            text: text,
            speaker: speaker,
            speakerName: group == null ? null : 'Person $group',
            voiceGroup: group,
          );
      api.details['c1'] = ConversationDetail(
        card: card('c1', startedAt: DateTime(2026, 10, 14, 12, 30)),
        lines: [
          said('s1', '[You] Allora, la demo?', null, speaker: 'self'),
          said('s2', 'Ciao.', 2),
          TranscriptLine(
            segmentId: 's3',
            recordedAt: DateTime(2026, 10, 14, 12, 32),
            status: 'completed',
            text: 'Va bene. Sì.',
            speaker: 'self',
            turns: const [
              Turn(speaker: 'self', text: 'Va bene.'),
              Turn(speaker: 'other', speakerName: 'Person 3', voiceGroup: 3, text: 'Sì.'),
            ],
          ),
          said('s4', 'La demo resta martedì, lo dico io al cliente.', 2),
        ],
        entities: const [MemoryEntity(id: 'e1', type: 'person', name: 'Sara')],
      );
      await openTranscript(tester);
      await screenshot(tester, 'who-was-there');

      expect(find.text('Who was there?'), findsOneWidget);
      expect(find.text('You · 2 lines'), findsOneWidget);
      expect(find.text('Person 2 · 2 lines'), findsOneWidget);
      expect(find.text('“La demo resta martedì, lo dico io al cliente.”'), findsOneWidget);

      await tester.tap(find.byKey(const Key('heard-voice-Person 2-Sara')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s4', false, null, 'Sara'));
      expect(api.namedTurns.last, isNull);
      expect(api.wholeVoices.last, 's4');
      await tester.pump(const Duration(seconds: 5)); // the snack bar goes
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('heard-voice-Person 3-me')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('heard-voice-Person 3-me')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s3', true, null, null));
      expect(api.namedTurns.last, 1);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('heard-voice-Person 3-other')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('heard-voice-Person 3-other')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ada Lovelace'));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s3', false, 'p1', null));
    });

    testWidgets('who was there: a wrong name is changed on every line of the voice',
        (tester) async {
      await openTranscript(tester);
      await tester.tap(find.byKey(const Key('heard-voice-Marco-change')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('voice-me')));
      await tester.pumpAndSettle();
      expect(api.named.last, ('s1', true, null, null));
      expect(api.wholeVoices, ['s1']);
      await tester.pump(const Duration(seconds: 5)); // the snack bar goes
      await tester.pumpAndSettle();
    });

    testWidgets('who was there: a voice is heard, and stopped', (tester) async {
      await openTranscript(tester);
      final hear = find.byKey(const Key('heard-voice-Marco-hear'));
      await tester.tap(hear);
      await tester.pumpAndSettle();
      expect(api.samples, [('s1', null)]);
      expect(playback.played, 1);
      expect(find.byTooltip('Stop'), findsOneWidget);

      await tester.tap(hear);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Hear Marco'), findsOneWidget);
      expect(playback.played, 1);

      api.audioGone = true;
      await tester.tap(hear);
      await tester.pumpAndSettle();
      expect(find.text('The audio of this voice is no longer kept.'), findsOneWidget);
      expect(find.byTooltip('Hear Marco'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });

    testWidgets('who is this: asked under the summary, named or left', (tester) async {
      TranscriptLine said(String id, String text, int group) => TranscriptLine(
            segmentId: id,
            recordedAt: DateTime(2026, 10, 14, 12, 31),
            status: 'completed',
            text: '[Others] $text',
            speaker: 'other',
            speakerName: 'Person $group',
            voiceGroup: group,
          );
      api.profiles = const VoiceProfiles(fingerprintsEnabled: true, items: [
        VoiceProfile(id: 'v1', name: 'You', isSelf: true, sampleCount: 1),
        VoiceProfile(id: 'v2', name: 'Luca', isSelf: false, sampleCount: 0),
      ]);
      api.details['c1'] = ConversationDetail(
        card: card('c1', startedAt: DateTime(2026, 10, 14, 12, 30)),
        lines: [
          said('s1', 'Ti faccio io il referral per quel posto.', 2),
          said('s2', 'Ciao.', 3),
        ],
        entities: const [],
        voiceQuestions: const [
          VoiceQuestion(group: 2, about: 'Offered a referral for a job'),
          VoiceQuestion(group: 9, about: 'Not in the transcript any more'),
        ],
      );
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ConversationDetailScreen(conversationId: 'c1', api: api, playback: playback),
      ));
      await tester.pumpAndSettle();
      await screenshot(tester, 'who-is-this');

      expect(find.text('Offered a referral for a job'), findsOneWidget);
      expect(find.text('Not in the transcript any more'), findsNothing);

      final luca = find.byKey(const Key('voice-question-2-Luca'));
      await tester.ensureVisible(luca);
      await tester.tap(luca);
      await tester.pumpAndSettle();
      expect(api.named.last, ('s1', false, null, 'Luca'));
      expect(api.wholeVoices, ['s1']);
      expect(
        find.text('Also recognised in 2 more lines. The summary follows in a few minutes.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      final dismiss = find.byKey(const Key('voice-question-2-dismiss'));
      await tester.ensureVisible(dismiss);
      await tester.tap(dismiss);
      await tester.pumpAndSettle();
      expect(api.dismissed, [('c1', 2)]);
    });

    testWidgets('no speaker actions without the voice api', (tester) async {
      final plain = FakeMemoryApi(details: api.details);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: ConversationDetailScreen(conversationId: 'c1', api: plain),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('voice-yes-s1')), findsNothing);
      await tester.tap(find.byKey(const Key('speaker-s2')));
      await tester.pumpAndSettle();
      expect(find.text('Who is speaking?'), findsNothing);
    });
  });

  group('voices settings', () {
    testWidgets('lists the own voice and the people, and deletes one',
        (tester) async {
      final api = _VoiceMemoryApi()
        ..profiles = const VoiceProfiles(fingerprintsEnabled: true, items: [
          VoiceProfile(id: 'me', name: 'You', isSelf: true, sampleCount: 4),
          VoiceProfile(id: 'v1', name: 'Marco', isSelf: false, sampleCount: 1),
        ]);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: VoiceSettingsScreen(api: api),
      ));
      await tester.pumpAndSettle();

      expect(find.text('Recorded'), findsOneWidget);
      expect(find.textContaining('Learned from 4 segments'), findsOneWidget);
      expect(find.text('Marco'), findsOneWidget);

      await tester.tap(find.byKey(const Key('voice-delete-v1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('voice-delete-confirm')));
      await tester.pumpAndSettle();
      expect(api.deleted, ['v1']);
      expect(find.text('Marco'), findsNothing);
    });

    testWidgets('says when the server cannot recognise voices', (tester) async {
      final api = _VoiceMemoryApi()
        ..profiles = const VoiceProfiles(fingerprintsEnabled: false, items: []);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: VoiceSettingsScreen(api: api),
      ));
      await tester.pumpAndSettle();
      expect(
          find.text('Voice recognition is off on the server'), findsOneWidget);
      expect(find.text('Not recorded yet'), findsOneWidget);
    });

    testWidgets('while reading, what Echo hears shows up', (tester) async {
      final api = _VoiceMemoryApi()..heard = ['Ciao, questa è la mia voce.'];
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: VoiceEnrollmentScreen(
          api: api,
          heardEvery: const Duration(seconds: 1),
          wait: (_) async {},
        ),
      ));

      await tester.tap(find.byKey(const Key('enroll-start')));
      await tester.pump();
      expect(find.textContaining('Nothing yet'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('“Ciao, questa è la mia voce.”'), findsOneWidget);

      await tester.pumpWidget(const SizedBox()); // the timers stop with the screen
    });

    testWidgets('recording the own voice waits for the server, then reports',
        (tester) async {
      final api = _VoiceMemoryApi();
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: VoiceEnrollmentScreen(
          api: api,
          minimumReading: Duration.zero,
          wait: (_) async {},
        ),
      ));

      await tester.tap(find.byKey(const Key('enroll-start')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('enroll-done')));
      await tester.pumpAndSettle();

      expect(api.enrollments, ['waiting', 'done']);
      expect(find.text('Echo learned your voice from 3 segments.'),
          findsOneWidget);
      expect(find.byKey(const Key('enroll-close')), findsOneWidget);
    });
  });
}
