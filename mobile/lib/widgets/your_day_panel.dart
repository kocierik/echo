import 'package:flutter/material.dart';
import '../models/photo.dart';
import '../models/memory.dart';
import '../models/today_insights.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import 'coming_up_today.dart';
import 'conversation_card.dart';
import 'echo_grouped.dart';
import 'photo_thumbnail.dart';
import 'sections.dart';
import 'today_sections.dart' show dayTotals, peopleLine;

// Your day on one timeline: what was said and photographed, and what comes next.

final class _SeeAllRow extends StatelessWidget {
  const _SeeAllRow({required this.label, required this.onTap, this.actionKey});

  final String label;
  final VoidCallback onTap;
  final Key? actionKey;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return InkWell(
      key: actionKey,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 44),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(label, style: TextStyle(color: palette.accent, fontSize: 15)),
          ),
        ),
      ),
    );
  }
}

final class _Inset extends StatelessWidget {
  const _Inset({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12), child: child);
}

/// "Your day": the totals, who was there, and the day on one timeline: today's
/// conversations, the one being recorded ("Now"), then what the calendar still holds.
/// It scrolls within [maxHeight], opened at its end, so Today keeps its length on a
/// day of twenty conversations.
final class YourDayPanel extends StatelessWidget {
  const YourDayPanel({
    required this.loading,
    required this.conversations,
    required this.error,
    required this.recording,
    required this.onRetry,
    required this.onOpen,
    required this.onSeeAll,
    this.upcoming = const [],
    this.recap,
    this.maxHeight = 320,
    this.loadPhoto,
    this.now,
    this.liveLines = const [],
    super.key,
  });

  final bool loading;

  /// For how long the conversation going on has lasted.
  final DateTime? now;

  /// The last lines heard in the conversation going on, (who, what), oldest first.
  final List<(String, String)> liveLines;

  /// The image of a photo row (no thumbnail without it).
  final PhotoSourceLoader? loadPhoto;

  /// Today's conversations, newest first.
  final List<ConversationCard> conversations;
  final String? error;

  /// The wearable is listening right now.
  final bool recording;
  final VoidCallback onRetry;
  final void Function(ConversationCard conversation) onOpen;
  final VoidCallback onSeeAll;

  /// The calendar's events still to come today, after "Now".
  final List<TodayEvent> upcoming;

  /// What was said last time with the event starting soon.
  final ComingUp? recap;

  /// The timeline scrolls within this height.
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    // The others are in "See the whole day", under "Other moments"
    final shown = conversations.where((c) => c.relevant).toList();
    final finished = shown.where((c) => !c.isOpen).toList().reversed.toList();
    final open = conversations.where((c) => c.isOpen).toList();
    final people = peopleLine(shown);
    final at = now ?? DateTime.now();
    final ready = !loading && error == null && shown.isNotEmpty;
    return EchoGroup(
      key: const Key('your-day'),
      header: 'Your day',
      children: [
        if (ready)
          _Inset(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(dayTotals(shown), style: textTheme.bodySmall),
                if (people != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      people,
                      key: const Key('recap-line'),
                      style: textTheme.bodyMedium?.copyWith(color: palette.text2),
                    ),
                  ),
              ],
            ),
          ),
        if (loading)
          const _Inset(
              child: SectionLoading(key: Key('recap-loading'), label: "Loading today's conversations"))
        else if (error != null)
          _Inset(
              child: SectionError(
                  message: error!, retryKey: const Key('recap-retry'), onRetry: onRetry))
        else if (shown.isEmpty && upcoming.isEmpty)
          _Inset(
              child: SectionEmpty(
                  message: conversations.isEmpty
                      ? 'No conversations yet today.'
                      : 'Only short moments so far today.'))
        else
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            // Reversed: it opens at its end (now and what is next), older above
            child: ListView(
              key: const Key('today-timeline'),
              reverse: true,
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final event in upcoming.reversed)
                  _Inset(
                    child: _TimelineRow(
                      label: event.allDay
                          ? 'Today'
                          : event.isUnderWay(at)
                              ? 'Now'
                              : formatTime(event.start),
                      child: _UpcomingBlock(
                        event: event,
                        recap: recap != null && recap!.title == event.title ? recap!.recap : null,
                      ),
                    ),
                  ),
                for (final conversation in open.reversed)
                  _Inset(
                    child: _NowRow(
                      conversation: conversation,
                      recording: recording,
                      now: now,
                      liveLines: liveLines,
                      onTap: () => onOpen(conversation),
                    ),
                  ),
                for (final conversation in finished.reversed)
                  _Inset(
              child: _TimelineRow(
                label: formatTime(conversation.startedAt),
                child: conversation.isPhoto && loadPhoto != null
                    ? _PhotoBlock(
                        conversation: conversation,
                        loadPhoto: loadPhoto!,
                        onTap: () => onOpen(conversation),
                      )
                    : _ConversationBlock(
                        conversation: conversation,
                        onTap: () => onOpen(conversation),
                      ),
              ),
            ),
              ],
            ),
          ),
        _SeeAllRow(
            actionKey: const Key('recap-see-all'), label: 'See the whole day', onTap: onSeeAll),
      ],
    );
  }
}

/// An event still to come: azure, with what was said last time under the one soon.
final class _UpcomingBlock extends StatelessWidget {
  const _UpcomingBlock({required this.event, this.recap});

  final TodayEvent event;
  final String? recap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(event.title,
              style: textTheme.bodyLarge?.copyWith(
                  color: palette.accent, fontWeight: FontWeight.w600)),
          if (recap != null)
            Text(recap!,
                style: textTheme.bodySmall?.copyWith(color: palette.text2)),
        ],
      ),
    );
  }
}

