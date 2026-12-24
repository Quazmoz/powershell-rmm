// lib/screens/server_dashboard_screen.dart
import 'dart:math';
import 'package:flutter/material.dart';
import '../models/app_models.dart';
import '../services/server_management_service.dart';

// Helper function to format bytes into a human-readable string (KB, MB, GB, TB)
String _formatBytes(int bytes, [int decimals = 1]) {
  if (bytes <= 0) return "0 B";
  const suffixes = ["B", "KB", "MB", "GB", "TB", "PB", "EB", "ZB", "YB"];
  var i = (log(bytes) / log(1024)).floor();
  return '${(bytes / pow(1024, i)).toStringAsFixed(decimals)} ${suffixes[i]}';
}

class ServerDashboardScreen extends StatefulWidget {
  const ServerDashboardScreen({
    super.key,
    required this.service,
    required this.onLogout,
  });
  final ServerManagementService service;
  final VoidCallback onLogout;
  @override
  State<ServerDashboardScreen> createState() => _ServerDashboardScreenState();
}

class _ServerDashboardScreenState extends State<ServerDashboardScreen> {
  ServerManagementService get _service => widget.service;
  List<Server> _servers = []; // Start with an empty list

  final TextEditingController _serverNameController = TextEditingController();
  final TextEditingController _ipRangeController = TextEditingController(
    text: "192.168.1.1-192.168.1.10",
  );

  bool _isRefreshingAll = false;
  bool _isScanningNetwork = false;

