import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'rooms.dart';
import 'core/sessions.dart';

String number(dynamic n) =>
    n == null ? '—' : n.toString().replaceFirst(RegExp(r'\.0+$'), '');
String message(Object e) => e is QuizIssue
    ? e.message
    : e is ApiFailure
    ? e.message
    : 'Unable to complete the request. Please retry.';

Future<bool> confirmAction(
  BuildContext context,
  String title,
  String description,
  String label,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(label),
          ),
        ],
      ),
    ) ??
    false;

void notifyUser(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> openRooms(
  BuildContext context,
  TeacherSessions sessions,
  String workspace,
) async {
  try {
    final user = await sessions.credential(workspace);
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => Reports(sessions.api, user)),
    );
  } catch (e) {
    if (context.mounted) notifyUser(context, message(e));
  }
}

class Reports extends StatefulWidget {
  const Reports(this.api, this.user, {this.roomId, super.key});
  final ApiClient api;
  final Credential user;
  final String? roomId;
  @override
  State<Reports> createState() => _ReportsState();
}

class _ReportsState extends State<Reports> {
  Json? data;
  String? error;
  bool busy = false;
  String query = '', sort = 'Name', progress = '';
  final selected = <String>{};
  final operations = <String, String>{};
  final outcomes = <String, String>{};
  String get room => 'rooms/${widget.roomId}';
  bool get student => widget.user is ParticipantCredential;
  bool get history => !student && widget.roomId == null;
  Future<Json> request(String path, [Json? body]) =>
      widget.api.results(widget.user, path, body: body);

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      data = await request(
        student
            ? 'result'
            : history
            ? 'rooms'
            : '$room/results',
      );
      selected.clear();
    } catch (e) {
      error = message(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> action(Future<void> Function() task) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await task();
    } catch (e) {
      if (mounted) notifyUser(context, message(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await load();
      }
    }
  }

  Future<void> reopen(Json entry) async {
    setState(() => busy = true);
    try {
      final snapshot = await widget.api.lobby(
        entry['id'],
        widget.user,
        RoomAction.refresh,
      );
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RoomPage(snapshot, widget.api, widget.user),
        ),
      );
    } catch (e) {
      if (mounted) notifyUser(context, message(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await load();
      }
    }
  }

  Future<void> setPolicy(String mode) async {
    final rule = data!['policies'][mode];
    if (!await confirmAction(
      context,
      'Use $mode for this room?',
      '$rule\n\nChanging the policy clears previous AI suggestions for everyone. Run grading again for all pending answers. Manual marks stay in place.',
      'Confirm policy',
    )) {
      return;
    }
    if (!mounted) return;
    await action(() async {
      await request('$room/policy', {
        'policy': mode,
        'version': data!['policy_version'],
        'confirm': true,
      });
      outcomes.clear();
      operations.clear();
    });
  }

  String operationId() {
    final random = Random.secure();
    String hex(int n) =>
        List.generate(n, (_) => random.nextInt(16).toRadixString(16)).join();
    return '${hex(8)}-${hex(4)}-4${hex(3)}-8${hex(3)}-${hex(12)}';
  }

  Future<void> batch() async {
    final ids = selected.toList();
    if (!await confirmAction(
      context,
      'Grade ${ids.length} submissions?',
      'Send pending answers and rubrics to Gemini under the ${data!["policy"]} policy. The queue runs up to eight passes of four written answers each per submission, subject to the room limit of 60 passes per hour. Blank answers score zero. Review every suggestion before approving.',
      'Grade selected',
    )) {
      return;
    }
    if (!mounted) return;
    await action(() async {
      for (final (i, id) in ids.indexed) {
        if (!mounted) break;
        setState(() {
          progress = 'Grading ${i + 1} of ${ids.length}';
          outcomes[id] = 'Running';
        });
        try {
          // The quiz builder caps a paper at 30 questions. Keep requests
          // bounded and resume only if the server reports more eligible work.
          late Json result;
          for (int pass = 1; pass <= 8; pass++) {
            if (!mounted) return;
            setState(
              () => progress = 'Grading ${i + 1} of ${ids.length} · pass $pass',
            );
            result = await request('attempts/$id/ai-grade', {
              'operation_id': operations.putIfAbsent(id, operationId),
              'policy_version': data!['policy_version'],
            });
            if (result['status'] != 'RUNNING') operations.remove(id);
            if (result['status'] != 'MORE') break;
          }
          outcomes[id] = switch (result['status']) {
            'FAILED' => 'AI unavailable for some answers · retry pending',
            'MORE' => 'More answers pending · run another pass',
            'RUNNING' => 'Still running · refresh',
            _ => 'Ready for review',
          };
        } catch (e) {
          outcomes[id] = message(e);
        }
      }
      progress = '';
    });
  }

  Future<void> publish(List<String> ids) async {
    if (!await confirmAction(
      context,
      'Release ${ids.length} results?',
      'Students will see their own marks and feedback immediately. This cannot be undone.',
      'Publish',
    )) {
      return;
    }
    if (!mounted) return;
    await action(() async {
      await request('$room/publish', {'attempts': ids, 'confirm': true});
    });
  }

  Future<void> export() async {
    try {
      final csv = (await request('$room/results.csv'))['csv'] as String;
      if (Platform.isAndroid) {
        if (await const MethodChannel('quizguard/results')
                .invokeMethod<bool>('save', csv) !=
            true) {
          return;
        }
      } else {
        final target = await getSaveLocation(suggestedName: 'quiz-results.csv');
        if (target == null) return;
        await XFile.fromData(
          Uint8List.fromList(utf8.encode(csv)),
          mimeType: 'text/csv',
        ).saveTo(target.path);
      }
      if (mounted) notifyUser(context, 'Saved room results.');
    } catch (e) {
      if (mounted) notifyUser(context, message(e));
    }
  }

  Widget released(Json d) {
    if (d['status'] != 'PUBLISHED') {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Results pending. Refresh after your teacher publishes.'),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          "${number(d['total'])} / ${d['maximum']} · ${number(d['percentage'])}%",
          style: Theme.of(context).textTheme.headlineMedium,
        ),
        if (d['feedback'] != '') Text(d['feedback']),
        for (final g in d['items'])
          Card(
            child: ListTile(
              title: Text(g['stem']),
              subtitle: Text(g['feedback']),
              trailing: Text("${number(g['marks'])} / ${g['maximum']}"),
            ),
          ),
      ],
    );
  }

  Widget chart(Json d) {
    final stats = d['stats'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(d['title'], style: Theme.of(context).textTheme.titleLarge),
            Text(
              "${d['state']} · ${stats['participants']} participants · ${stats['submitted']} submitted",
            ),
            Text(
              "${stats['graded']} graded · ${stats['approved']} approved · ${stats['flagged']} with incidents",
            ),
            const Divider(),
            const Text('Approved submissions only'),
            Text(
              "Mean ${number(stats['average'])}    High ${number(stats['highest'])}    Low ${number(stats['lowest'])}",
            ),
            if (d['topics'].isEmpty)
              const Text(
                'Approve a complete result to see topic and question performance.',
              )
            else
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('Question and topic analysis'),
                children: [
                  Text("Lowest scoring topic · ${d['topics'].first['topic']}"),
                  for (final t in d['topics'])
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        "${t['topic']} · ${number(t['percentage'])}%",
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(
                            value: t['earned'] / t['possible'],
                          ),
                          Text(
                            "${number(t['earned'])} / ${t['possible']} points · ${t['scored']} graded responses",
                          ),
                        ],
                      ),
                    ),
                  for (final q in d['questions'])
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(q['stem']),
                      subtitle: Text(
                        "Mean ${number(q['mean'])} / ${q['maximum']} · ${q['scored']} graded${q['correct'] == null ? '' : ' · ${q["correct"]} correct'}",
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget dashboard(Json d) {
    final all = (d['students'] as List).cast<Json>();
    final reviewed = <String, dynamic>{
      for (final p in all)
        if (p['grading_status'] == 'REVIEW' && p['reviewed_at'] != null)
          p['attempt_id'] as String: p['version'],
    };
    final eligible = all
        .where((p) => p['grading_status'] == 'APPROVED')
        .map((p) => p['attempt_id'] as String)
        .toList();
    final rows = all
        .where(
          (p) => "${p['name']} ${p['roll']} ${p['grading_status']}"
              .toLowerCase()
              .contains(query.toLowerCase()),
        )
        .toList();
    rows.sort(
      (a, b) => switch (sort) {
        'Score' => (b['total'] ?? -1).compareTo(a['total'] ?? -1) as int,
        'Review first' => priority(a).compareTo(priority(b)),
        'Roll' => a['roll'].toString().compareTo(b['roll']),
        _ => a['name'].toString().compareTo(b['name']),
      },
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        chart(d),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: busy ? null : export,
              child: const Text('Export private CSV'),
            ),
            FilledButton(
              onPressed: busy || d['state'] != 'CLOSED' || eligible.isEmpty
                  ? null
                  : () => publish(eligible),
              child: Text('Publish all approved (${eligible.length})'),
            ),
          ],
        ),
        if (reviewed.isNotEmpty)
          OutlinedButton(
            onPressed: busy
                ? null
                : () async {
                    if (await confirmAction(
                          context,
                          'Approve all reviewed grades?',
                          'Lock ${reviewed.length} reviewed submissions in this room. Students cannot see them until publication.',
                          'Approve all',
                        ) &&
                        mounted) {
                      await action(() async {
                        await request('$room/approve', {
                          'versions': reviewed,
                          'confirm': true,
                        });
                      });
                    }
                  },
            child: Text('Approve reviewed (${reviewed.length})'),
          ),
        if (d['state'] == 'ACTIVE')
          OutlinedButton(
            onPressed: busy
                ? null
                : () async {
                    if (await confirmAction(
                          context,
                          'End room?',
                          'This submits all active attempts with their saved answers.',
                          'End room',
                        ) &&
                        mounted) {
                      await action(() async {
                        await widget.api.lobby(
                          widget.roomId!,
                          widget.user,
                          RoomAction.end,
                        );
                      });
                    }
                  },
            child: const Text('End room'),
          ),
        if (d['state'] != 'CLOSED')
          const Text('Close the room before publishing results.'),
        const SizedBox(height: 16),
        Text(
          'AI grading · ${d["policy"] ?? "Choose policy"}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final mode in ['Lenient', 'Normal', 'Strict'])
              ChoiceChip(
                label: Text(mode),
                selected: d['policy'] == mode,
                onSelected: busy || d['policy'] == mode
                    ? null
                    : (_) => setPolicy(mode),
              ),
          ],
        ),
        if (d['policy'] != null) Text(d['policies'][d['policy']]),
        FilledButton(
          onPressed: busy || selected.isEmpty || d['policy'] == null
              ? null
              : batch,
          child: Text('Grade selected (${selected.length}/10)'),
        ),
        if (progress.isNotEmpty) Text(progress),
        TextField(
          decoration: const InputDecoration(
            labelText: 'Search name, roll or grading status',
          ),
          onChanged: (v) => setState(() => query = v),
        ),
        DropdownButton<String>(
          value: sort,
          items: [
            for (final s in ['Name', 'Roll', 'Score', 'Review first'])
              DropdownMenuItem(value: s, child: Text(s)),
          ],
          onChanged: (v) => setState(() => sort = v!),
        ),
        if (rows.isEmpty) const Text('No matching participants.'),
        for (final p in rows) participant(p, d['state'] == 'CLOSED'),
      ],
    );
  }

  int priority(Json p) => p['grading_status'] == 'INCOMPLETE'
      ? 0
      : p['grading_status'] == 'REVIEW'
      ? (p['flagged'] == true ? 1 : 2)
      : 3;

  Widget participant(Json p, bool closed) {
    final id = p['attempt_id'] as String?;
    final pending = p['grading_status'] == 'INCOMPLETE';
    final submitted = p['attempt_status'] == 'SUBMITTED';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (pending)
                  Checkbox(
                    value: selected.contains(id),
                    onChanged: busy
                        ? null
                        : (value) => setState(() {
                            if (value != true) {
                              selected.remove(id);
                            } else if (selected.length < 10) {
                              selected.add(id!);
                            }
                          }),
                  ),
                Expanded(
                  child: Text(
                    "${p['name']} · ${p['roll']}",
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            Text(
              "${p['attempt_status']} · ${p['grading_status']} · ${p['incidents']} incidents",
            ),
            if (submitted) ...[
              Text(
                "MCQ ${number(p['objective'])} · Written ${number(p['subjective'])}",
              ),
              Text(
                p['total'] == null
                    ? "${p['pending']} pending"
                    : "Total ${number(p['total'])} / ${p['maximum']} · ${number(p['percentage'])}%",
              ),
              if (p['flagged'] == true && priority(p) < 3)
                const Text('AI flagged for teacher review'),
              if (outcomes[id] != null)
                Text(outcomes[id]!)
              else if (pending && p['last_operation'] != null)
                Text("Last AI pass · ${p['last_operation']}"),
              Wrap(
                children: [
                  TextButton(
                    onPressed: busy
                        ? null
                        : () async {
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => ReviewPage(
                                  widget.api,
                                  widget.user,
                                  id!,
                                  p['name'],
                                ),
                              ),
                            );
                            outcomes.remove(id);
                            if (mounted) await load();
                          },
                    child: const Text('Review grades'),
                  ),
                  if (closed && p['grading_status'] == 'APPROVED')
                    TextButton(
                      onPressed: busy ? null : () => publish([id!]),
                      child: const Text('Publish result'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        student
            ? 'My result'
            : history
            ? 'Quiz rooms'
            : 'Grading & results',
      ),
      actions: [
        IconButton(
          onPressed: busy ? null : load,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (busy) const LinearProgressIndicator(),
          if (error != null)
            TextButton(onPressed: load, child: Text('$error · Retry')),
          if (data != null)
            Expanded(
              child: student
                  ? released(data!)
                  : history
                  ? ListView(
                      children: [
                        if (data!['rooms'].isEmpty)
                          const ListTile(
                            title: Text(
                              'Create a quiz room to start reviewing results.',
                            ),
                          ),
                        if (data!['rooms'].isNotEmpty)
                          const Padding(
                            padding: EdgeInsets.all(16),
                            child: Text(
                              'Select a room for grades. Use the group icon to return to the live roster.',
                            ),
                          ),
                        for (final r in data!['rooms'])
                          ListTile(
                            trailing: r['status'] == 'CLOSED'
                                ? null
                                : IconButton(
                                    tooltip: 'Open live room',
                                    onPressed: busy ? null : () => reopen(r),
                                    icon: const Icon(Icons.groups_outlined),
                                  ),
                            title: Text(r['title']),
                            subtitle: Text("${r['code']} · ${r['status']}"),
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => Reports(
                                  widget.api,
                                  widget.user,
                                  roomId: r['id'],
                                ),
                              ),
                            ),
                          ),
                      ],
                    )
                  : dashboard(data!),
            ),
        ],
      ),
    ),
  );
}

