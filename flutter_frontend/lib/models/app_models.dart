// lib/models/app_models.dart

/// Represents the disk usage data sent from the Go agent.
class DiskUsage {
  final int total;
  final int used;
  final int free;

  /// Calculates the percentage of disk space used (0.0 to 1.0).
  double get percentageUsed => (total > 0) ? (used / total) : 0;

  DiskUsage({this.total = 0, this.used = 0, this.free = 0});

  factory DiskUsage.fromJson(Map<String, dynamic> json) {
    // The JSON transport can return numbers as doubles, so handle both int and double.
    num totalNum = json['total'] ?? 0;
    num usedNum = json['used'] ?? 0;
    num freeNum = json['free'] ?? 0;

    return DiskUsage(
      total: totalNum.toInt(),
      used: usedNum.toInt(),
      free: freeNum.toInt(),
    );
  }
}

/// Main model for a server in the dashboard.
class Server {
  String id;
  String name;
  String status;
  String lastLog;
  bool isLoading;
  DiskUsage? diskUsage; // <-- ADDED: To hold disk space information
  OSInfo? osInfo; // <-- ADDED: To hold OS info

  Server({
    required this.id,
    required this.name,
    this.status = 'Unknown',
    this.lastLog = '',
    this.isLoading = false,
    this.diskUsage, // <-- ADDED
    this.osInfo, // <-- ADDED
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Server && runtimeType == other.runtimeType && name == other.name;

  @override
  int get hashCode => name.hashCode;
}

/// A generic class to hold the result of an API call to the Go server.
class AgentResponseResult {
  final bool success;
  final String message;
  final dynamic data;

  AgentResponseResult({
    required this.success,
    required this.message,
    this.data,
  });

  factory AgentResponseResult.fromHttpResponse(Map<String, dynamic> json) {
    bool isSuccess = json['status'] == 'success';
    String msg;

    if (isSuccess) {
      if (json['data'] is String) {
        msg = json['data'];
      } else if (json['data'] is Map<String, dynamic> &&
          json['data']['type'] != null &&
          json['data']['version'] != null) {
        msg = 'OS: ${json['data']['type']} ${json['data']['version']}';
      } else {
        msg = 'Action successful.';
      }
    } else {
      msg = json['error'] ?? 'An unknown error occurred.';
    }

    return AgentResponseResult(
      success: isSuccess,
      message: msg,
      data: json['data'],
    );
  }
}

class OSInfo {
  final String type;
  final String version;

  OSInfo({required this.type, required this.version});

  factory OSInfo.fromJson(Map<String, dynamic> json) {
    return OSInfo(type: json['type'] ?? '', version: json['version'] ?? '');
  }
}
