import 'package:material_ui/material_ui.dart';

import 'core/health.dart';
import 'core/api.dart';
import 'core/sessions.dart';
import 'teacher.dart';

void main() => runApp(const QuizGuard());

class QuizGuard extends StatelessWidget {
  final TeacherSessions? sessions;
  const QuizGuard({super.key, this.probe = checkHealth, this.sessions});
  final Future<bool> Function() probe;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'QuizGuard AI',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xff304bc4)),
      appBarTheme: const AppBarTheme(centerTitle: true),
      filledButtonTheme: const FilledButtonThemeData(
        style: ButtonStyle(minimumSize: WidgetStatePropertyAll(Size(120, 48))),
      ),
    ),
    home: Home(probe: probe),
    routes: {
      '/teacher': (_) => TeacherPage(sessions ?? TeacherSessions()),
      '/student': (_) => const ModePage('Student Mode', 'Join a quiz'),
    },
  );
}

class ModePage extends StatelessWidget {
  const ModePage(this.title, this.feature, {super.key});
  final String title;
  final String feature;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Center(child: Text('$feature is coming soon.')),
  );
}

class Home extends StatefulWidget {
  const Home({super.key, required this.probe});
  final Future<bool> Function() probe;

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  late Future<bool> health = widget.probe();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.shield_outlined,
                    size: 64,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'QuizGuard AI',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Choose your mode to get started.',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 36),
                  FilledButton.icon(
                    onPressed: () => Navigator.pushNamed(context, '/teacher'),
                    icon: const Icon(Icons.co_present_outlined),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Teacher Mode'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.tonalIcon(
                    onPressed: () => Navigator.pushNamed(context, '/student'),
                    icon: const Icon(Icons.school_outlined),
                    label: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text('Student Mode'),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FutureBuilder<bool>(
                    future: health,
                    builder: (context, snapshot) {
                      final busy =
                          snapshot.connectionState != ConnectionState.done;
                      final online = snapshot.data == true;
                      final error = snapshot.error;
                      final message = error is ApiFailure
                          ? error.message
                          : "Server unavailable.";
                      final retryable = error is! ApiFailure || error.retryable;
                      return Center(
                        child: TextButton.icon(
                          onPressed: busy || !retryable
                              ? null
                              : () => setState(() {
                                  health = widget.probe();
                                }),
                          icon: Icon(
                            online && !busy
                                ? Icons.check_circle_outline
                                : Icons.refresh,
                          ),
                          label: Text(
                            busy
                                ? 'Checking server...'
                                : online
                                ? 'Server connected'
                                : retryable
                                ? "$message Retry"
                                : message,
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
