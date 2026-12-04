import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/assistant.dart';
import '../../models/echo_app.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/apps_api.dart';
import '../../services/api/routines_api.dart';
import '../../theme/app_theme.dart';
import 'app_page_screen.dart';
import 'app_tile.dart';
import 'apps_screen.dart';
import 'installed_app_screen.dart';

/// Today → "Apps for you": the catalog's apps the user does not have yet, as cards in a row
/// that scrolls, App Store style: a tap opens the app's page, Get installs it. Nothing
/// shows until they are read, nor when the user has them all.
class AppsForYou extends StatefulWidget {
  const AppsForYou({
    required this.apps,
    required this.routines,
    this.onOpenChat,
    this.onChanged,
    this.onOpenResults,
    super.key,
  });

  final AppsApi apps;
  final RoutinesApi routines;
  final void Function(ChatAssistant assistant)? onOpenChat;
  final VoidCallback? onChanged;
  final void Function(String routineId)? onOpenResults;

  @override
  State<AppsForYou> createState() => _AppsForYouState();
}

class _AppsForYouState extends State<AppsForYou> {
  List<CatalogApp> _offered = const [];
  final _installing = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final catalog = await widget.apps.appCatalog();
      final mine = await widget.apps.listApps();
      // An app made by the user has no catalog key: it hides nothing
      final keys = {for (final app in mine) if (app.catalogKey case final key?) key};
      final ids = {for (final app in mine) app.id};
      final offered = [
        for (final entry in catalog.apps)
          if (!keys.contains(entry.key) && !ids.contains(entry.appId)) entry,
      ]..sort((a, b) => (b.featured ? 1 : 0) - (a.featured ? 1 : 0));
      if (mounted) setState(() => _offered = offered);
    } catch (_) {
      // Today stays as it is without them
    }
  }

  Future<void> _openInstalled(EchoApp app) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => InstalledAppScreen(
        app: app,
        apps: widget.apps,
        routines: widget.routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _get(CatalogApp entry) async {
    setState(() => _installing.add(entry.key));
    try {
      final app = await widget.apps.installApp(entry.key);
      widget.onChanged?.call();
      if (mounted) await _openInstalled(app);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(userMessage(error, 'Could not get the app.'))));
      }
    } finally {
      if (mounted) setState(() => _installing.remove(entry.key));
    }
  }

  Future<void> _page(CatalogApp entry) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AppPageScreen(
        entry: entry,
        installed: false,
        onGet: () => _get(entry),
        onOpen: () {},
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _store() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AppsScreen(
        apps: widget.apps,
        routines: widget.routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
      ),
    ));
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (_offered.isEmpty) return const SizedBox.shrink();
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Column(
      key: const Key('apps-for-you'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text('Apps for you',
                      style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                ),
              ),
              TextButton(
                key: const Key('apps-for-you-all'),
                onPressed: () => unawaited(_store()),
                child: const Text('See all'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 136,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: _offered.length,
            separatorBuilder: (context, index) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final entry = _offered[index];
              return SizedBox(
                width: 272,
                child: Material(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('apps-for-you-${entry.key}'),
                    onTap: () => unawaited(_page(entry)),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          AppIcon(emoji: entry.emoji, size: 52),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(entry.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.titleSmall),
                                const SizedBox(height: 2),
                                Expanded(
                                  child: Text(
                                    entry.summary,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: textTheme.bodySmall?.copyWith(color: palette.text2),
                                  ),
                                ),
                                AppGetButton(
                                  key: Key('apps-for-you-get-${entry.key}'),
                                  label: 'Get',
                                  busy: _installing.contains(entry.key),
                                  onPressed: () => unawaited(_get(entry)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
