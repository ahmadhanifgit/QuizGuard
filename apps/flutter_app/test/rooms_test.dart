import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizguard/core/api.dart';
import 'package:quizguard/rooms.dart';

class JoinApi extends ApiClient {
  int polls = 0;
  @override
  Future<Json> lobby(
    String id,
    Credential credential,
    RoomAction action,
  ) async {
    expect(credential, isA<ParticipantCredential>());
    expect(action, RoomAction.refresh);
    polls++;
    if (polls == 2) throw ApiFailure.offline;
    return {
      'title': 'Physics',
      'minutes': 10,
      'participant_limit': 40,
      'room_id': id,
      'state': polls == 1
          ? 'WAITING'
          : polls == 3
          ? 'ACTIVE'
          : 'CLOSED',
      'instructions': 'Show all working',
      'marks': 10,
      'deadline_at': '2026-12-23T10:00:00Z',
    };
  }

  @override
  Future<Json> joinRoom(String code, String name, String roll) async {
    expect(code, 'ABC23456');
    expect(name, 'Test Student');
    if (roll == '1') throw QuizIssue('This roll number has already joined.');
    return {
      'title': 'Physics',
      'minutes': 10,
      'participant_limit': 40,
      'state': 'WAITING',
      'participant_id': 'student',
      'room_id': 'room',
      'participant_token': 'x' * 43,
    };
  }
}

class MonitorApi extends ApiClient {
  final Json state = {
    'title': 'Processes and threads',
    'minutes': 20,
    'participant_limit': 2,
    'room_id': 'room',
    'state': 'ACTIVE',
    'allow_late_join': true,
    'code': 'XYZ23456',
    'deadline_at': '2026-12-26T08:00:00Z',
    'roster': [
      {
        'name': 'Synthetic student',
        'roll': 'S01',
        'status': 'JOINED',
        'last_seen_at': '2026-12-26T07:44:00Z',
        'attempt_status': 'IN_PROGRESS',
        'incidents': [],
      },
    ],
  };
  @override
  Future<Json> lobby(
    String id,
    Credential credential,
    RoomAction action,
  ) async => state;
}

void main() {
  testWidgets('Narrow active roster keeps the late code and hides removal', (
    t,
  ) async {
    t.view.physicalSize = const Size(320, 640);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final api = MonitorApi();
    final teacher = TeacherCredential.fromJson(api.origin, {
      'id': '00000000-0000-0000-0000-000000000000',
      'management_token': 'a' * 43,
    });
    await t.pumpWidget(MaterialApp(home: RoomPage(api.state, api, teacher)));
    await t.pumpAndSettle();
    expect(find.text('Late joining enabled'), findsOneWidget);
    expect(find.text('XYZ23456'), findsOneWidget);
    expect(find.textContaining('1 in progress'), findsOneWidget);
    await t.drag(find.byType(ListView), const Offset(0, -600));
    await t.pumpAndSettle();
    expect(find.textContaining('Last seen'), findsOneWidget);
    expect(find.textContaining('Answering'), findsOneWidget);
    expect(find.byIcon(Icons.person_remove_outlined), findsNothing);
    expect(t.takeException(), isNull);
  });
  testWidgets('Validate, reject duplicate, save token and show waiting state', (
    t,
  ) async {
    FlutterSecureStorage.setMockInitialValues({});
    await t.pumpWidget(MaterialApp(home: JoinPage(JoinApi())));
    Future<void> join() async {
      await t.tap(find.text('Join room'));
      await t.pumpAndSettle();
    }

    await join();
    expect(find.text('Enter Room code'), findsOneWidget);
    final fields = find.byType(TextFormField);
    await t.enterText(fields.at(0), 'abc23456');
    await t.enterText(fields.at(1), 'Test Student');
    await t.enterText(fields.at(2), '1');
    await join();
    expect(find.textContaining('already joined'), findsOneWidget);
    await t.enterText(fields.at(2), '2');
    await join();
    expect(find.text('WAITING'), findsOneWidget);
    expect(find.text('Copy code'), findsNothing);
    expect(find.text('x' * 43), findsNothing);
    expect(
      (await const FlutterSecureStorage().readAll()).values.single,
      'x' * 43,
    );
    expect(find.text('Show all working'), findsNothing);
    Future<void> poll() async {
      await t.pump(const Duration(seconds: 3));
      await t.pumpAndSettle();
    }

    await poll();
    expect(find.textContaining('Retrying'), findsOneWidget);
    await poll();
    expect(find.text('Show all working'), findsOneWidget);
    expect(find.text('End quiz'), findsNothing);
    await poll();
    expect(find.text('Room closed'), findsOneWidget);
    expect(find.text('Show all working'), findsNothing);
  });
}
