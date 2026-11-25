import '../constants/app_constants.dart';

/// Plain `print()` journey logs for the Live TV flow, visible in logcat in
/// release builds. One line per event, so the next side-by-side log can show
/// exactly where the journey stops (screen opened / catalog loaded /
/// channel tapped) instead of going silent, as the beta98 log did.
///
/// Deliberately prints in release builds (unlike the `[DaddyLive]` logger,
/// which is disabled in release because its URLs carry tokens): these lines
/// carry no PII and no URLs carrying tokens.
void logLiveTvJourney(String message) {
  // ignore: avoid_print
  print('[LiveTV] $message');
}

/// `4.4.2-beta+99` — the version and build number resolved from the
/// platform at startup, so the log proves which build is installed. The
/// beta98 log carried no version string at all, which left the installed
/// build unverifiable.
String liveTvAppVersion() {
  if (currentAppVersion.isEmpty) return 'unknown';
  if (currentAppBuildNumber.isEmpty) return currentAppVersion;
  return '$currentAppVersion+$currentAppBuildNumber';
}

/// One-line error summary for a catalog failure: the type plus a short,
/// single-line message. Kept short so a long exception (or one carrying a
/// URL) cannot flood the log. URLs are scrubbed: they can carry signed
/// tokens, and a journey line must never print one.
String liveTvErrorSummary(Object error) {
  final text = error.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  final scrubbed = text.replaceAll(RegExp(r'https?://\S+'), '<url>');
  const maxLength = 200;
  if (scrubbed.length <= maxLength) return scrubbed;
  return '${scrubbed.substring(0, maxLength)}…';
}
