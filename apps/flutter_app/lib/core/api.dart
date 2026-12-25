import 'dart:async';
import 'dart:convert';
import 'dart:io';

const lectureTypes = {
  'pdf': 'application/pdf',
  'pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'docx':
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
};

enum ApiFailure implements Exception {
  unsupported('Choose a PDF, PPTX or DOCX file.', false),
  pptx('Choose a valid, unlocked PPTX with slide text.', false),
  docx('Choose a valid, unlocked DOCX with paragraph text.', false),
  tooLong('Split this lecture into smaller files.', false),
  inUse(
    'This lecture is in use. Remove it from the saved selection first.',
    false,
  ),
  missing('Lecture unavailable. Refresh the library.', false),
  large('File too large. Split it into smaller parts.', false),
  pdf(
    'Choose a valid, unlocked PDF with selectable text or paste your notes.',
    false,
  ),
  offline('Server unavailable. Check your connection.', true),
  timeout('The request timed out.', true),
  validation('The server rejected this request.', false),
  denied(
    'Workspace access was denied. Check the server before resetting.',
    false,
  ),
  limited('Too many requests. Wait one minute before retrying.', true),
  server('Server temporarily unavailable.', true),
  invalid('Unexpected server response. Check the API address.', false),
  configuration('Check the configured API address.', false),
  storage('Could not access the saved session. Check device storage.', true);

  const ApiFailure(this.message, this.retryable);
  final String message;
  final bool retryable;
}

