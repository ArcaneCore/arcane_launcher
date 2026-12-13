enum ServiceStatus {
  stopped('Stopped'),
  starting('Starting'),
  unconfirmed('Not ready'),
  running('Ready'),
  stopping('Stopping'),
  failed('Failed'),
  observing('Observe only');

  const ServiceStatus(this.label);
  final String label;
}

class ServiceInformation {
  const ServiceInformation({
    this.status = ServiceStatus.stopped,
    this.logs = const [],
    this.processIds = const [],
    this.reason = '',
  });

  final List<String> logs;
  final List<int> processIds;
  final ServiceStatus status;
  final String reason;

  ServiceInformation copyWith({
    List<String>? logs,
    List<int>? processIds,
    ServiceStatus? status,
    String? reason,
  }) => ServiceInformation(
    logs: logs ?? this.logs,
    processIds: processIds ?? this.processIds,
    status: status ?? this.status,
    reason: reason ?? this.reason,
  );
}
