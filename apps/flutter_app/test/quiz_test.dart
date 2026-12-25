import 'package:flutter/services.dart';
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
    await tap('Energy');
    await tap('Generate from saved settings');
    expect(api.selection, ['gravity']);
    expect(find.textContaining('Easy · Theory'), findsOneWidget);
    await tap('Source: Course.pdf');
    expect(find.text('Page 2'), findsOneWidget);
    expect(find.text('Energy text'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    await tap('Regenerate question');
    await tap('Cancel');
    expect(api.replacements, 0);
    await tap('Regenerate question');
    await tap('Confirm');
    expect(api.replacements, 1);
    expect(find.text('Replacement?'), findsOneWidget);
    await tap('Correct option 1');
    await tap('Correct option 2');
    expect(find.textContaining('Save edits before'), findsOneWidget);
    await tap('Save and finalize');
    await tap('Confirm');
    expect(api.correct, 1);
    expect(find.textContaining('Finalized assessment'), findsOneWidget);
    expect(find.text('Delete question'), findsNothing);
    expect(find.text('Regenerate question'), findsNothing);
    final seats = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Participant limit',
    );
    await t.enterText(seats, '0');
    await t.pumpAndSettle();
    expect(find.textContaining('Enter a whole number'), findsOneWidget);
    await t.enterText(seats, '7');
    await t.pumpAndSettle();
    await tap('Allow late joining');
    await tap('Create room');
    expect(api.settings, (7, true));
    expect(find.text('WAITING'), findsOneWidget);
    expect(find.text('ABC23456'), findsOneWidget);
    String? copied;
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tap('Copy code');
    expect(copied, 'ABC23456');
    expect(find.text('Test student'), findsOneWidget);
    await tap('Start quiz');
    expect(find.text('ACTIVE'), findsOneWidget);
    expect(find.textContaining('Deadline'), findsOneWidget);
    await tap('End quiz');
    await tap('Cancel');
    expect(find.text('ACTIVE'), findsOneWidget);
    await tap('End quiz');
    await tap('End for everyone');
    expect(find.text('Room closed'), findsOneWidget);
    expect(find.text('Start quiz'), findsNothing);
    await tap('Test student');
    expect(find.textContaining('SECURITY_POLICY'), findsWidgets);
    expect(find.text('Background · SUBMITTED'), findsOneWidget);
    expect(find.textContaining('do not prove cheating'), findsOneWidget);
    await tap('Close');
  });
}

class Fixture extends ApiClient {
  (int, bool)? settings;
  List? selection;
  int replacements = 0;
  @override
  Future<Json> lecture(
    TeacherCredential teacher,
    String id, {
    bool remove = false,
  }) async => {
    'id': id,
    'segments': [
      <String, dynamic>{'id': 'a', 'page': 2, 'text': 'Gravity text'},
      <String, dynamic>{'id': 'b', 'page': 3, 'text': 'Energy text'},
    ],
  };
  String state = 'WAITING';
  @override
  Future<Json> lobby(
    String id,
    Credential credential,
    RoomAction action,
  ) async {
    expect(credential, isA<TeacherCredential>());
    if (action == RoomAction.start) state = 'ACTIVE';
    if (action == RoomAction.end) state = 'CLOSED';
    return {
      ...await createRoom(credential as TeacherCredential, 'abc'),
      'state': state,
      'deadline_at': '2026-12-23T10:00:00Z',
      'roster': [
        {
          'name': 'Test student',
          'roll': '1',
          'status': state == 'CLOSED' ? 'SUBMITTED' : 'JOINED',
          if (state == 'CLOSED') ...{
            'submit_reason': 'SECURITY_POLICY',
            'submitted_at': '2026-12-23T09:58:00Z',
            'incidents': [
              {
                'kind': 'BACKGROUND',
                'recorded_at': '2026-12-23T09:58:00Z',
                'decision': 'SUBMITTED',
              },
            ],
          },
        },
      ],
    };
  }

  @override
  Future<Json> createRoom(
    TeacherCredential teacher,
    String assessment, {
    int participantLimit = 40,
    bool allowLateJoin = false,
    bool shuffleQuestions = false,
    bool shuffleOptions = false,
    String integrityMode = "Standard",
    int? graceSeconds,
  }) async {
    settings ??= (participantLimit, allowLateJoin);
    expect(assessment, 'abc');
    return {
      'room_id': 'room',
      'title': 'Physics',
      'minutes': 10,
      'participant_limit': 40,
      'state': 'WAITING',
      'code': 'ABC23456',
    };
  }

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
    if (suffix == '/q/generate') selection = body!['topic_ids'];
    if (suffix == '/q/questions/old/regenerate') {
      expect(body!['version'], 1);
      expect(body['operation_id'], isNotEmpty);
      replacements++;
    }
    return {
      'source_names': {'source': 'Course.pdf'},
      'question_ids': ['old'],
      'topics': [
        {
          'id': 'gravity',
          'title': 'Gravity',
          'included': true,
          'document_id': 'source',
          'source_ids': ['a'],
        },
        {
          'id': 'energy',
          'title': 'Energy',
          'included': true,
          'document_id': 'source',
          'source_ids': ['b'],
        },
      ],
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
            'stem': replacements == 0 ? 'Which?' : 'Replacement?',
            'marks': 1,
            'options': ['a', 'b', 'c', 'd'],
            'correct': correct ?? 0,
          },
      ],
    };
  }
}
