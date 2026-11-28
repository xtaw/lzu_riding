import 'package:flutter/material.dart';

import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'services/token_storage.dart';

void main() {
  runApp(const XiaoanLoginApp());
}

class XiaoanLoginApp extends StatelessWidget {
  const XiaoanLoginApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '兰大骑行助手',
      theme: ThemeData(
        colorSchemeSeed: Colors.teal,
        useMaterial3: true,
      ),
      home: const _StartupGate(),
    );
  }
}

class _StartupGate extends StatefulWidget {
  const _StartupGate();

  @override
  State<_StartupGate> createState() => _StartupGateState();
}

class _StartupGateState extends State<_StartupGate> {
  final _storage = TokenStorage();
  bool _loading = true;
  bool _hasToken = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final token = await _storage.getAccessToken();
    setState(() {
      _hasToken = token != null && token.isNotEmpty;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return _hasToken ? const HomeScreen() : const LoginScreen();
  }
}
