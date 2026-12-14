import 'package:echo_app/models/saved.dart';
import 'package:echo_app/screens/saved_item_screen.dart';
import 'package:echo_app/screens/folder_edit_screen.dart';
import 'package:echo_app/screens/folder_screen.dart';
import 'package:echo_app/screens/folders_screen.dart';
import 'package:echo_app/services/api/saved_api.dart';
import 'package:echo_app/theme/app_theme.dart';
import 'package:echo_app/utils/directions.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../support/screenshot.dart';

final _now = DateTime(2026, 10, 23, 18);

SavedItem _item(
  String id,
  String title, {
  String list = 'Wines',
  SavedPlace? place,
  bool latestOnly = false,
  int? keepDays,
  String? details,
  List<SavedPerson> people = const [],
  DateTime? doneAt,
  String source = 'chat',
  Map<String, dynamic> fields = const {},
}) =>
    SavedItem(
      id: id,
      listId: 'list-$list',
      list: list,
      title: title,
      details: details,
      place: place,
      people: people,
      latestOnly: latestOnly,
      keepDays: keepDays,
      doneAt: doneAt,
      source: source,
      fields: fields,
      savedAt: DateTime(2026, 10, 23, 9, 40),
    );

const _viaRoma = SavedPlace(latitude: 45.46, longitude: 9.19, address: 'Via Roma 12, Milano');

final class _FakeSavedApi implements SavedApi {
  _FakeSavedApi(this.overview);

  SavedOverview overview;
  var folders = const FoldersOverview(folders: [
    Folder(id: 'list-Shopping', name: 'Shopping', kind: 'checklist', color: 'yellow', count: 3, open: 2),
    Folder(id: 'list-Wines', name: 'Wines', count: 5, documents: 1),
  ]);
  List<SavedItem> shopping = [
    _item('milk', 'Milk', list: 'Shopping', source: 'voice'),
    _item('eggs', 'Eggs, 6', list: 'Shopping', source: 'heard'),
    _item('bread', 'Bread', list: 'Shopping', doneAt: DateTime(2026, 10, 22)),
  ];
  final created = <FolderDraft>[];
  final deletedFolders = <String>[];
  final added = <(String, String)>[];
  final ticks = <(String, bool)>[];
  final cleared = <String>[];
  final deleted = <String>[];
  final moved = <(String, String)>[];
  final searches = <String>[];
  SavedItemDetail? detail;

  @override
  Future<SavedOverview> getSaved() async => overview;

  @override
  Future<List<SavedItem>> searchSaved(String query) async {
    searches.add(query);
    return [_item('b1', 'Dune', list: 'Books', details: 'From Giulia')];
  }

  @override
  Future<void> deleteSavedItem(String id) async {
    deleted.add(id);
    overview = SavedOverview(
      total: overview.total - 1,
      places: overview.places.where((i) => i.id != id).toList(),
      lists: overview.lists,
    );
  }

  @override
  Future<SavedItemDetail> getSavedItem(String id) async => detail!;

  @override
  Future<List<SavedListChoice>> listSavedLists() async => const [
        SavedListChoice(id: 'list-Wines', name: 'Wines', count: 2),
        SavedListChoice(id: 'list-Books', name: 'Books', count: 1),
      ];

  @override
  Future<SavedItem> moveSavedItem(String id, String list) async {
    moved.add((id, list));
    return _item(id, 'x', list: list);
  }

  @override
  Future<SavedListDetail> getSavedList(String id) async => id == 'list-Shopping'
      ? SavedListDetail(
          list: SavedListChoice(
            id: id, name: 'Shopping', count: shopping.length, kind: 'checklist', autoAdd: true,
          ),
          items: shopping,
        )
      : SavedListDetail(
          list: const SavedListChoice(id: 'list-Wines', name: 'Wines', count: 5),
          items: [for (var i = 0; i < 5; i++) _item('w$i', 'Wine $i')],
          documents: const [FolderDocument(id: 'd1', title: 'Enoteca list.pdf', pages: 4)],
        );

  @override
  Future<SavedItem> putSavedPlace(String id, SavedPlace place) async => _item(id, 'x');

  @override
  Future<FoldersOverview> listFolders() async => folders;

  @override
  Future<Folder> createFolder(FolderDraft draft) async {
    created.add(draft);
    return Folder(id: 'list-new', name: draft.name, kind: draft.kind);
  }

