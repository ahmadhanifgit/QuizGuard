import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/sessions.dart';
import 'rooms.dart';

const project = String.fromEnvironment('SUPABASE_URL');
const publishable = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');
const cloudStudent = project != '' || publishable != '';

class StudentAccess extends StatefulWidget {
  const StudentAccess(this.api, {super.key});
  final ApiClient api;
  @override
  State<StudentAccess> createState() => _StudentAccessState();
}

class _StudentAccessState extends State<StudentAccess> {
  final form = GlobalKey<FormState>();
  final fields = List.generate(5, (_) => TextEditingController());
  bool signup = false, busy = true;
  String? message;
  String get key => 'student_refresh_${Uri.parse(project).host}';
  final storage = TeacherSessions.storage;

  @override
  void initState() {
    super.initState();
    authenticate(restore: true);
  }

  @override
  void dispose() {
    for (final item in fields) {
      item.dispose();
    }
    super.dispose();
  }

  Future<Json> request(Uri url, {Json? body, String? token}) async {
    final client = HttpClient();
    try {
      final req = await client.openUrl(body == null ? 'GET' : 'POST', url);
      req.followRedirects = false;
      if (token == null) {
        req.headers.set('apikey', publishable);
        req.headers.contentType = ContentType.json;
        req.add(utf8.encode(jsonEncode(body)));
      } else {
        req.headers.set('Authorization', 'Bearer $token');
      }
      final res = await req.close();
      final data = jsonDecode(await res.transform(utf8.decoder).join()) as Json;
      if (res.statusCode >= 400) {
        if (res.statusCode == 429) throw 'Too many requests. Try again later.';
        if (token != null) throw 'Could not load your student profile. Check your email confirmation and the backend.';
        throw signup
            ? 'Signup failed. Check your details or try signing in.'
            : 'Check your email and password, or confirm your email first.';
      }
      return data;
    } finally {
      client.close(force: true);
    }
  }

  Future<void> authenticate({bool restore = false}) async {
    if (!restore && (busy || !form.currentState!.validate())) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      final origin = widget.api.origin;
      if (!RegExp(r'^https://[a-z0-9]+\.supabase\.co/?$').hasMatch(project) ||
          !publishable.startsWith('sb_publishable_') ||
          (origin.scheme != 'https' &&
              !['127.0.0.1', 'localhost', '10.0.2.2'].contains(origin.host))) {
        throw 'Check Supabase settings and use USB or HTTPS.';
      }
      final refresh = restore ? await storage.read(key: key) : null;
      if (restore && refresh == null) return;
      final action = restore
          ? 'token?grant_type=refresh_token'
          : signup
          ? 'signup'
          : 'token?grant_type=password';
      final data = await request(
        Uri.parse(project).resolve('/auth/v1/$action'),
        body: restore
            ? {'refresh_token': refresh}
            : {
                'email': fields[2].text.trim(),
                'password': fields[3].text,
                if (signup)
                  'data': {
                    'full_name': fields[0].text.trim(),
                    'registration_number': fields[1].text.trim(),
                  },
              },
      ).timeout(const Duration(seconds: 18));
      if (signup && data['access_token'] == null) {
        signup = false;
        fields[3].clear();
        fields[4].clear();
        message = 'Check your email for a confirmation link, then sign in.';
        return;
      }
      final token = data['access_token'] as String;
      await storage.write(key: key, value: data['refresh_token'] as String);
      final profile = await request(
        origin.resolve('/api/v1/rooms/student-profile'),
        token: token,
      ).timeout(const Duration(seconds: 15));
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => JoinPage(
            widget.api,
            token: token,
            profile: profile,
            onLogout: () async {
              await storage.delete(key: key);
            },
          ),
        ),
      );
    } on String catch (e) {
      message = restore ? 'Session unavailable. Sign in again.' : e;
    } catch (_) {
      message = 'Check your connection and try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(int i, String label, int max) => TextFormField(
    key: ValueKey(i),
    controller: fields[i],
    enabled: !busy,
    obscureText: i >= 3,
    maxLength: max,
    keyboardType: i == 2 ? TextInputType.emailAddress : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      counterText: '',
    ),
    validator: (v) {
      if (v == null || v.trim().isEmpty) return 'Enter $label';
      if (i == 2 && !v.contains('@')) return 'Enter a valid email';
      if (signup && i == 3 && v.length < 8) return 'Use at least 8 characters';
      if (i == 4 && v != fields[3].text) return 'Passwords do not match';
      return null;
    },
  );
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(signup ? 'Student signup' : 'Student sign in')),
    body: Form(
      key: form,
      child: ListView(
        padding: const EdgeInsets.all(24),
        children:
            [
                  if (signup) ...[
                    field(0, 'Full name', 100),
                    field(1, 'Registration number', 50),
                  ],
                  field(2, 'Email', 254),
                  field(3, 'Password', 256),
                  if (signup) field(4, 'Confirm password', 256),
                  if (message != null) Text(message!),
                  if (busy) const LinearProgressIndicator(),
                  FilledButton(
                    onPressed: busy ? null : () => authenticate(),
                    child: Text(signup ? 'Create account' : 'Sign in'),
                  ),
                  TextButton(
                    onPressed: busy
                        ? null
                        : () {
                            form.currentState!.reset();
                            setState(() {
                              signup = !signup;
                              message = null;
                            });
                          },
                    child: Text(
                      signup
                          ? 'Already registered? Sign in'
                          : 'Create student account',
                    ),
                  ),
                ]
                .map(
                  (w) => Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: w,
                  ),
                )
                .toList(),
      ),
    ),
  );
}
