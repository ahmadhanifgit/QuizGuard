import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'lecture.dart';

class TopicsPage extends StatefulWidget {
  const TopicsPage(
    this.api,
    this.teacher,
    this.documentId,
    this.name,
    this.parts, {
    super.key,
  });
  final ApiClient api;
  final TeacherCredential teacher;
  final String documentId;
  final String name;
  final List<Json> parts;

  @override
  State<TopicsPage> createState() => _TopicsState();
}

class _TopicsState extends State<TopicsPage> {
  late final sources = {
    for (final part in widget.parts) part['id'] as String: part,
  };
  List<Json>? topics;
  Set<String> included = {};
  String? error;
  bool busy = false;
  bool dirty = false;

  @override
  void initState() {
    super.initState();
    request();
  }

  Future<void> request({bool analyze = false, bool save = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final result = await widget.api.topics(
        widget.teacher,
        widget.documentId,
        analyze: analyze,
        included: save ? included.toList() : null,
      );
      final rows = List<Json>.from(result['topics']);
      for (final row in rows) {
        final refs = List<String>.from(row['source_ids']);
        if (row['id'] is! String ||
            row['title'] is! String ||
            row['included'] is! bool ||
            refs.isEmpty ||
            !refs.every(sources.containsKey)) {
          throw ApiFailure.invalid;
        }
      }
      included = {
        for (final row in rows)
          if (row['included'] == true) row['id'] as String,
      };
      topics = rows;
      dirty = false;
      if (mounted && save) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Topic selection saved')));
      }
    } on ApiFailure catch (e) {
      error = e.message;
    } on QuizIssue catch (e) {
      error = e.message;
    } catch (_) {
      error = 'Could not read lecture topics. Try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void showSource(Json part) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(sourceLabel(part)),
        content: SingleChildScrollView(child: SelectableText(part['text'])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget topicCard(Json row) {
    final id = row['id'] as String;
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CheckboxListTile(
            value: included.contains(id),
            title: Text(row['title']),
            onChanged: busy
                ? null
                : (value) => setState(() {
                    if (value == true) {
                      included.add(id);
                    } else {
                      included.remove(id);
                    }
                    dirty = true;
                  }),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Wrap(
              spacing: 8,
              children: [
                for (final ref in row['source_ids'])
                  ActionChip(
                    label: Text(sourceLabel(sources[ref]!)),
                    onPressed: () => showSource(sources[ref]!),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Lecture topics')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(widget.name, style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (busy) const LinearProgressIndicator(),
        if (error != null)
          Text(
            error!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (topics == null && !busy)
          OutlinedButton(
            onPressed: () => request(),
            child: const Text('Retry'),
          ),
        if (topics != null && topics!.isEmpty) ...[
          const Text(
            'Analyze sends the extracted text to Gemini. Use only material you have permission to share.',
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: busy ? null : () => request(analyze: true),
            child: Text(busy ? 'Analyzing…' : 'Analyze topics'),
          ),
        ],
        if (topics?.isNotEmpty == true) ...[
          const Text(
            'Check topics to include them. Tap a source to verify it against the lecture.',
          ),
          const Text('Saved choices are the defaults for new quiz generation.'),
          const SizedBox(height: 12),
          for (final row in topics!) topicCard(row),
        ],
      ],
    ),
    bottomNavigationBar: topics?.isNotEmpty == true
        ? SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: busy || !dirty ? null : () => request(save: true),
                child: Text(
                  'Save selection (${included.length} of ${topics!.length})',
                ),
              ),
            ),
          )
        : null,
  );
}
