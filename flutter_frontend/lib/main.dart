import 'package:flutter/material.dart';
import 'screens/login_screen.dart';
import 'screens/server_dashboard_screen.dart';
import 'services/server_management_service.dart';

void main() => runApp(const RmmApp());

class RmmApp extends StatefulWidget {
  const RmmApp({super.key});
  @override
  State<RmmApp> createState() => _RmmAppState();
}

class _RmmAppState extends State<RmmApp> {
  ServerManagementService? _service;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'PowerShell RMM',
    theme: ThemeData.dark(useMaterial3: true),
    debugShowCheckedModeBanner: false,
    home: _service == null
        ? LoginScreen(
            onConnected: (service) => setState(() => _service = service),
          )
        : ServerDashboardScreen(
            service: _service!,
            onLogout: () => setState(() => _service = null),
          ),
  );
}
