import 'api_client.dart';
import 'invite_link.dart';
import 'server_config.dart';

/// Creates and shares alphanumeric family invite codes.
///
/// A single source of truth for the code format and the share message, used by
/// both the map's "Add a person" flow and the onboarding "Invite family" flow.
/// Codes are created on the server (family admin only) so they are real and
/// validated at registration/join time.
class InviteService {
  InviteService._();

  /// Creates a real invite code on the server and returns it.
  static Future<String> createCode() async {
    final Map<String, dynamic> data = await ApiClient.createInvite();
    return parseInviteCode(data);
  }

  /// Reads the code out of the server's invite JSON.
  static String parseInviteCode(Map<String, dynamic> data) {
    final Object? code = data['code'];
    if (code is String && code.trim().isNotEmpty) return code.trim();
    throw const FormatException('The server did not return an invite code.');
  }

  /// The share-sheet subject line.
  static const String shareSubject = 'Join my circle on Orbitly';

  /// The shareable invite link (`https://<server>/join/<code>`), which is
  /// also the QR payload. Null when no valid server URL is configured.
  static String? inviteLink(String code) => InviteLink.build(
      ServerConfig.instance.apiBaseUrl, code,
      fingerprint: inviterFingerprint);

  /// This phone's end-to-end key fingerprint (64 hex), appended to links and QR
  /// codes in the URL fragment so the joiner can verify the inviter's keys
  /// without trusting the server. Null until the phone has registered a key.
  static String? inviterFingerprint;

  /// The share-sheet body: the tap-to-join link plus the manual fallback
  /// (server URL and code) for people who cannot open the link.
  static String shareMessage(String code) {
    final String? link = inviteLink(code);
    return 'Join my circle on Orbitly!\n\n'
        '${link == null ? '' : 'Tap to join: $link\n\n'}'
        'Or do it by hand:\n'
        '1. Install the Orbitly Android app\n'
        '2. Enter this server: ${ServerConfig.instance.apiBaseUrl}\n'
        '3. Use invite code $code';
  }
}

/// A user-facing sentence for a failed invite creation. Shows the server's own
/// error text when there is one instead of a generic "check your connection".
String describeInviteError(Object e) {
  if (e is ApiException) {
    if (e.status == 403) {
      return 'Only a family admin can create invite codes. Ask an admin for one.';
    }
    if (e.status == 404) {
      return 'You are not in a family yet, so there is nothing to invite '
          'people to (${e.message}).';
    }
    if (e.status == 429) {
      return 'Too many requests. Wait a moment and try again.';
    }
    if (e.status == 0) {
      return '${e.message} If you tried a moment ago, the code may already '
          'exist on the server: try again.';
    }
    return 'Could not create an invite code: ${e.message}';
  }
  if (e is FormatException) {
    return 'The server sent an unexpected reply. ${e.message}';
  }
  return 'Could not create an invite code: $e';
}