  @override
  void initState() {
    super.initState();
    // FIXED: Call the initial data load after the first frame is built.
    // This ensures the context is available for methods like _showGlobalMessage.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _discoverAndAddAgents();
      }
    });
  }

  Future<void> _discoverAndAddAgents() async {
    if (!mounted) return;
    setState(() {
      _isScanningNetwork = true;
    });
    _showGlobalMessage("Discovering connected agents...");

    List<String> agentNames;
    try {
      agentNames = await _service.getConnectedAgents();
    } catch (_) {
      if (mounted) {
        setState(() {
          _isScanningNetwork = false;
        });
        _showGlobalMessage(
          'Could not connect to the local hub.',
          isError: true,
        );
      }
      return;
    }

    if (!mounted) return;

    int newAgentsAdded = 0;
    // Add only new agents, don't remove existing ones that might be temporarily offline
    for (final name in agentNames) {
      if (!_servers.any((s) => s.name.toLowerCase() == name.toLowerCase())) {
        // Add without showing a snackbar for each one, and don't fetch status individually.
        await _addServerToList(name, fetchStatus: false, showSnackbar: false);
        newAgentsAdded++;
      }
    }

    if (newAgentsAdded > 0) {
      _showGlobalMessage("Discovered and added $newAgentsAdded new agent(s).");
    }

    // After adding any new agents, refresh the status of all servers.
    // This is more efficient than fetching status one-by-one inside the loop.
    _refreshAllServerStatuses();

    if (mounted) {
      setState(() {
        _isScanningNetwork = false;
      });
    }
  }

  void _showGlobalMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).removeCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? Colors.redAccent.shade200
            : Colors.green.shade600,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        margin: const EdgeInsets.all(10),
      ),
    );
  }

  Future<void> _handleServerAction(
    Server server,
    Future<AgentResponseResult> Function(String) actionFunction,
    String actionName,
  ) async {
    if (!mounted) return;
    setState(() {
      server.isLoading = true;
      server.lastLog = 'Performing $actionName on ${server.name}...';
    });

    final result = await actionFunction(server.name);

    if (!mounted) return;

    setState(() {
      server.isLoading = false;
      server.lastLog = result.message;
      server.status = result.success ? 'Online' : 'Error';

      if (result.success && result.data is Map<String, dynamic>) {
        try {
          if (actionName.toLowerCase().contains('status')) {
            server.diskUsage = DiskUsage.fromJson(
              result.data as Map<String, dynamic>,
            );
            server.status =
                'Online - ${((server.diskUsage?.percentageUsed ?? 0) * 100).round()}% Disk Used';
          }
        } catch (e) {
          server.lastLog = 'Failed to parse data from agent: $e';
          server.status = 'Error';
          server.diskUsage = null;
        }
      } else if (!result.success) {
        server.diskUsage = null;
      }
    });

    // Always refresh OS info after a status update
    final osInfoResult = await _service.getOSInfo(server.name);
    if (mounted &&
        osInfoResult.success &&
        osInfoResult.data is Map<String, dynamic>) {
      setState(() {
        server.osInfo = OSInfo.fromJson(osInfoResult.data);
      });
    }

    // Only show snackbar for explicit user actions like reboot, not for background refreshes.
    if (actionName.toLowerCase().contains('reboot')) {
      _showGlobalMessage(result.message, isError: !result.success);
    }
  }

  Future<void> _refreshAllServerStatuses() async {
    if (_isRefreshingAll || _servers.isEmpty) return;
    if (!mounted) return;
    setState(() {
      _isRefreshingAll = true;
    });
    _showGlobalMessage('Refreshing all server statuses...');
    final serversToRefresh = List<Server>.from(_servers);
    for (var server in serversToRefresh) {
      if (!mounted) break;
      await _handleServerAction(
        server,
        _service.getServerStatus,
        'status refresh',
      );
      await Future.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted) return;
    setState(() {
      _isRefreshingAll = false;
    });
  }

  // FIXED: Removed .toUpperCase() to preserve the original casing of the agent name.
  // The agent ID is case-sensitive.
  Future<void> _addServerToList(
    String serverName, {
    bool fetchStatus = true,
    bool showSnackbar = true,
  }) async {
    if (serverName.isEmpty) return;

    // Check for existence should be case-insensitive to avoid duplicates like 'my-pc' and 'MY-PC'.
    if (_servers.any((s) => s.name.toLowerCase() == serverName.toLowerCase())) {
      if (showSnackbar) {
        _showGlobalMessage(
          'Server "$serverName" is already in the list.',
          isError: true,
        );
      }
      return;
    }

    // Store the serverName with its original casing.
    final newServer = Server(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      name: serverName,
    ); // NO .toUpperCase()

    // Fetch OS info right away
    final osInfoResult = await _service.getOSInfo(serverName);
    if (osInfoResult.success && osInfoResult.data is Map<String, dynamic>) {
      newServer.osInfo = OSInfo.fromJson(osInfoResult.data);
    }

    // Fetch disk usage right away
    final diskResult = await _service.getDiskSpace(serverName);
    if (diskResult.success && diskResult.data is Map<String, dynamic>) {
      newServer.diskUsage = DiskUsage.fromJson(diskResult.data);
      newServer.status =
          'Online - ${newServer.diskUsage!.percentageUsed * 100}% Disk Used';
    }

    if (!mounted) return;
    setState(() {
      _servers.add(newServer);
    });

    if (showSnackbar) {
      _showGlobalMessage('Server "$serverName" added to list.');
    }

    if (fetchStatus) {
      _handleServerAction(newServer, _service.getServerStatus, 'status check');
    }
  }

  void _showAddServerDialog() {
    _serverNameController.clear();
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Text('Add Server Manually'),
          content: TextField(
            controller: _serverNameController,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Enter agent name / hostname',
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('Cancel'),
              onPressed: () => Navigator.of(context).pop(),
            ),
            ElevatedButton(
              child: const Text('Add Server'),
              onPressed: () {
                _addServerToList(_serverNameController.text, fetchStatus: true);
                Navigator.of(context).pop();
              },
            ),
          ],
        );
      },
    );
  }

  void _removeServer(Server serverToRemove) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          title: const Text('Confirm Removal'),
          content: Text(
            'Are you sure you want to remove server "${serverToRemove.name}"?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                if (!mounted) return;
                setState(() {
                  _servers.removeWhere(
                    (server) => server.id == serverToRemove.id,
                  );
                });
                Navigator.of(ctx).pop();
                _showGlobalMessage('Server "${serverToRemove.name}" removed.');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent.shade200,
              ),
              child: const Text('Remove'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleNetworkScan() async {
    await _discoverAndAddAgents();
  }

  void _showDiscoveredServersDialog(List<String> discoveredServers) {
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setDialogState) {
            return AlertDialog(
              title: const Text('Discovered Servers'),
              content: SizedBox(
                width: double.maxFinite,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: discoveredServers.length,
                  itemBuilder: (BuildContext context, int index) {
                    final serverName = discoveredServers[index];
                    final bool alreadyAdded = _servers.any(
                      (s) => s.name.toLowerCase() == serverName.toLowerCase(),
                    );
                    return ListTile(
                      title: Text(serverName),
                      trailing: alreadyAdded
                          ? Tooltip(
                              message: "Already in main list",
                              child: Icon(
                                Icons.check_circle,
                                color: Colors.green.shade300,
                              ),
                            )
                          : ElevatedButton(
                              child: const Text('Add'),
                              onPressed: () {
                                _addServerToList(serverName, fetchStatus: true);
                                setDialogState(() {});
                              },
                            ),
                    );
                  },
                ),
              ),
              actions: [
                TextButton(
                  child: const Text('Close'),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Windows Server Manager'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Logout',
            onPressed: widget.onLogout,
          ),
          if (_isRefreshingAll || _isScanningNetwork)
            const Padding(
              padding: EdgeInsets.only(right: 16.0),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                ),
              ),
            )
          else ...[
            IconButton(
              icon: const Icon(Icons.travel_explore),
              tooltip: 'Discover Connected Agents',
              onPressed: _handleNetworkScan,
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'Refresh All Statuses',
              onPressed: _refreshAllServerStatuses,
            ),
          ],
        ],
      ),
      body: Stack(
        children: [
          _servers.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_isScanningNetwork || _isRefreshingAll)
                          const CircularProgressIndicator()
                        else ...[
                          Icon(
                            Icons.dns_outlined,
                            size: 80,
                            color: Colors.grey[600],
                          ),
                          const SizedBox(height: 24),
                          Text(
                            'No servers discovered.',
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(color: Colors.grey[400]),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'Ensure the local Go agent is running, then click "Discover".',
                            style: Theme.of(context).textTheme.bodyMedium,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ],
                    ),
                  ),
                )
              : RefreshIndicator(
                  onRefresh: _refreshAllServerStatuses,
                  child: GridView.builder(
                    padding: const EdgeInsets.all(12.0),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 450.0,
                          mainAxisSpacing: 12.0,
                          crossAxisSpacing: 12.0,
                          childAspectRatio: 1.3,
                        ),
                    itemCount: _servers.length,
                    itemBuilder: (context, index) {
                      final server = _servers[index];
                      return ServerCard(
                        server: server,

                        onRefreshStatus: () => _handleServerAction(
                          server,
                          _service.getServerStatus,
                          'status refresh',
                        ),
                        onRemove: () => _removeServer(server),
                        onRefreshOSInfo: () async {
                          final result = await _service.getOSInfo(server.name);
                          if (mounted &&
                              result.success &&
                              result.data is Map<String, dynamic>) {
                            setState(() {
                              server.osInfo = OSInfo.fromJson(result.data);
                            });
                            _showGlobalMessage(
                              'OS info refreshed for ${server.name}',
                            );
                          } else {
                            _showGlobalMessage(
                              'Failed to refresh OS info for ${server.name}',
                              isError: true,
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
          // Loading overlay
          if (_isScanningNetwork ||
              _isRefreshingAll ||
              _servers.any((s) => s.isLoading))
            Positioned.fill(
              child: Container(
                color: Colors.black.withOpacity(0.25),
                child: const Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      CircularProgressIndicator(strokeWidth: 4),
                      SizedBox(height: 18),
                      Text(
                        'Loading servers...',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _serverNameController.dispose();
    super.dispose();
  }
}

// NOTE: The ServerCard widget remains the same as the previous version
// It is already designed to handle the `diskUsage` property if it exists.
class ServerCard extends StatelessWidget {
  final Server server;
  final VoidCallback onRefreshStatus;
  final VoidCallback onRemove;
  final VoidCallback? onRefreshOSInfo;

  const ServerCard({
    super.key,
    required this.server,
    required this.onRefreshStatus,
    required this.onRemove,
    this.onRefreshOSInfo,
  });

  @override
  Widget build(BuildContext context) {
    final diskUsage = server.diskUsage;
    final theme = Theme.of(context);

    Color statusColor = Colors.grey.shade400;
    IconData statusIcon = Icons.help_outline;

    switch (server.status.toLowerCase()) {
      case var s when s.startsWith('online'):
        statusColor = Colors.greenAccent.shade400;
        statusIcon = Icons.check_circle_outline;
        break;
      case 'offline':
        statusColor = Colors.redAccent.shade200;
        statusIcon = Icons.error_outline;
        break;
      case 'error':
        statusColor = Colors.pinkAccent.shade100;
        statusIcon = Icons.dangerous_outlined;
        break;
      case 'unknown':
      default:
        statusColor = Colors.grey.shade500;
        statusIcon = Icons.contact_support_outlined;
        break;
    }

    Color diskProgressColor = Colors.green.shade400;
    if (diskUsage != null) {
      if (diskUsage.percentageUsed > 0.9) {
        diskProgressColor = Colors.red.shade400;
      } else if (diskUsage.percentageUsed > 0.75) {
        diskProgressColor = Colors.orange.shade400;
      }
    }

    return Card(
      elevation: server.isLoading ? 1 : 3,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.0),
        side: BorderSide(
          color: server.isLoading
              ? theme.primaryColor.withOpacity(0.7)
              : Colors.transparent,
          width: 1.5,
        ),
      ),
      child: Opacity(
        opacity: server.isLoading ? 0.75 : 1.0,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          server.name,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 18,
                            color: Colors.white,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      SizedBox(
                        width: 36,
                        height: 36,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          icon: Icon(
                            Icons.delete_outline,
                            color: Colors.grey[500],
                            size: 20,
                          ),
                          tooltip: 'Remove Server',
                          onPressed: server.isLoading ? null : onRemove,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Icon(statusIcon, color: statusColor, size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          server.status,
                          style: TextStyle(
                            fontSize: 14,
                            color: statusColor,
                            fontWeight: FontWeight.w500,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (server.osInfo != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 6,
                        horizontal: 10,
                      ),
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: Colors.blueGrey[800]?.withOpacity(0.6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.computer,
                            size: 18,
                            color: Colors.lightBlueAccent,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${server.osInfo!.type.toUpperCase()} ',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: Colors.lightBlueAccent,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.1,
                            ),
                          ),
                          Flexible(
                            child: Text(
                              server.osInfo!.version,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: Colors.blueGrey[100],
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (onRefreshOSInfo != null)
                            IconButton(
                              icon: const Icon(Icons.refresh, size: 16),
                              tooltip: 'Refresh OS Info',
                              color: Colors.lightBlueAccent,
                              onPressed: onRefreshOSInfo,
                            ),
                        ],
                      ),
                    ),
                ],
              ),

              if (server.isLoading && diskUsage == null)
                const Center(
                  child: Text(
                    "Fetching data...",
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else if (diskUsage != null)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Disk Usage",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.grey[400],
                      ),
                    ),
                    const SizedBox(height: 4),
                    LinearProgressIndicator(
                      value: diskUsage.percentageUsed,
                      backgroundColor: Colors.grey[700],
                      color: diskProgressColor,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatBytes(diskUsage.used),
                          style: theme.textTheme.bodySmall,
                        ),
                        Text(
                          _formatBytes(diskUsage.total),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.grey[400],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),

              if (server.isLoading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 10.0),
                    child: SizedBox(
                      height: 4,
                      child: LinearProgressIndicator(),
                    ),
                  ),
                )
              else
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: <Widget>[
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 20),
                      tooltip: 'Refresh Status',
                      onPressed: server.isLoading ? null : onRefreshStatus,
                      color: Colors.tealAccent.shade100,
                      splashRadius: 20,
                    ),
                    const SizedBox(width: 4),
                    const Tooltip(
                      message:
                          'Remote actions are disabled in the read-only prototype.',
                      child: Text('Read-only'),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}
