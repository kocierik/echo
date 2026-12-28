import 'package:flutter/foundation.dart';
import '../utils/formatting.dart';
import 'echo_app.dart';
import 'place.dart';

/// A conversation as listed in Memories (`GET /api/conversations`, `/api/search`).
@immutable
final class ConversationCard {
  const ConversationCard({
    required this.id,
    required this.startedAt,
    this.title,
    this.summary,
    this.emoji,
    this.endedAt,
    this.duration = Duration.zero,
    this.segmentCount = 0,
    this.analysisStatus = 'completed',
    this.isOpen = false,
    this.people = const [],
    this.taskCount = 0,
    this.photoCount = 0,
    this.photoId,
    this.place,
    this.relevant = true,
  });

  factory ConversationCard.fromJson(Map<String, dynamic> json) {
    return ConversationCard(
      id: json['id'] as String,
      title: _text(json['title']),
      summary: _text(json['summary']),
      emoji: _text(json['emoji']),
      startedAt: DateTime.parse(json['started_at'] as String),
      endedAt: _date(json['ended_at']),
      duration: Duration(seconds: (json['duration_s'] as num? ?? 0).toInt()),
      segmentCount: (json['segment_count'] as num? ?? 0).toInt(),
      analysisStatus: json['analysis_status'] as String? ?? 'completed',
      isOpen: json['is_open'] as bool? ?? false,
      people: List<String>.unmodifiable(
        (json['people'] as List<dynamic>? ?? const []).whereType<String>(),
      ),
      taskCount: (json['task_count'] as num? ?? 0).toInt(),
      photoCount: (json['photo_count'] as num? ?? 0).toInt(),
      photoId: json['photo_id'] as String?,
      place: ConversationPlace.tryParse(json['place']),
      relevant: json['relevant'] as bool? ?? true,
    );
  }

  final String id;
  final String? title;
  final String? summary;
  final String? emoji;
  final DateTime startedAt;
  final DateTime? endedAt;
  final Duration duration;
  final int segmentCount;
  final String analysisStatus;

  /// Still capturing: speech in the next minutes joins this conversation.
  final bool isOpen;
  final List<String> people;
  final int taskCount;

  /// Photos from the wearable camera taken during the conversation.
  final int photoCount;

  /// The first of them: a photo on its own is a photo row on Today.
  final String? photoId;

  /// Where it mostly happened, when Places visited is on and the phone was there.
  final ConversationPlace? place;

  /// False: scattered phrases or small talk, kept apart under "Other moments".
  final bool relevant;

  /// Only a photo, nothing said: Today shows its thumbnail and title.
  bool get isPhoto => photoId != null && segmentCount == 0;

  /// Being transcribed or analysed: the title and summary are not there yet.
  bool get isProcessing =>
      !isOpen && (analysisStatus == 'pending' || analysisStatus == 'processing');
}

/// An unknown voice worth a name: its number in the transcript, and what it said that
/// matters ("Offered a referral at Amazon").
@immutable
final class VoiceQuestion {
  const VoiceQuestion({required this.group, required this.about});

  factory VoiceQuestion.fromJson(Map<String, dynamic> json) =>
      VoiceQuestion(group: json['group'] as int, about: json['about'] as String);

  final int group;
  final String about;
}

/// Who said what, in a segment where several voices spoke.
@immutable
final class Turn {
  const Turn({required this.text, this.speaker, this.speakerName, this.voiceGroup});

  factory Turn.fromJson(Map<String, dynamic> json) => Turn(
        speaker: json['speaker_label'] as String?,
        speakerName: json['speaker_name'] as String?,
        voiceGroup: json['voice_group'] as int?,
        text: json['text'] as String? ?? '',
      );

  final String? speaker;

  /// An unknown voice: the same number is the same voice in the whole conversation.
  final int? voiceGroup;

  /// "Marco", or "Person 2" for an unknown voice told apart from the others.
  final String? speakerName;
  final String text;

  /// "You", the person's name, or "Other".
  String get speakerLabel => speaker == 'self' ? 'You' : speakerName ?? _speakerWord(speaker);
}

/// One Segment of a conversation's transcript.
@immutable
final class TranscriptLine {
  const TranscriptLine({
    required this.segmentId,
    required this.recordedAt,
    required this.status,
    this.text,
    this.speaker,
    this.speakerName,
    this.voiceMatch,
    this.language,
    this.voiceGroup,
    this.turns = const [],
  });

  factory TranscriptLine.fromJson(Map<String, dynamic> json) {
    return TranscriptLine(
      segmentId: json['segment_id'] as String,
      text: _text(json['text']),
      speaker: json['speaker_label'] as String?,
      status: json['status'] as String? ?? 'completed',
      recordedAt: DateTime.parse(json['recorded_at'] as String),
      speakerName: json['speaker_name'] as String?,
      voiceMatch: json['voice_match'] as String?,
      language: json['language'] as String?,
      voiceGroup: json['voice_group'] as int?,
      turns: [
        for (final turn in json['turns'] as List<dynamic>? ?? const [])
          Turn.fromJson(turn as Map<String, dynamic>),
      ],
    );
  }

  final String segmentId;

  /// The language it was heard in ("en"); null while pending.
  final String? text;
  final String? speaker;

  /// The recognised voice ("Marco"), when Echo knows it.
  final String? speakerName;

  /// "auto", "confirmed", or "suggested" (Echo asks "Marco?").
  final String? voiceMatch;

  final String? language;

  /// An unknown voice: the same number is the same voice in the whole conversation.
  final int? voiceGroup;

  /// Several voices in the segment: each one's turn, in order; empty with one voice.
  final List<Turn> turns;

  bool get isSuggestion => voiceMatch == 'suggested' && speakerName != null;

