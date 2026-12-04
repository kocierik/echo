import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/echo_app.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';
import 'app_tile.dart';

/// A catalog app before it is installed, as a store page: its icon and Get, when it
/// runs, its category and what it needs, an example of what it gives, then what each
/// part does and the description.
class AppPageScreen extends StatefulWidget {
  const AppPageScreen({
    required this.entry,
    required this.installed,
    required this.onGet,
    required this.onOpen,
    super.key,
  });

  final CatalogApp entry;
  final bool installed;
  final Future<void> Function() onGet;
  final VoidCallback onOpen;

  @override
  State<AppPageScreen> createState() => _AppPageScreenState();
}

class _AppPageScreenState extends State<AppPageScreen> {
  bool _busy = false;

  Future<void> _get() async {
    setState(() => _busy = true);
    // The app opens on top of this page once installed
    await widget.onGet();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final entry = widget.entry;
    final runs = entry.parts.where((p) => p.kind != 'chat').toList();
    final runsLabel = runs.isEmpty
        ? 'In chat'
        : runs.any((p) => p.kind == 'after_conversation')
            ? 'After talks'
            : runs.first.when ?? '';
    Widget info(String label, String value, String note) => Expanded(
          child: Column(
            children: [
              Text(label, style: textTheme.labelSmall?.copyWith(color: palette.text2)),
              const SizedBox(height: 4),
              Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.titleSmall?.copyWith(color: palette.text2, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(note,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.labelSmall?.copyWith(color: palette.text2)),
            ],
          ),
        );
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(),
      body: ListView(
        // Pushed over the tab bar: its height is in the bottom padding
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppIcon(emoji: entry.emoji, size: 108),
                const SizedBox(width: 16),
                Expanded(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 108),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(entry.name,
                            style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
                        const SizedBox(height: 2),
                        Text(entry.summary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                        const SizedBox(height: 10),
                        widget.installed
                            ? AppGetButton(key: const Key('app-page-open'), label: 'Open', onPressed: () {
                                Navigator.of(context).pop();
                                widget.onOpen();
                              })
                            : FilledButton(
                                key: const Key('app-page-get'),
                                onPressed: _busy ? null : () => unawaited(_get()),
                                style: FilledButton.styleFrom(minimumSize: const Size(88, 36)),
                                child: _busy
                                    ? const SizedBox.square(
                                        dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Text('Get'),
                              ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 0),
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.symmetric(horizontal: BorderSide(color: palette.border, width: 0.5)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: IntrinsicHeight(
                  child: Row(
                    children: [
                      info('Runs', runsLabel, runs.length > 1 ? 'and at a time' : ' '),
                      VerticalDivider(color: palette.border, width: 1),
                      info('Category', entry.category, 'by Echo'),
                      VerticalDivider(color: palette.border, width: 1),
                      info('Needs', entry.needs.isEmpty ? 'Nothing' : entry.needs.first.split(',').first,
                          entry.needs.isEmpty ? 'works as is' : 'to connect'),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (entry.example.isNotEmpty) ...[
            const BlockLabel('Example'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Panel(
                key: const Key('app-page-example'),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (index, line) in entry.example.indexed)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(line,
                            style: index == 0
                                ? textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)
                                : textTheme.bodyMedium),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const BlockLabel('What it does'),
          for (final (index, part) in entry.parts.indexed)
            PanelListRow(
              index: index,
              count: entry.parts.length,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      switch (part.kind) {
                        'chat' => 'In chat',
                        _ => part.when ?? '',
                      },
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: 2),
                    Text(part.text, style: textTheme.bodySmall?.copyWith(color: palette.text2, height: 1.35)),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
            child: Text(entry.description, style: textTheme.bodyMedium?.copyWith(height: 1.45)),
          ),
        ],
      ),
    );
  }
}
