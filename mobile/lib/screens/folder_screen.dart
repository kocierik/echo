import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/saved.dart';
import '../services/api/api_exception.dart';
import '../services/api/memory_items_api.dart';
import '../services/api/saved_api.dart';
import '../theme/app_theme.dart';
import '../utils/formatting.dart';
import '../widgets/echo_grouped.dart';
import '../widgets/saved_sections.dart';
import 'folder_edit_screen.dart';
import 'folders_screen.dart';
import 'navigation.dart';
import 'settings/documents_screen.dart';

/// Where a checklist's thing came from, and when: "By voice · Today".
String checklistSource(SavedItem item, DateTime now) {
  final how = switch (item.source) {
    'voice' => 'By voice',
    'app' => 'Added here',
    'heard' => 'From a conversation',
    _ => 'In chat',
  };
  return '$how · ${dayLabel(item.savedAt, now)}';
}

/// This week's amounts of a folder's notes, per currency ("€184.30"); null when none.
String? weekTotal(List<SavedItem> items, DateTime now) {
  final monday = dayOf(now).subtract(Duration(days: now.weekday - 1));
  final totals = <String, double>{};
  for (final item in items) {
    final amount = item.fields['amount'];
    if (amount is! num || item.savedAt.toLocal().isBefore(monday)) continue;
    final currency = item.fields['currency'] is String ? item.fields['currency'] as String : 'EUR';
    totals[currency] = (totals[currency] ?? 0) + amount.toDouble();
  }
  if (totals.isEmpty) return null;
  return totals.entries.map((e) => formatMoney(e.key, e.value)).join(' + ');
}

/// One folder: a checklist (add at the top, tick off, the done ones below with Clear done)
/// or notes (the things saved, a note or a file added here, its documents). Edit changes
/// or deletes it.
final class FolderScreen extends StatefulWidget {
  const FolderScreen({
    required this.folderId,
    required this.api,
    required this.onOpenItem,
    this.documents,
    this.onAsk,
    this.pick = pickDocument,
    this.clock = DateTime.now,
    super.key,
  });

