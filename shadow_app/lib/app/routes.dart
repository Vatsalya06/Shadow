/// Central route path constants for the SHADOW application.
///
/// Kept here so navigation code (home quick actions, profile links) and the
/// router share a single source of truth for paths without having to add
/// `route` constants to the SOS-module screens.
abstract final class AppRoutes {
  static const String sos = '/sos';
  static const String checkin = '/checkin';
  static const String voiceSos = '/voice-sos';
  static const String guardians = '/guardians';
  static const String fakeCall = '/fake-call';
  static const String cloudBackup = '/cloud-backup';
  static const String cloudRecordings = '/cloud-recordings';
  static const String lock = '/lock';
  static const String lockSetup = '/lock-setup';
}