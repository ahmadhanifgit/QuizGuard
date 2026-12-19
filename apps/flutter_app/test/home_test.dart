import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizguard/main.dart';
import 'package:quizguard/core/api.dart';
import 'package:quizguard/core/sessions.dart';

class FakeApi extends ApiClient {
  int created = 0;
  int restored = 0;
  bool offline = false;

  Json get data => {
    'id': '00000000-0000-4000-8000-00000000000$created',
    'created_at': '2026-12-19T00:00:00Z',
    'management_token': 'x' * 43,
  };

  @override
  Future<({Workspace workspace, TeacherCredential credential})>
  createWorkspace() async {
    created++;
    return (
      workspace: Workspace.fromJson(data),
      credential: TeacherCredential.fromJson(origin, data),
    );
  }

  @override
  Future<Workspace> readWorkspace(TeacherCredential credential) async {
    if (offline) throw ApiFailure.offline;
    expect(credential.workspaceId, data['id']);
    restored++;
    return Workspace.fromJson(data);
  }
}

class FakeSessions extends TeacherSessions {
  FakeSessions() : super(api: FakeApi());
  FakeApi get fake => api as FakeApi;
  String? stored;
  @override
  Future<String?> read() async => stored;
  @override
  Future<void> save(String value) async {
    stored = value;
  }

  @override
  Future<void> reset() async {
    stored = null;
  }
}

void main() {
  testWidgets('validation errors do not offer an automatic or manual replay', (
    tester,
  ) async {
    var calls = 0;
    await tester.pumpWidget(
      QuizGuard(
        probe: () async {
          calls++;
          throw ApiFailure.validation;
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(ApiFailure.validation.message), findsOneWidget);
    expect(find.textContaining('Retry'), findsNothing);
    expect(calls, 1);
  });
  testWidgets('loading then timeout then manual retry', (tester) async {
    final first = Completer<bool>();
    var calls = 0;
    await tester.pumpWidget(
      QuizGuard(probe: () => ++calls == 1 ? first.future : Future.value(true)),
    );
    expect(find.text('Checking server...'), findsOneWidget);
    first.completeError(ApiFailure.timeout);
    await tester.pumpAndSettle();
    expect(calls, 1);
    await tester.tap(find.text('The request timed out. Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Server connected'), findsOneWidget);
    expect(calls, 2);
  });
  testWidgets('restore, retain on failure and confirm reset', (tester) async {
    final sessions = FakeSessions();
    await tester.pumpWidget(
      QuizGuard(probe: () async => true, sessions: sessions),
    );
    Future<void> tap(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tap('Teacher Mode');
    expect(sessions.fake.created, 1);
    expect(find.text("This workspace is empty."), findsOneWidget);
    expect(find.textContaining('x' * 43), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    sessions.fake.offline = true;
    await tap('Teacher Mode');
    expect(sessions.stored, isNotNull);
    sessions.fake.offline = false;
    await tap('Retry');
    expect(sessions.fake.restored, 1);
    await tap('Reset and start a new workspace');
    await tap('Cancel');
    expect(sessions.fake.created, 1);
    expect(find.text("This workspace is empty."), findsOneWidget);
    await tap('Reset and start a new workspace');
    await tap('Forget workspace');
    expect(sessions.fake.created, 2);
    expect(find.textContaining('000000000002'), findsOneWidget);
  });
  for (final entry in {
    'Teacher Mode': 'Teacher workspace',
    'Student Mode': 'Join a quiz',
  }.entries) {
    testWidgets(entry.key, (tester) async {
      await tester.pumpWidget(
        QuizGuard(probe: () async => true, sessions: FakeSessions()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Server connected'), findsOneWidget);
      await tester.tap(find.text(entry.key));
      await tester.pumpAndSettle();
      expect(find.textContaining(entry.value), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('QuizGuard AI'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('Retry updates the connection status', (tester) async {
    var online = false;
    await tester.pumpWidget(QuizGuard(probe: () async => online));
    await tester.pumpAndSettle();
    online = true;
    await tester.tap(find.text('Server unavailable. Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Server connected'), findsOneWidget);
  });
}
