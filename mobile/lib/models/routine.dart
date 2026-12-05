import 'package:flutter/foundation.dart';

import 'assistant.dart';

/// Something Echo does on its own at a time the user asked for (`GET /api/routines`).
/// Created by asking Echo; here it is seen, paused, resumed or deleted.
@immutable
final class Routine {
  const Routine({
    required this.id,
    required this.instruction,
    required this.scheduleText,
    required this.active,
    required this.nextRunAt,
    this.title,
    this.mode = 'always',
    this.lastRunAt,
    this.lastStatus,
    this.lastAnswer,
    this.assistant,
    this.schedule = const {},
  });

  factory Routine.fromJson(Map<String, dynamic> json) {
    DateTime? time(String key) =>
        json[key] is String ? DateTime.tryParse(json[key] as String)?.toLocal() : null;
    return Routine(
      id: json['id'] as String,
      instruction: json['instruction'] as String? ?? '',
      title: json['title'] as String?,
      scheduleText: json['schedule_text'] as String? ?? '',
      active: json['active'] as bool? ?? true,
      nextRunAt: time('next_run_at') ?? DateTime.now(),
      mode: json['mode'] as String? ?? 'always',
      lastRunAt: time('last_run_at'),
      // Runs before modes said "ok" for what is now "reported"
      lastStatus: json['last_status'] == 'ok' ? 'reported' : json['last_status'] as String?,
      lastAnswer: json['last_answer'] as String?,
      assistant: ChatAssistant.fromSession(json),
      schedule: json['schedule'] is Map<String, dynamic>
          ? json['schedule'] as Map<String, dynamic>
          : const {},
    );
  }

  final String id;

  /// What it does, in the user's words: "dimmi che tempo fa a Milano".
  final String instruction;

  /// Its short name, "Meteo Milano"; null for routines made before it had one.
  final String? title;

  /// What a list shows: its name, or its instruction when it has none.
  String get label => title ?? instruction;

  /// When, in words: "Every day at 07:00".
  final String scheduleText;
  final bool active;
  final DateTime nextRunAt;

  /// "always", "only_if" (speaks only when its condition holds) or "only_new" (only
  /// what it did not report before).
  final String mode;
  final DateTime? lastRunAt;

  /// "reported", "nothing" (checked, nothing to say), "failed" or "skipped" (missed while
  /// the server was down); null before a run.
  final String? lastStatus;
  final String? lastAnswer;

  /// The assistant it runs as (made in its chat); null: Echo.
  final ChatAssistant? assistant;

  /// When, as the server keeps it: {"kind": daily|weekdays|weekly|monthly|
  /// after_conversation, "time": "HH:MM", "days": [1..7], "day_of_month": n}.
  final Map<String, dynamic> schedule;

  /// Run after each conversation, never by the clock (the server's next run is year 9999).
  bool get afterConversation =>
      schedule['kind'] == 'after_conversation' || nextRunAt.year >= 9999;

  Routine copyWith({bool? active, DateTime? nextRunAt, String? mode}) => Routine(
        id: id,
        instruction: instruction,
        title: title,
        scheduleText: scheduleText,
        active: active ?? this.active,
        nextRunAt: nextRunAt ?? this.nextRunAt,
        mode: mode ?? this.mode,
        lastRunAt: lastRunAt,
        lastStatus: lastStatus,
        lastAnswer: lastAnswer,
        assistant: assistant,
        schedule: schedule,
      );
}

/// When a routine speaks, in words.
String routineModeText(String mode) => switch (mode) {
      'only_if' => 'Tells you only when its condition holds',
      'only_new' => 'Tells you only what is new',
      _ => 'Always tells you',
    };

/// The three ways a routine tells you, as the app offers them: (mode, short, long).
const routineModes = [
  ('always', 'Always', 'A notification every time it runs'),
  ('only_if', 'Only if…', 'Only when what you asked holds ("only if it will rain")'),
  ('only_new', 'Only new', 'Skips what it already told you'),
];
