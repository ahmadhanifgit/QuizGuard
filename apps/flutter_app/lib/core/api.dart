import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum ApiFailure implements Exception {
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
  participant;

  String? authorization(Uri origin, [Credential? credential]) {
    if (this == health || this == createWorkspace) return null;
    if (credential == null ||
        credential.origin != origin ||
        (this == readWorkspace && credential is! TeacherCredential) ||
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

  Future<Json> _send(Endpoint endpoint, [TeacherCredential? credential]) async {
    final auth = endpoint.authorization(origin, credential);
    const workspaces = '/api/v1/teacher-workspaces';
    final path = switch (endpoint) {
      Endpoint.health => '/api/v1/health',
      Endpoint.createWorkspace => workspaces,
      Endpoint.readWorkspace => '$workspaces/${credential!.workspaceId}',
      Endpoint.participant => throw ApiFailure.denied,
    };
    final creating = endpoint == Endpoint.createWorkspace;
    final client = HttpClient();
    Future<Json> send() async {
      final req = await client.openUrl(
        creating ? 'POST' : 'GET',
        origin.resolve(path),
      );
      req.followRedirects = false;
      if (auth != null) req.headers.set(HttpHeaders.authorizationHeader, auth);
      final response = await req.close();
      if (response.statusCode != (creating ? 201 : 200)) {
        throw switch (response.statusCode) {
          401 || 403 => ApiFailure.denied,
          400 || 413 || 422 => ApiFailure.validation,
          429 => ApiFailure.limited,
          >= 500 => ApiFailure.server,
          _ => ApiFailure.invalid,
        };
      }
      final bytes = <int>[];
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 65536) throw ApiFailure.invalid;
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
}
