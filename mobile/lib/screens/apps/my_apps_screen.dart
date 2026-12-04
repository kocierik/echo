import 'package:flutter/material.dart';

import '../../models/echo_app.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import 'app_tile.dart';

/// The user's apps, installed or made: one row each, opening the app.
class MyAppsScreen extends StatelessWidget {
  const MyAppsScreen({required this.apps, required this.onOpen, super.key});

  final List<EchoApp> apps;
  final Future<void> Function(EchoApp app) onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(title: const Text('Your apps')),
      body: apps.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No apps yet. Get one from Apps, or make your own with +.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(color: palette.text2),
                ),
              ),
            )
          : ListView(
              padding: EdgeInsets.fromLTRB(0, 12, 0, MediaQuery.paddingOf(context).bottom + 12),
              children: [
                for (final (index, app) in apps.indexed)
                  PanelListRow(
                    index: index,
                    count: apps.length,
                    child: ListTile(
                      key: Key('my-app-${app.id}'),
                      leading: AppIcon(emoji: app.emoji, size: 40),
                      title: Text(app.name),
                      subtitle: Text(
                        app.summary.isNotEmpty
                            ? app.summary
                            : '${app.routines.length} routine${app.routines.length == 1 ? '' : 's'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () async {
                        Navigator.of(context).pop();
                        await onOpen(app);
                      },
                    ),
                  ),
              ],
            ),
    );
  }
}
