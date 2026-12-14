import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/echo_app.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/apps_api.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';

/// Makes an app, or changes one ([app]): its name and emoji, a sentence that "Write it"
/// turns into the parts below, then what it does after each conversation, at a time and
/// in chat, each on or off. Pops with the app saved.
class MakeAppScreen extends StatefulWidget {
  const MakeAppScreen({required this.apps, this.app, super.key});

  final AppsApi apps;

  /// The app to change; none: a new one.
  final EchoApp? app;

  @override
  State<MakeAppScreen> createState() => _MakeAppScreenState();
}

class _MakeAppScreenState extends State<MakeAppScreen> {
  late final _name = TextEditingController(text: widget.app?.name ?? '');
  late final _emoji = TextEditingController(text: widget.app?.emoji ?? '✨');
  late final _summary = TextEditingController(text: widget.app?.summary ?? '');
  final _sentence = TextEditingController();
  late final _after = TextEditingController(text: widget.app?.afterConversation?.instruction ?? '');
  late final _timed = TextEditingController(text: widget.app?.scheduled?.instruction ?? '');
  late final _chat = TextEditingController(text: widget.app?.instructions ?? '');
  late bool _afterOn = widget.app?.afterConversation?.active ?? false;
  late bool _timedOn = widget.app?.scheduled?.active ?? false;
  late Map<String, dynamic> _schedule = widget.app?.scheduled?.schedule.isNotEmpty == true
      ? widget.app!.scheduled!.schedule
      : const {'kind': 'daily', 'time': '18:00'};
  bool _writing = false;
  bool _saving = false;

  bool get _editing => widget.app != null;

  @override
  void initState() {
    super.initState();
    for (final field in [_name, _chat, _after, _timed, _sentence]) {
      field.addListener(() => setState(() {}));
    }
  }

