import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizguard/core/api.dart';
import 'package:quizguard/results.dart';

class MockReports extends ApiClient {
  bool published = false, approved = false;
  String? mark;
  final calls = <String>[];
  @override
  Future<Json> results(
    Credential credential,
    String path, {
    Json? body,
    bool patch = false,
  }) async {
    calls.add(path);
    if (path == 'result') {
      return published
          ? {
              'status': 'PUBLISHED',
              'total': 1.5,
              'maximum': 2,
              'percentage': 75,
              'feedback': 'Good',
              'items': [
                {
                  'stem': 'Prompt',
                  'marks': 1.5,
                  'maximum': 2,
                  'feedback': 'Clear',
                },
              ],
            }
          : {'status': 'PENDING'};
    }
    if (path.endsWith('/publish')) {
      published = true;
      return {};
    }
    if (path.endsWith('/review')) {
      approved = body!['approve'];
      return {};
    }
    if (path.contains('/grades/')) {
      mark = body!['marks'];
      return {};
    }
    if (path.endsWith('/ai-grade')) {
      if (path.startsWith('attempts/a/')) throw ApiFailure.offline;
      if (calls.where((v) => v == path).length == 1) return {'status': 'MORE'};
      return {'status': 'REVIEW'};
    }
    if (path == 'attempts/a') {
      return {
        'version': 1,
        'feedback': '',
        'approved_at': approved ? 'now' : null,
        'items': [
          {
            'question_id': 'q',
            'answer': 'Sample',
            'stem': 'Prompt',
            'model_answer': 'Reference',
            'rubric': [
              {'criterion': 'Quality', 'points': 2},
            ],
            'method': mark == null ? 'PENDING' : 'MANUAL',
            'feedback': '',
            'maximum': 2,
            'marks': mark,
          },
        ],
      };
    }
    return {
      'state': 'CLOSED',
      'title': 'Test quiz',
      'policy': 'Normal',
      'policy_version': 1,
      'policies': {'Normal': 'Standard rubric'},
      'topics': [],
      'stats': {
        'participants': 2,
        'submitted': 2,
        'graded': 0,
        'approved': 0,
        'flagged': 0,
      },
      'students': [
        for (final id in ['a', 'b'])
          {
            'name': id,
            'roll': id,
            'attempt_status': 'SUBMITTED',
            'attempt_id': id,
            'grading_status': id == 'a' && approved ? 'APPROVED' : 'INCOMPLETE',
            'pending': 1,
            'incidents': 0,
            'objective': 0,
          },
      ],
    };
  }
}

void main() {
  testWidgets('Only published student feedback appears', (t) async {
    final api = MockReports();
    await t.pumpWidget(
      MaterialApp(
        home: Reports(api, ParticipantCredential(api.origin, 'x' * 43)),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('Results pending'), findsOneWidget);
    expect(find.text('Good'), findsNothing);
    api.published = true;
    await t.tap(find.byIcon(Icons.refresh));
    await t.pumpAndSettle();
    expect(find.text('Good'), findsOneWidget);
    expect(find.text('1.5 / 2 · 75%'), findsOneWidget);
    expect(find.text('Clear'), findsOneWidget);
  });
  testWidgets(
    'Batch continues after failure, manual override, approval and publish',
    (t) async {
      t.view.physicalSize = const Size(1000, 2100);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final api = MockReports();
      final teacher = TeacherCredential.fromJson(api.origin, {
        'id': '00000000-0000-0000-0000-000000000000',
        'management_token': 'x' * 43,
      });
      await t.pumpWidget(MaterialApp(home: Reports(api, teacher, roomId: 'r')));
      await t.pumpAndSettle();
      Future<void> tap(String text) async {
        await t.tap(find.text(text).first);
        await t.pumpAndSettle();
      }

      await t.tap(find.byType(Checkbox).first);
      await t.pumpAndSettle();
      await t.tap(find.byType(Checkbox).last);
      await t.pumpAndSettle();
      await tap('Grade selected (2/10)');
      await tap('Grade selected');
      expect(
        api.calls,
        containsAllInOrder(['attempts/a/ai-grade', 'attempts/b/ai-grade']),
      );
      expect(api.calls.where((v) => v == 'attempts/b/ai-grade'), hasLength(2));
      await tap('Review grades');
      expect(find.textContaining('Reference'), findsOneWidget);
      await tap('Grade answer');
      await t.enterText(find.byType(TextFormField).first, '1.5');
      await tap('Save mark');
      expect(api.mark, '1.5');
      await tap('Approve reviewed grades');
      await tap('Approve');
      expect(api.approved, true);
      expect(api.published, false);
      await t.pageBack();
      await t.pumpAndSettle();
      await tap('Publish result');
      await tap('Publish');
      expect(api.published, true);
    },
  );
}
