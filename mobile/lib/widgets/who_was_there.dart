import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/memory.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import 'panel.dart';
import 'who_is_speaking_sheet.dart';

/// One voice heard in a conversation, with every line it said.
@immutable
final class HeardVoice {
  const HeardVoice({
    required this.label,
    required this.lines,
    required this.quote,
    required this.segmentId,
    this.turn,
    this.isSelf = false,
    this.group,
  });

  /// "You", "Marco", "Person 2" or "Other".
  final String label;
  final int lines;

  /// The longest thing it said: enough to tell who it was.
  final String quote;

  /// Where it said [quote] (and the turn when several spoke): what is played, and named
  /// for all its lines.
  final String segmentId;
  final int? turn;
  final bool isSelf;

  /// Not known yet: the voice's number in this conversation.
  final int? group;

  bool get isUnknown => group != null;
}

/// The voices of a conversation in the order they first spoke. Lines of an unknown
/// voice with no number (told apart from nobody) are left out: they cannot be named
/// together.
List<HeardVoice> heardVoices(List<TranscriptLine> lines) {
  // What each voice said: (label, text, segment, turn, is the user, number)
  final byVoice = <String, List<(String, String, String, int?, bool, int?)>>{};
  void add(String? speaker, String? name, int? group, String label, String? text,
      String segmentId, int? turn) {
    final said = cleanTranscript(text ?? '');
    final key = speaker == 'self'
        ? 'self'
        : group != null
            ? 'group $group'
            : name == null
                ? null
                : 'name ${name.replaceAll(RegExp(r'\?$'), '')}';
    if (said.isEmpty || key == null) return;
    (byVoice[key] ??= []).add((label, said, segmentId, turn, speaker == 'self', group));
  }

  for (final line in lines) {
    if (line.turns.isEmpty) {
      add(line.speaker, line.speakerName, line.voiceGroup, line.speakerLabel, line.text,
          line.segmentId, null);
    }
    for (final (i, turn) in line.turns.indexed) {
      add(turn.speaker, turn.speakerName, turn.voiceGroup, turn.speakerLabel, turn.text,
          line.segmentId, i);
    }
  }
  return [
    for (final said in byVoice.values)
      if (said.reduce((a, b) => b.$2.length > a.$2.length ? b : a) case final longest)
        HeardVoice(
          label: said.first.$1.replaceAll(RegExp(r'\?$'), ''),
          lines: said.length,
          quote: longest.$2,
          segmentId: longest.$3,
          turn: longest.$4,
          isSelf: longest.$5,
          group: longest.$6,
        ),
  ];
}

/// "Who was there?": every voice of the conversation, with a few seconds of it to hear;
/// a tap on a name names all the lines of one Echo does not know, "Change" those of one it
/// got wrong.
final class WhoWasTherePanel extends StatelessWidget {
  const WhoWasTherePanel({
    required this.voices,
    required this.names,
    required this.onName,
    required this.onHear,
    this.playing,
    super.key,
  });

  final List<HeardVoice> voices;

  /// People mentioned in the conversation: the likeliest names.
  final List<String> names;

  /// A choice, or null for "Someone else…" (the full sheet).
  final void Function(HeardVoice voice, VoiceChoice? choice) onName;

  /// Plays the voice, or stops it when it is the one [playing].
  final void Function(HeardVoice voice) onHear;

  /// The label of the voice being heard.
  final String? playing;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final known = {
      for (final v in voices)
        if (!v.isUnknown) v.label
    };
    final suggested = [
      for (final n in names)
        if (!known.contains(n)) n
    ].take(3);
    Widget dot(Color color) => Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        );
    Widget chip(String label, VoidCallback onPressed, {Key? key}) => ActionChip(
          key: key,
          label: Text(label),
          onPressed: onPressed,
          shape: const StadiumBorder(),
          side: BorderSide(color: palette.text2.withValues(alpha: 0.3)),
          backgroundColor: palette.surface,
        );

    return PanelSection(
      key: const Key('who-was-there'),
      title: 'Who was there?',
      children: [
        for (final voice in voices)
          Padding(
            key: Key('heard-voice-${voice.label}'),
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    dot(voice.isSelf
                        ? palette.accent
                        : voice.isUnknown
                            ? palette.text2
                            : palette.green),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${voice.label} · ${voice.lines} line${voice.lines == 1 ? '' : 's'}',
                        style: textTheme.titleSmall,
                      ),
                    ),
                    if (!voice.isUnknown)
                      TextButton(
                        key: Key('heard-voice-${voice.label}-change'),
                        onPressed: () => onName(voice, null),
                        child: Text('Change', semanticsLabel: 'Change who ${voice.label} is'),
                      ),
                    IconButton(
                      key: Key('heard-voice-${voice.label}-hear'),
                      tooltip:
                          playing == voice.label ? 'Stop' : 'Hear ${voice.label}',
                      icon: Icon(
                        playing == voice.label
                            ? CupertinoIcons.stop_circle
                            : CupertinoIcons.play_circle,
                      ),
                      onPressed: () => onHear(voice),
                    ),
                  ],
                ),
                if (voice.isUnknown) ...[
                  Padding(
                    padding: const EdgeInsets.only(left: 20, top: 2),
                    child: Text(
                      '“${voice.quote}”',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(left: 20, top: 8),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final name in suggested)
                          chip(name,
                              () => onName(voice, VoiceChoice.named(name)),
                              key: Key('heard-voice-${voice.label}-$name')),
                        chip('Me', () => onName(voice, const VoiceChoice.me()),
                            key: Key('heard-voice-${voice.label}-me')),
                        chip('Someone else…', () => onName(voice, null),
                            key: Key('heard-voice-${voice.label}-other')),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}
