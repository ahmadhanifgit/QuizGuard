import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quizguard/core/api.dart';
import 'package:quizguard/core/sessions.dart';
import 'package:quizguard/lecture.dart';

class Fixture extends TeacherSessions {
  bool fail = false;
  @override
  Future<Json> ingest(
    String workspaceId,
    List<int> bytes, {
    String? filename,
  }) async {
    if (fail) throw ApiFailure.pdf;
    return {
      'status': 'READY',
      'segments': filename == null
          ? [
              {'text': String.fromCharCodes(bytes)},
            ]
          : [
              {'page': 1, 'text': 'Orbit'},
              {'page': 2, 'text': 'Gravity'},
            ],
    };
  }
}

void main() {
  testWidgets('PDF pages, paste and failed extraction', (tester) async {
    final sessions = Fixture();
    await tester.pumpWidget(
      MaterialApp(
        home: LecturePage(
          sessions,
          'fixture',
          pick: () async => XFile.fromData(Uint8List(12), path: 'course.pdf'),
        ),
      ),
    );
    await tester.tap(find.text('Upload PDF'));
    await tester.pumpAndSettle();
    for (final label in [
      'course.pdf • 12 bytes',
      'Page 1',
      'Orbit',
      'Page 2',
      'Gravity',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.enterText(find.byType(TextField), 'Momentum');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save notes'));
    await tester.pumpAndSettle();
    expect(find.text('Notes'), findsOneWidget);
    expect(find.text('Momentum'), findsOneWidget);
    sessions.fail = true;
    await tester.tap(find.text('Upload PDF'));
    await tester.pumpAndSettle();
    expect(find.text(ApiFailure.pdf.message), findsOneWidget);
    expect(find.text('Momentum'), findsNothing);
  });
}
