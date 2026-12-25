import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizguard/attempt.dart';
import 'package:quizguard/core/api.dart';

class ExamApi extends ApiClient {
  bool offline = false;
  int beats = 0;
  final events = <String>[];

  final saved = <String, Json>{};
  @override
  Future<Json> attempt(
    ParticipantCredential user, {
    bool start = false,
    bool submit = false,
    bool heartbeat = false,
    Json? signal,
    String? question,
    Json? answer,
  }) async {
    if (heartbeat) beats++;
    if (signal != null) {
      events.add(signal['event_id']);
      if (offline) throw ApiFailure.offline;
    }
    if (submit) {
      return {
        'status': 'SUBMITTED',
        'attempt_id': 'receipt',
        'submit_reason': 'MANUAL',
        'submitted_at': '2026-12-25T10:00:00Z',
      };
    }
    if (question != null) {
      if (offline) throw ApiFailure.offline;
      final revision = answer!['revision'] + 1;
      return saved[question] = {
        ...answer,
        'question_id': question,
        'revision': revision,
      };
    }
    return {
      'status': 'IN_PROGRESS',
      'attempt_id': 'abc',
      'incident_count': events.toSet().length,
      'server_time': '2026-12-25T09:50:00Z',
      'deadline_at': '2026-12-25T10:00:00Z',
      'answers': saved.values.toList(),
      'questions': [
        {
          'id': 'a',
          'stem': 'Choose',
          'kind': 'MCQ',
          'marks': 1,
          'options': [
            {'id': 'o', 'label': 'Gravity'},
          ],
        },
        {
          'id': 'b',
          'stem': 'Explain',
          'kind': 'Short',
          'marks': 2,
          'options': [],
        },
      ],
    };
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets(
    'One event per background transition, persistent retries and heartbeat',
    (t) async {
      final api = ExamApi();
      final user = ParticipantCredential(api.origin, 'x' * 43);
      await t.pumpWidget(MaterialApp(home: AttemptPage(api, user)));
      await t.pumpAndSettle();
      await t.tap(find.text('Next'));
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(find.byType(TextField)).enableInteractiveSelection,
        false,
      );
      Future<void> lifecycle(AppLifecycleState state) async {
        t.binding.handleAppLifecycleStateChanged(state);
        await t.pump();
      }

      await lifecycle(AppLifecycleState.inactive);
      await lifecycle(AppLifecycleState.resumed);
      expect(api.events, isEmpty);
      api.offline = true;
      await lifecycle(AppLifecycleState.inactive);
      await lifecycle(AppLifecycleState.hidden);
      await lifecycle(AppLifecycleState.paused);
      expect(api.events, hasLength(1));
      expect((await const FlutterSecureStorage().readAll()).length, 1);
      api.offline = false;
      await lifecycle(AppLifecycleState.hidden);
      await lifecycle(AppLifecycleState.inactive);
      await lifecycle(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(api.events, hasLength(2));
      expect(api.events.toSet(), hasLength(1));
      expect(await const FlutterSecureStorage().readAll(), isEmpty);
      expect(find.textContaining('Warning 1'), findsOneWidget);
      await t.pump(const Duration(seconds: 11));
      expect(api.beats, greaterThanOrEqualTo(2));
    },
  );
  testWidgets('Save, flag, debounce, retry and submit', (t) async {
    final api = ExamApi();
    final user = ParticipantCredential(api.origin, 'x' * 43);
    await t.pumpWidget(MaterialApp(home: AttemptPage(api, user)));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.ensureVisible(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    await tap('Gravity');
    await tap('Mark for review');
    expect(api.saved['a']!['review'], true);
    expect(api.saved['a']!['option_id'], 'o');
    await tap('Next');
    api.offline = true;
    await t.enterText(find.byType(TextField), 'mass');
    await t.pump(const Duration(milliseconds: 300));
    expect(api.saved['b'], isNull);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(find.textContaining('Not synced'), findsOneWidget);
    await tap('Submit quiz');
    expect(find.text('Submit saved answers'), findsOneWidget);
    await tap('Cancel');
    api.offline = false;
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(api.saved['b']!['answer_text'], 'mass');
    await tap('Submit quiz');
    await tap('Submit now');
    expect(find.text('Quiz submitted'), findsOneWidget);
  });
}