Uri configuredOrigin([
  String value = const String.fromEnvironment('API_BASE_URL'),
]) {
  final base = value.isEmpty
      ? (Platform.isAndroid ? 'http://10.0.2.2:8000' : 'http://127.0.0.1:8000')
      : value;
  final uri = Uri.tryParse(base);
  if (uri == null ||
      !['https', 'http'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw ApiFailure.configuration;
  }
  return Uri.parse(uri.origin);
}

typedef Json = Map<String, dynamic>;

String _id(Object? value) {
  if (value is! String ||
      !RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$').hasMatch(value)) {
    throw ApiFailure.invalid;
  }
  return value;
}

class Workspace {
  final String id;
  final DateTime createdAt;
  Workspace.fromJson(Json json)
    : id = _id(json['id']),
      createdAt =
          DateTime.tryParse(
            json['created_at'] is String ? json['created_at'] : '',
          ) ??
          (throw ApiFailure.invalid);
}

sealed class Credential {
  Credential(this.origin, this._secret) {
    if (!RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(_secret)) {
      throw ApiFailure.invalid;
    }
  }
  final Uri origin;
  final String _secret;
}

final class TeacherCredential extends Credential {
  TeacherCredential.fromJson(Uri origin, Json json)
    : workspaceId = _id(json['id']),
      super(
        origin,
        json['management_token'] is String ? json['management_token'] : '',
      );

  final String workspaceId;
  String encodeForStorage() =>
      jsonEncode({'id': workspaceId, 'management_token': _secret});
}

final class ParticipantCredential extends Credential {
  ParticipantCredential(super.origin, super.secret);
}

enum Endpoint {
  health,
  createWorkspace,
  readWorkspace,
  upload,
  paste,
  library,
  detail,
  topics,
  analyzeTopics,
  saveTopics,
  remove,
  select,
  clear,
  participant;

  String? authorization(Uri origin, [Credential? credential]) {
    if (this == health || this == createWorkspace) return null;
    if (credential == null ||
        credential.origin != origin ||
        (this != participant && credential is! TeacherCredential) ||
        (this == participant && credential is! ParticipantCredential)) {
      throw ApiFailure.denied;
    }
    return 'Bearer ${credential._secret}';
  }
}

enum RoomAction { refresh, start, end }

class ApiClient {
  ApiClient({String? baseUrl, this.timeout = const Duration(seconds: 8)})
    : origin = baseUrl == null ? configuredOrigin() : configuredOrigin(baseUrl);
  final Uri origin;
  final Duration timeout;

  Future<Json> attempt(
    ParticipantCredential user, {
    bool start = false,
    bool submit = false,
    bool heartbeat = false,
    Json? signal,
    String? question,
    Json? answer,
  }) async {
    final client = HttpClient();
    Future<Json> send() async {
      final suffix = signal != null
          ? "/violations"
          : heartbeat
          ? "/heartbeat"
          : question != null
          ? '/answers/${_id(question)}'
          : submit
          ? '/submit'
          : '';
      final req = await client.openUrl(
        question != null
            ? 'PUT'
            : start || submit || heartbeat || signal != null
            ? 'POST'
            : 'GET',
        origin.resolve('/api/v1/participant/attempt$suffix'),
      );
      req.followRedirects = false;
      req.headers.set(
        'Authorization',
        Endpoint.participant.authorization(origin, user)!,
      );
      if (answer != null || signal != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(signal ?? answer)));
      }
      final res = await req.close();
      final data = jsonDecode(await res.transform(utf8.decoder).join()) as Json;
      if (res.statusCode != 200) throw QuizIssue(data['error']['code']);
      return data;
    }

    try {
      return await send().timeout(timeout);
    } finally {
      client.close(force: true);
    }
  }

  Future<bool> health() async {
    final json = await _send(Endpoint.health);
    if (json['status'] != 'ok') throw ApiFailure.invalid;
    return true;
  }

  Future<({Workspace workspace, TeacherCredential credential})>
  createWorkspace() async {
    final json = await _send(Endpoint.createWorkspace);
    return (
      workspace: Workspace.fromJson(json),
      credential: TeacherCredential.fromJson(origin, json),
    );
  }

  Future<Workspace> readWorkspace(TeacherCredential credential) async {
    final workspace = Workspace.fromJson(
      await _send(Endpoint.readWorkspace, credential),
    );
    if (workspace.id != credential.workspaceId) throw ApiFailure.invalid;
    return workspace;
  }

  Future<Json> ingest(
    TeacherCredential teacher,
    List<int> data, {
    String? filename,
  }) => _send(
    filename == null ? Endpoint.paste : Endpoint.upload,
    teacher,
    data,
    filename,
  );

  Future<Json> library(TeacherCredential teacher) =>
      _send(Endpoint.library, teacher);
  Future<Json> lecture(
    TeacherCredential teacher,
    String id, {
    bool remove = false,
  }) => _send(
    remove ? Endpoint.remove : Endpoint.detail,
    teacher,
    null,
    null,
    _id(id),
  );
  Future<Json> topics(
    TeacherCredential teacher,
    String id, {
    bool analyze = false,
    List<String>? included,
  }) async {
    final endpoint = included != null
        ? Endpoint.saveTopics
        : analyze
        ? Endpoint.analyzeTopics
        : Endpoint.topics;
    final result = await _send(
      endpoint,
      teacher,
      included == null
          ? null
          : utf8.encode(jsonEncode({'included_ids': included})),
      null,
      _id(id),
    );
    if (result['document_id'] != id || result['topics'] is! List) {
      throw ApiFailure.invalid;
    }
    return result;
  }

  Future<Json> select(TeacherCredential teacher, List<String> ids) =>
      ids.isEmpty
      ? _send(Endpoint.clear, teacher)
      : _send(
          Endpoint.select,
          teacher,
          utf8.encode(jsonEncode({'document_ids': ids})),
        );

  Future<Json> _send(
    Endpoint endpoint, [
    TeacherCredential? credential,
    List<int>? data,
    String? filename,
    String? documentId,
  ]) async {
    final auth = endpoint.authorization(origin, credential);
    const workspaces = '/api/v1/teacher-workspaces';
    final path = switch (endpoint) {
      Endpoint.health => '/api/v1/health',
      Endpoint.createWorkspace => workspaces,
      Endpoint.readWorkspace => '$workspaces/${credential!.workspaceId}',
      Endpoint.upload || Endpoint.paste =>
        '/api/v1/lectures/${endpoint == Endpoint.upload ? "upload" : "text"}?workspace_id=${credential!.workspaceId}',
      Endpoint.library =>
        '/api/v1/lectures/library?workspace_id=${credential!.workspaceId}',
      Endpoint.detail || Endpoint.remove =>
        '/api/v1/lectures/$documentId?workspace_id=${credential!.workspaceId}',
      Endpoint.topics || Endpoint.analyzeTopics || Endpoint.saveTopics =>
        '/api/v1/lectures/$documentId/topics?workspace_id=${credential!.workspaceId}',
      Endpoint.select || Endpoint.clear =>
        '/api/v1/lectures/selection?workspace_id=${credential!.workspaceId}',
      Endpoint.participant => throw ApiFailure.denied,
    };
    final method = switch (endpoint) {
      Endpoint.select || Endpoint.saveTopics => 'PUT',
      Endpoint.analyzeTopics => 'POST',
      Endpoint.remove || Endpoint.clear => 'DELETE',
      Endpoint.upload || Endpoint.paste || Endpoint.createWorkspace => 'POST',
      _ => 'GET',
    };
    final client = HttpClient();
    Future<Json> send() async {
      final req = await client.openUrl(method, origin.resolve(path));
      req.followRedirects = false;
      if (auth != null) req.headers.set(HttpHeaders.authorizationHeader, auth);
      if (data != null) {
        req.headers.contentType =
            endpoint == Endpoint.select || endpoint == Endpoint.saveTopics
            ? ContentType.json
            : filename == null
            ? ContentType.text
            : ContentType.parse(
                lectureTypes[filename.split('.').last.toLowerCase()] ??
                    (throw ApiFailure.unsupported),
              );
        if (filename != null) {
          req.headers.set('X-Filename', Uri.encodeComponent(filename));
        }
        req.contentLength = data.length;
        req.add(data);
      }
      final response = await req.close();
      final created = method == 'POST' && endpoint != Endpoint.analyzeTopics;
      if (response.statusCode != (created ? 201 : 200)) {
        if (endpoint == Endpoint.analyzeTopics) {
          if (response.statusCode == 422) {
            throw QuizIssue(
              'Split this lecture into smaller files. Analysis accepts 32,000 UTF-8 bytes including source IDs.',
            );
          }
          if (const [429, 502].contains(response.statusCode)) {
            final failure = jsonDecode(
              await response.transform(utf8.decoder).join(),
            );
            if (failure is Json && failure['issues'] is List) {
              throw QuizIssue((failure['issues'] as List).join(' '));
            }
          }
        }
        if (endpoint == Endpoint.upload &&
            const [415, 422].contains(response.statusCode)) {
          final failure = jsonDecode(
            await response.transform(utf8.decoder).join(),
          );
          if (failure is Json &&
              failure['error']?['code'] == 'lecture_too_long') {
            throw ApiFailure.tooLong;
          }
          throw switch (filename?.split('.').last.toLowerCase()) {
            'pptx' => ApiFailure.pptx,
            'docx' => ApiFailure.docx,
            _ => ApiFailure.pdf,
          };
        }
        throw switch (response.statusCode) {
          401 || 403 => ApiFailure.denied,
          409 => ApiFailure.inUse,
          404 => ApiFailure.missing,
          413 => ApiFailure.large,
          400 || 422 => ApiFailure.validation,
          429 => ApiFailure.limited,
          >= 500 => ApiFailure.server,
          _ => ApiFailure.invalid,
        };
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length >
            (data == null &&
                    endpoint != Endpoint.detail &&
                    endpoint != Endpoint.library
                ? 65536
                : 2000000)) {
          throw ApiFailure.invalid;
        }
        bytes.addAll(chunk);
      }
      final json = jsonDecode(utf8.decode(bytes));
      if (json is! Json) throw ApiFailure.invalid;
      return json;
    }

    try {
      return await send().timeout(
        endpoint == Endpoint.analyzeTopics
            ? const Duration(seconds: 75)
            : timeout,
      );
    } on TimeoutException {
      throw ApiFailure.timeout;
    } on IOException {
      throw ApiFailure.offline;
    } on FormatException {
      throw ApiFailure.invalid;
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> createRoom(
    TeacherCredential teacher,
    String assessment, {
    int participantLimit = 40,
    bool allowLateJoin = false,
    bool shuffleQuestions = false,
    bool shuffleOptions = false,
    String integrityMode = "Standard",
    int? graceSeconds,
  }) => _roomRequest({
    'assessment_id': assessment,
    if (participantLimit != 40) 'participant_limit': participantLimit,
    if (allowLateJoin) 'allow_late_join': true,
    if (shuffleQuestions) 'shuffle_questions': true,
    if (shuffleOptions) 'shuffle_options': true,
    if (integrityMode != 'Standard') 'integrity_mode': integrityMode,
    'grace_seconds': ?graceSeconds,
  }, teacher);

  Future<Json> joinStudent(String code, String token) =>
      _roomRequest({'code': code}, null, studentToken: token);

  Future<Json> removeParticipant(
    String room,
    String id,
    TeacherCredential owner,
  ) => _roomRequest(null, owner, roomId: _id(room), removeId: _id(id));

  Future<Json> joinRoom(String code, String name, String roll) =>
      _roomRequest({'code': code, 'name': name, 'roll': roll}, null);

  Future<Json> lobby(String roomId, Credential credential, RoomAction action) =>
      _roomRequest(
        null,
        credential,
        roomId: credential is ParticipantCredential && roomId.isEmpty
            ? null
            : _id(roomId),
        action: action,
      );

  Future<Json> _roomRequest(
    Json? body,
    Credential? credential, {
    String? roomId,
    String? studentToken,
    String? removeId,
    RoomAction action = RoomAction.refresh,
  }) async {
    final teacher = credential is TeacherCredential ? credential : null;
    final participant = credential is ParticipantCredential;
    if (participant && action != RoomAction.refresh) throw ApiFailure.denied;
    final client = HttpClient();
    Future<Json> send() async {
      final operation = removeId != null
          ? "remove/$removeId"
          : action == RoomAction.refresh
          ? 'teacher-state'
          : action.name;
      final path = participant
          ? 'participant/room-state'
          : teacher == null
          ? 'rooms/join'
          : 'rooms${roomId == null ? "" : "/$roomId/$operation"}?workspace_id=${teacher.workspaceId}';
      final req = await client.openUrl(
        body == null && removeId == null && action == RoomAction.refresh
            ? 'GET'
            : 'POST',
        origin.resolve('/api/v1/$path'),
      );
      req.followRedirects = false;
      if (studentToken != null) {
        req.headers.set('Authorization', 'Bearer $studentToken');
      }
      if (credential != null) {
        req.headers.set(
          'Authorization',
          (participant ? Endpoint.participant : Endpoint.library).authorization(
            origin,
            credential,
          )!,
        );
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close();
      final data = jsonDecode(await res.transform(utf8.decoder).join()) as Json;
      if (res.statusCode != (body == null ? 200 : 201)) {
        if (res.statusCode == 401 || res.statusCode == 403) {
          throw ApiFailure.denied;
        }
        throw QuizIssue(switch (data['error']?['code']) {
          'room_transition' => 'Room state changed. Refreshing…',
          'duplicate_roll' => 'This registration number is already in the room. Ask the teacher to check the roster.',
          'room_full' => 'This room is full.',
          'room_unavailable' =>
            'Check the code. The room may have started or expired.',
          'rate_limited' => 'Too many attempts. Wait a minute and retry.',
          'invalid_request' => 'Check the code, name and roll number.',
          _ => 'Room unavailable. Check your access and retry.',
        });
      }
      _id(data['room_id']);
      if (roomId != null &&
          (data['room_id'] != roomId ||
              !const ['WAITING', 'ACTIVE', 'CLOSED'].contains(data['state']))) {
        throw ApiFailure.invalid;
      }
      if (credential == null) {
        ParticipantCredential(origin, data['participant_token']);
        _id(data['participant_id']);
      }
      return data;
    }

    try {
      return await send().timeout(timeout);
    } on TimeoutException {
      throw ApiFailure.timeout;
    } on IOException {
      throw ApiFailure.offline;
    } on FormatException {
      throw ApiFailure.invalid;
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> results(
    Credential credential,
    String path, {
    Json? body,
    bool patch = false,
  }) async {
    final teacher = credential is TeacherCredential;
    if (!teacher && path != 'result') throw ApiFailure.denied;
    final auth = (teacher ? Endpoint.library : Endpoint.participant)
        .authorization(origin, credential);
    final uri = teacher
        ? origin
              .resolve('/api/v1/teacher/$path')
              .replace(
                queryParameters: {'workspace_id': credential.workspaceId},
              )
        : origin.resolve('/api/v1/participant/result');
    final client = HttpClient();
    Future<Json> send() async {
      final req = await client.openUrl(
        body == null
            ? 'GET'
            : patch
            ? 'PATCH'
            : 'POST',
        uri,
      );
      req.followRedirects = false;
      req.headers.set('Authorization', auth!);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final response = await req.close();
      final raw = await response.transform(utf8.decoder).join();
      if (response.statusCode == 200 && path.endsWith('.csv')) {
        return {'csv': raw};
      }
      final data = jsonDecode(raw) as Json;
      if (response.statusCode != 200) {
        throw QuizIssue(switch (data['error']?['code']) {
          'policy_locked_or_changed' =>
            'Approved AI scores lock the policy. Refresh the room.',
          'incomplete_grades' => 'Grade every question before approving.',
          'close_room_first' => 'End the room before publishing.',
          'room_budget_exhausted' =>
            'Room AI limit reached. Try later or grade manually.',
          'already_running' =>
            'Grading in progress. Refresh to check progress.',
          'invalid_marks' || 'invalid_request' =>
            'Check the mark range and use at most two decimal places.',
          _ => 'Access denied or data changed. Refresh and try again.',
        });
      }
      return data;
    }

    try {
      return await send().timeout(
        Duration(seconds: path.endsWith('/ai-grade') ? 300 : 25),
      );
    } on QuizIssue {
      rethrow;
    } catch (_) {
      throw ApiFailure.offline;
    } finally {
      client.close(force: true);
    }
  }

  Future<Json> quiz(
    TeacherCredential teacher,
    String suffix, [
    Json? body,
    String method = 'POST',
  ]) async {
    final auth = Endpoint.library.authorization(origin, teacher);
    final client = HttpClient();
    Future<Json> send() async {
      final req = await client.openUrl(
        body == null ? 'GET' : method,
        origin.resolve(
          '/api/v1/quizzes$suffix?workspace_id=${teacher.workspaceId}',
        ),
      );
      req.followRedirects = false;
      req.headers.set('Authorization', auth!);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      }
      final res = await req.close();
      final data = jsonDecode(await res.transform(utf8.decoder).join()) as Json;
      if (res.statusCode >= 400) {
        if (data['issues'] is List) {
          throw QuizIssue((data['issues'] as List).join('\n'));
        }
        throw QuizIssue(switch (res.statusCode) {
          409 => 'Draft locked or changed. Reopen it before editing.',
          429 => 'Generation limit reached. Try again in a minute.',
          422 => 'Check the configuration, marks, answers and sources.',
          _ => 'Request failed. Reopen the quiz and retry.',
        });
      }
      return data;
    }

    try {
      return await send().timeout(const Duration(seconds: 150));
    } on QuizIssue {
      rethrow;
    } catch (_) {
      throw ApiFailure.offline;
    } finally {
      client.close(force: true);
    }
  }
}

class QuizIssue implements Exception {
  QuizIssue(this.message);
  final String message;
}
