import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

import '../models/saved.dart';
import '../services/api/api_exception.dart';
import '../services/api/saved_api.dart';
import '../theme/app_theme.dart';
import '../widgets/panel.dart';
import '../widgets/routine_parts.dart';
import 'folders_screen.dart';

const _colors = ['yellow', 'blue', 'green', 'pink', 'purple', 'grey'];
const _keep = [null, 1, 7, 30];

/// A new folder, or one to change ([folder]): its name and colour, a checklist or notes,
/// and what Echo does with it. Pops the folder saved, or [deleted].
final class FolderEditScreen extends StatefulWidget {
  const FolderEditScreen({required this.api, this.folder, super.key});

  final SavedApi api;

  /// The folder to change; none: a new one.
  final SavedListChoice? folder;

  /// Popped when the folder was deleted.
  static const deleted = 'deleted';

  @override
  State<FolderEditScreen> createState() => _FolderEditScreenState();
}

final class _FolderEditScreenState extends State<FolderEditScreen> {
  late final _name = TextEditingController(text: widget.folder?.name ?? '');
  late String _kind = widget.folder?.kind ?? 'checklist';
  late String? _color = widget.folder?.color ?? (widget.folder == null ? 'yellow' : null);
  late bool _autoAdd = widget.folder?.autoAdd ?? true;
  late bool _latestOnly = widget.folder?.latestOnly ?? false;
  late int? _keepDays = widget.folder?.keepDays;
  bool _saving = false;

  bool get _editing => widget.folder != null;
  bool get _checklist => _kind == 'checklist';

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _save() async {
    setState(() => _saving = true);
    final draft = FolderDraft(
      name: _name.text.trim(),
      kind: _kind,
      color: _color,
      autoAdd: _checklist && _autoAdd,
      latestOnly: !_checklist && _latestOnly,
      keepDays: _keepDays,
    );
    try {
      final saved = _editing
          ? await widget.api.updateFolder(widget.folder!.id, draft)
          : await widget.api.createFolder(draft);
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _say(userMessage(error, 'Could not save the folder.'));
    }
  }

  Future<void> _delete() async {
    final folder = widget.folder!;
    final sure = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Delete ${folder.name}?'),
            content: Text(folder.count == 0
                ? 'Its documents stay, in no folder.'
                : 'Its ${folder.count == 1 ? 'thing goes' : '${folder.count} things go'} with it. '
                    'Its documents stay, in no folder.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
            ],
          ),
        ) ??
        false;
    if (!sure || !mounted) return;
    try {
      await widget.api.deleteFolder(folder.id);
      if (mounted) Navigator.pop(context, FolderEditScreen.deleted);
    } catch (error) {
      if (mounted) _say(userMessage(error, 'Could not delete the folder.'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    final color = folderColor(_color, palette);
    Widget kind(String value, IconData icon, String title, String about) {
      final selected = _kind == value;
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          child: Material(
            color: palette.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(color: selected ? palette.accent : palette.border, width: selected ? 2 : 1),
            ),
            child: InkWell(
              key: Key('folder-kind-$value'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _kind = value),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: selected ? palette.accent : palette.text2),
                    const SizedBox(height: 8),
                    Text(title, style: textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(about, style: textTheme.bodySmall?.copyWith(color: palette.text2)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: Text(_editing ? 'Edit folder' : 'New folder'),
        actions: [
          TextButton(
            key: const Key('folder-save'),
            onPressed: _name.text.trim().isEmpty || _saving ? null : () => unawaited(_save()),
            child: Text(_editing ? 'Save' : 'Create'),
          ),
        ],
      ),
      body: ListView(
        // Pushed over the tab bar: its height is in the bottom padding
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
        children: [
          const SizedBox(height: 12),
          Center(
            child: Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: Color.alphaBlend(color.withValues(alpha: 0.18), palette.surface),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(folderIcon(_checklist), size: 32, color: color),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: TextField(
              key: const Key('folder-name-field'),
              controller: _name,
              maxLength: 80,
              autofocus: !_editing,
              textAlign: TextAlign.center,
              textCapitalization: TextCapitalization.sentences,
              style: textTheme.titleLarge,
              decoration: const InputDecoration(hintText: 'Shopping', counterText: ''),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            children: [
              for (final name in _colors)
                Semantics(
                  label: name,
                  selected: _color == name,
                  button: true,
                  child: InkResponse(
                    key: Key('folder-color-$name'),
                    onTap: () => setState(() => _color = name),
                    radius: 24,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Center(
                        child: Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: folderColor(name, palette),
                            shape: BoxShape.circle,
                            border: _color == name ? Border.all(color: palette.text, width: 2.5) : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const BlockLabel('What goes in it'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  kind('checklist', CupertinoIcons.checkmark_square, 'Checklist',
                      'Things to tick off: shopping, packing, errands'),
                  const SizedBox(width: 10),
                  kind('notes', CupertinoIcons.folder, 'Notes',
                      'Things to keep: wines, ideas, where things are'),
                ],
              ),
            ),
          ),
          const BlockLabel('Echo'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Panel(
              padding: const EdgeInsets.fromLTRB(14, 4, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_checklist)
                    SwitchListTile(
                      key: const Key('folder-auto-add'),
                      contentPadding: EdgeInsets.zero,
                      value: _autoAdd,
                      onChanged: (on) => setState(() => _autoAdd = on),
                      title: const Text('Add when I mention it'),
                      subtitle: const Text('"We\'re out of milk" goes on the list'),
                    )
                  else
                    SwitchListTile(
                      key: const Key('folder-latest-only'),
                      contentPadding: EdgeInsets.zero,
                      value: _latestOnly,
                      onChanged: (on) => setState(() => _latestOnly = on),
                      title: const Text('Keep only the latest'),
                      subtitle: const Text('Like where you parked'),
                    ),
                  const SizedBox(height: 4),
                  Text(_checklist ? 'Delete what is done after' : 'Delete things after',
                      style: textTheme.bodyLarge),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final days in _keep)
                        ChoiceChip(
                          key: Key('folder-keep-${days ?? 'never'}'),
                          label: Text(switch (days) {
                            null => 'Never',
                            1 => '1 day',
                            final n => '$n days',
                          }),
                          selected: _keepDays == days,
                          onSelected: (_) => setState(() => _keepDays = days),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_editing) ...[
            const SizedBox(height: 28),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: OutlinedButton(
                key: const Key('folder-delete'),
                onPressed: () => unawaited(_delete()),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  foregroundColor: palette.red,
                ),
                child: const Text('Delete folder'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
