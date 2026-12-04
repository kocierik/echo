import '../../models/saved.dart';
import 'api_client.dart';

/// Saved: things the user asked Echo to keep and find again, in folders (Library →
/// Folders): of notes, or checklists ticked off. Saved by asking Echo, or added here.
abstract interface class SavedApi {
  Future<SavedOverview> getSaved();

  /// The things whose words match [query].
  Future<List<SavedItem>> searchSaved(String query);

  Future<SavedListDetail> getSavedList(String id);

  /// Every list, empty ones too ("Move to…").
  Future<List<SavedListChoice>> listSavedLists();

  Future<SavedItemDetail> getSavedItem(String id);

  /// Moves a thing to the list called [list] (started when new).
  Future<SavedItem> moveSavedItem(String id, String list);

  /// "Found it" and "Remove from Saved": the thing only, never its photo.
  Future<void> deleteSavedItem(String id);

  /// The place the phone could read only once Echo was opened.
  Future<SavedItem> putSavedPlace(String id, SavedPlace place);

  /// Every folder, empty ones too.
  Future<FoldersOverview> listFolders();

  /// Refused (ApiException 409) when one has the name already.
  Future<Folder> createFolder(FolderDraft draft);
  Future<Folder> updateFolder(String id, FolderDraft draft);

  /// The folder and its things; its documents stay, in no folder.
  Future<void> deleteFolder(String id);

  /// A thing added by hand (the same title again: that one, to do again).
  Future<SavedItem> addToFolder(String folderId, String title);

  /// A checklist's thing ticked off, or back.
  Future<SavedItem> setSavedDone(String id, bool done);

  /// Deletes a checklist's ticked-off things.
  Future<void> clearDone(String folderId);

  /// Files a document in a folder ([folderId] null: in none).
  Future<void> fileDocument(String documentId, String? folderId);
}

mixin SavedEndpoints on ApiClient implements SavedApi {
  @override
  Future<SavedOverview> getSaved() async {
    final response = await get('/api/saved');
    return parse(response.data, (data) => SavedOverview.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<List<SavedItem>> searchSaved(String query) async {
    final response = await get('/api/saved?q=${Uri.encodeQueryComponent(query)}');
    return parse(response.data, (data) {
      final results = (data as Map<String, dynamic>)['results'];
      if (results is! List<dynamic>) throw const FormatException('results');
      return [for (final item in results) SavedItem.fromJson(item as Map<String, dynamic>)];
    });
  }

  @override
  Future<SavedListDetail> getSavedList(String id) async {
    final response = await get('/api/saved/lists/${Uri.encodeComponent(id)}');
    return parse(response.data, (data) => SavedListDetail.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<List<SavedListChoice>> listSavedLists() async {
    final response = await get('/api/saved/lists', shape: JsonShape.list);
    return parse(
      response.data,
      (data) => [
        for (final item in data as List<dynamic>)
          SavedListChoice.fromJson(item as Map<String, dynamic>),
      ],
    );
  }

  @override
  Future<SavedItemDetail> getSavedItem(String id) async {
    final response = await get('/api/saved/items/${Uri.encodeComponent(id)}');
    return parse(response.data, (data) => SavedItemDetail.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<SavedItem> moveSavedItem(String id, String list) async {
    final response = await patch('/api/saved/items/${Uri.encodeComponent(id)}', body: {'list': list});
    return parse(response.data, (data) => SavedItem.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<void> deleteSavedItem(String id) => delete('/api/saved/items/${Uri.encodeComponent(id)}');

  @override
  Future<SavedItem> putSavedPlace(String id, SavedPlace place) async {
    final response = await put(
      '/api/saved/items/${Uri.encodeComponent(id)}/place',
      body: place.toJson(),
    );
    return parse(response.data, (data) => SavedItem.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<FoldersOverview> listFolders() async {
    final response = await get('/api/saved/folders');
    return parse(response.data, (data) => FoldersOverview.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<Folder> createFolder(FolderDraft draft) async {
    final response = await post('/api/saved/folders', body: draft.toJson(), expect: const {201});
    return parse(response.data, (data) => Folder.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<Folder> updateFolder(String id, FolderDraft draft) async {
    final response =
        await patch('/api/saved/folders/${Uri.encodeComponent(id)}', body: draft.toJson());
    return parse(response.data, (data) => Folder.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<void> deleteFolder(String id) => delete('/api/saved/folders/${Uri.encodeComponent(id)}');

  @override
  Future<SavedItem> addToFolder(String folderId, String title) async {
    final response = await post(
      '/api/saved/folders/${Uri.encodeComponent(folderId)}/items',
      body: {'title': title},
      expect: const {201},
    );
    return parse(response.data, (data) => SavedItem.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<SavedItem> setSavedDone(String id, bool done) async {
    final response = await patch('/api/saved/items/${Uri.encodeComponent(id)}', body: {'done': done});
    return parse(response.data, (data) => SavedItem.fromJson(data as Map<String, dynamic>));
  }

  @override
  Future<void> clearDone(String folderId) async {
    await post('/api/saved/folders/${Uri.encodeComponent(folderId)}/clear-done');
  }

  @override
  Future<void> fileDocument(String documentId, String? folderId) async {
    await patch('/api/documents/${Uri.encodeComponent(documentId)}', body: {'list_id': folderId});
  }
}
