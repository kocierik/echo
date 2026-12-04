import 'package:flutter/material.dart';

import '../models/saved.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import 'panel.dart';

/// A thing kept with its place (the car): where, since when, the way there, "Found it".
final class SavedPlaceCard extends StatelessWidget {
  const SavedPlaceCard({
    required this.item,
    required this.now,
    required this.onDirections,
    required this.onFound,
    required this.onOpen,
    this.distance,
    this.busy = false,
    super.key,
  });

  final SavedItem item;
  final DateTime now;
  final VoidCallback onDirections;
  final VoidCallback onFound;
  final VoidCallback onOpen;

  /// "650 m away", worked out on the phone when it may already read its position.
  final String? distance;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final place = item.place!;
    final note = keepNote(latestOnly: item.latestOnly, keepDays: item.keepDays);
    return Panel(
      key: Key('saved-place-${item.id}'),
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Expanded(child: Text(item.list, style: textTheme.titleLarge)),
              Text(sinceLabel(item.savedAt, now), style: textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            place.address ?? 'A place without an address',
            style: textTheme.bodyLarge?.copyWith(height: 1.4),
          ),
          if (item.fieldsLine case final fields?)
            Text(fields, style: textTheme.bodyLarge?.copyWith(height: 1.4)),
          if (distance != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(distance!, style: textTheme.bodySmall),
            ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  key: Key('saved-directions-${item.id}'),
                  onPressed: onDirections,
                  child: const Text('Directions'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton(
                  key: Key('saved-found-${item.id}'),
                  onPressed: busy ? null : onFound,
                  child: const Text('Found it'),
                ),
              ),
            ],
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(note, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
          ],
        ],
      ),
    );
  }
}

/// "With Marco, Sat", "Desk drawer, the study · 3 days ago".
String _moment(SavedItem item, DateTime now) {
  final when = _ago(item.savedAt, now);
  final about = item.subtitle;
  return about == null ? when : '$about · $when';
}

String _ago(DateTime at, DateTime now) {
  final days = dayOf(now).difference(dayOf(at)).inDays;
  if (days == 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 7) return '$days days ago';
  return shortDate(at.toLocal());
}

/// A thing as a row: its title, and what it is about with when.
final class SavedItemRow extends StatelessWidget {
  const SavedItemRow({required this.item, required this.now, required this.onTap, super.key});

  final SavedItem item;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      key: Key('saved-item-${item.id}'),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.title, style: textTheme.titleSmall),
              const SizedBox(height: 3),
              Text(
                _moment(item, now),
                maxLines: 2,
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
