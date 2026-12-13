enum ActivityStatus { active, succeeded, cancelled, failed }

/// In-memory record of a single service action, kept across page changes.
/// Only controlled step names enter the history, never process output.
class ServiceActivity {
  ServiceActivity(
    this.id,
    this.instanceId,
    this.instanceName,
    this.action, {
    required this.cancellable,
  }) : started = DateTime.now();

  final int id;
  final String instanceId, instanceName, action;
  final DateTime started;
  bool cancellable;
  String step = 'Checking settings';
  ActivityStatus status = ActivityStatus.active;
  DateTime? finished;
  bool get active => status == ActivityStatus.active;
  Duration get elapsed => (finished ?? DateTime.now()).difference(started);
}
