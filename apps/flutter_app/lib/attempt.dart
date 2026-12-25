import 'results.dart';

import 'dart:async';
import 'dart:math';

import 'integrity.dart';

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';

class AttemptPage extends StatefulWidget {
  const AttemptPage(this.api, this.user, {super.key});
  final ApiClient api;
  final ParticipantCredential user;
  @override
  State<AttemptPage> createState() => _AttemptState();
}

class _Draft {
  _Draft(this.question, Json saved)
    : revision = saved['revision'] ?? 0,
      option = saved['option_id'],
      review = saved['review'] ?? false,
      input = TextEditingController(text: saved['answer_text']);
  final Json question;
  final TextEditingController input;
  String? option;
  int revision;
  bool review;
  int edits = 0, synced = 0;
  bool failed = false, conflict = false;
  Timer? debounce;
  Future<void>? sending;
  bool get dirty => edits != synced;
  bool get answered => option != null || input.text.trim().isNotEmpty;
  Json get body => {
    'revision': revision,
    'review': review,
    'option_id': option,
    'answer_text': question['kind'] == 'MCQ' ? null : input.text,
  };
}

class _AttemptState extends State<AttemptPage> with WidgetsBindingObserver {
  IncidentQueue? incidents;
  bool away = false, reporting = false;
  int count = 0;
  String mode = 'Standard';

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (receipt != null || drafts.isEmpty) return;
    // Inactive alone includes brief system UI overlays. Count a hidden/paused
    // sequence exactly once, rearming only after a full resume.
    if (state == AppLifecycleState.resumed) {
      final returned = away;
      away = false;
      if (returned) {
        report();
        refresh();
      }
    } else if (!away &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused)) {
      away = true;
      incidents?.add().then((_) {
        if (mounted) report();
      });
    }
  }

  Future<void> report() async {
    final queue = incidents;
    if (reporting ||
        queue == null ||
        queue.pending.isEmpty ||
        receipt != null) {
      return;
    }
    reporting = true;
    try {
      while (queue.pending.isNotEmpty && mounted && receipt == null) {
        final id = queue.pending.first;
        final result = await widget.api.attempt(
          widget.user,
          signal: queue.payload(id),
        );
        await queue.remove(id);
        if (mounted) setState(() => accept(result));
      }
    } catch (_) {
      if (mounted) setState(() => disconnected = true);
    } finally {
      reporting = false;
    }
  }

  final drafts = <_Draft>[];
  final clock = Stopwatch()..start();
  Duration ends = Duration.zero;
  int index = 0, ticks = 0;
  Timer? timer;
  Json? receipt;
  bool loading = false,
      disconnected = false,
      submitting = false,
      checking = false;
  String? issue;
  int get remaining =>
      ((ends - clock.elapsed).inMilliseconds / 1000).ceil().clamp(0, 86400);
  bool get locked => submitting || remaining == 0 || receipt != null;
  int get unanswered => drafts.where((d) => !d.answered).length;
  int get pending => drafts.where((d) => d.dirty).length;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    protectScreen(true);
    refresh();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (receipt != null || drafts.isEmpty || away) return;
      setState(() => ticks++);
      if (ticks % 10 == 0 || remaining == 0 && !disconnected) refresh();
      if (ticks % 5 == 0) report();
      if (ticks % 5 == 0 && !locked) {
        for (final d in drafts.where((d) => d.failed && !d.conflict)) {
          flush(d);
        }
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    protectScreen(false);
    timer?.cancel();
    for (final d in drafts) {
      d.debounce?.cancel();
      d.input.dispose();
    }
    super.dispose();
  }

  void accept(Json data) {
    mode = data['integrity_mode'] ?? mode;
    final previous = count;
    count = max(count, (data['incident_count'] as int?) ?? 0);
    if (count > previous &&
        mode == 'Standard' &&
        data['status'] == 'IN_PROGRESS') {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Background event $count of 3. The third submits your quiz.',
          ),
        ),
      );
    }
    if (incidents == null && data['attempt_id'] != null) {
      final queue = incidents = IncidentQueue(data['attempt_id']);
      queue.restore().then((_) {
        if (!mounted) return;
        if (receipt == null) {
          report();
        } else {
          for (final id in queue.pending.toList()) {
            queue.remove(id);
          }
        }
      });
    }
    if (data['status'] == 'SUBMITTED') {
      receipt = data;
      protectScreen(false);
      for (final id in incidents?.pending.toList() ?? <String>[]) {
        incidents!.remove(id);
      }
      timer?.cancel();
      return;
    }
    if (receipt != null) return;
    ends =
        clock.elapsed +
        DateTime.parse(data['deadline_at'])
            .difference(DateTime.parse(data['server_time']));
    if (drafts.isEmpty) {
      final saved = {for (final a in data['answers']) a['question_id']: a};
      for (final q in data['questions']) {
        drafts.add(_Draft(q, saved[q['id']] ?? <String, dynamic>{}));
      }
    }
  }

  Future<void> refresh() async {
    if (checking || receipt != null || submitting) return;
    checking = true;
    setState(() => loading = true);
    try {
      final data = await widget.api.attempt(
        widget.user,
        start: drafts.isEmpty,
        heartbeat: drafts.isNotEmpty,
      );
      if (!mounted) return;
      accept(data);
      disconnected = false;
      issue = null;
    } catch (e) {
      disconnected = true;
      issue = e is QuizIssue
          ? 'No attempt available for this session.'
          : 'Unable to connect. Try again.';
    } finally {
      checking = false;
      if (mounted) setState(() => loading = false);
    }
  }

  void change(_Draft d, {bool typing = false}) {
    setState(() => d.edits++);
    d.debounce?.cancel();
    if (typing) {
      d.debounce = Timer(const Duration(milliseconds: 550), () => flush(d));
    } else {
      flush(d);
    }
  }

  Future<void> flush(_Draft d) async {
    d.debounce?.cancel();
    if (d.sending != null) return d.sending!;
    if (!d.dirty || remaining == 0 || receipt != null || d.conflict) return;
    d.sending = send(d);
    await d.sending;
    d.sending = null;
    if (mounted) setState(() {});
  }

  Future<void> send(_Draft d) async {
    while (mounted && d.dirty && remaining > 0 && receipt == null) {
      final version = d.edits;
      final body = d.body;
      d.failed = false;
      try {
        final result = await widget.api.attempt(
          widget.user,
          question: d.question['id'],
          answer: body,
        );
        d.revision = result['revision'];
        d.synced = version;
      } catch (e) {
        d.failed = true;
        if (e is QuizIssue && e.message == 'stale_revision') {
          // A lost acknowledgement may mean the previous write succeeded.
          try {
            final data = await widget.api.attempt(widget.user);
            if (!mounted) return;
            accept(data);
            if (receipt != null) return;
            final saved = (data['answers'] as List).firstWhere(
              (a) => a['question_id'] == d.question['id'],
            );
            d.revision = saved['revision'];
            if ([
              'answer_text',
              'option_id',
              'review',
            ].every((k) => saved[k] == body[k])) {
              d.synced = version;
              d.failed = false;
              continue;
            }
            d.conflict = true;
          } catch (_) {
            return;
          }
        } else if (e is QuizIssue && e.message == 'attempt_closed' && mounted) {
          refresh();
        }
        return;
      }
    }
  }

  Future<bool> confirm(String title, String message, String action) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> submit() async {
    setState(() => submitting = true);
    try {
      await report();
      await Future.wait(drafts.map(flush));
      if (!mounted || receipt != null || remaining == 0) return;
      if (!await confirm(
        'Submit quiz?',
        '$unanswered unanswered. ${pending > 0 ? '$pending changes are not synced. Only server-saved answers will count.' : 'You cannot edit after submitting.'}',
        pending > 0 ? 'Submit saved answers' : 'Submit now',
      )) {
        return;
      }
      if (!mounted) return;
      final result = await widget.api.attempt(widget.user, submit: true);
      if (mounted) accept(result);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Submission unconfirmed. Check your connection and retry.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => submitting = false);
    }
  }

  void go(int i) {
    flush(drafts[index]);
    FocusScope.of(context).unfocus();
    setState(() => index = i);
  }

  @override
  Widget build(BuildContext context) {
    if (receipt != null) {
      final r = receipt!;
      return Scaffold(
        appBar: AppBar(title: const Text('Submission receipt')),
        body: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Icon(Icons.check_circle_outline, size: 64),
            Text(
              'Quiz submitted',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            Text(r['submit_reason'].toString().replaceAll('_', ' ')),
            Text(DateTime.parse(r['submitted_at']).toLocal().toString()),
            FilledButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => Reports(widget.api, widget.user),
                ),
              ),
              child: const Text('My result'),
            ),
            SelectableText("Receipt · ${r['attempt_id']}"),
            if (pending > 0)
              const Text(
                'Some changes were not confirmed. Only saved answers count.',
              ),
          ],
        ),
      );
    }
    if (drafts.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('Quiz')),
        body: Center(
          child: loading
              ? const CircularProgressIndicator()
              : TextButton(onPressed: refresh, child: Text(issue ?? 'Retry')),
        ),
      );
    }
    final d = drafts[index], q = d.question;
    final n = drafts.length;
    final time =
        '${remaining ~/ 60}:${(remaining % 60).toString().padLeft(2, "0")}';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && !submitting) {
          if (disconnected || remaining == 0) {
            if (await confirm(
                  'Leave while disconnected?',
                  'Unsynced changes will be lost. The timer and connection policy continue.',
                  'Leave',
                ) &&
                context.mounted) {
              Navigator.pop(context);
            }
            return;
          }
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Submit the quiz to leave this screen.'),
            ),
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('Question ${index + 1} of $n'),
          actions: [
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text(time, style: Theme.of(context).textTheme.titleLarge),
            ),
          ],
        ),
        body: SafeArea(
          child: CallbackShortcuts(
            bindings: {
              for (final key in [
                LogicalKeyboardKey.keyC,
                LogicalKeyboardKey.keyV,
                LogicalKeyboardKey.keyX,
              ])
                SingleActivator(key, control: true): () {},
              for (final key in [
                LogicalKeyboardKey.keyC,
                LogicalKeyboardKey.keyV,
                LogicalKeyboardKey.keyX,
              ])
                SingleActivator(key, meta: true): () {},
              const SingleActivator(LogicalKeyboardKey.insert, shift: true):
                  () {},
            },
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                LinearProgressIndicator(value: (n - unanswered) / n),
                if (count > 0)
                  Text(
                    mode == 'Relaxed'
                        ? 'Background events recorded · $count'
                        : 'Warning $count of 2 · The third background event submits your quiz.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                if (incidents?.pending.isNotEmpty ?? false)
                  const Text('Background event pending sync'),
                const SizedBox(height: 10),
                Text(
                  '$unanswered unanswered · ${drafts.where((x) => x.review).length} for review',
                ),
                if (disconnected || remaining == 0)
                  TextButton(
                    onPressed: refresh,
                    child: Text(
                      remaining == 0
                          ? 'Time up · Checking submission…'
                          : 'Offline · Retry connection',
                    ),
                  ),
                if (pending > 0)
                  Text(
                    drafts.any((x) => x.failed)
                        ? 'Not synced · $pending pending'
                        : 'Saving…',
                  )
                else if (drafts.any((x) => x.revision > 0))
                  const Text('Saved'),
                const SizedBox(height: 20),
                Text(
                  "${q['marks']} ${q['marks'] == 1 ? 'mark' : 'marks'}",
                  style: Theme.of(context).textTheme.labelLarge,
                ),
                Text(q['stem'], style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                if (q['kind'] == 'MCQ')
                  for (final o in q['options'])
                    Card(
                      child: ListTile(
                        enabled: !locked,
                        selected: d.option == o['id'],
                        leading: Icon(
                          d.option == o['id']
                              ? Icons.radio_button_checked
                              : Icons.radio_button_off,
                        ),
                        title: Text(o['label']),
                        onTap: () {
                          d.option = d.option == o['id'] ? null : o['id'];
                          change(d);
                        },
                      ),
                    )
                else
                  TextField(
                    key: ValueKey(q['id']),
                    controller: d.input,
                    enableInteractiveSelection: false,
                    enableSuggestions: false,
                    autocorrect: false,
                    contextMenuBuilder: (_, _) => const SizedBox.shrink(),
                    enabled: !locked,
                    minLines: 4,
                    maxLines: 8,
                    maxLength: 5000,
                    decoration: const InputDecoration(
                      labelText: 'Your answer',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => change(d, typing: true),
                  ),
                CheckboxListTile(
                  value: d.review,
                  title: const Text('Mark for review'),
                  onChanged: locked
                      ? null
                      : (v) {
                          d.review = v!;
                          change(d);
                        },
                ),
                if (d.conflict)
                  TextButton(
                    onPressed: locked
                        ? null
                        : () {
                            d.conflict = false;
                            flush(d);
                          },
                    child: const Text(
                      'Newer answer on server · Replace with mine',
                    ),
                  ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    OutlinedButton(
                      onPressed: index == 0 || submitting
                          ? null
                          : () => go(index - 1),
                      child: const Text('Previous'),
                    ),
                    FilledButton(
                      onPressed: index + 1 == n || submitting
                          ? null
                          : () => go(index + 1),
                      child: const Text('Next'),
                    ),
                  ],
                ),
                const Divider(height: 32),
                const Text('Jump to question · ✓ answered · ⚑ review'),
                Wrap(
                  spacing: 6,
                  children: [
                    for (int i = 0; i < n; i++)
                      ChoiceChip(
                        selected: index == i,
                        onSelected: submitting ? null : (_) => go(i),
                        label: Text(
                          '${i + 1}${drafts[i].answered ? " ✓" : ""}${drafts[i].review ? " ⚑" : ""}${drafts[i].failed ? " !" : ""}',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: locked ? null : submit,
                  child: const Text('Submit quiz'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
