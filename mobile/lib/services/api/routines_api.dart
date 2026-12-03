import '../../models/routine.dart';
import '../../models/routine_catalog.dart';
import '../../models/routine_run.dart';
import 'api_client.dart';

/// Routines: what Echo does on its own, and when (created by asking Echo).
abstract interface class RoutinesApi {
  Future<List<Routine>> listRoutines();

  /// Pause or resume; resuming counts from now.
  Future<Routine> setRoutineActive(String id, bool active);

  Future<void> deleteRoutine(String id);

  /// The runs, newest first: of one routine, from [since], before [before].
  Future<RoutineRunPage> listRoutineRuns({
    String? routineId,
    DateTime? since,
    DateTime? before,
    int limit = 30,
  });

  /// Puts the run into the thread with Echo ("Ask about this"); returns the thread's id.
  Future<String> askAboutRoutineRun(String runId);
}

/// Routines made and changed in the app: what Echo does, when, and how it tells you.
abstract interface class RoutineEditApi {
  /// [schedule] as the server keeps it: {"kind": "weekdays", "time": "07:00"}.
  Future<Routine> createRoutine({
    required String instruction,
    required Map<String, dynamic> schedule,
    String mode = 'always',
  });

  /// Changes when it runs and how it tells you; what is left null stays.
  Future<Routine> updateRoutine(String id, {Map<String, dynamic>? schedule, String? mode});
}

mixin RoutineEditEndpoints on ApiClient implements RoutineEditApi {
  @override
  Future<Routine> createRoutine({
    required String instruction,
    required Map<String, dynamic> schedule,
    String mode = 'always',
  }) async {
    final response = await post(
      '/api/routines',
      body: {'instruction': instruction, 'schedule': schedule, 'mode': mode},
      expect: const {201},
    );
    return parse(response.data, (data) => Routine.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<Routine> updateRoutine(String id, {Map<String, dynamic>? schedule, String? mode}) async {
    final response = await patch('/api/routines/$id', body: {
      if (schedule != null) 'schedule': schedule,
      if (mode != null) 'mode': mode,
    });
    return parse(response.data, (data) => Routine.fromJson(data as Map<String, dynamic>));
  }
}

/// The catalog of ready-made routines (services/agents/routine_catalog.py on the server).
abstract interface class RoutineCatalogApi {
  Future<List<CatalogRoutine>> routineCatalog();

  /// Adds the entry as one of the user's routines, at [time] ("HH:MM") or its own.
  Future<Routine> addCatalogRoutine(String key, {String? time});

  Future<void> deleteRoutine(String id);
}

mixin RoutineCatalogEndpoints on ApiClient implements RoutineCatalogApi {
  @override
  Future<List<CatalogRoutine>> routineCatalog() async {
    final response = await get('/api/routines/catalog', shape: JsonShape.list);
    return parse(
      response.data,
      (data) => [
        for (final item in data as List<dynamic>)
          CatalogRoutine.fromJson(item as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<Routine> addCatalogRoutine(String key, {String? time}) async {
    final response = await post(
      '/api/routines/catalog/$key',
      body: {if (time != null) 'time': time},
      expect: const {201},
    );
    return parse(response.data, (data) => Routine.fromJson(data as Map<String, dynamic>));
  }
}

mixin RoutineEndpoints on ApiClient implements RoutinesApi {
  @override
  Future<List<Routine>> listRoutines() async {
    final response = await get('/api/routines', shape: JsonShape.list);
    return parse(
      response.data,
      (data) => [
        for (final item in data as List<dynamic>) Routine.fromJson(item as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<Routine> setRoutineActive(String id, bool active) async {
    final response = await patch('/api/routines/$id', body: {'active': active});
    return parse(response.data, (data) => Routine.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<void> deleteRoutine(String id) => delete('/api/routines/$id');

  @override
  Future<RoutineRunPage> listRoutineRuns({
    String? routineId,
    DateTime? since,
    DateTime? before,
    int limit = 30,
  }) async {
    final path = Uri(path: '/api/routine-runs', queryParameters: {
      if (routineId != null) 'routine_id': routineId,
      if (since != null) 'since': since.toUtc().toIso8601String(),
      if (before != null) 'before': before.toUtc().toIso8601String(),
      'limit': '$limit',
    }).toString();
    final response = await get(path);
    return parse(
      response.data,
      (data) => RoutineRunPage.fromJson(data as Map<String, dynamic>),
    );
  }

  @override
  Future<String> askAboutRoutineRun(String runId) async {
    final response = await post('/api/routine-runs/$runId/ask');
    return parse(
      response.data,
      (data) => (data as Map<String, dynamic>)['session_id'] as String,
    );
  }
}