/// A time on the left, its conversation on the right.
final class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          // Grows with the text size: "09:00" never splits in two
          width: MediaQuery.textScalerOf(context).scale(46),
          child: Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              label,
              style: textTheme.labelSmall?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(child: child),
      ],
    );
  }
}

/// A conversation as a block on the timeline: blue when it left something to
/// do, a single line when it was short and with nobody in particular.
final class _ConversationBlock extends StatelessWidget {
  const _ConversationBlock({required this.conversation, required this.onTap});

  final ConversationCard conversation;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final c = conversation;
    final title = conversationTitle(c);
    final duration = c.duration.inMinutes > 0 ? formatDuration(c.duration) : null;
    final place = c.place?.label;
    final brief = c.people.isEmpty &&
        c.taskCount == 0 &&
        place == null &&
        c.duration < const Duration(minutes: 10);
    final marked = c.taskCount > 0;
    final color = marked ? palette.accentSoft : palette.surface2;
    // text2 is under 4.5:1 on surface2
    final muted = marked ? palette.onAccentSoft : palette.text;
    final meta = [
      if (c.people.isNotEmpty) c.people.take(2).join(', '),
      // Where it happened, when Places visited is on: "Cena con Marco — Trattoria da Mario"
      if (place != null) place,
      if (duration != null) duration,
      // Said in words too: the blue tint alone means nothing to VoiceOver or to colour blindness
      if (c.taskCount > 0) c.taskCount == 1 ? '1 task' : '${c.taskCount} tasks',
    ];
    final radius = BorderRadius.circular(AppTheme.tileRadius);
    return Semantics(
      button: true,
      label: [title, ...meta].join(', '),
      excludeSemantics: true,
      child: Material(
        color: color,
        borderRadius: radius,
        child: InkWell(
          key: Key('day-${c.id}'),
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: brief
                ? Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleSmall,
                        ),
                      ),
                      if (duration != null) ...[
                        const SizedBox(width: 8),
                        Text(duration, style: textTheme.bodySmall?.copyWith(color: muted)),
                      ],
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                      if (c.summary case final summary?) ...[
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(color: muted),
                        ),
                      ],
                      if (meta.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          meta.join('   '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(color: muted),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

/// A photo on its own in the day: its thumbnail, "Photo: <title>" and what it showed.
final class _PhotoBlock extends StatelessWidget {
  const _PhotoBlock({required this.conversation, required this.loadPhoto, required this.onTap});

  final ConversationCard conversation;
  final PhotoSourceLoader loadPhoto;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final c = conversation;
    final title = c.title == null ? 'Photo' : 'Photo: ${c.title}';
    final radius = BorderRadius.circular(AppTheme.tileRadius);
    return Semantics(
      button: true,
      label: [title, if (c.summary != null) c.summary!].join(', '),
      excludeSemantics: true,
      child: Material(
        color: palette.surface2,
        borderRadius: radius,
        child: InkWell(
          key: Key('day-${c.id}'),
          borderRadius: radius,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox.square(
                    dimension: 48,
                    child: FutureBuilder<PhotoImageSource>(
                      future: loadPhoto(c.photoId!),
                      builder: (context, snapshot) {
                        final source = snapshot.data;
                        if (source == null) return ColoredBox(color: palette.surface2);
                        return Image.network(
                          source.url.toString(),
                          key: Key('day-photo-${c.photoId}'),
                          headers: source.headers,
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) =>
                              ColoredBox(color: palette.surface2),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.titleSmall,
                      ),
                      if (c.summary case final summary?) ...[
                        const SizedBox(height: 2),
                        Text(
                          summary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.bodySmall?.copyWith(color: palette.text),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "Now ——— Recording": the conversation still going.
/// The conversation going on: for how long, who is there, its title and the last line
/// heard (what Today's card on top used to show).
final class _NowRow extends StatelessWidget {
  const _NowRow({
    required this.conversation,
    required this.recording,
    required this.now,
    required this.liveLines,
    required this.onTap,
  });

  final ConversationCard conversation;
  final bool recording;
  final DateTime? now;
  final List<(String, String)> liveLines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final style = textTheme.labelSmall?.copyWith(
      color: palette.accent,
      fontWeight: FontWeight.w600,
    );
    final label = recording ? 'Recording' : 'In progress';
    final going = now?.difference(conversation.startedAt);
    final title = conversation.title;
    final people = conversation.people;
    return Semantics(
      button: true,
      label: 'Conversation going on now, ${label.toLowerCase()}',
      child: InkWell(
        key: const Key('day-now'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      going != null && going.inMinutes > 0
                          ? 'Now · ${formatDuration(going)}'
                          : 'Now',
                      style: style,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Container(height: 2, color: palette.accent)),
                  const SizedBox(width: 8),
                  Flexible(child: Text(label, style: style, textAlign: TextAlign.end)),
                ],
              ),
              if (title != null) ...[
                const SizedBox(height: 4),
                Text(title, style: textTheme.titleSmall),
              ],
              if (people.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text('with ${people.join(', ')}', style: textTheme.bodySmall),
              ],
              // The live transcript: the last lines, one each, who said it first
              if (liveLines.isNotEmpty) const SizedBox(height: 4),
              for (final (i, (who, what)) in liveLines.indexed)
                Text.rich(
                  key: Key('day-now-line-$i'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text: '$who  ',
                        style: textTheme.labelSmall?.copyWith(color: palette.text2),
                      ),
                      TextSpan(text: what),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Echo is working on it": voice requests and photos until their answer arrives.
