import '../../models/echo_app.dart';
import 'api_client.dart';

/// Apps (`/api/apps`): an assistant with the routines that run as it, from the catalog
/// or made in the app ("Write it" drafts one from a sentence).
abstract interface class AppsApi {
  Future<AppCatalog> appCatalog();

  /// Installs a catalog app (again: the one already installed).
  Future<EchoApp> installApp(String key);

  Future<List<EchoApp>> listApps();

  Future<AppDraft> draftApp(String description);

  Future<EchoApp> createApp({
    required String name,
    required String emoji,
    required String summary,
    required String instructions,
    required List<AppRoutineInput> routines,
  });

  /// Changes it; [routines], when given, are all of them: the ones left out go.
  Future<EchoApp> updateApp(
    String id, {
    String? name,
    String? emoji,
    String? summary,
    String? instructions,
    List<AppRoutineInput>? routines,
  });

  /// The app and its routines; its chats stay, with plain Echo.
  Future<void> removeApp(String id);
}

mixin AppsEndpoints on ApiClient implements AppsApi {
  @override
  Future<AppCatalog> appCatalog() async {
    final response = await get('/api/apps/catalog');
    return parse(response.data, (data) => AppCatalog.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<EchoApp> installApp(String key) async {
    final response = await post('/api/apps/catalog/$key', expect: const {201});
    return parse(response.data, (data) => EchoApp.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<List<EchoApp>> listApps() async {
    final response = await get('/api/apps', shape: JsonShape.list);
    return parse(
      response.data,
      (data) => [for (final a in data as List<dynamic>) EchoApp.fromJson(a as Map<String, dynamic>)],
    );
  }

  @override
  Future<AppDraft> draftApp(String description) async {
    final response = await post('/api/apps/draft', body: {'description': description});
    return parse(response.data, (data) => AppDraft.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<EchoApp> createApp({
    required String name,
    required String emoji,
    required String summary,
    required String instructions,
    required List<AppRoutineInput> routines,
  }) async {
    final response = await post('/api/apps', expect: const {201}, body: {
      'name': name,
      'emoji': emoji,
      'summary': summary,
      'instructions': instructions,
      'routines': [for (final r in routines) r.toJson()],
    });
    return parse(response.data, (data) => EchoApp.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<EchoApp> updateApp(
    String id, {
    String? name,
    String? emoji,
    String? summary,
    String? instructions,
    List<AppRoutineInput>? routines,
  }) async {
    final response = await patch('/api/apps/$id', body: {
      if (name != null) 'name': name,
      if (emoji != null) 'emoji': emoji,
      if (summary != null) 'summary': summary,
      if (instructions != null) 'instructions': instructions,
      if (routines != null) 'routines': [for (final r in routines) r.toJson()],
    });
    return parse(response.data, (data) => EchoApp.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<void> removeApp(String id) => delete('/api/apps/$id');
}
