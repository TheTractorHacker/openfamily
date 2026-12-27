import 'api_client.dart';
import 'circle_service.dart';

/// What an invite says about the circle's server processing, before joining.
class InvitePreview {
  const InvitePreview({required this.isPrivate, required this.serverAssist, required this.required, required this.defaultServer, this.legacy = false, this.autoApply = false});
  final bool isPrivate;
  final bool serverAssist;

  /// `member_opt_out = required_server`.
  final bool required;

  /// `default_for_new = server`.
  final bool defaultServer;

  /// The circle is still in the old trusted-server mode (the server holds its key). Absent on an older server = false.
  final bool legacy;

  /// Section 23: the server's admin setting says new members are put on the server by their own phone (they can opt out).
  /// Absent on an older server = false.
  final bool autoApply;

  /// Null for anything that is not a well formed answer (fail towards the generic note).
  static InvitePreview? tryParse(Object? j) {
    if (j is! Map<String, dynamic>) return null;
    final Object? opt = j['member_opt_out'], def = j['default_for_new'];
    if (j['private'] is! bool || j['server_assist'] is! bool) return null;
    if ((opt != 'allowed' && opt != 'required_server') || (def != 'phone' && def != 'server')) return null;
    return InvitePreview(
        isPrivate: j['private'] as bool, serverAssist: j['server_assist'] as bool, required: opt == 'required_server', defaultServer: def == 'server', legacy: j['legacy'] == true, autoApply: j['auto_apply'] == true);
  }
}

/// How a join ended when the server did not refuse it.
enum JoinOutcome { joined, alreadyMember }

/// Joins a circle by invite code.
class JoinService {
  JoinService._();

  /// The circle's processing setup for [code], or null when it cannot be read
  /// (unknown code, offline, old server): the caller then shows the generic note.
  static Future<InvitePreview?> preview(String code) async {
    try {
      return InvitePreview.tryParse(await ApiClient.invitePreview(code));
    } catch (_) {
      return null;
    }
  }

  /// `POST /circles/join`: takes the code of any circle, also when the person already has a family. Throws a
  /// [CircleException] worded for the user when the join did not happen.
  static Future<JoinOutcome> join(String code) async {
    try {
      await CircleService.instance.joinCircle(code);
      return JoinOutcome.joined;
    } on CircleException catch (e) {
      // The other 409 ("circle limit reached") is a refusal.
      if (e.status == 409 && e.message.toLowerCase().contains('already a member')) return JoinOutcome.alreadyMember;
      if (e.status == 400) {
        throw const CircleException('That code isn\'t valid. Check it and try again.', status: 400);
      }
      rethrow;
    }
  }
}
