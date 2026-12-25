import 'dart:convert';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'rooms.dart';
import 'lecture.dart';

String planned(Json c) {
  final n = c['count'] as int;
  int quota(String k) => (n * (c[k] as int) + 50) ~/ 100;
  final m = quota('mcq'), t = quota('theory');
  return '$m MCQ / ${n - m} subjective   -   $t theory / ${n - t} conceptual';
}

class QuizPage extends StatefulWidget {
  const QuizPage(this.api, this.teacher, this.ids, {super.key});
  final ApiClient api;
  final TeacherCredential teacher;
  final List<String> ids;
  @override
  State<QuizPage> createState() => _QuizState();
}

class _QuizState extends State<QuizPage> {
  Json? quiz;
  late Json config;
  List items = [];
  String? problem;
  String integrityMode = "Standard";
  int? graceSeconds;
  int? participantLimit = 40;
  bool allowLateJoin = false;
  bool shuffleQuestions = false, shuffleOptions = false;
  bool busy = false;
  String get path => quiz == null ? '' : '/${quiz!['id']}';
  @override
  void initState() {
    super.initState();
    reset();
    act(() async {
      items = (await widget.api.quiz(widget.teacher, ''))['items'];
    });
  }

  void reset() {
    quiz = null;
    config = {
      'title': '',
      'instructions': '',
      'count': 5,
      'marks': 10,
      'minutes': 15,
      'difficulty': 'Mixed',
      'mcq': 60,
      'theory': 40,
      'custom': '',
      'document_ids': widget.ids,
    };
  }

