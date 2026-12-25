import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizguard/core/api.dart';
import 'package:quizguard/core/sessions.dart';
import 'package:quizguard/library.dart';

class LibraryApi extends ApiClient {
  int calls = 0;
  List<String>? saved;
  @override
  Future<Json> topics(
    TeacherCredential teacher,
    String id, {
    bool analyze = false,
    List<String>? included,
  }) async {
    if (analyze) {
      calls++;
      if (calls == 1) throw QuizIssue('Provider quota reached. Retry later.');
      saved = ['gravity', 'motion'];
    }
    if (included != null) saved = included;
    return {
      'document_id': id,
      'topics': [
        if (saved != null)
          for (final key in ['gravity', 'motion'])
            <String, dynamic>{
              'id': key,
              'title': key,
              'source_ids': [key == 'gravity' ? 'slide' : 'paragraph'],
              'included': saved!.contains(key),
            },
      ],
    };
  }

  List<String> selected = [];
  final names = ['Orbit', 'Gravity', 'Broken', 'Draft'];
  @override
  Future<Json> library(TeacherCredential teacher) async => {
    'limit': 2,
    'document_ids': selected,
    'items': [
      for (final name in names)
        {
          'id': name,
          'filename': name,
          'size_bytes': 40,
          'selectable': name != 'Broken',
          'error': name == 'Broken' ? 'broken_pdf' : null,
        },
    ],
  };
  @override
  Future<Json> select(TeacherCredential teacher, List<String> ids) async {
    selected = ids;
    return {'document_ids': ids};
  }

  @override
  Future<Json> lecture(
    TeacherCredential teacher,
    String id, {
    bool remove = false,
  }) async {
    if (remove) {
      names.remove(id);
      return {'removed': true};
    }
    return {
      'id': id,
      'segments': [
        {'id': 'segment', 'page': 2, 'text': '$id preview'},
        {'id': 'slide', 'slide': 3, 'text': 'Deck'},
        {'id': 'paragraph', 'paragraph': 4, 'text': 'Notes'},
      ],
    };
  }
}

class Sessions extends TeacherSessions {
  Sessions(LibraryApi api) : super(api: api);
  @override
  Future<TeacherCredential> credential(String workspaceId) async =>
      TeacherCredential.fromJson(api.origin, {
        'id': '00000000-0000-4000-8000-000000000001',
        'management_token': 'x' * 43,
      });
}

void main() {
  testWidgets('review cited sources, recover quota error and reopen choices', (
    t,
  ) async {
    final api = LibraryApi();
    await t.pumpWidget(
      MaterialApp(home: LibraryPage(Sessions(api), 'workspace')),
    );
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('Orbit');
    await tap('Topics');
    expect(api.calls, 0);
    await tap('Analyze topics');
    expect(find.textContaining('quota reached'), findsOneWidget);
    await tap('Analyze topics');
    await tap('Slide 3');
    expect(find.text('Deck'), findsOneWidget);
    await tap('Close');
    await tap('motion');
    await tap('Save selection (1 of 2)');
    expect(api.saved, ['gravity']);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap('Topics');
    expect(find.text('Save selection (1 of 2)'), findsOneWidget);
    expect(api.calls, 2);
  });
  testWidgets(
    'select, reopen, preview, deselect and remove only unused material',
    (tester) async {
      final api = LibraryApi();
      tester.view.physicalSize = const Size(900, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: LibraryPage(Sessions(api), 'workspace')),
      );
      await tester.pumpAndSettle();
      final boxes = find.byType(Checkbox);
      expect(tester.widget<Checkbox>(boxes.at(2)).onChanged, isNull);
      expect(find.textContaining('Damaged PDF'), findsOneWidget);
      for (final i in [1, 0]) {
        await tester.tap(boxes.at(i));
        await tester.pumpAndSettle();
      }
      expect(api.selected, ['Gravity', 'Orbit']);
      expect(tester.widget<Checkbox>(boxes.last).onChanged, isNull);
      await tester.tap(find.byTooltip('Refresh'));
      await tester.pumpAndSettle();
      expect(find.text('2 of 2 selected for quiz'), findsOneWidget);
      for (final name in api.selected) {
        await tester.tap(find.text(name));
        await tester.pumpAndSettle();
        expect(find.text('Page 2'), findsOneWidget);
        expect(find.text('Slide 3'), findsOneWidget);
        expect(find.text('Paragraph 4'), findsOneWidget);
        expect(find.text('$name preview'), findsOneWidget);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip('Deselect before removing'), findsNWidgets(2));
      await tester.tap(find.byTooltip('Remove Draft'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Draft'), findsNothing);
      for (final i in [0, 1]) {
        await tester.tap(boxes.at(i));
        await tester.pumpAndSettle();
      }
      expect(api.selected, isEmpty);
    },
  );
}
