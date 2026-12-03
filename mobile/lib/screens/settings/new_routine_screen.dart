import 'dart:async';

import 'package:flutter/material.dart';

import '../../models/routine.dart';
import '../../services/api/api_exception.dart';
import '../../services/api/routines_api.dart';
import '../../theme/app_theme.dart';
import '../../widgets/panel.dart';
import '../../widgets/routine_parts.dart';

/// A routine made in three choices: 1 what Echo does, 2 when, 3 how it tells you; the
/// whole routine in one sentence above Create. Pops with the routine made.
class NewRoutineScreen extends StatefulWidget {
  const NewRoutineScreen({required this.api, super.key});

  final RoutineEditApi api;

  @override
  State<NewRoutineScreen> createState() => _NewRoutineScreenState();
}

/// Ideas to start from: (label, the words, when it fits best).
const _ideas = [
  ('Weather', "Tell me today's weather", {'kind': 'daily', 'time': '07:00'}),
  ('My agenda', "Tell me what's on my calendar today", {'kind': 'weekdays', 'time': '07:30'}),
  ('Promises I made', 'Remind me of what I promised and what I was asked', {'kind': 'after_conversation'}),
  ('News about…', 'Tell me the news about ', {'kind': 'daily', 'time': '08:00'}),
];

class _NewRoutineScreenState extends State<NewRoutineScreen> {
  final _what = TextEditingController();
  Map<String, dynamic> _schedule = const {'kind': 'daily', 'time': '07:00'};
  String _mode = 'always';
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _what.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _what.dispose();
    super.dispose();
  }

  String get _instruction => _what.text.trim();

  String get _sentence {
    final when = scheduleText(_schedule);
    final how = switch (_mode) {
      'only_if' => 'It tells you only when that holds.',
      'only_new' => 'It tells you only what is new.',
      _ => 'It tells you every time.',
    };
    return '$when, Echo will: “$_instruction”. $how';
  }

  void _useIdea((String, String, Map<String, dynamic>) idea) {
    _what
      ..text = idea.$2
      ..selection = TextSelection.collapsed(offset: idea.$2.length);
    setState(() => _schedule = idea.$3);
  }

  Future<void> _create() async {
    setState(() => _saving = true);
    try {
      final made = await widget.api.createRoutine(
        instruction: _instruction,
        schedule: _schedule,
        mode: _mode,
      );
      if (mounted) Navigator.pop(context, made);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(error is ApiException ? error.message : 'Could not create the routine.'),
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = EchoPalette.of(context);
    final textTheme = Theme.of(context).textTheme;
    Widget step(int n, String title) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
          child: Row(
            children: [
              CircleAvatar(
                radius: 11,
                backgroundColor: palette.accentSoft,
                child: Text('$n', style: textTheme.labelMedium?.copyWith(color: palette.onAccentSoft)),
              ),
              const SizedBox(width: 8),
              Flexible(child: Semantics(header: true, child: Text(title, style: textTheme.titleSmall))),
            ],
          ),
        );
    return Scaffold(
      backgroundColor: palette.background,
      appBar: AppBar(title: const Text('New routine')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  step(1, 'What should Echo do?'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: TextField(
                      key: const Key('new-what'),
                      controller: _what,
                      minLines: 1,
                      maxLines: 4,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(
                        hintText: 'Tell me the weather in Milan',
                        labelText: 'In your words',
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final idea in _ideas)
                          ActionChip(
                            key: Key('new-idea-${idea.$1}'),
                            label: Text(idea.$1),
                            onPressed: () => _useIdea(idea),
                          ),
                      ],
                    ),
                  ),
                  step(2, 'When?'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: RoutineWhenPicker(
                      schedule: _schedule,
                      onChanged: (value) => setState(() => _schedule = value),
                    ),
                  ),
                  step(3, 'How should it tell you?'),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Panel(
                      padding: EdgeInsets.zero,
                      child: RadioGroup<String>(
                        groupValue: _mode,
                        onChanged: (mode) => setState(() => _mode = mode ?? _mode),
                        child: Column(
                          children: [
                            for (final (mode, short, long) in routineModes)
                              RadioListTile<String>(
                                key: Key('new-mode-$mode'),
                                value: mode,
                                title: Text(mode == 'only_if' ? 'Only when something is true' : short),
                                subtitle: Text(long),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_instruction.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Panel(
                  key: const Key('new-preview'),
                  color: palette.accentSoft,
                  padding: const EdgeInsets.all(14),
                  child: Text(_sentence, style: textTheme.bodyMedium?.copyWith(height: 1.4)),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: FilledButton(
                key: const Key('new-create'),
                onPressed: _instruction.isEmpty || _saving ? null : () => unawaited(_create()),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
                child: _saving
                    ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Create routine'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
