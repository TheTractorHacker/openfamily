import 'api_client.dart';

/// What the server said about who an alert can reach. `POST /alerts/sos`, `/alerts/help`, `/alerts/check-in` and
/// `/crash-alerts` answer with `recipients`, the number of people who can actually be told.

/// The number of people who can be told, or null when the server is too old to say.
int? alertRecipients(Object? response) {
  final Object? n = response is Map ? response['recipients'] : null;
  return n is num ? n.toInt() : null;
}

/// True only when the server said so: unknown is not "nobody".
bool nobodyTold(Object? response) => alertRecipients(response) == 0;

/// The server refused the alert because the sender is in no circle; its message is the plain reason.
bool isNoCircleError(Object e) => e is ApiException && e.status == 409 && e.code == 'no_circle';

/// The server's sentence as shown: with a capital letter and a full stop.
String serverSentence(String raw) {
  final String s = raw.trim();
  if (s.isEmpty) return s;
  final String t = '${s[0].toUpperCase()}${s.substring(1)}';
  return RegExp(r'[.!?]$').hasMatch(t) ? t : '$t.';
}

/// "nobody was told" as a failure, for callers that only show a line of text (the watch).
class NobodyToldException implements Exception {
  const NobodyToldException();

  @override
  String toString() => 'NobodyToldException';
}