class ReviewPage extends StatefulWidget {
  const ReviewPage(this.api, this.user, this.id, this.name, {super.key});
  final ApiClient api;
  final Credential user;
  final String id, name;
  @override
  State<ReviewPage> createState() => _ReviewState();
}

class _ReviewState extends State<ReviewPage> {
  Json? data;
  final feedback = TextEditingController();
  bool busy = false;
  String get path => 'attempts/${widget.id}';
  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    feedback.dispose();
    super.dispose();
  }

  Future<void> load({bool retain = false}) async {
    setState(() => busy = true);
    try {
      final d = await widget.api.results(widget.user, path);
      if (!mounted) return;
      data = d;
      if (!retain) feedback.text = d['feedback'];
    } catch (e) {
      if (mounted) notifyUser(context, message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save(String suffix, Json values) async {
    setState(() => busy = true);
    try {
      await widget.api.results(
        widget.user,
        '$path/$suffix',
        patch: true,
        body: {'version': data!['version'], ...values},
      );
      if (mounted) await load(retain: suffix != 'review');
    } catch (e) {
      if (mounted) notifyUser(context, message(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit(Json q) async {
    final marks = TextEditingController(
      text: q['marks'] == null ? '' : number(q['marks']),
    );
    final note = TextEditingController(text: q['feedback']);
    final form = GlobalKey<FormState>();
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Manual grade'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(q['stem']),
                Text("Response · ${q['answer']}"),
                TextFormField(
                  controller: marks,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: "Marks out of ${q['maximum']}",
                  ),
                  validator: (v) =>
                      RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v ?? '') &&
                          double.parse(v!) <= q['maximum']
                      ? null
                      : 'Enter a valid mark up to two decimals',
                ),
                TextFormField(
                  controller: note,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Question feedback',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          if (q['method'] == 'AI')
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'reject'),
              child: const Text('Reject suggestion'),
            ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(ctx, 'save');
            },
            child: const Text('Save mark'),
          ),
        ],
      ),
    );
    final body = choice == 'reject'
        ? <String, dynamic>{'reject': true}
        : <String, dynamic>{'marks': marks.text, 'feedback': note.text};
    if (mounted && choice != null) {
      await save("grades/${q['question_id']}", body);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      marks.dispose();
      note.dispose();
    });
  }

  Widget question(Json q, bool locked) {
    final student = Text(
      "Student answer\n${q['answer'] == '' ? 'Blank' : q['answer']}",
    );
    final guide = Text(
      "Model answer\n${q['model_answer']}\n${[for (final c in q['rubric']) '${c["criterion"]} · ${c["points"]}'].join('\n')}",
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(q['stem'], style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (_, size) => size.maxWidth > 550
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: student),
                        const SizedBox(width: 16),
                        Expanded(child: guide),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [student, const SizedBox(height: 10), guide],
                    ),
            ),
            const Divider(),
            Text("${q['method']} · ${number(q['marks'])} / ${q['maximum']}"),
            if (q['needs_review'] == true) const Text('Flagged for review'),
            for (final c in q['criteria'] ?? [])
              Text(
                "Criterion ${c['id'] + 1} · ${c['hundredths'] / 100} · ${c['evidence']}",
              ),
            if (q['feedback'] != '') Text(q['feedback']),
            if (!locked && q['method'] != 'MCQ')
              TextButton(
                onPressed: busy ? null : () => edit(q),
                child: Text(
                  q['method'] == 'AI' ? 'Edit or reject' : 'Grade answer',
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final d = data;
    final locked = d?['approved_at'] != null;
    final items = (d?['items'] as List?) ?? [];
    final complete = items.isNotEmpty && items.every((q) => q['marks'] != null);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.name),
        actions: [
          IconButton(
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (busy) const LinearProgressIndicator(),
          if (d != null) ...[
            Text(
              locked
                  ? 'Approved'
                  : complete
                  ? 'Ready for review'
                  : 'Incomplete · Save each mark to continue',
            ),
            if (d['policy'] != null) Text("AI policy · ${d['policy']}"),
            for (final q in items) question(q, locked),
            TextField(
              controller: feedback,
              enabled: !busy && !locked,
              maxLines: 3,
              maxLength: 3000,
              decoration: const InputDecoration(labelText: 'Overall feedback'),
            ),
            if (complete)
              Text(
                'Total · ${number(items.fold<int>(0, (sum, g) => sum + ((g["marks"] is String ? num.parse(g["marks"]) : g["marks"]) * 100).round() as int) / 100)} / ${items.fold<int>(0, (sum, g) => sum + (g["maximum"] as int))}',
              ),
            if (!locked) ...[
              OutlinedButton(
                onPressed: busy || !complete
                    ? null
                    : () => save('review', {
                        'feedback': feedback.text,
                        'reviewed': true,
                      }),
                child: Text(
                  d['reviewed_at'] == null
                      ? 'Mark reviewed for batch approval'
                      : 'Reviewed for batch approval',
                ),
              ),
              OutlinedButton(
                onPressed: busy
                    ? null
                    : () => save('review', {'feedback': feedback.text}),
                child: const Text('Save feedback'),
              ),
              FilledButton(
                onPressed: busy || !complete
                    ? null
                    : () async {
                        if (await confirmAction(
                              context,
                              'Approve final grades?',
                              'Confirm you reviewed every score, flagged answer and feedback. Approval locks these marks. Publication is separate.',
                              'Approve',
                            ) &&
                            mounted) {
                          await save('review', {
                            'feedback': feedback.text,
                            'approve': true,
                          });
                        }
                      },
                child: const Text('Approve reviewed grades'),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