  @override
  Future<Folder> updateFolder(String id, FolderDraft draft) async => Folder(id: id, name: draft.name);

  @override
  Future<void> deleteFolder(String id) async => deletedFolders.add(id);

  @override
  Future<SavedItem> addToFolder(String folderId, String title) async {
    added.add((folderId, title));
    final item = _item('new', title, list: 'Shopping', source: 'app');
    shopping = [item, ...shopping];
    return item;
  }

  @override
  Future<SavedItem> setSavedDone(String id, bool done) async {
    ticks.add((id, done));
    shopping = [
      for (final item in shopping)
        item.id == id
            ? _item(item.id, item.title, list: 'Shopping', doneAt: done ? DateTime(2026, 10, 23) : null)
            : item,
    ];
    return shopping.firstWhere((item) => item.id == id);
  }

  @override
  Future<void> clearDone(String folderId) async {
    cleared.add(folderId);
    shopping = [for (final item in shopping) if (!item.done) item];
  }

  @override
  Future<void> fileDocument(String documentId, String? folderId) async {}
}

SavedOverview _overview() => SavedOverview(
      total: 5,
      latestList: 'Wines',
      places: [_item('car', 'Car', list: 'Your car', place: _viaRoma, latestOnly: true, keepDays: 7)],
      lists: [
        SavedListSummary(
          id: 'list-Wines',
          name: 'Wines',
          count: 5,
          items: [
            _item('w1', 'Barolo 2019', people: const [SavedPerson(name: 'Marco Rossi')]),
            _item('w2', 'Vermentino'),
          ],
        ),
        const SavedListSummary(
          id: 'list-Receipts',
          name: 'Receipts',
          count: 7,
          items: [],
          weekSum: SavedSum(count: 7, totals: {'EUR': 184.3}),
        ),
      ],
    );

Future<List<Uri>> _show(WidgetTester tester, _FakeSavedApi api) async {
  final opened = <Uri>[];
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.light,
    home: FoldersScreen(
      api: api,
      onOpenTodo: () {},
      todo: '3 open',
      clock: () => _now,
      openLink: (uri) async => opened.add(uri),
    ),
  ));
  await tester.pumpAndSettle();
  return opened;
}

