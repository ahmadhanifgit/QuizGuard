import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizguard/core/api.dart';

void main() {
  late HttpServer server;
  late ApiClient api;
  late String base;
  final record = {
    'id': '00000000-0000-4000-8000-000000000001',
    'created_at': '2026-12-19T00:00:00Z',
  };
  final created = {...record, 'management_token': 'x' * 43};

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    api = ApiClient(baseUrl: base);
  });
  tearDown(() async {
    await server.close(force: true);
  });

  for (final ext in ['docx', 'pptx']) {
    test('upload $ext MIME, filename and format errors', () async {
      final teacher = TeacherCredential.fromJson(api.origin, created);
      server.listen((req) async {
        expect(req.uri.path, '/api/v1/lectures/upload');
        expect(req.headers.contentType!.mimeType, lectureTypes[ext]);
        expect(
          req.headers.value('x-filename'),
          'Unit%201.${ext.toUpperCase()}',
        );
        expect(await req.expand((chunk) => chunk).toList(), [1, 2]);
        req.response.statusCode = 422;
        req.response.write(
          jsonEncode({
            'error': {'code': 'broken_$ext'},
          }),
        );
        await req.response.close();
      });
      await expectLater(
        api.ingest(teacher, [1, 2], filename: 'Unit 1.${ext.toUpperCase()}'),
        throwsA(ext == 'docx' ? ApiFailure.docx : ApiFailure.pptx),
      );
    });
  }

  test('topic requests use owner auth and explicit analysis', () async {
    final teacher = TeacherCredential.fromJson(api.origin, created);
    final id = record['id']!;
    final methods = <String>[];
    server.listen((req) async {
      expect(req.uri.path, '/api/v1/lectures/$id/topics');
      expect(req.uri.queryParameters['workspace_id'], teacher.workspaceId);
      expect(
        req.headers.value('authorization'),
        'Bearer ${created["management_token"]}',
      );
      methods.add(req.method);
      if (req.method == 'PUT') {
        expect(jsonDecode(await utf8.decoder.bind(req).join()), {
          'included_ids': [id],
        });
      }
      if (req.method == 'POST') {
        req.response.statusCode = 429;
        req.response.write(
          jsonEncode({
            'issues': ['Quota reached'],
          }),
        );
      } else {
        req.response.write(jsonEncode({'document_id': id, 'topics': []}));
      }
      await req.response.close();
    });
    await api.topics(teacher, id);
    await expectLater(
      api.topics(teacher, id, analyze: true),
      throwsA(isA<QuizIssue>()),
    );
    await api.topics(teacher, id, included: [id]);
    expect(methods, ['GET', 'POST', 'PUT']);
  });

  test('lobby endpoints separate teacher and student access', () async {
    final id = record['id']!;
    final teacher = TeacherCredential.fromJson(api.origin, created);
    final student = ParticipantCredential(api.origin, 'y' * 43);
    final requests = <String>[];
    server.listen((req) async {
      requests.add('${req.method} ${req.uri}');
      final studentCall = req.uri.path.contains('/participant/');
      expect(
        req.headers.value('authorization'),
        'Bearer ${studentCall ? "y" * 43 : created["management_token"]}',
      );
      req.response.write(jsonEncode({'room_id': id, 'state': 'ACTIVE'}));
      await req.response.close();
    });
    for (final action in RoomAction.values) {
      await api.lobby(id, teacher, action);
    }
    await api.lobby(id, student, RoomAction.refresh);
    await expectLater(
      api.lobby(id, student, RoomAction.start),
      throwsA(ApiFailure.denied),
    );
    expect(requests, [
      'GET /api/v1/rooms/$id/teacher-state?workspace_id=$id',
      'POST /api/v1/rooms/$id/start?workspace_id=$id',
      'POST /api/v1/rooms/$id/end?workspace_id=$id',
      'GET /api/v1/participant/room-state',
    ]);
  });

  test('only room creation sends the teacher credential', () async {
    final teacher = TeacherCredential.fromJson(api.origin, created);
    server.listen((req) async {
      final body = jsonDecode(await utf8.decoder.bind(req).join());
      final joining = req.uri.path == '/api/v1/rooms/join';
      expect(req.method, 'POST');
      expect(
        req.headers.value('authorization'),
        joining ? null : 'Bearer ${created["management_token"]}',
      );
      expect(
        req.uri.queryParameters['workspace_id'],
        joining ? null : record['id'],
      );
      expect(
        body,
        joining
            ? {'code': 'ABC23456', 'name': 'Sample', 'roll': '1'}
            : {'assessment_id': 'abc'},
      );
      req.response.statusCode = 201;
      req.response.write(
        jsonEncode({
          'room_id': record['id'],
          if (joining) ...{
            'participant_id': record['id'],
            'participant_token': 'a' * 43,
          },
        }),
      );
      await req.response.close();
    });
    await api.createRoom(teacher, 'abc');
    await api.joinRoom('ABC23456', 'Sample', '1');
  });

  test(
    'public calls omit credentials, protected read uses only its own bearer',
    () async {
      final paths = <String>[];
      final hasAuth = <bool>[];
      server.listen((req) async {
        paths.add('${req.method} ${req.uri}');
        final auth = req.headers.value('authorization');
        hasAuth.add(auth != null);
        if (req.method == 'POST') {
          req.response.statusCode = 201;
          req.response.write(jsonEncode(created));
        } else if (req.uri.path.endsWith('/health')) {
          req.response.write('{"status":"ok"}');
        } else {
          expect(auth == 'Bearer ${created['management_token']}', isTrue);
          req.response.write(jsonEncode(record));
        }
        await req.response.close();
      });
      final result = await api.createWorkspace();
      expect(result.workspace.createdAt.isUtc, isTrue);
      final restored = TeacherCredential.fromJson(
        api.origin,
        jsonDecode(result.credential.encodeForStorage()),
      );
      expect((await api.readWorkspace(restored)).id, result.workspace.id);
      expect(await api.health(), isTrue);
      expect(paths, [
        'POST /api/v1/teacher-workspaces',
        'GET /api/v1/teacher-workspaces/${record['id']}',
        'GET /api/v1/health',
      ]);
      expect(hasAuth, [false, true, false]);
    },
  );

  test('reject wrong role and foreign origin before sending', () async {
    final teacher = TeacherCredential.fromJson(api.origin, created);
    final participant = ParticipantCredential(api.origin, 'p' * 43);
    for (final role in [teacher, participant]) {
      expect(Endpoint.health.authorization(api.origin, role), isNull);
      expect(Endpoint.createWorkspace.authorization(api.origin, role), isNull);
    }
    expect(
      () => Endpoint.participant.authorization(api.origin, teacher),
      throwsA(ApiFailure.denied),
    );
    expect(
      () => Endpoint.readWorkspace.authorization(api.origin, participant),
      throwsA(ApiFailure.denied),
    );
    expect(
      Endpoint.participant.authorization(api.origin, participant) != null,
      isTrue,
    );
    final foreign = TeacherCredential.fromJson(
      Uri.parse('https://different.invalid'),
      created,
    );
    await expectLater(api.readWorkspace(foreign), throwsA(ApiFailure.denied));
    expect(
      () => configuredOrigin('$base/path'),
      throwsA(ApiFailure.configuration),
    );
    expect(
      () => TeacherCredential.fromJson(api.origin, {
        ...created,
        'id': '../health',
      }),
      throwsA(ApiFailure.invalid),
    );
  });

  for (final entry in {
    422: ApiFailure.validation,
    429: ApiFailure.limited,
    503: ApiFailure.server,
  }.entries) {
    test('POST ${entry.key} surfaces a safe error without replay', () async {
      var calls = 0;
      server.listen((req) async {
        calls++;
        req.response.statusCode = entry.key;
        req.response.write('{"error":{"code":"private-input"}}');
        await req.response.close();
      });
      await expectLater(api.createWorkspace(), throwsA(entry.value));
      expect(calls, 1);
    });
  }

  test('protected request never follows redirects', () async {
    var calls = 0;
    server.listen((req) async {
      calls++;
      req.response.statusCode = 302;
      req.response.headers.set('location', '$base/other');
      await req.response.close();
    });
    await expectLater(
      api.readWorkspace(TeacherCredential.fromJson(api.origin, created)),
      throwsA(ApiFailure.invalid),
    );
    expect(calls, 1);
  });

  test('timeout covers an incomplete body', () async {
    server.listen((req) {
      req.response.write('{');
      req.response.flush();
    });
    await expectLater(
      ApiClient(
        baseUrl: base,
        timeout: const Duration(milliseconds: 250),
      ).health(),
      throwsA(ApiFailure.timeout),
    );
  });

  test('unreachable server', () async {
    await server.close(force: true);
    await expectLater(api.health(), throwsA(ApiFailure.offline));
  });

  test('malformed success and wrong workspace are rejected', () async {
    server.listen((req) async {
      req.response.write(
        req.uri.path.endsWith('health')
            ? '[]'
            : jsonEncode({
                ...record,
                'id': '00000000-0000-4000-8000-000000000002',
              }),
      );
      await req.response.close();
    });
    await expectLater(api.health(), throwsA(ApiFailure.invalid));
    await expectLater(
      api.readWorkspace(TeacherCredential.fromJson(api.origin, created)),
      throwsA(ApiFailure.invalid),
    );
  });
}