  /// "You", the person's name, "Marco?" for a suggestion, or "Other".
  String get speakerLabel {
    if (speaker == 'self') return 'You';
    final name = speakerName;
    if (name != null) return isSuggestion ? '$name?' : name;
    return _speakerWord(speaker);
  }
  final String status;
  final DateTime recordedAt;

  bool get isPending => status == 'pending' || status == 'processing';
  bool get isFailed => status == 'failed';

  /// Transcribed, and nothing was said: noise, or a microphone sending no sound. Not
  /// shown (a line still pending or failed is).
  bool get isEmpty {
    if (isPending || isFailed) return false;
    final said = text;
    return said == null || cleanTranscript(said).isEmpty;
  }
}

/// Something Echo extracted: a person, task, event, idea or note.
@immutable
final class MemoryEntity {
  const MemoryEntity({
    required this.id,
    required this.type,
    required this.name,
    this.content,
    this.metadata = const {},
    this.sourceText,
    this.conversationId,
  });

  factory MemoryEntity.fromJson(Map<String, dynamic> json) {
    final metadata = json['metadata_'];
    return MemoryEntity(
      id: json['id'] as String,
      type: json['entity_type'] as String? ?? 'note',
      name: (json['name'] as String? ?? '').trim(),
      content: _text(json['content']),
      metadata: metadata is Map<String, dynamic>
          ? Map<String, dynamic>.unmodifiable(metadata)
          : const {},
      sourceText: _text(json['source_text']),
      conversationId: json['conversation_id'] as String?,
    );
  }

  final String id;

  /// person, task, event, idea or note.
  final String type;
  final String name;
  final String? content;
  final Map<String, dynamic> metadata;

  /// The transcript sentence it was extracted from.
  final String? sourceText;
  final String? conversationId;

  bool get done => metadata['done'] == true;

  /// For events: "2026-10-15" and "15:00" when known.
  String? get eventDate => metadata['event_date'] as String?;
  String? get eventTime => metadata['event_time'] as String?;
}

/// `GET /api/conversations/{id}`.
@immutable
/// A photo taken during a conversation (its image comes from the photos API).
@immutable
final class ConversationPhoto {
  const ConversationPhoto({
    required this.id,
    required this.takenAt,
    this.question,
    this.answer,
  });

  factory ConversationPhoto.fromJson(Map<String, dynamic> json) => ConversationPhoto(
        id: json['id'] as String,
        takenAt: DateTime.parse(json['taken_at'] as String),
        question: _text(json['question']),
        answer: _text(json['answer']),
      );

  final String id;
  final DateTime takenAt;
  final String? question;

  /// What Echo said about it.
  final String? answer;
}

final class ConversationDetail {
  const ConversationDetail({
    required this.card,
    required this.lines,
    required this.entities,
    this.photos = const [],
    this.appResults = const [],
    this.voiceQuestions = const [],
  });

  factory ConversationDetail.fromJson(Map<String, dynamic> json) {
    return ConversationDetail(
      card: ConversationCard.fromJson(json),
      lines: List.unmodifiable(
        (json['transcriptions'] as List<dynamic>? ?? const [])
            .map((item) => TranscriptLine.fromJson(item as Map<String, dynamic>))
            .where((line) => !line.isEmpty),
      ),
      entities: List.unmodifiable(
        (json['entities'] as List<dynamic>? ?? const [])
            .map((item) => MemoryEntity.fromJson(item as Map<String, dynamic>))
            .where((entity) => entity.name.isNotEmpty),
      ),
      photos: List.unmodifiable(
        (json['photos'] as List<dynamic>? ?? const [])
            .map((item) => ConversationPhoto.fromJson(item as Map<String, dynamic>)),
      ),
      appResults: List.unmodifiable(
        (json['app_results'] as List<dynamic>? ?? const [])
            .map((item) => AppResult.fromJson(item as Map<String, dynamic>)),
      ),
      voiceQuestions: List.unmodifiable(
        (json['voice_questions'] as List<dynamic>? ?? const [])
            .map((item) => VoiceQuestion.fromJson(item as Map<String, dynamic>)),
      ),
    );
  }

  final ConversationCard card;
  final List<TranscriptLine> lines;
  final List<MemoryEntity> entities;

  /// What the user's apps found in it, after it ended ("From your apps").
  final List<AppResult> appResults;

  /// "Who is this?", asked under the summary.
  final List<VoiceQuestion> voiceQuestions;

  /// In the order they were taken.
  final List<ConversationPhoto> photos;

  List<MemoryEntity> ofType(String type) =>
      entities.where((entity) => entity.type == type).toList();
}

/// `GET /api/search`.
@immutable
final class MemorySearchResults {
  const MemorySearchResults({required this.conversations, required this.entities});

  factory MemorySearchResults.fromJson(Map<String, dynamic> json) {
    return MemorySearchResults(
      conversations: List.unmodifiable(
        (json['conversations'] as List<dynamic>? ?? const [])
            .map((item) => ConversationCard.fromJson(item as Map<String, dynamic>)),
      ),
      entities: List.unmodifiable(
        (json['entities'] as List<dynamic>? ?? const [])
            .map((item) => MemoryEntity.fromJson(item as Map<String, dynamic>))
            .where((entity) => entity.name.isNotEmpty),
      ),
    );
  }

  final List<ConversationCard> conversations;
  final List<MemoryEntity> entities;

  bool get isEmpty => conversations.isEmpty && entities.isEmpty;
}

String? _text(Object? value) {
  if (value is! String) return null;
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

String _speakerWord(String? speaker) => switch (speaker?.toLowerCase()) {
      'self' => 'You',
      'other' => 'Other',
      _ => 'Unknown',
    };
