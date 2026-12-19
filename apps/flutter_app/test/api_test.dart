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
