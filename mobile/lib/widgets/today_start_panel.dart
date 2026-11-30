import 'package:flutter/material.dart';
import '../theme/app_theme.dart';
import 'echo_tile.dart';
import 'panel.dart';

// Today's first days: the steps to a first conversation, routines to try, a question.

final class TodayStartPanel extends StatelessWidget {
  const TodayStartPanel({
    this.voiceDone = true,
    this.onRecordVoice,
    this.onPair,
    this.onBrowse,
    this.onAsk,
    super.key,
  });

  /// The user's own voice is recorded.
  final bool voiceDone;
  final VoidCallback? onRecordVoice;

  /// No Echo paired yet: pairing is the step to take.
  final VoidCallback? onPair;

  /// The catalog of ready-made routines and assistants.
  final VoidCallback? onBrowse;

  /// Asks Echo what it can do.
  final VoidCallback? onAsk;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    // (key, label, done, the action of the step to take)
    final steps = <(String, String, bool, VoidCallback?)>[
      ('voice', 'Your voice', voiceDone, voiceDone ? null : onRecordVoice),
      ('pair', 'Pair your Echo', onPair == null, onPair),
      ('talk', 'Your first conversation', false, null),
    ];
    final done = steps.where((step) => step.$3).length;
    return Column(
      key: const Key('today-start'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Panel(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(
                header: true,
                child: Text('Your day will fill in here', style: textTheme.titleMedium),
              ),
              const SizedBox(height: 4),
              Text(
                'Conversations, promises and plans appear as you talk.',
                style: textTheme.bodyMedium?.copyWith(color: palette.text2, height: 1.4),
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: done / steps.length,
                  minHeight: 6,
                  backgroundColor: palette.surface2,
                  color: palette.accent,
                  semanticsLabel: 'Getting started',
                ),
              ),
              const SizedBox(height: 4),
              for (final (key, label, isDone, action) in steps)
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Row(
                    children: [
                      Icon(
                        isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked,
                        size: 22,
                        color: isDone ? palette.green : palette.text2,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          style: textTheme.bodyLarge?.copyWith(
                            color: isDone ? palette.text2 : palette.text,
                            decoration: isDone ? TextDecoration.lineThrough : null,
                          ),
                        ),
                      ),
                      if (action != null)
                        FilledButton(
                          key: Key('today-start-$key'),
                          onPressed: action,
                          child: Text(key == 'pair' ? 'Pair' : 'Record'),
                        )
                      else if (!isDone && key == 'talk')
                        Flexible(
                          child: Text('Wear it and talk',
                              textAlign: TextAlign.end,
                              style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        if (onBrowse != null) ...[
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text('Try a routine', style: textTheme.titleMedium),
          ),
          const SizedBox(height: 8),
          EchoTileGrid(tiles: [
            EchoTile(
              key: const Key('today-start-browse'),
              icon: Icons.wb_sunny_outlined,
              title: 'Morning briefing',
              subtitle: 'Plans, promises due and who you will see',
              onTap: onBrowse,
            ),
            EchoTile(
              icon: Icons.groups_outlined,
              title: 'After each meeting',
              subtitle: 'Decisions and who does what',
              onTap: onBrowse,
            ),
          ]),
        ],
        if (onAsk != null) ...[
          const SizedBox(height: 12),
          Panel(
            key: const Key('today-start-ask'),
            onTap: onAsk,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(Icons.chat_bubble_outline_rounded, size: 22, color: palette.accent),
                const SizedBox(width: 12),
                Expanded(child: Text('Ask Echo what it can do', style: textTheme.bodyLarge)),
                Icon(Icons.chevron_right_rounded, color: palette.text2),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
