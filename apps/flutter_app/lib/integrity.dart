import 'dart:math';

import 'package:flutter/services.dart';

import 'core/api.dart';
import 'core/sessions.dart';

Future<void> protectScreen(bool active) async {
  try {
    await const MethodChannel('quizguard/assessment')
        .invokeMethod<void>('secure', active);
  } on MissingPluginException {
    // Other platforms do not implement Android window flags.
  } on PlatformException {
    // Continue the quiz on devices without capture protection.
  }
}

// Each event has its own storage key so retries and concurrent writes cannot
// remove another event. Tokens and answers never enter the queue.
class IncidentQueue {
  IncidentQueue(this.attemptId);
  final String attemptId;
  final pending = <String>{};
  String get prefix => 'background_${attemptId}_';
  final random = Random.secure();

  Future<void> restore() async {
    try {
      final keys = (await TeacherSessions.storage.readAll()).keys;
      pending.addAll(
        keys
            .where((k) => k.startsWith(prefix))
            .map((k) => k.substring(prefix.length)),
      );
    } catch (_) {
      // Keep the in-memory queue when device storage is unavailable.
    }
  }

  Future<void> add() async {
    String hex(int count) => List.generate(
      count,
      (_) => random.nextInt(16).toRadixString(16),
    ).join();
    final id = '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
    pending.add(id);
    try {
      await TeacherSessions.storage.write(key: '$prefix$id', value: '1');
    } catch (_) {}
  }

  Json payload(String id) => {
    'attempt_id': attemptId,
    'event_id': id,
    'kind': 'BACKGROUND',
  };

  Future<void> remove(String id) async {
    pending.remove(id);
    try {
      await TeacherSessions.storage.delete(key: '$prefix$id');
    } catch (_) {}
  }
}
