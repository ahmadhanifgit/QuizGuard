import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum ApiFailure implements Exception {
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

// Reserved for a future join response. There is no participant API call yet.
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

class ApiClient {
  ApiClient({String? baseUrl, this.timeout = const Duration(seconds: 8)})
    : origin = baseUrl == null ? configuredOrigin() : configuredOrigin(baseUrl);
  final Uri origin;
  final Duration timeout;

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
      Endpoint.select || Endpoint.clear =>
        '/api/v1/lectures/selection?workspace_id=${credential!.workspaceId}',
      Endpoint.participant => throw ApiFailure.denied,
    };
    final method = switch (endpoint) {
      Endpoint.select => 'PUT',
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
        req.headers.contentType = endpoint == Endpoint.select
            ? ContentType.json
            : filename == null
            ? ContentType.text
            : ContentType('application', 'pdf');
        if (filename != null) {
          req.headers.set('X-Filename', Uri.encodeComponent(filename));
        }
        req.contentLength = data.length;
        req.add(data);
      }
      final response = await req.close();
      if (response.statusCode != (method == "POST" ? 201 : 200)) {
        throw switch (response.statusCode) {
          401 || 403 => ApiFailure.denied,
          409 => ApiFailure.inUse,
          404 => ApiFailure.missing,
          413 => ApiFailure.large,
          415 || 422 when endpoint == Endpoint.upload => ApiFailure.pdf,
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
