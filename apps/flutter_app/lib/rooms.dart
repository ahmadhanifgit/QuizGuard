import 'results.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'attempt.dart';
import 'core/sessions.dart';

class JoinPage extends StatefulWidget {
  const JoinPage(
    this.api, {
    super.key,
    this.token,
    this.profile,
    this.onLogout,
  });
  final String? token;
  final Json? profile;
  final Future<void> Function()? onLogout;
  final ApiClient api;
  @override
  State<JoinPage> createState() => _JoinState();
}

class _JoinState extends State<JoinPage> {
  final form = GlobalKey<FormState>();
  String code = '', name = '', roll = '';
  String? issue;
  bool busy = false;
  Json? joined;

  String get sessionKey {
    final account = widget.profile?['id'] ?? [name, roll];
    return 'participant_${base64Url.encode(utf8.encode(jsonEncode([widget.api.origin.origin, account, code])))}';
  }

  Future<void> resume() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final secret = await TeacherSessions.storage.read(key: sessionKey);
      if (secret == null) throw ApiFailure.missing;
      final user = ParticipantCredential(widget.api.origin, secret);
      final room = await widget.api.lobby('', user, RoomAction.refresh);
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => RoomPage(room, widget.api, user)),
      );
    } catch (_) {
      issue = 'Cannot resume. Check the details, connection and device used to join.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> join() async {
    if (busy || !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      issue = null;
    });
    try {
      final room = joined ??= await (widget.token == null
          ? widget.api.joinRoom(code, name, roll)
          : widget.api.joinStudent(code, widget.token!));
      await TeacherSessions.storage.write(
        key: sessionKey,
        value: room['participant_token'],
      );
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => RoomPage(
            room,
            widget.api,
            ParticipantCredential(widget.api.origin, room['participant_token']),
          ),
        ),
      );
    } on ApiFailure catch (e) {
      issue = e.message;
    } on QuizIssue catch (e) {
      issue = e.message;
    } catch (_) {
      issue = joined == null
          ? 'Invalid room response.'
          : 'Joined, but secure storage failed. Retry saving on this screen.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String label, int length, ValueChanged<String> save) =>
      TextFormField(
        enabled: !busy && joined == null,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
        ),
        maxLength: length,
        onChanged: (s) => save(s.trim()),
        validator: (s) {
          if (s == null || s.trim().isEmpty) return 'Enter $label';
          if (length == 8 && !RegExp(r'^[a-zA-Z2-9]{8}$').hasMatch(s.trim())) {
            return 'Enter the eight-character code';
          }
          return null;
        },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Join a quiz'),
      actions: [
        if (widget.onLogout != null)
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    await widget.onLogout!();
                    if (context.mounted) Navigator.pop(context);
                  },
            child: const Text('Sign out'),
          ),
      ],
    ),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          field('Room code', 8, (s) => code = s.toUpperCase()),
          if (widget.profile != null)
            ListTile(
              title: Text(widget.profile!['name']),
              subtitle: Text(widget.profile!['roll']),
            )
          else ...[
            field('Full name', 100, (s) => name = s),
            field('Roll or registration number', 50, (s) => roll = s),
          ],
          TextButton(
            onPressed: busy ? null : resume,
            child: const Text('Resume on this device'),
          ),
          if (issue != null)
            Text(
              issue!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          FilledButton(
            onPressed: busy ? null : join,
            child: Text(
              busy
                  ? 'Please wait…'
                  : joined == null
                  ? 'Join room'
                  : 'Retry saving',
            ),
          ),
        ],
      ),
    ),
  );
}

class RoomPage extends StatefulWidget {
  const RoomPage(this.room, this.api, this.credential, {super.key});
  final Json room;
  final ApiClient api;
  final Credential credential;
  @override
  State<RoomPage> createState() => _RoomState();
}