  final String folderId;
  final SavedApi api;
  final Future<void> Function(SavedItem item) onOpenItem;
  final DocumentsApi? documents;
  final AskCallback? onAsk;
  final Future<PickedDocument?> Function() pick;
  final DateTime Function() clock;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

final class _FolderScreenState extends State<FolderScreen> {
  final _add = TextEditingController();
  final _addFocus = FocusNode();
  SavedListDetail? _detail;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _add.dispose();
    _addFocus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final detail = await widget.api.getSavedList(widget.folderId);
      if (mounted) setState(() => _detail = detail);
    } catch (error) {
      if (mounted) setState(() => _error = userMessage(error, 'Could not load this folder.'));
    }
  }

  void _snack(String message) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  /// Runs [change], then loads the folder again; [failed] when it could not be done.
  Future<void> _do(Future<void> Function() change, String failed) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await change();
      await _load();
    } catch (error) {
      if (mounted) _snack(userMessage(error, failed));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addTyped() async {
    final title = _add.text.trim();
    if (title.isEmpty) return;
    await _do(() async {
      await widget.api.addToFolder(widget.folderId, title);
      _add.clear();
    }, 'Could not add it.');
    _addFocus.requestFocus();
  }

  Future<void> _addNote() async {
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New note'),
        content: TextField(
          key: const Key('folder-note-text'),
          controller: controller,
          autofocus: true,
          maxLength: 300,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(hintText: 'What to keep'),
          onSubmitted: (text) => Navigator.pop(context, text),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            key: const Key('folder-note-save'),
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.trim().isEmpty) return;
    await _do(() => widget.api.addToFolder(widget.folderId, title.trim()), 'Could not add it.');
  }

  Future<void> _addFile() async {
    final documents = widget.documents;
    if (documents == null) return;
    final PickedDocument? picked;
    try {
      picked = await widget.pick();
    } on DocumentTooLarge {
      _snack('At most 10 MB per document.');
      return;
    } catch (_) {
      _snack('Could not open the file.');
      return;
    }
    if (picked == null) return;
    await _do(() async {
      final document = await documents.uploadDocument(picked!.name, picked.bytes);
      await widget.api.fileDocument(document.id, widget.folderId);
    }, 'Could not add the file.');
  }

  Future<void> _edit(SavedListChoice folder) async {
    final result = await Navigator.of(context).push<Object>(MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => FolderEditScreen(api: widget.api, folder: folder),
    ));
    if (!mounted) return;
    if (result == FolderEditScreen.deleted) {
      Navigator.of(context).pop();
    } else if (result != null) {
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final detail = _detail;
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        actions: [
          if (detail != null)
            TextButton(
              key: const Key('folder-edit'),
              onPressed: () => unawaited(_edit(detail.list)),
              child: const Text('Edit'),
            ),
        ],
      ),
      body: detail == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, style: TextStyle(color: palette.text2)),
                      const SizedBox(height: 12),
                      OutlinedButton(onPressed: _load, child: const Text('Retry')),
                    ]),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                // Pushed over the tab bar: its height is in the bottom padding
                padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
                children: [
                  _Header(detail: detail),
                  if (detail.list.checklist) ..._checklist(detail) else ..._notes(detail),
                  if (widget.onAsk case final ask?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                      child: FilledButton.tonalIcon(
                        key: const Key('folder-ask'),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        onPressed: () {
                          popToTabs(context);
                          ask('What is in my ${detail.list.name} folder?');
                        },
                        icon: const Icon(CupertinoIcons.chat_bubble, size: 18),
                        label: Text('Ask about ${detail.list.name}'),
                      ),
                    ),
                ],
              ),
            ),
    );
  }

  List<Widget> _checklist(SavedListDetail detail) {
    final palette = EchoPalette.of(context);
    final now = widget.clock();
    final open = [for (final item in detail.items) if (!item.done) item];
    final done = [for (final item in detail.items) if (item.done) item];
    // VoiceOver: "Milk, checked" or "not checked", as a checkbox
    Widget row(SavedItem item) => Semantics(
        checked: item.done,
        child: InkWell(
          key: Key('check-${item.id}'),
          onTap: () => unawaited(_do(
            () => widget.api.setSavedDone(item.id, !item.done),
            'Could not change it.',
          )),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 6, 16, 6),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 44,
                    child: Icon(
                      item.done ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
                      semanticLabel: item.done ? 'Done' : 'To do',
                      color: item.done ? palette.green : palette.text2,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                                color: item.done ? palette.text2 : null,
                                decoration: item.done ? TextDecoration.lineThrough : null,
                              ),
                        ),
                        if (!item.done)
                          Text(checklistSource(item, now),
                              style: Theme.of(context).textTheme.bodySmall),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: TextField(
          key: const Key('folder-add'),
          controller: _add,
          focusNode: _addFocus,
          textCapitalization: TextCapitalization.sentences,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => unawaited(_addTyped()),
          decoration: InputDecoration(
            hintText: 'Add an item',
            prefixIcon: Icon(CupertinoIcons.add, color: palette.accent),
          ),
        ),
      ),
      if (open.isEmpty && done.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
          child: Text(
            'Empty. Add here, or tell Echo: "add milk to ${detail.list.name}".',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text2),
          ),
        ),
      if (open.isNotEmpty)
        EchoGroup(key: const Key('folder-open'), header: 'To do', children: [
          for (final item in open) row(item),
        ]),
      if (done.isNotEmpty) ...[
        EchoGroup(key: const Key('folder-done'), header: 'Done · ${done.length}', children: [
          for (final item in done) row(item),
        ]),
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 16),
            child: TextButton(
              key: const Key('folder-clear-done'),
              onPressed: () =>
                  unawaited(_do(() => widget.api.clearDone(widget.folderId), 'Could not clear them.')),
              child: const Text('Clear done'),
            ),
          ),
        ),
      ],
      if (detail.list.autoAdd)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
          child: Text(
            'Echo adds what you mention in a conversation.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
    ];
  }

  List<Widget> _notes(SavedListDetail detail) {
    final palette = EchoPalette.of(context);
    final now = widget.clock();
    final total = weekTotal(detail.items, now);
    Widget action(String key, IconData icon, String label, VoidCallback onPressed) => Expanded(
          child: FilledButton.tonalIcon(
            key: Key(key),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(44)),
            onPressed: _busy ? null : onPressed,
            icon: Icon(icon, size: 18),
            label: Text(label),
          ),
        );
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Row(children: [
          action('folder-add-note', CupertinoIcons.add, 'Note', () => unawaited(_addNote())),
          if (widget.documents != null) ...[
            const SizedBox(width: 8),
            action('folder-add-file', CupertinoIcons.doc, 'File', () => unawaited(_addFile())),
          ],
        ]),
      ),
      if (total != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
          child: Text('$total this week', style: Theme.of(context).textTheme.titleMedium),
        ),
      if (detail.items.isEmpty && detail.documents.isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(32, 20, 32, 0),
          child: Text(
            'Empty. Add a note or a file, or tell Echo: "save this in ${detail.list.name}".',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: palette.text2),
          ),
        ),
      if (detail.items.isNotEmpty)
        // shortcut: one non-lazy group, fine for a few hundred things; make it lazy if folders grow large.
        EchoGroup(key: const Key('saved-list'), header: 'Notes', children: [
          for (final item in detail.items)
            SavedItemRow(
              item: item,
              now: now,
              onTap: () async {
                await widget.onOpenItem(item);
                if (mounted) await _load();
              },
            ),
        ]),
      if (detail.documents.isNotEmpty)
        EchoGroup(key: const Key('folder-documents'), header: 'Documents', children: [
          for (final document in detail.documents)
            ListTile(
              key: Key('folder-document-${document.id}'),
              leading: Icon(CupertinoIcons.doc_text, color: palette.accent),
              title: Text(document.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(switch (document.status) {
                'processing' => 'Reading it…',
                'failed' => 'Could not be read',
                _ => document.pages != null
                    ? '${document.pages} pages · Echo reads it when you ask'
                    : 'Echo reads it when you ask',
              }),
              trailing: PopupMenuButton<String>(
                tooltip: 'More',
                onSelected: (_) => unawaited(_do(
                  () => widget.api.fileDocument(document.id, null),
                  'Could not take it out.',
                )),
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'out', child: Text('Take out of this folder')),
                ],
              ),
            ),
        ]),
    ];
  }
}

/// The folder's icon in its colour, its name, and what it is.
final class _Header extends StatelessWidget {
  const _Header({required this.detail});

  final SavedListDetail detail;

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final folder = detail.list;
    final color = folderColor(folder.color, palette);
    final open = detail.items.where((item) => !item.done).length;
    final line = folder.checklist
        ? 'Checklist · ${open == 0 ? 'nothing to do' : '$open to do'}'
        : [
            'Notes · ${detail.items.length}',
            if (detail.documents.isNotEmpty)
              detail.documents.length == 1 ? '1 document' : '${detail.documents.length} documents',
          ].join(', ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: Color.alphaBlend(color.withValues(alpha: 0.18), palette.surface),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(folderIcon(folder.checklist), color: color),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(folder.name,
                    key: const Key('folder-name'),
                    style: textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text(line, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