  Future<void> act(Future<void> Function() work) async {
    if (busy) return;
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await work();
    } on ApiFailure catch (e) {
      problem = e.message;
    } on QuizIssue catch (e) {
      problem = e.message;
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  void showQuiz(Json q) {
    quiz = q;
    operation = null;
    original = jsonEncode(questions);
    selected = q['selected_topic_ids'] == null
        ? {
            for (final t in topics)
              if (t['included'] == true) t['id'] as String,
          }
        : Set<String>.from(q['selected_topic_ids']);
    q['questionsSaved'] = questions.isNotEmpty;
    config = Map.of(q['config'] as Json);
  }

  Widget field(Json object, String key, String label, {bool number = false}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: TextFormField(
          initialValue: object[key].toString(),
          decoration: InputDecoration(
            labelText: label,
            border: const OutlineInputBorder(),
          ),
          keyboardType: number ? TextInputType.number : TextInputType.multiline,
          maxLines: number ? 1 : null,
          onChanged: (s) => setState(() {
            object[key] = number ? int.tryParse(s) ?? -1 : s;
          }),
        ),
      );
  Widget choice(Json obj, String key, List<String> values) =>
      DropdownButton<String>(
        value: obj[key],
        isExpanded: true,
        items: [
          for (final v in values)
            DropdownMenuItem(
              value: v,
              child: Text(
                key == 'source' ? sourceName(v) : v,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (v) => setState(() => obj[key] = v),
      );
  List<Widget> settings() => [
    if (quiz == null) ...[
      for (final item in items)
        ListTile(
          title: Text(item['title']),
          subtitle: Text(item['status']),
          onTap: () => act(
            () async => showQuiz(
              await widget.api.quiz(widget.teacher, '/${item['id']}'),
            ),
          ),
        ),
      const Divider(),
      const Text('New quiz'),
    ],
    Text('${config['document_ids'].length} source(s)'),
    field(config, 'title', 'Quiz title'),
    field(config, 'instructions', 'Student instructions'),
    for (final e in {
      'count': 'Questions (1-30)',
      'marks': 'Total marks (at least one per question)',
      'minutes': 'Minutes (1-120)',
      'mcq': 'MCQ % (0-100)',
      'theory': 'Theory % (0-100)',
    }.entries)
      field(config, e.key, e.value, number: true),
    Text(planned(config)),
    const Text('Difficulty'),
    choice(config, 'difficulty', ['Mixed', 'Easy', 'Medium', 'Hard']),
    field(config, 'custom', 'Private generation instructions'),
    FilledButton(
      onPressed: () => act(() async {
        if (config['document_ids'].isEmpty) {
          throw QuizIssue('Select lecture material in the library first.');
        }
        final previousTopics = topics.map((t) => t['id']).toSet();
        final previousSelection = selected;
        showQuiz(
          await widget.api.quiz(
            widget.teacher,
            path,
            config,
            quiz == null ? 'POST' : 'PUT',
          ),
        );
        for (final id in previousTopics) {
          if (previousSelection.contains(id)) {
            selected.add(id);
          } else {
            selected.remove(id);
          }
        }
      }),
      child: Text(quiz == null ? 'Save draft' : 'Update configuration'),
    ),
  ];
  String? operation;
  String? retryPath;
  String original = '';
  Set<String> selected = {};
  List get topics => quiz?['topics'] ?? [];
  String sourceName(String id) => quiz?['source_names']?[id] ?? id;
  bool get dirty => jsonEncode(questions) != original;

  Widget filters() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Quiz topics', style: Theme.of(context).textTheme.titleMedium),
      const Text(
        'Only checked topics will be used. Each needs at least one question. Unanalyzed lectures are skipped while filtering.',
      ),
      for (final topic in topics)
        CheckboxListTile(
          title: Text(topic['title']),
          subtitle: Text(sourceName(topic['document_id'])),
          value: selected.contains(topic['id']),
          onChanged: (value) => setState(() {
            operation = null;
            if (value == true) {
              selected.add(topic['id']);
            } else {
              selected.remove(topic['id']);
            }
          }),
        ),
    ],
  );

  Future<void> preview(Json question) => act(() async {
    final id = question['source'] as String;
    final doc = await widget.api.lecture(widget.teacher, id);
    if (!mounted) return;
    final refs = {
      for (final t in topics)
        if (t['document_id'] == id && t['title'] == question['topic'])
          ...List<String>.from(t['source_ids']),
    };
    final parts = (doc['segments'] as List)
        .where((p) => refs.isEmpty || refs.contains(p['id']))
        .toList();
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text(sourceName(id))),
          body: ListView.builder(
            padding: const EdgeInsets.all(16),
            itemCount: parts.length,
            itemBuilder: (ctx, i) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sourceLabel(parts[i]),
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                SelectableText(parts[i]['text']),
                const Divider(),
              ],
            ),
          ),
        ),
      ),
    );
  });

  Future<void> replaceQuestion(int index) async {
    if (dirty || busy) return;
    final id = quiz!['question_ids'][index];
    if (!await confirm(
      'Regenerate question ${index + 1}?',
      'Replace this question and its answer. Its topic, source, marks, type, nature and difficulty stay the same.',
    )) {
      return;
    }
    if (mounted) await generate(target: id);
  }

  String newId() {
    final random = Random.secure();
    String hex(int n) =>
        List.generate(n, (_) => random.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
  }

  Future<void> generate({String? target}) => act(() async {
    final route = target == null
        ? '$path/generate'
        : '$path/questions/$target/regenerate';
    if (retryPath != route) operation = null;
    retryPath = route;
    operation ??= newId();
    try {
      showQuiz(
        await widget.api.quiz(widget.teacher, route, {
          'operation_id': operation,
          'version': quiz!['version'],
          if (target == null && topics.isNotEmpty)
            'topic_ids': selected.toList(),
        }),
      );
      operation = null;
    } on QuizIssue catch (e) {
      if (!e.message.startsWith('Still generating')) operation = null;
      rethrow;
    }
  });
  List get questions => quiz!['questions'];
  bool get frozen => quiz?['status'] == 'FINALIZED';
  Future<bool> confirm(String title, String detail) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(detail),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Confirm'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> saveQuestions(bool freeze) => act(() async {
    final body = {'version': quiz!['version'], 'questions': questions};
    Future<Json> save() =>
        widget.api.quiz(widget.teacher, '$path/questions', body, 'PUT');
    var result = await save();
    final updated = result['confirm_config'];
    if (updated != null) {
      if (!mounted ||
          !await confirm(
            'Update quiz settings?',
            "${updated['count']} questions, ${updated['marks']} marks, ${updated['difficulty']}\n${planned(updated)}",
          )) {
        return;
      }
      body['confirm'] = true;
      result = await save();
    }
    showQuiz(result);
    if (freeze &&
        mounted &&
        await confirm(
          'Finalize permanently?',
          'Confirm that you verified the answers against the source. This version will be locked.',
        )) {
      showQuiz(
        await widget.api.quiz(widget.teacher, '$path/finalize', {
          'version': quiz!['version'],
        }),
      );
    }
  });

  void add(String kind) {
    final mcq = kind == 'MCQ';
    setState(
      () => questions.add(<String, dynamic>{
        'kind': kind,
        'source': config['document_ids'].first,
        'difficulty': config['difficulty'] == 'Mixed'
            ? 'Medium'
            : config['difficulty'],
        'nature': 'Theory',
        'topic': '',
        'index': questions.length,
        'stem': '',
        'marks': 1,
        'options': mcq ? ['', '', '', ''] : [],
        'correct': mcq ? 0 : -1,
        'answer': '',
        'rubric': <dynamic>[
          if (!mcq) <String, dynamic>{'criterion': '', 'points': 1},
        ],
      }),
    );
  }

  Widget editor(Json q, int i) => Card(
    key: ObjectKey(q),
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Question ${i + 1} - ${q['kind']}'),
          choice(q, 'source', List<String>.from(config['document_ids'])),
          choice(q, 'nature', ['Theory', 'Conceptual']),
          choice(q, 'difficulty', ['Easy', 'Medium', 'Hard']),
          field(q, 'topic', 'Topic'),
          field(q, 'stem', 'Question'),
          field(q, 'marks', 'Marks', number: true),
          if (q['kind'] == 'MCQ') ...[
            for (int j = 0; j < 4; j++)
              TextFormField(
                initialValue: q['options'][j],
                decoration: InputDecoration(labelText: 'Option ${j + 1}'),
                onChanged: (v) => setState(() => q['options'][j] = v),
              ),
            DropdownButton<int>(
              value: q['correct'],
              items: [
                for (int j = 0; j < 4; j++)
                  DropdownMenuItem(
                    value: j,
                    child: Text('Correct option ${j + 1}'),
                  ),
              ],
              onChanged: (v) => setState(() => q['correct'] = v),
            ),
          ] else ...[
            field(q, 'answer', 'Model answer'),
            for (final r in q['rubric'])
              Column(
                key: ObjectKey(r),
                children: [
                  field(r, 'criterion', 'Criterion'),
                  field(r, 'points', 'Points', number: true),
                  if (!frozen)
                    TextButton(
                      onPressed: () => setState(() => q['rubric'].remove(r)),
                      child: const Text('Remove criterion'),
                    ),
                ],
              ),
            if (!frozen)
              TextButton(
                onPressed: () => setState(
                  () => q['rubric'].add(<String, dynamic>{
                    'criterion': '',
                    'points': 1,
                  }),
                ),
                child: const Text('Add criterion'),
              ),
          ],
          if (!frozen)
            TextButton(
              onPressed: () => setState(() => questions.remove(q)),
              child: const Text('Delete question'),
            ),
        ],
      ),
    ),
  );
  List<Widget> content() => [
    if (quiz == null || (questions.isEmpty && quiz!['questionsSaved'] != true))
      ...settings(),
    if (quiz != null) ...[
      if (questions.isEmpty && quiz!['questionsSaved'] != true) ...[
        if (topics.isNotEmpty) filters(),
        FilledButton(
          onPressed: () => generate(),
          child: Text(busy ? 'Working...' : 'Generate from saved settings'),
        ),
      ],
      if (questions.isNotEmpty) ...[
        Text(
          "${config['instructions']}\n${config['minutes']} minutes - ${config['marks']} marks\n${planned(config)}",
        ),
        if (frozen) ...[
          SelectableText("Finalized assessment ${quiz!['assessment_id']}"),
          const SizedBox(height: 16),
          Text('Room settings', style: Theme.of(context).textTheme.titleLarge),
          const Text('Settings are fixed when you create the room.'),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: '40',
            enabled: !busy,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: 'Participant limit',
              helperText: '1–200 students',
              border: const OutlineInputBorder(),
              errorText: participantLimit == null
                  ? 'Enter a whole number from 1 to 200'
                  : null,
            ),
            onChanged: (text) {
              final n = int.tryParse(text.trim());
              setState(
                () => participantLimit = n != null && n >= 1 && n <= 200
                    ? n
                    : null,
              );
            },
          ),
          SwitchListTile(
            title: const Text('Allow late joining'),
            subtitle: const Text('Late arrivals use the original deadline.'),
            value: allowLateJoin,
            onChanged: busy ? null : (v) => setState(() => allowLateJoin = v),
          ),
          SwitchListTile(
            title: const Text('Shuffle questions'),
            value: shuffleQuestions,
            onChanged: busy
                ? null
                : (v) => setState(() => shuffleQuestions = v),
          ),
          SwitchListTile(
            title: const Text('Shuffle MCQ options'),
            value: shuffleOptions,
            onChanged: busy ? null : (v) => setState(() => shuffleOptions = v),
          ),
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Integrity policy'),
            initialValue: integrityMode,
            items: const [
              DropdownMenuItem(
                value: 'Relaxed',
                child: Text('Relaxed · Record only'),
              ),
              DropdownMenuItem(
                value: 'Standard',
                child: Text('Standard · Submit on third exit'),
              ),
              DropdownMenuItem(
                value: 'Strict',
                child: Text('Strict · Submit on first exit'),
              ),
            ],
            onChanged: busy ? null : (v) => setState(() => integrityMode = v!),
          ),
          DropdownButtonFormField<int>(
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'If contact is lost'),
            initialValue: graceSeconds ?? 0,
            items: [
              const DropdownMenuItem(
                value: 0,
                child: Text('Allow return until deadline'),
              ),
              for (final seconds in [60, 120, 300])
                DropdownMenuItem(
                  value: seconds,
                  child: Text('Submit after $seconds seconds'),
                ),
            ],
            onChanged: busy
                ? null
                : (v) => setState(() => graceSeconds = v == 0 ? null : v),
          ),
          FilledButton(
            onPressed: busy || participantLimit == null
                ? null
                : () => act(() async {
                    final room = await widget.api.createRoom(
                      widget.teacher,
                      quiz!['assessment_id'],
                      participantLimit: participantLimit!,
                      allowLateJoin: allowLateJoin,
                      shuffleQuestions: shuffleQuestions,
                      shuffleOptions: shuffleOptions,
                      integrityMode: integrityMode,
                      graceSeconds: graceSeconds,
                    );
                    if (!mounted) return;
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            RoomPage(room, widget.api, widget.teacher),
                      ),
                    );
                  }),
            child: const Text('Create room'),
          ),
        ] else
          const Text(
            'Verify each answer against the lecture before finalizing.',
          ),
        if (!frozen && dirty)
          const Text('Save edits before regenerating a question.'),
        for (int i = 0; i < questions.length; i++) ...[
          ListTile(
            title: Text("${i + 1}. ${questions[i]['topic']}"),
            subtitle: Text(
              "${questions[i]['difficulty']} · ${questions[i]['nature']} · ${questions[i]['marks']} marks",
            ),
          ),
          Wrap(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.description_outlined),
                onPressed: () => preview(questions[i]),
                label: Text('Source: ${sourceName(questions[i]["source"])}'),
              ),
              if (!frozen && i < (quiz!['question_ids'] as List? ?? []).length)
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh),
                  onPressed: dirty ? null : () => replaceQuestion(i),
                  label: const Text('Regenerate question'),
                ),
            ],
          ),
          AbsorbPointer(
            key: ObjectKey(questions[i]),
            absorbing: frozen,
            child: editor(questions[i], i),
          ),
        ],
      ],
      if (!frozen) ...[
        Wrap(
          children: [
            for (final kind in ['MCQ', 'Subjective'])
              TextButton(onPressed: () => add(kind), child: Text('Add $kind')),
          ],
        ),
        if (questions.isNotEmpty) ...[
          OutlinedButton(
            onPressed: () => saveQuestions(false),
            child: const Text('Save questions'),
          ),
          FilledButton(
            onPressed: () => saveQuestions(true),
            child: const Text('Save and finalize'),
          ),
        ],
      ],
    ],
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(quiz == null ? 'Quizzes' : quiz!['config']['title']),
    ),
    body: Column(
      children: [
        if (busy && (quiz == null || questions.isEmpty || operation != null))
          const LinearProgressIndicator(),
        if (problem != null)
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: SingleChildScrollView(child: Text(problem!)),
          ),
        Expanded(
          child: AbsorbPointer(
            absorbing: busy,
            child: ListView(
              key: ValueKey((path, quiz?["version"])),
              padding: const EdgeInsets.all(16),
              children: content(),
            ),
          ),
        ),
      ],
    ),
  );
}