class _RoomState extends State<RoomPage> {
  Widget policy(bool teacher) {
    final mode = room['integrity_mode'] ?? 'Standard';
    final grace = room['grace_seconds'];
    final rule = switch (mode) {
      'Strict' => 'The first background event submits your saved answers.',
      'Relaxed' => 'Background events are recorded only.',
      _ =>
        'Two warnings. The third background event submits your saved answers.',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$mode policy', style: Theme.of(context).textTheme.titleMedium),
        Text(rule),
        Text(
          grace == null
              ? 'You can reconnect until the deadline.'
              : 'After $grace seconds without contact the server submits saved answers, even during network outages.',
        ),
        if (!teacher)
          const Text(
            'During the quiz the teacher sees connection status and when the app goes into the background, including screen locks. No camera, microphone or other app contents are collected. Clipboard actions are limited and Android screen capture is restricted where supported.',
          ),
      ],
    );
  }

  void review(Json student) {
    final events = student['incidents'] as List? ?? [];
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(student['name']),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'These signals do not prove cheating. Connection loss may reflect a network outage or crash.',
              ),
              if (student['last_seen_at'] != null)
                Text("Last contact · ${localTime(student['last_seen_at'])}"),
              if (student['submit_reason'] != null)
                Text(
                  "Submission · ${student['submit_reason']} · ${localTime(student['submitted_at'])}",
                ),
              if (events.isEmpty) const Text('No background events'),
              for (final e in events)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text("Background · ${e['decision']}"),
                  subtitle: Text(localTime(e['recorded_at'])),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget attemptButton(String label) => FilledButton(
    onPressed: () => Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AttemptPage(widget.api, widget.credential as ParticipantCredential),
      ),
    ),
    child: Text(label),
  );
  late Json room = widget.room;
  Timer? timer;
  bool sending = false;
  String? issue;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> refresh([RoomAction action = RoomAction.refresh]) async {
    if (sending || room['state'] == 'CLOSED') return;
    timer?.cancel();
    sending = true;
    setState(() {});
    bool retry = true;
    try {
      room = await widget.api.lobby(room['room_id'], widget.credential, action);
      issue = null;
    } on ApiFailure catch (e) {
      retry = e != ApiFailure.denied;
      issue = retry ? 'Connection interrupted. Retrying…' : 'Room access ended. Return to Student Mode if you need to join again.';
    } on QuizIssue catch (e) {
      issue = e.message;
    } finally {
      sending = false;
      if (mounted) {
        setState(() {});
        if (retry && room['state'] != 'CLOSED') {
          timer = Timer(const Duration(seconds: 3), refresh);
        }
      }
    }
  }

  Future<void> resolveConflict(Json p) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Release this registration number?'),
        content: Text(
          "Verify the student's identity first. Removing ${p['name']} frees ${p['roll']} for another student to join.",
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
    if (!mounted || confirmed != true || sending) return;
    timer?.cancel();
    setState(() => sending = true);
    try {
      room = await widget.api.removeParticipant(
        room['room_id'],
        p['participant_id'],
        widget.credential as TeacherCredential,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Could not remove participant. Check the roster.'),
          ),
        );
      }
    } finally {
      sending = false;
      if (mounted) await refresh();
    }
  }

  Future<void> endRoom() async {
    timer?.cancel();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('End quiz for everyone?'),
        content: const Text('This room cannot be restarted.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('End for everyone'),
          ),
        ],
      ),
    );
    if (mounted) {
      await refresh(confirmed == true ? RoomAction.end : RoomAction.refresh);
    }
  }

  String localTime(String stamp) =>
      DateTime.parse(stamp).toLocal().toString().split('.').first;

  @override
  Widget build(BuildContext context) {
    final code = room['code'] as String?;
    final teacher = widget.credential is TeacherCredential;
    final waiting = room['state'] == 'WAITING';
    final active = room['state'] == 'ACTIVE';
    final roster = room['roster'] as List? ?? [];
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          teacher
              ? 'Quiz room'
              : active
              ? 'Assessment'
              : 'Joined room',
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Text(room['title'], style: text.headlineMedium),
          Text(
            "${room['minutes']} minutes · ${room['participant_limit']} seats",
            style: text.titleMedium,
          ),
          if (teacher)
            Text(
              [
                room['allow_late_join'] == true
                    ? 'Late joining enabled'
                    : 'Entry closes at start',
                if (room['shuffle_questions'] == true) 'Questions shuffled',
                if (room['shuffle_options'] == true) 'Options shuffled',
              ].join(' · '),
            ),
          if (active && !teacher && room['allow_late_join'] == true)
            const Text(
              'Everyone shares the same deadline. Joining late gives you less time.',
            ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Chip(label: Text(room['state'])),
                  if (waiting || active) policy(teacher),
                  if (active && teacher)
                    Text(
                      "${roster.where((p) => p['attempt_status'] == 'IN_PROGRESS').length} in progress · ${roster.where((p) => p['status'] == 'SUBMITTED').length} submitted · ${roster.where((p) => p['status'] == 'DISCONNECTED').length} disconnected",
                    ),
                  if (issue != null)
                    Text(
                      issue!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if ((waiting ||
                          (active && room['allow_late_join'] == true)) &&
                      teacher &&
                      code != null) ...[
                    const Text('Share this code with students'),
                    SelectableText(code, style: text.headlineLarge),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.copy),
                      label: const Text('Copy code'),
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: code));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Room code copied')),
                          );
                        }
                      },
                    ),
                  ] else if (waiting)
                    const Text(
                      'You joined successfully. Waiting for the teacher.',
                    ),
                  if (room['start_at'] != null)
                    Text("Started ${localTime(room['start_at'])}"),
                  if (active)
                    Text("Deadline ${localTime(room['deadline_at'])}"),
                  if (active && !teacher && issue == null) ...[
                    Text(
                      "Assessment instructions · ${room['marks']} marks",
                      style: text.titleMedium,
                    ),
                    Text(room['instructions'] ?? ''),
                    attemptButton('Start or resume quiz'),
                  ],
                  if (!active && !waiting) const Text('Room closed'),
                  if (!teacher && !active && !waiting)
                    attemptButton('View submission'),
                  if (teacher && (waiting || active))
                    FilledButton(
                      onPressed: sending || issue != null
                          ? null
                          : waiting
                          ? () => refresh(RoomAction.start)
                          : endRoom,
                      child: Text(waiting ? 'Start quiz' : 'End quiz'),
                    ),
                ],
              ),
            ),
          ),
          if (teacher || (!active && !waiting))
            OutlinedButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => Reports(
                    widget.api,
                    widget.credential,
                    roomId: teacher ? room['room_id'] : null,
                  ),
                ),
              ),
              child: Text(teacher ? 'Grading & results' : 'My result'),
            ),
          if (teacher) ...[
            Text(
              "Participants (${roster.length}/${room['participant_limit']})",
              style: text.titleLarge,
            ),
            if (roster.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Text('No participants have joined.'),
              ),
            for (final p in roster)
              Card(
                child: ListTile(
                  onTap: () => review(p),
                  title: Text(p['name']),
                  subtitle: Text(
                    [
                      "Roll ${p['roll']} · ${p['incidents']?.length ?? 0} events",
                      if (p['status'] == 'DISCONNECTED') 'Disconnected',
                      if (p['submit_reason'] != null)
                        "Submitted · ${p['submit_reason']}"
                      else if (p['attempt_status'] == 'IN_PROGRESS')
                        'Answering'
                      else if (waiting)
                        'Joined'
                      else
                        'Not started',
                      if (p['last_seen_at'] != null)
                        "Last seen ${localTime(p['last_seen_at'])}",
                    ].join('\n'),
                  ),
                  trailing: waiting
                      ? IconButton(
                          tooltip: 'Remove before start',
                          onPressed: sending ? null : () => resolveConflict(p),
                          icon: const Icon(Icons.person_remove_outlined),
                        )
                      : const Icon(Icons.chevron_right),
                ),
              ),
          ],
          if (room['server_time'] != null)
            Text("Server update ${localTime(room['server_time'])}"),
        ],
      ),
    );
  }
}
