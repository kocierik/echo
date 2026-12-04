import 'package:flutter/foundation.dart';

import 'assistant.dart';
import 'routine.dart';

/// A part of an app: what it does after each conversation, at a time, or in chat.
@immutable
final class AppPart {
  const AppPart({required this.kind, required this.text, this.when});

  factory AppPart.fromJson(Map<String, dynamic> json) => AppPart(
        kind: json['kind'] as String? ?? 'chat',
        text: json['text'] as String? ?? '',
        when: json['when'] as String?,
      );

  /// "after_conversation" | "scheduled" | "chat"
  final String kind;
  final String text;

  /// "Every day at 18:00"; null for chat.
  final String? when;
}

/// A ready-made app (`GET /api/apps/catalog`).
@immutable
final class CatalogApp {
  const CatalogApp({
    required this.key,
    required this.name,
    required this.emoji,
    required this.category,
    required this.summary,
    required this.description,
    this.parts = const [],
    this.needs = const [],
    this.example = const [],
    this.featured = false,
    this.appId,
  });

  factory CatalogApp.fromJson(Map<String, dynamic> json) => CatalogApp(
        key: json['key'] as String,
        name: json['name'] as String? ?? '',
        emoji: json['emoji'] as String? ?? '🤖',
        category: json['category'] as String? ?? '',
        summary: json['summary'] as String? ?? '',
        description: json['description'] as String? ?? '',
        parts: [
          for (final p in json['parts'] as List<dynamic>? ?? const [])
            AppPart.fromJson(p as Map<String, dynamic>),
        ],
        needs: [for (final n in json['needs'] as List<dynamic>? ?? const []) n as String],
        example: [for (final e in json['example'] as List<dynamic>? ?? const []) e as String],
        featured: json['featured'] as bool? ?? false,
        appId: json['app_id'] as String?,
      );

  final String key;
  final String name;
  final String emoji;
  final String category;
  final String summary;
  final String description;
  final List<AppPart> parts;
  final List<String> needs;
  final List<String> example;
  final bool featured;

  /// Installed: that app's id.
  final String? appId;

  bool get installed => appId != null;
}

@immutable
final class AppCatalog {
  const AppCatalog({required this.categories, required this.apps});

  factory AppCatalog.fromJson(Map<String, dynamic> json) => AppCatalog(
        categories: [for (final c in json['categories'] as List<dynamic>? ?? const []) c as String],
        apps: [
          for (final a in json['apps'] as List<dynamic>? ?? const [])
            CatalogApp.fromJson(a as Map<String, dynamic>),
        ],
      );

  final List<String> categories;
  final List<CatalogApp> apps;
}

/// One of the user's apps (`/api/apps`): the assistant it chats as and the routines that
/// run as it.
@immutable
final class EchoApp {
  const EchoApp({
    required this.id,
    required this.name,
    required this.emoji,
    this.summary = '',
    this.instructions = '',
    this.catalogKey,
    this.routines = const [],
  });

  factory EchoApp.fromJson(Map<String, dynamic> json) => EchoApp(
        id: json['id'] as String,
        name: json['name'] as String? ?? '',
        emoji: json['emoji'] as String? ?? '🤖',
        summary: json['summary'] as String? ?? '',
        instructions: json['instructions'] as String? ?? '',
        catalogKey: json['catalog_key'] as String?,
        routines: [
          for (final r in json['routines'] as List<dynamic>? ?? const [])
            Routine.fromJson(r as Map<String, dynamic>),
        ],
      );

  final String id;
  final String name;
  final String emoji;
  final String summary;
  final String instructions;
  final String? catalogKey;
  final List<Routine> routines;

  /// Its chat in Ask.
  ChatAssistant get assistant => ChatAssistant(id: id, name: name, emoji: emoji);

  Routine? get afterConversation => routines.where((r) => r.afterConversation).firstOrNull;
  Routine? get scheduled => routines.where((r) => !r.afterConversation).firstOrNull;
}

/// What "Write it" proposes from a sentence, to change before saving.
@immutable
final class AppDraft {
  const AppDraft({
    required this.name,
    required this.emoji,
    required this.summary,
    required this.instructions,
    this.afterConversation,
    this.scheduledInstruction,
    this.schedule,
  });

  factory AppDraft.fromJson(Map<String, dynamic> json) {
    final after = json['after_conversation'] as Map<String, dynamic>?;
    final scheduled = json['scheduled'] as Map<String, dynamic>?;
    return AppDraft(
      name: json['name'] as String? ?? '',
      emoji: json['emoji'] as String? ?? '🤖',
      summary: json['summary'] as String? ?? '',
      instructions: json['instructions'] as String? ?? '',
      afterConversation: after?['instruction'] as String?,
      scheduledInstruction: scheduled?['instruction'] as String?,
      schedule: scheduled?['schedule'] as Map<String, dynamic>?,
    );
  }

  final String name;
  final String emoji;
  final String summary;
  final String instructions;
  final String? afterConversation;
  final String? scheduledInstruction;
  final Map<String, dynamic>? schedule;
}

/// A routine of an app as it is saved: an existing one has its [id].
@immutable
final class AppRoutineInput {
  const AppRoutineInput({
    required this.instruction,
    required this.schedule,
    this.id,
    this.mode = 'always',
    this.active = true,
  });

  final String? id;
  final String instruction;
  final Map<String, dynamic> schedule;
  final String mode;
  final bool active;

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'instruction': instruction,
        'schedule': schedule,
        'mode': mode,
        'active': active,
      };
}

/// What an app found in a conversation ("From your apps").
@immutable
final class AppResult {
  const AppResult({
    required this.appId,
    required this.appName,
    required this.appEmoji,
    required this.text,
  });

  factory AppResult.fromJson(Map<String, dynamic> json) => AppResult(
        appId: json['app_id'] as String,
        appName: json['app_name'] as String? ?? '',
        appEmoji: json['app_emoji'] as String? ?? '🤖',
        text: json['text'] as String? ?? '',
      );

  final String appId;
  final String appName;
  final String appEmoji;
  final String text;
}
