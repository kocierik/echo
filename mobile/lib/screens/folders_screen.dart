import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons, CupertinoSearchTextField;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/saved.dart';
import '../services/api/api_exception.dart';
import '../services/api/memory_items_api.dart';
import '../services/api/saved_api.dart';
import '../services/app/app_runtime.dart';
import '../services/device/phone_words.dart';
import '../services/phone/phone_location.dart';
import '../theme/app_theme.dart';
import '../utils/directions.dart';
import '../widgets/echo_grouped.dart';
import '../widgets/echo_large_title.dart';
import '../widgets/echo_tile.dart';
import '../widgets/photo_thumbnail.dart';
import '../widgets/saved_sections.dart';
import '../widgets/sections.dart';
import 'folder_edit_screen.dart';
import 'folder_screen.dart';
import 'navigation.dart';
import 'saved_item_screen.dart';
import 'settings/documents_screen.dart';

/// Opens a link outside the app (the phone's maps); tests record it instead.
typedef LinkOpener = Future<void> Function(Uri uri);

Future<void> openOutside(Uri uri) async {
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// A folder's colour: its name ("yellow") on the palette; the accent when it has none.
Color folderColor(String? name, EchoPalette palette) => switch (name) {
      'yellow' => palette.amber,
      'green' => palette.green,
      'pink' => const Color(0xFFFF6B81),
      'purple' => const Color(0xFFBF8CFF),
      'grey' => palette.text2,
      _ => palette.accent,
    };

IconData folderIcon(bool checklist) =>
    checklist ? CupertinoIcons.checkmark_square : CupertinoIcons.folder;

/// Library → Folders: what the user keeps. To do first (Echo's, from the conversations),
/// the "only the latest" things with a place (the car), then every folder, of notes or a
/// checklist, made by Echo or here; a search over all of them.
final class FoldersScreen extends StatefulWidget {
  const FoldersScreen({
    required this.api,
    this.documents,
    this.loadPhoto,
    this.onAsk,
    this.openConversation,
    this.openPerson,
    this.todo,
    this.onOpenTodo,
    this.location,
    this.pick = pickDocument,
    this.openLink = openOutside,
    this.clock = DateTime.now,
    super.key,
  });

  final SavedApi api;

  /// Documents in a folder, and those in none; without it, no documents.
  final DocumentsApi? documents;
  final PhotoSourceLoader? loadPhoto;
  final AskCallback? onAsk;
  final ConversationOpener? openConversation;
  final ConversationOpener? openPerson;

  /// To do's line ("3 open"), and what opens it; no card without [onOpenTodo].
  final String? todo;
  final VoidCallback? onOpenTodo;

  /// For "650 m away" on a place card; the app's unless injected.
  final PhoneLocationService? location;
  final Future<PickedDocument?> Function() pick;
  final LinkOpener openLink;
  final DateTime Function() clock;

  @override
  State<FoldersScreen> createState() => _FoldersScreenState();
}

final class _FoldersScreenState extends State<FoldersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  FoldersOverview? _folders;
  List<SavedItem> _places = const [];
  String? _error;
  bool _loading = true;
  List<SavedItem>? _results;
  final Set<String> _busy = {};
  final Map<String, String> _distances = {};

  PhoneLocationService? get _location =>
      widget.location ?? AppRuntime.maybeCoordinator?.phoneLocation;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final folders = await widget.api.listFolders();
      // The car's card and the like: "only the latest" things with a place
      final overview = await widget.api.getSaved();
      if (!mounted) return;
      setState(() {
        _folders = folders;
        _places = overview.places;
        _error = null;
        _loading = false;
      });
      unawaited(_measure(overview.places));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = userMessage(error, 'Could not load your folders.');
        _loading = false;
      });
    }
  }

  /// How far each place is, only when the phone may already read its position.
  Future<void> _measure(List<SavedItem> places) async {
    final location = _location;
    if (location == null) return;
    for (final item in places) {
      final metres = await location.distanceTo(item.place!);
      if (metres != null && mounted) {
        setState(() => _distances[item.id] = distanceLabel(metres));
      }
    }
  }

  void _onSearch(String text) {
    _debounce?.cancel();
    if (text.trim().isEmpty) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final found = await widget.api.searchSaved(text.trim());
        if (mounted && _search.text.trim() == text.trim()) setState(() => _results = found);
      } catch (error) {
        if (mounted) _snack(userMessage(error, 'Could not search your folders.'));
      }
    });
  }

  /// Found it: the place goes at once, but is deleted only once Undo is no longer offered:
  /// a tap beside Directions must not lose where the car is.
  Future<void> _found(SavedItem item) async {
    setState(() => _busy.add(item.id));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    final closed = await messenger
        .showSnackBar(SnackBar(
          content: Text('${item.title} removed.'),
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
          // It must go by itself: the deletion waits for it (one with an action stays otherwise)
          persist: false,
          duration: const Duration(seconds: 5),
        ))
        .closed;
    if (closed == SnackBarClosedReason.action) {
      if (mounted) setState(() => _busy.remove(item.id));
      return;
    }
    try {
      await widget.api.deleteSavedItem(item.id);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) _snack(userMessage(error, 'Could not remove it.'));
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  Future<void> _openItem(SavedItem item) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => SavedItemScreen(
        itemId: item.id,
        api: widget.api,
        loadPhoto: widget.loadPhoto,
        onAsk: widget.onAsk,
        openConversation: widget.openConversation,
        openPerson: widget.openPerson,
        clock: widget.clock,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _openFolder(String id) async {
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => FolderScreen(
        folderId: id,
        api: widget.api,
        documents: widget.documents,
        onOpenItem: _openItem,
        onAsk: widget.onAsk,
        pick: widget.pick,
        clock: widget.clock,
      ),
    ));
    if (mounted) await _load();
  }

  Future<void> _newFolder() async {
    final made = await Navigator.of(context).push<Folder>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => FolderEditScreen(api: widget.api),
    ));
    if (made == null || !mounted) return;
    await _load();
    if (mounted) await _openFolder(made.id);
  }

  Future<void> _openDocuments() async {
    final documents = widget.documents;
    if (documents == null) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => DocumentsScreen(api: documents, pick: widget.pick),
    ));
    if (mounted) await _load();
  }

  void _snack(String message) {
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    return EchoLargeTitlePage(
      title: 'Folders',
      trailing: IconButton(
        key: const Key('folders-new'),
        tooltip: 'New folder',
        icon: Icon(CupertinoIcons.add, color: palette.accent),
        onPressed: () => unawaited(_newFolder()),
      ),
      onRefresh: _load,
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: CupertinoSearchTextField(
              key: const Key('saved-search'),
              controller: _search,
              onChanged: _onSearch,
              placeholder: 'Search every folder',
            ),
          ),
        ),
        ..._body(),
      ],
    );
  }

  List<Widget> _body() {
    final now = widget.clock();
    if (_results case final results?) {
      if (results.isEmpty) {
        return [
          FullScreenMessage(
            sliver: true,
            icon: CupertinoIcons.search,
            title: 'Nothing matches',
            message: 'Nothing in your folders says "${_search.text.trim()}".',
          ),
        ];
      }
      return [
        SliverToBoxAdapter(
          child: EchoGroup(
            key: const Key('saved-results'),
            children: [
              for (final item in results)
                SavedItemRow(item: item, now: now, onTap: () => unawaited(_openItem(item))),
            ],
          ),
        ),
      ];
    }
    if (_loading) {
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(child: CircularProgressIndicator(key: Key('saved-loading'))),
        ),
      ];
    }
    final folders = _folders;
    if (folders == null) {
      return [
        FullScreenMessage(
          sliver: true,
          icon: CupertinoIcons.cloud_bolt,
          title: 'Could not load your folders',
          message: _error ?? 'Try again.',
          actionKey: const Key('saved-retry'),
          actionLabel: 'Retry',
          onAction: _load,
        ),
      ];
    }
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    return [
      SliverPadding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        sliver: SliverList.list(
          key: const Key('folders'),
          children: [
            if (widget.onOpenTodo case final openTodo?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Material(
                  color: palette.surface,
                  borderRadius: BorderRadius.circular(14),
                  clipBehavior: Clip.antiAlias,
                  child: ListTile(
                    key: const Key('folders-todo'),
                    leading: Icon(CupertinoIcons.checkmark_circle, color: palette.green),
                    title: const Text('To do'),
                    subtitle: Text(
                      ['From your conversations', if (widget.todo != null) widget.todo!].join(' · '),
                    ),
                    trailing: Icon(CupertinoIcons.chevron_forward, size: 18, color: palette.text2),
                    onTap: openTodo,
                  ),
                ),
              ),
            // One being removed (Found it, Undo still offered) is already gone from here
            for (final item in _places.where((place) => !_busy.contains(place.id)))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: SavedPlaceCard(
                  item: item,
                  now: now,
                  distance: _distances[item.id],
                  busy: _busy.contains(item.id),
                  onOpen: () => unawaited(_openItem(item)),
                  onFound: () => unawaited(_found(item)),
                  onDirections: () => unawaited(
                    widget.openLink(directionsUri(item.place!, iOS: PhoneWords.isIPhone)),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Semantics(
                header: true,
                child: Text('Your folders',
                    style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              ),
            ),
            if (folders.folders.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                child: Text(
                  'None yet. Make one with +, or tell Echo: "make a shopping list".',
                  style: textTheme.bodyMedium?.copyWith(color: palette.text2),
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: EchoTileGrid(tiles: [
                  for (final folder in folders.folders)
                    _FolderTile(
                      key: Key('folder-${folder.id}'),
                      folder: folder,
                      onTap: () => unawaited(_openFolder(folder.id)),
                    ),
                ]),
              ),
            if (widget.documents != null && folders.unfiledDocuments > 0)
              EchoGroup(
                children: [
                  ListTile(
                    key: const Key('folders-documents'),
                    leading: Icon(CupertinoIcons.doc_text, color: palette.accent),
                    title: const Text('Documents'),
                    subtitle: Text(folders.unfiledDocuments == 1
                        ? '1 in no folder'
                        : '${folders.unfiledDocuments} in no folder'),
                    trailing: Icon(CupertinoIcons.chevron_forward, size: 18, color: palette.text2),
                    onTap: () => unawaited(_openDocuments()),
                  ),
                ],
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: Text(_hint, style: textTheme.bodySmall),
            ),
          ],
        ),
      ),
    ];
  }

  static const _hint =
      'Or just say it: "Hey Echo, add milk to Shopping", "save this wine". '
      'Echo picks the folder, or starts a new one.';
}

/// A folder in the grid: its icon in its colour, its name and what is in it.
final class _FolderTile extends StatelessWidget {
  const _FolderTile({required this.folder, required this.onTap, super.key});

  final Folder folder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final color = folderColor(folder.color, palette);
    return Semantics(
      label: '${folder.name}, ${folder.summary}',
      button: true,
      excludeSemantics: true,
      // The InkWell's tap is hidden with its semantics: given here, Voice Control sees it
      onTap: onTap,
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(color.withValues(alpha: 0.18), palette.surface),
                    borderRadius: BorderRadius.circular(9),
                  ),
                  child: Icon(folderIcon(folder.checklist), size: 20, color: color),
                ),
                const SizedBox(height: 10),
                Text(folder.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                Text(folder.summary,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(color: palette.text2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
