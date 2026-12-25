import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/sessions.dart';

String sourceLabel(Json part) {
  if (part['slide'] != null) return 'Slide ${part["slide"]}';
  if (part['paragraph'] != null) return 'Paragraph ${part["paragraph"]}';
  return part['page'] == null ? 'Notes' : 'Page ${part["page"]}';
}

Future<XFile?> pickLecture() => openFile(
  acceptedTypeGroups: [
    XTypeGroup(
      label: 'Lecture documents',
      extensions: lectureTypes.keys.toList(),
      mimeTypes: lectureTypes.values.toList(),
    ),
  ],
);

class LecturePage extends StatefulWidget {
  const LecturePage(
    this.sessions,
    this.workspace, {
    super.key,
    this.pick = pickLecture,
  });
  final TeacherSessions sessions;
  final String workspace;
  final Future<XFile?> Function() pick;
  @override
  State<LecturePage> createState() => _LecturePageState();
}

class _LecturePageState extends State<LecturePage> {
  final notes = TextEditingController();
  bool busy = false;
  String? message;
  String? source;
  List<({String title, String text})> pages = [];

  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }

  Future<void> submit(bool upload) async {
    setState(() {
      busy = true;
      message = null;
      source = null;
      pages = [];
    });
    try {
      final file = upload ? await widget.pick() : null;
      if (upload && file == null) return;
      if (file != null &&
          !lectureTypes.containsKey(file.name.split('.').last.toLowerCase())) {
        throw ApiFailure.unsupported;
      }
      final size = file == null
          ? utf8.encode(notes.text).length
          : await file.length();
      if (!mounted) return;
      setState(() => source = '${file?.name ?? "Pasted notes"} • $size bytes');
      if (size > 10485760) throw ApiFailure.large;
      final data = file == null
          ? utf8.encode(notes.text)
          : await file.readAsBytes();
      final result = await widget.sessions.ingest(
        widget.workspace,
        data,
        filename: file?.name,
      );
      if (!mounted) return;
      if (result['status'] != 'READY') throw ApiFailure.invalid;
      pages = [
        for (final s in result['segments'] as List)
          (title: sourceLabel(s), text: s['text'] as String),
      ];
      if (pages.isEmpty) throw ApiFailure.invalid;
      if (!upload) notes.clear();
    } on ApiFailure catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Could not read lecture. Check the file and workspace.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Add lecture')),
    body: ListView(
      padding: const EdgeInsets.all(20),
      children: [
        FilledButton.icon(
          onPressed: busy ? null : () => submit(true),
          icon: const Icon(Icons.upload_file),
          label: const Text('Upload PDF, PPTX or DOCX'),
        ),
        const Text(
          'Up to 10 MiB • Selectable text only',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        TextField(
          controller: notes,
          enabled: !busy,
          minLines: 3,
          maxLines: 7,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'Paste lecture notes',
            border: OutlineInputBorder(),
          ),
        ),
        OutlinedButton(
          onPressed: busy || notes.text.trim().isEmpty
              ? null
              : () => submit(false),
          child: const Text('Save notes'),
        ),
        const Divider(height: 32),
        if (source != null) Text(source!),
        if (busy) ...[
          const LinearProgressIndicator(),
          const Text('Processing…'),
        ],
        if (message != null)
          Text(
            message!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (pages.isNotEmpty)
          Text(
            'Ready • Extracted preview',
            style: Theme.of(context).textTheme.titleMedium,
          ),
        for (final page in pages) ...[
          const SizedBox(height: 12),
          Text(page.title, style: Theme.of(context).textTheme.labelLarge),
          SelectableText(page.text),
        ],
      ],
    ),
  );
}
