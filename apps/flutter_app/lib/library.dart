import 'quiz.dart';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/sessions.dart';
import 'lecture.dart';
import 'topics.dart';

class MaterialItem {
  MaterialItem(Json data)
    : id = data['id'] as String,
      name = data['filename'] as String,
      bytes = data['size_bytes'] as int,
      ready = data['selectable'] == true,
      warning = switch (data['error']) {
        'encrypted_pdf' => 'Encrypted PDF. Upload an unlocked copy.',
        'lecture_too_long' => 'Split this lecture into smaller files.',
        'broken_pdf' => 'Damaged PDF. Export a new copy.',
        'broken_pptx' => 'Damaged PPTX. Export a new presentation.',
        'broken_docx' => 'Damaged DOCX. Export a new document.',
        'empty_pptx' => 'No slide text. Paste the lecture notes.',
        'empty_docx' => 'No paragraph text. Paste the lecture notes.',
        _ => 'No readable text. Paste notes or upload a text-based document.',
      };
  final String id, name, warning;
  final int bytes;
  final bool ready;
}

class LibraryPage extends StatefulWidget {
  const LibraryPage(this.sessions, this.workspace, {super.key});
  final TeacherSessions sessions;
  final String workspace;
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  List<MaterialItem> items = [];
  List<String> selected = [];
  int limit = 0;
  bool busy = false;
  String? error;
  ApiClient get api => widget.sessions.api;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> run(Future<void> Function(TeacherCredential) action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final teacher = await widget.sessions.credential(widget.workspace);
      if (mounted) await action(teacher);
    } on ApiFailure catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Unable to open materials. Check the workspace and refresh.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> load() => run((teacher) async {
    final data = await api.library(teacher);
    items = [
      for (final item in data['items'] as List) MaterialItem(item as Json),
    ];
    selected = List<String>.from(data['document_ids']);
    limit = data['limit'] as int;
  });

  void toggle(MaterialItem item) => run((teacher) async {
    final next = [...selected];
    if (!next.remove(item.id)) next.add(item.id);
    final result = await api.select(teacher, next);
    selected = List<String>.from(result['document_ids']);
  });

  Future<void> remove(MaterialItem item) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove lecture?'),
        content: Text(
          'Delete ${item.name} and its extracted text permanently?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await run((teacher) async {
      final result = await api.lecture(teacher, item.id, remove: true);
      if (result['removed'] != true) throw ApiFailure.invalid;
      items.removeWhere((entry) => entry.id == item.id);
      if (result['cleanup_pending'] == true) {
        error = 'Record removed. Server file cleanup is still needed.';
      }
    });
  }

  void preview(MaterialItem item) => run((teacher) async {
    final doc = await api.lecture(teacher, item.id);
    if (doc['id'] != item.id) throw ApiFailure.invalid;
    final parts = (doc['segments'] as List).cast<Json>();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (previewContext) => Scaffold(
          appBar: AppBar(
            title: Text(item.name),
            actions: [
              if (item.ready && parts.isNotEmpty)
                TextButton(
                  onPressed: () => Navigator.push(
                    previewContext,
                    MaterialPageRoute(
                      builder: (_) =>
                          TopicsPage(api, teacher, item.id, item.name, parts),
                    ),
                  ),
                  child: const Text('Topics'),
                ),
            ],
          ),
          body: !item.ready || parts.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(item.warning),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(20),
                  itemCount: parts.length,
                  itemBuilder: (ctx, index) {
                    final part = parts[index];
                    return Column(
                      key: ValueKey(part['id']),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sourceLabel(part),
                          style: Theme.of(ctx).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 8),
                        SelectableText(part['text'] as String),
                        const Divider(height: 32),
                      ],
                    );
                  },
                ),
        ),
      ),
    );
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Material library'),
      actions: [
        IconButton(
          tooltip: 'Quizzes',
          icon: const Icon(Icons.quiz),
          onPressed: busy
              ? null
              : () => run((teacher) async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => QuizPage(api, teacher, List.of(selected)),
                    ),
                  );
                }),
        ),
        IconButton(
          tooltip: 'Refresh',
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: Column(
      children: [
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (limit > 0)
          ListTile(
            title: Text('${selected.length} of $limit selected for quiz'),
            subtitle: Text(
              selected.length >= limit
                  ? 'Deselect a lecture to choose another.'
                  : 'Selections save automatically. Tap a title to preview.',
            ),
          ),
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: Text(
                    busy || error != null ? '' : 'No lectures yet. Add a PDF, PPTX or DOCX, or paste notes.',
                  ),
                )
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, index) {
                    final item = items[index];
                    final checked = selected.contains(item.id);
                    final enabled =
                        !busy &&
                        (checked || item.ready && selected.length < limit);
                    return Card(
                      key: ValueKey(item.id),
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: ListTile(
                        leading: Checkbox(
                          value: checked,
                          onChanged: enabled ? (_) => toggle(item) : null,
                          semanticLabel: 'Select ${item.name}',
                        ),
                        title: Text(item.name),
                        subtitle: Text(
                          item.ready
                              ? '${checked ? "Selected #${selected.indexOf(item.id) + 1}" : "Ready"} • ${item.bytes} bytes'
                              : 'Unavailable • ${item.warning}',
                        ),
                        onTap: busy ? null : () => preview(item),
                        trailing: IconButton(
                          tooltip: checked
                              ? 'Deselect before removing'
                              : 'Remove ${item.name}',
                          onPressed: busy || checked
                              ? null
                              : () => remove(item),
                          icon: const Icon(Icons.delete_outline),
                        ),
                      ),
                    );
                  },
                ),
        ),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton.icon(
              onPressed: busy
                  ? null
                  : () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              LecturePage(widget.sessions, widget.workspace),
                        ),
                      );
                      if (mounted) await load();
                    },
              icon: const Icon(Icons.add),
              label: const Text('Add lecture'),
            ),
          ),
        ),
      ],
    ),
  );
}