void main() {
  testWidgets('at 2.0 text scale Folders does not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _show(tester, _FakeSavedApi(_overview()));
    expect(tester.takeException(), isNull);
  });

  testWidgets('To do first, the car, then every folder with what is in it', (tester) async {
    await _show(tester, _FakeSavedApi(_overview()));
    await screenshot(tester, 'folders');

    expect(find.byKey(const Key('folders-todo')), findsOneWidget);
    expect(find.text('From your conversations · 3 open'), findsOneWidget);
    expect(find.text('Your car'), findsOneWidget);
    expect(find.text('Via Roma 12, Milano'), findsOneWidget);
    expect(find.text('Shopping'), findsOneWidget);
    expect(find.text('2 to do'), findsOneWidget);
    expect(find.text('5 notes · 1 document'), findsOneWidget);
  });

  testWidgets('Directions open the maps, Found it removes the car', (tester) async {
    final api = _FakeSavedApi(_overview());
    final opened = await _show(tester, api);

    await tester.tap(find.byKey(const Key('saved-directions-car')));
    await tester.tap(find.byKey(const Key('saved-found-car')));
    await tester.pump();

    expect(opened.single.toString(), contains('45.46%2C9.19'));
    // Gone at once, deleted only when Undo is no longer offered
    expect(find.text('Your car'), findsNothing);
    expect(api.deleted, isEmpty);
    // The bar shows, waits its 5 s, then goes: only then the car is deleted
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(api.deleted, ['car']);
  });

  testWidgets('Undo after Found it keeps the car', (tester) async {
    final api = _FakeSavedApi(_overview());
    await _show(tester, api);

    await tester.tap(find.byKey(const Key('saved-found-car')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();

    expect(api.deleted, isEmpty);
    expect(find.byKey(const Key('saved-found-car')), findsOneWidget);
  });

  testWidgets('the search shows what matches', (tester) async {
    final api = _FakeSavedApi(_overview());
    await _show(tester, api);

    await tester.enterText(find.byKey(const Key('saved-search')), 'giulia');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(api.searches, ['giulia']);
    expect(find.text('Dune'), findsOneWidget);
    expect(find.text('Your car'), findsNothing);
  });

  testWidgets('no folders yet says how to make one', (tester) async {
    final api = _FakeSavedApi(const SavedOverview(total: 0, places: [], lists: []))
      ..folders = const FoldersOverview(folders: []);
    await _show(tester, api);
    await screenshot(tester, 'folders-empty');

    expect(find.textContaining('make a shopping list'), findsOneWidget);
  });

  testWidgets('a folder of notes shows its things and its documents', (tester) async {
    await _show(tester, _FakeSavedApi(_overview()));

    await tester.tap(find.byKey(const Key('folder-list-Wines')));
    await tester.pumpAndSettle();
    await screenshot(tester, 'folder-notes');

    expect(find.byKey(const Key('folder-name')), findsOneWidget);
    expect(find.text('Wine 4'), findsOneWidget);
    expect(find.text('Enoteca list.pdf'), findsOneWidget);
  });

  testWidgets('a checklist: add, tick off, clear what is done', (tester) async {
    final api = _FakeSavedApi(_overview());
    await _show(tester, api);
    await tester.tap(find.byKey(const Key('folder-list-Shopping')));
    await tester.pumpAndSettle();
    await screenshot(tester, 'folder-checklist');

    expect(find.text('By voice · Today'), findsOneWidget);
    expect(find.text('From a conversation · Today'), findsOneWidget);
    expect(find.text('Done · 1'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('folder-add')), 'Coffee');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('check-milk')));
    await tester.pumpAndSettle();

    expect(api.added, [('list-Shopping', 'Coffee')]);
    expect(api.ticks, [('milk', true)]);
    expect(find.text('Done · 2'), findsOneWidget);

    await tester.tap(find.byKey(const Key('folder-clear-done')));
    await tester.pumpAndSettle();
    expect(api.cleared, ['list-Shopping']);
    expect(find.text('Milk'), findsNothing);
    expect(find.text('Coffee'), findsOneWidget);
  });

  testWidgets('+ makes a checklist that takes what is mentioned, then opens it', (tester) async {
    final api = _FakeSavedApi(_overview());
    await _show(tester, api);

    await tester.tap(find.byKey(const Key('folders-new')));
    await tester.pumpAndSettle();
    expect(tester.widget<TextButton>(find.byKey(const Key('folder-save'))).onPressed, isNull);
    await tester.enterText(find.byKey(const Key('folder-name-field')), 'Lisbon trip');
    await tester.tap(find.byKey(const Key('folder-color-blue')));
    await tester.tap(find.byKey(const Key('folder-keep-7')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('folder-save')));
    await tester.pumpAndSettle();

    final draft = api.created.single;
    expect(draft.toJson(), {
      'name': 'Lisbon trip', 'kind': 'checklist', 'color': 'blue', 'auto_add': true,
      'latest_only': false, 'keep_days': 7,
    });
    expect(find.byType(FolderScreen), findsOneWidget);
  });

  testWidgets('a folder is deleted only after asking, and closes', (tester) async {
    final api = _FakeSavedApi(_overview());
    await _show(tester, api);
    await tester.tap(find.byKey(const Key('folder-list-Wines')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('folder-edit')));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const Key('folder-delete')),
      200,
      scrollable: find
          .descendant(of: find.byType(FolderEditScreen), matching: find.byType(Scrollable))
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('folder-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(api.deletedFolders, ['list-Wines']);
    expect(find.byType(FolderEditScreen), findsNothing);
    expect(find.byType(FolderScreen), findsNothing);
    expect(find.byType(FoldersScreen), findsOneWidget);
  });

  test("this week's amounts add up per currency", () {
    final items = [
      _item('a', 'Shop', fields: const {'amount': 12.5}),
      _item('b', 'Bar', fields: const {'amount': 3.2}),
      SavedItem(
        id: 'c', listId: 'l', list: 'Receipts', title: 'Old', fields: const {'amount': 50},
        savedAt: DateTime(2026, 10, 1),
      ),
    ];
    expect(weekTotal(items, _now), '€15.70');
    expect(weekTotal(const [], _now), isNull);
  });

  group('a saved thing', () {
    SavedItemDetail detail() => SavedItemDetail(
          item: _item('w1', 'Barolo 2019', details: 'Cantina Rinaldi', place: _viaRoma),
          at: DateTime(2026, 10, 18, 21, 40),
          photoText: 'Barolo DOCG 2019, Cantina Rinaldi.',
          people: const [SavedPerson(name: 'Marco', id: 'p1')],
          request: 'Echo, salvami questo vino',
          conversation: SavedConversation(
            id: 'c1',
            title: 'Cena con Marco',
            startedAt: DateTime(2026, 10, 18, 21),
            duration: const Duration(minutes: 72),
          ),
        );

    Future<(List<String>, List<String>)> showItem(WidgetTester tester, _FakeSavedApi api) async {
      final asked = <String>[];
      final people = <String>[];
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
                builder: (_) => SavedItemScreen(
                  itemId: 'w1',
                  api: api,
                  onAsk: asked.add,
                  openPerson: (context, id) async => people.add(id),
                  clock: () => _now,
                ),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return (asked, people);
    }

    testWidgets('shows its moment and what Echo read', (tester) async {
      final api = _FakeSavedApi(_overview())..detail = detail();
      final (_, people) = await showItem(tester, api);
      await screenshot(tester, 'saved-item');

      // The thing is the title (and its collapsed twin); its folder a line under it
      expect(find.text('In Wines'), findsOneWidget);
      expect(find.text('WINES'), findsNothing); // no overline repeating the list
      expect(find.text('Sunday 18 October, 21:40'), findsOneWidget);
      expect(find.text('Via Roma 12, Milano'), findsOneWidget);
      expect(find.text('Cena con Marco'), findsOneWidget);
      expect(find.text('1 h 12 min'), findsOneWidget);
      expect(find.text('"Echo, salvami questo vino"'), findsOneWidget);
      expect(find.text('Barolo DOCG 2019, Cantina Rinaldi.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('saved-person-Marco')));
      expect(people, ['p1']);
    });

    testWidgets('Ask about it goes to Ask with the thing', (tester) async {
      final api = _FakeSavedApi(_overview())..detail = detail();
      final (asked, _) = await showItem(tester, api);

      await tester.scrollUntilVisible(find.byKey(const Key('saved-ask')), 200);
      await tester.ensureVisible(find.byKey(const Key('saved-ask')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saved-ask')));
      await tester.pumpAndSettle();

      expect(asked.single, contains('"Barolo 2019"'));
    });

    testWidgets('Move to… another list, or a new one', (tester) async {
      final api = _FakeSavedApi(_overview())..detail = detail();
      await showItem(tester, api);

      await tester.scrollUntilVisible(find.byKey(const Key('saved-move')), 200);
      await tester.ensureVisible(find.byKey(const Key('saved-move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saved-move')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('move-to-list-Wines')), findsNothing); // its own
      await tester.tap(find.byKey(const Key('move-to-list-Books')));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(find.byKey(const Key('saved-move')), 200);
      await tester.ensureVisible(find.byKey(const Key('saved-move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saved-move')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('move-new-list')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('new-list-name')), 'Cellar');
      await tester.tap(find.byKey(const Key('new-list-create')));
      await tester.pumpAndSettle();

      expect(api.moved, [('w1', 'Books'), ('w1', 'Cellar')]);
    });

    testWidgets('Remove asks first, then removes only the thing', (tester) async {
      final api = _FakeSavedApi(_overview())..detail = detail();
      await showItem(tester, api);

      await tester.scrollUntilVisible(find.byKey(const Key('saved-remove')), 200);
      await tester.ensureVisible(find.byKey(const Key('saved-remove')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('saved-remove')));
      await tester.pumpAndSettle();
      expect(find.textContaining('stay in your memory'), findsOneWidget);
      await tester.tap(find.byKey(const Key('saved-remove-confirm')));
      await tester.pumpAndSettle();

      expect(api.deleted, ['w1']);
      expect(find.text('open'), findsOneWidget); // back where it was opened
    });
  });

  test('directions in Apple Maps on iOS, Google Maps on Android', () {
    expect(
      directionsUri(_viaRoma, iOS: true).toString(),
      'https://maps.apple.com/?daddr=45.46%2C9.19',
    );
    expect(
      directionsUri(_viaRoma, iOS: false).toString(),
      'https://www.google.com/maps/dir/?api=1&destination=45.46%2C9.19',
    );
  });
}
