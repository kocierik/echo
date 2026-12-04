import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/assistant.dart';
import '../../models/echo_app.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/api_service.dart';
import '../../theme/app_theme.dart';
import 'app_page_screen.dart';
import 'app_tile.dart';
import 'installed_app_screen.dart';
import 'make_app_screen.dart';
import 'your_apps_screen.dart';

/// Apps, as a store: one app featured, the categories, then the apps of the chosen one
/// with Get (Open once installed). + makes an app; the grid opens the user's own.
/// An app is an assistant with the routines that run as it (routers/apps.py).
class AppsScreen extends StatefulWidget {
  const AppsScreen({
    this.apps,
    this.routines,
    this.onOpenChat,
    this.onChanged,
    this.onOpenResults,
    super.key,
  });

  /// Injected in tests; the app's API otherwise (not disposed here when given).
  final AppsApi? apps;
  final RoutinesApi? routines;

  /// Opens Ask on an app's chat.
  final void Function(ChatAssistant assistant)? onOpenChat;

  /// An app was installed, made, changed or removed (Ask's assistant list reloads).
  final VoidCallback? onChanged;

  /// Ask → Routines on one routine.
  final void Function(String routineId)? onOpenResults;

  @override
  State<AppsScreen> createState() => _AppsScreenState();
}

class _AppsScreenState extends State<AppsScreen> {
  ApiService? _own;
  late final AppsApi _apps = widget.apps ?? (_own ??= ApiService());
  late final RoutinesApi _routines = widget.routines ?? (_own ??= ApiService());
  AppCatalog? _catalog;
  List<EchoApp> _mine = const [];
  String? _error;
  String? _category;
  final _installing = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _own?.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final results = await Future.wait([_apps.appCatalog(), _apps.listApps()]);
      if (!mounted) return;
      setState(() {
        _catalog = results[0] as AppCatalog;
        _mine = results[1] as List<EchoApp>;
        _error = null;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is ApiException ? error.message : 'Could not load the apps.');
      }
    }
  }

  EchoApp? _installed(CatalogApp entry) =>
      _mine.where((a) => a.id == entry.appId || a.catalogKey == entry.key).firstOrNull;

  Future<void> _get(CatalogApp entry) async {
    setState(() => _installing.add(entry.key));
    try {
      final app = await _apps.installApp(entry.key);
      widget.onChanged?.call();
      await _load();
      if (mounted) await _openInstalled(app);
    } catch (error) {
      if (mounted) _say(error is ApiException ? error.message : 'Could not get the app.');
    } finally {
      if (mounted) setState(() => _installing.remove(entry.key));
    }
  }

  Future<void> _openInstalled(EchoApp app) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => InstalledAppScreen(
        app: app,
        apps: _apps,
        routines: _routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _openPage(CatalogApp entry) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => AppPageScreen(
        entry: entry,
        installed: _installed(entry) != null,
        onGet: () => _get(entry),
        onOpen: () {
          final app = _installed(entry);
          if (app != null) unawaited(_openInstalled(app));
        },
      ),
    ));
  }

  Future<void> _make() async {
    final made = await Navigator.of(context).push<EchoApp>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => MakeAppScreen(apps: _apps),
    ));
    if (made == null || !mounted) return;
    widget.onChanged?.call();
    await _load();
    if (mounted) await _openInstalled(made);
  }

  Future<void> _openMine() async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => YourAppsScreen(
        apps: _apps,
        routines: _routines,
        onOpenChat: widget.onOpenChat,
        onChanged: widget.onChanged,
        onOpenResults: widget.onOpenResults,
      ),
    ));
    if (mounted) await _load();
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Widget _action(CatalogApp entry) {
    final app = _installed(entry);
    return AppGetButton(
      key: Key('app-get-${entry.key}'),
      label: app != null ? 'Open' : 'Get',
      busy: _installing.contains(entry.key),
      onPressed: app != null ? () => unawaited(_openInstalled(app)) : () => unawaited(_get(entry)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final catalog = _catalog;
    Widget body;
    if (catalog == null) {
      body = _error == null
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(_error!, style: TextStyle(color: palette.text2)),
                const SizedBox(height: 12),
                OutlinedButton(onPressed: _load, child: const Text('Retry')),
              ]),
            );
    } else {
      final featured = catalog.apps.where((a) => a.featured).firstOrNull;
      final shown = [
        for (final app in catalog.apps)
          if (_category == null || app.category == _category) app,
      ];
      body = RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          // Pushed over the tab bar: its height is in the bottom padding
          padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
          children: [
            if (featured != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _Featured(entry: featured, action: _action(featured), onTap: () => _openPage(featured)),
              ),
            const _Heading('Categories'),
            // All, then each category; a row that scrolls once there are more than fit
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: catalog.categories.length + 1,
                separatorBuilder: (context, index) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final category = index == 0 ? null : catalog.categories[index - 1];
                  return _CategoryTile(
                    label: category ?? 'All',
                    selected: _category == category,
                    onTap: () => setState(() => _category = category),
                  );
                },
              ),
            ),
            _Heading(_category ?? 'Essentials'),
            for (final entry in shown)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: InkWell(
                  key: Key('app-row-${entry.key}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openPage(entry),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Row(
                      children: [
                        AppIcon(emoji: entry.emoji, size: 60),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(entry.name, style: textTheme.bodyLarge),
                              Text(
                                entry.summary,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: textTheme.bodySmall?.copyWith(color: palette.text2),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _action(entry),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
    }
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: const Text('Apps'),
        actions: [
          IconButton(
            key: const Key('apps-make'),
            tooltip: 'Make an app',
            icon: const Icon(Icons.add_rounded),
            onPressed: () => unawaited(_make()),
          ),
          IconButton(
            key: const Key('apps-mine'),
            tooltip: 'Your apps',
            icon: const Icon(Icons.grid_view_rounded),
            onPressed: () => unawaited(_openMine()),
          ),
        ],
      ),
      body: body,
    );
  }
}

final class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Semantics(
          header: true,
          child: Text(text, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        ),
      );
}

final class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? palette.accent : palette.accentSoft,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          key: Key('apps-category-$label'),
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            alignment: Alignment.center,
            child: Text(
              label,
              maxLines: 1,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: selected ? palette.onAccent : palette.onAccentSoft,
                  ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The featured app: what it does in a few words, then its row with Get.
final class _Featured extends StatelessWidget {
  const _Featured({required this.entry, required this.action, required this.onTap});

  final CatalogApp entry;
  final Widget action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Material(
      key: const Key('apps-featured'),
      color: palette.accentSoft,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Featured app',
                            style: textTheme.labelMedium?.copyWith(color: palette.onAccentSoft)),
                        const SizedBox(height: 6),
                        Text(
                          entry.description,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700, height: 1.25),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(entry.emoji, style: const TextStyle(fontSize: 56)),
                ],
              ),
            ),
            ColoredBox(
              color: palette.surface.withValues(alpha: 0.5),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Row(
                  children: [
                    AppIcon(emoji: entry.emoji, size: 40),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(entry.name, style: textTheme.bodyLarge),
                          Text(entry.summary,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                        ],
                      ),
                    ),
                    action,
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
