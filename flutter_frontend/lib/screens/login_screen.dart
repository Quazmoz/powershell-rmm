import 'package:flutter/material.dart';
import '../services/server_management_service.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.onConnected});
  final ValueChanged<ServerManagementService> onConnected;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _address = TextEditingController(text: 'http://127.0.0.1:8080');
  final _token = TextEditingController();
  bool _loading = false;
  String? _error;

  Future<void> _connect() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final service = ServerManagementService(
        baseUrl: _address.text.trim(),
        operatorToken: _token.text,
      );
      await service.getConnectedAgents();
      if (!mounted) return;
      _token.clear();
      widget.onConnected(service);
    } on FormatException {
      if (mounted)
        setState(
          () => _error =
              'Enter a loopback HTTP URL and a token of at least 32 characters.',
        );
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Could not authenticate with the local RMM hub. Check the address and operator token.',
        );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _token.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('PowerShell RMM')),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: ListView(
          padding: const EdgeInsets.all(24),
          shrinkWrap: true,
          children: [
            const Text('Connect to your local read-only development hub.'),
            const SizedBox(height: 16),
            TextField(
              controller: _address,
              decoration: const InputDecoration(labelText: 'Hub URL'),
              keyboardType: TextInputType.url,
              autocorrect: false,
              enabled: !_loading,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _token,
              decoration: const InputDecoration(labelText: 'Operator token'),
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              enabled: !_loading,
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  _error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _loading ? null : _connect,
              child: Text(_loading ? 'Connecting…' : 'Connect'),
            ),
          ],
        ),
      ),
    ),
  );
}
