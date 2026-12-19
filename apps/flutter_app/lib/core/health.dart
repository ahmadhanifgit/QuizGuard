import 'api.dart';

Future<bool> checkHealth() async =>
    ApiClient(timeout: const Duration(seconds: 4)).health();
