import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'api.dart';

class TeacherSessions {
  TeacherSessions({ApiClient? api}) : _provided = api;
  final ApiClient? _provided;
  late final ApiClient api = _provided ?? ApiClient();
  static const storage = FlutterSecureStorage();

  // Keep the local workspace when switching the same USB origin to Supabase.
  String get key {
    const project = String.fromEnvironment('SUPABASE_URL');
    final origin = api.origin.origin;
    final scope = project.isEmpty ? origin : '$origin|$project';
    return 'teacher_${base64Url.encode(utf8.encode(scope))}';
  }

  Future<String?> read() => storage.read(key: key);
  Future<void> save(String value) => storage.write(key: key, value: value);
  Future<void> reset() => storage.delete(key: key);

  Future<Json> ingest(
    String workspaceId,
    List<int> bytes, {
    String? filename,
  }) async {
    return api.ingest(await credential(workspaceId), bytes, filename: filename);
  }

  Future<TeacherCredential> credential(String workspaceId) async {
    final saved = await read();
    if (saved == null) throw ApiFailure.storage;
    final teacher = TeacherCredential.fromJson(
      api.origin,
      jsonDecode(saved) as Json,
    );
    if (teacher.workspaceId != workspaceId) throw ApiFailure.denied;
    return teacher;
  }

  Future<Workspace> open() async {
    try {
      final saved = await read();
      if (saved == null) {
        final created = await api.createWorkspace();
        await save(created.credential.encodeForStorage());
        return created.workspace;
      }
      final json = jsonDecode(saved);
      if (json is! Json) throw ApiFailure.storage;
      final credential = TeacherCredential.fromJson(api.origin, json);
      return await api.readWorkspace(credential);
    } on ApiFailure {
      rethrow;
    } on Exception {
      throw ApiFailure.storage;
    }
  }
}