  @override
  void dispose() {
    for (final field in [_name, _emoji, _summary, _sentence, _after, _timed, _chat]) {
      field.dispose();
    }
    super.dispose();
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> _write() async {
    setState(() => _writing = true);
    try {
      final draft = await widget.apps.draftApp(_sentence.text.trim());
      if (!mounted) return;
      setState(() {
        _name.text = draft.name;
        _emoji.text = draft.emoji;
        _summary.text = draft.summary;
        _chat.text = draft.instructions;
        _afterOn = draft.afterConversation != null;
        _after.text = draft.afterConversation ?? '';
        _timedOn = draft.scheduledInstruction != null;
        _timed.text = draft.scheduledInstruction ?? '';
        if (draft.schedule != null) _schedule = draft.schedule!;
      });
    } catch (error) {
      if (mounted) _say(error is ApiException ? error.message : 'Echo could not write it now.');
    } finally {
      if (mounted) setState(() => _writing = false);
    }
  }

  /// Its routines as saved: a part turned off keeps its routine, paused; a new part
  /// left off is not made.
  List<AppRoutineInput> get _routines {
    final after = widget.app?.afterConversation;
    final timed = widget.app?.scheduled;
    return [
      if ((_afterOn && _after.text.trim().isNotEmpty) || after != null)
        AppRoutineInput(
          id: after?.id,
          instruction: _after.text.trim().isEmpty ? after!.instruction : _after.text.trim(),
          schedule: const {'kind': 'after_conversation'},
          mode: after?.mode ?? 'only_if',
          active: _afterOn,
        ),
      if ((_timedOn && _timed.text.trim().isNotEmpty) || timed != null)
        AppRoutineInput(
          id: timed?.id,
          instruction: _timed.text.trim().isEmpty ? timed!.instruction : _timed.text.trim(),
          schedule: _schedule,
          mode: timed?.mode ?? 'always',
          active: _timedOn,
        ),
    ];
  }

  bool get _ready =>
      _name.text.trim().isNotEmpty &&
      _chat.text.trim().isNotEmpty &&
      (!_afterOn || _after.text.trim().isNotEmpty) &&
      (!_timedOn || _timed.text.trim().isNotEmpty);

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final emoji = _emoji.text.trim().isEmpty ? '✨' : _emoji.text.trim();
      final saved = _editing
          ? await widget.apps.updateApp(
              widget.app!.id,
              name: _name.text.trim(),
              emoji: emoji,
              summary: _summary.text.trim(),
              instructions: _chat.text.trim(),
              routines: _routines,
            )
          : await widget.apps.createApp(
              name: _name.text.trim(),
              emoji: emoji,
              summary: _summary.text.trim(),
              instructions: _chat.text.trim(),
              routines: _routines,
            );
      if (mounted) Navigator.pop(context, saved);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      _say(error is ApiException ? error.message : 'Could not save the app.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    Widget part({
      required String keyName,
      required String title,
      required bool on,
      required ValueChanged<bool> onChanged,
      required List<Widget> children,
    }) =>
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: Text(title, style: textTheme.titleSmall)),
                Semantics(
                  label: title,
                  child: Switch.adaptive(
                      key: Key('make-$keyName-switch'), value: on, onChanged: onChanged),
                ),
              ],
            ),
            if (on) ...children,
          ],
        );
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(
        title: Text(_editing ? 'Edit app' : 'New app'),
        actions: [
          TextButton(
            key: const Key('make-save'),
            onPressed: !_ready || _saving ? null : () => unawaited(_save()),
            child: Text(_editing ? 'Save' : 'Create'),
          ),
        ],
      ),
      body: ListView(
        // Pushed over the tab bar: its height is in the bottom padding
        padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 32),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 72,
                  child: TextField(
                    key: const Key('make-emoji'),
                    controller: _emoji,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 30),
                    maxLength: 2,
                    decoration: const InputDecoration(labelText: 'Icon', counterText: ''),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const Key('make-name'),
                    controller: _name,
                    maxLength: 40,
                    textCapitalization: TextCapitalization.words,
                    decoration: const InputDecoration(labelText: 'Name', counterText: ''),
                  ),
                ),
              ],
            ),
          ),
          if (!_editing) ...[
            const BlockLabel('Describe it in a sentence'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: const Key('make-sentence'),
                        controller: _sentence,
                        minLines: 1,
                        maxLines: 3,
                        textCapitalization: TextCapitalization.sentences,
                        decoration: const InputDecoration(
                          hintText: 'Track my workouts and sum up my week on Sundays',
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    FilledButton.tonal(
                      key: const Key('make-write'),
                      onPressed: _sentence.text.trim().length < 3 || _writing ? null : () => unawaited(_write()),
                      child: _writing
                          ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Write it'),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 6, 32, 0),
              child: Text(
                'Echo fills in the parts below. Change any of them, or turn it off.',
                style: textTheme.bodySmall?.copyWith(color: palette.text2),
              ),
            ),
          ],
          const BlockLabel('What it does'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Panel(
              padding: const EdgeInsets.fromLTRB(14, 6, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  part(
                    keyName: 'after',
                    title: 'After each conversation',
                    on: _afterOn,
                    onChanged: (on) => setState(() => _afterOn = on),
                    children: [
                      TextField(
                        key: const Key('make-after'),
                        controller: _after,
                        minLines: 1,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          hintText: 'Note the exercises I mention. If nothing, say nothing.',
                        ),
                      ),
                    ],
                  ),
                  Divider(color: palette.border, height: 20),
                  part(
                    keyName: 'timed',
                    title: 'At a time',
                    on: _timedOn,
                    onChanged: (on) => setState(() => _timedOn = on),
                    children: [
                      TextField(
                        key: const Key('make-timed'),
                        controller: _timed,
                        minLines: 1,
                        maxLines: 4,
                        decoration: const InputDecoration(hintText: 'Sum up my week of training'),
                      ),
                      const SizedBox(height: 10),
                      RoutineWhenPicker(
                        schedule: _schedule,
                        afterConversation: false,
                        onChanged: (value) => setState(() => _schedule = value),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const BlockLabel('In chat'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const Key('make-chat'),
              controller: _chat,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(
                hintText: 'You are a calm coach who answers from my workout log.',
              ),
            ),
          ),
          const BlockLabel('In a line, for the list'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              key: const Key('make-summary'),
              controller: _summary,
              maxLength: 120,
              decoration: const InputDecoration(hintText: 'Your training, from what you say'),
            ),
          ),
        ],
      ),
    );
  }
}
