import 'package:material_ui/material_ui.dart';
import 'package:quizguard/core/api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizguard/quiz.dart';

void main() {
  test('P1 visible rounded quotas', () {
    expect(
      planned({'count': 7, 'mcq': 30, 'theory': 70}),
      '2 MCQ / 5 subjective   -   5 theory / 2 conceptual',
    );
  });
  testWidgets('P3 generate and P4 correct key and finalize', (t) async {
    t.view.physicalSize = const Size(1100, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = Fixture();
    await t.pumpWidget(
      MaterialApp(
        home: QuizPage(
          api,
          TeacherCredential.fromJson(api.origin, {
            'id': '00000000-0000-0000-0000-000000000000',
            'management_token': 'a' * 43,
          }),
          ['source'],
        ),
      ),
    );
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      final target = find.text(text).last;
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    await tap('Physics');
    await tap('Generate from saved settings');
    await tap('Correct option 1');
    await tap('Correct option 2');
    await tap('Save and finalize');
    await tap('Confirm');
    expect(api.correct, 1);
    expect(find.textContaining('Finalized assessment'), findsOneWidget);
    expect(find.text('Delete question'), findsNothing);
  });
}

class Fixture extends ApiClient {
  int? correct;
  @override
  Future<Json> quiz(
    TeacherCredential teacher,
    String suffix, [
    Json? body,
    String method = 'POST',
  ]) async {
    if (suffix.isEmpty) {
      return {
        'items': [
          {'title': 'Physics', 'status': 'DRAFT', 'id': 'q'},
        ],
      };
    }
    if (suffix.endsWith('questions')) {
      correct = body!['questions'][0]['correct'];
    }
    return {
      'id': 'q',
      'version': 1,
      'assessment_id': 'abc',
      'status': suffix.endsWith('finalize') ? 'FINALIZED' : 'DRAFT',
      'config': {
        'title': 'Physics',
        'difficulty': 'Easy',
        'count': 1,
        'minutes': 10,
        'marks': 1,
        'theory': 100,
        'mcq': 100,
        'document_ids': ['source'],
        'instructions': 'Verify',
        'custom': '',
      },
      'questions': <dynamic>[
        if (suffix != '/q')
          <String, dynamic>{
            'kind': 'MCQ',
            'difficulty': 'Easy',
            'nature': 'Theory',
            'topic': 'Gravity',
            'source': 'source',
            'stem': 'Which?',
            'marks': 1,
            'options': ['a', 'b', 'c', 'd'],
            'correct': correct ?? 0,
          },
      ],
    };
  }
}
