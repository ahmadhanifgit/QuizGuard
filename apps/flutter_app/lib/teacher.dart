import 'results.dart';
import 'library.dart';
import 'lecture.dart';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/sessions.dart';

class TeacherPage extends StatefulWidget {
  const TeacherPage(this.sessions, {super.key});
  final TeacherSessions sessions;

  @override
  State<TeacherPage> createState() => _TeacherPageState();
}

class _TeacherPageState extends State<TeacherPage> {
  late Future<Workspace> workspace = widget.sessions.open();

  Future<void> confirmReset() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Forget this workspace?'),
        content: const Text(
          'This removes access on this device. Server data stays intact. There is no account recovery.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Forget workspace'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      workspace = widget.sessions.reset().then((_) => widget.sessions.open());
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Teacher Mode')),
    body: FutureBuilder<Workspace>(
      future: workspace,
      builder: (context, snapshot) {
        final failure = snapshot.error is ApiFailure
            ? snapshot.error as ApiFailure
            : ApiFailure.storage;
        final busy = snapshot.connectionState != ConnectionState.done;
        return PopScope(
          canPop: !busy,
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 430),
                child: Column(
                  children: [
                    Icon(
                      Icons.shield_outlined,
                      size: 52,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Teacher workspace',
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                    const SizedBox(height: 16),
                    if (busy)
                      const CircularProgressIndicator()
                    else ...[
                      if (snapshot.hasError) ...[
                        Text(failure.message),
                        if (failure.retryable)
                          FilledButton(
                            onPressed: () {
                              setState(() {
                                workspace = widget.sessions.open();
                              });
                            },
                            child: const Text('Retry'),
                          ),
                      ] else ...[
                        Text(
                          'Workspace ID: ${snapshot.data!.id}',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          icon: const Icon(Icons.library_books_outlined),
                          label: const Text('Material library'),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => LibraryPage(
                                widget.sessions,
                                snapshot.data!.id,
                              ),
                            ),
                          ),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.assessment_outlined),
                          label: const Text('Grading & results'),
                          onPressed: () => openRooms(
                            context,
                            widget.sessions,
                            snapshot.data!.id,
                          ),
                        ),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.upload_file),
                          label: const Text('Add lecture'),
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => LecturePage(
                                widget.sessions,
                                snapshot.data!.id,
                              ),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      const Text(
                        'Keep your saved access on this device. Clearing app data can permanently lock you out.',
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: confirmReset,
                        child: const Text('Reset and start a new workspace'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}
