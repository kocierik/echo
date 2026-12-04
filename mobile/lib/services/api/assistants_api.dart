import '../../models/assistant.dart';
import 'api_client.dart';

/// The chat side of the user's apps (routers/apps.py): read, and edited with its notes
/// and documents.
abstract interface class AssistantsApi {
  Future<List<Assistant>> listAssistants();
  Future<Assistant> updateAssistant(String id, AssistantDraft draft);

  /// ✨ Improve: a few words of instructions made into full ones.
  Future<String> improveInstructions({required String name, required String instructions});
}

mixin AssistantsEndpoints on ApiClient implements AssistantsApi {
  @override
  Future<List<Assistant>> listAssistants() async {
    final response = await get('/api/assistants');
    return parse(response.data, (data) {
      final items = (data as Map<String, dynamic>)['assistants'] as List<dynamic>? ?? const [];
      return [
        for (final item in items)
          if (item is Map<String, dynamic>) Assistant.fromJson(item),
      ];
    });
  }

  @override
  Future<Assistant> updateAssistant(String id, AssistantDraft draft) async {
    final response = await patch('/api/assistants/$id', body: draft.toJson());
    return parse(response.data, (data) => Assistant.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<String> improveInstructions({required String name, required String instructions}) async {
    final response = await post(
      '/api/assistants/improve',
      body: {'name': name, 'instructions': instructions},
      timeout: queryTimeout,
    );
    return parse(
      response.data,
      (data) => (data as Map<String, dynamic>)['instructions'] as String,
    );
  }
}
