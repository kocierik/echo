import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/routine_run.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';

/// "Missed at 07:00: Echo's server was off": a run the server could not make.
String routineMissedLine(RoutineRun run) =>
    "Missed at ${formatTime(run.ranAt)}: Echo's server was off";

/// A routine's run in full: the routine, when it ran, the whole answer (its links open
/// with [openLink], the browser by default), its sources and "Ask about this" (which
/// closes the sheet first; none without [onAskAbout]).
Future<void> showRoutineRunSheet(
  BuildContext context,
  RoutineRun run, {
  required Future<void> Function()? onAskAbout,
  Future<void> Function(Uri)? openLink,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    // Opens at two thirds; dragged up, the result fills the screen
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.66,
      minChildSize: 0.4,
      maxChildSize: 1,
      builder: (context, controller) => RoutineRunSheet(
        run: run,
        onAskAbout: onAskAbout,
        openLink: openLink,
        controller: controller,
      ),
    ),
  );
}

Future<void> _browse(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

final class RoutineRunSheet extends StatelessWidget {
  const RoutineRunSheet({
    required this.run,
    required this.onAskAbout,
    this.openLink,
    this.controller,
    super.key,
  });

  final RoutineRun run;
  final Future<void> Function()? onAskAbout;
  final Future<void> Function(Uri)? openLink;

  /// The draggable sheet's: the list scrolls it up to full screen.
  final ScrollController? controller;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final now = DateTime.now();
    final day = dayOf(run.ranAt) == dayOf(now) ? '' : '${dayLabel(run.ranAt, now)}, ';
    final body = switch (run.status) {
      'skipped' =>
        Text(routineMissedLine(run), style: textTheme.bodyLarge?.copyWith(color: palette.text2)),
      'nothing' =>
        Text('Checked, nothing new', style: textTheme.bodyLarge?.copyWith(color: palette.text2)),
      'failed' =>
        Text(run.text ?? 'Could not run', style: textTheme.bodyLarge?.copyWith(color: palette.red)),
      _ => switch (splitHeadline(run.text ?? '')) {
          (final head?, final rest) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RoutineRunText(head,
                    style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600, height: 1.3),
                    openLink: openLink),
                if (rest.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  RoutineRunText(rest, style: textTheme.bodyLarge, openLink: openLink),
                ],
              ],
            ),
          (null, final rest) => RoutineRunText(rest, style: textTheme.bodyLarge, openLink: openLink),
        },
    };
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: controller == null ? MediaQuery.sizeOf(context).height * 0.85 : double.infinity,
      ),
      child: ListView(
        controller: controller,
        shrinkWrap: controller == null,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        children: [
          Row(
            children: [
              RunAppIcon(run),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(run.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.titleSmall),
                    Text('$day${formatTime(run.ranAt)}',
                        style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          body,
          if (run.sources.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('Sources', style: textTheme.labelLarge?.copyWith(color: palette.text2)),
            const SizedBox(height: 4),
            for (final source in run.sources) RoutineSourceRow(source),
          ],
          const SizedBox(height: 24),
          Text(
            run.appName == null ? run.scheduleText : 'What it does · ${run.scheduleText}',
            style: textTheme.labelMedium?.copyWith(color: palette.text2),
          ),
          if (run.appName != null) ...[
            const SizedBox(height: 2),
            Text(run.instruction, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
          ],
          if (onAskAbout != null && run.status == 'reported' && run.hasText) ...[
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonalIcon(
                key: const Key('run-ask-about'),
                onPressed: () {
                  Navigator.pop(context);
                  unawaited(onAskAbout!());
                },
                icon: const Icon(Icons.chat_bubble_outline, size: 18),
                label: const Text('Ask about this'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// What a run found, as Ask shows an answer: markdown, links that open ([openLink], the
/// browser by default), each found thing on its own line.
final class RoutineRunText extends StatelessWidget {
  const RoutineRunText(this.text, {this.style, this.openLink, super.key});

  final String text;
  final TextStyle? style;
  final Future<void> Function(Uri)? openLink;

  @override
  Widget build(BuildContext context) {
    return MarkdownBody(
      data: text,
      softLineBreak: true,
      onTapLink: (_, href, __) {
        final uri = href == null ? null : Uri.tryParse(href);
        if (uri != null && uri.hasScheme) unawaited((openLink ?? _browse)(uri));
      },
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(p: style),
    );
  }
}

/// A cited page: its title and site; a tap opens it in the browser.
final class RoutineSourceRow extends StatelessWidget {
  const RoutineSourceRow(this.source, {super.key});

  final RoutineSource source;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final url = source.url;
    return InkWell(
      onTap: url == null ? null : () => launchUrl(url, mode: LaunchMode.externalApplication),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(Icons.link, size: 18, color: palette.text2),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(source.title, style: textTheme.bodyMedium),
                  if (url != null)
                    Text(url.host, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A result's first line, when it is a sentence (not a list): shown big, the rest under it.
(String?, String) splitHeadline(String text) {
  final trimmed = text.trim();
  final lines = trimmed.split('\n');
  final first = lines.first.trim();
  if (lines.length < 2 || first.isEmpty || RegExp(r'^([-*•#]|\d+[.)])').hasMatch(first)) {
    return (null, trimmed);
  }
  return (first, lines.skip(1).join('\n').trim());
}

/// The app a result is from, as its emoji in a rounded square; a sparkle for a routine made
/// by voice.
final class RunAppIcon extends StatelessWidget {
  const RunAppIcon(this.run, {this.size = 36, super.key});

  final RoutineRun run;
  final double size;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.accentSoft,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: run.appEmoji != null
          ? Text(run.appEmoji!, style: TextStyle(fontSize: size * 0.5))
          : Icon(Icons.auto_awesome_rounded, size: size * 0.5, color: palette.onAccentSoft),
    );
  }
}
