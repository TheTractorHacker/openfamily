import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../models/circle.dart';
import '../services/circle_service.dart';
import '../services/e2ee/e2ee_app.dart';
import '../services/invite_service.dart';
import '../theme/app_theme.dart';
import '../widgets/circle_ds.dart';
import '../widgets/ds/ds.dart';
import '../widgets/invite_circle_picker.dart';

/// The "Invite" step: "Create invite code" asks the server for a code and
/// shows it on screen with a Copy button; the share sheet is optional.
///
/// Used by both the map's `+` → Invite flow and onboarding (where [onDone]
/// continues to the next step).
class InviteScreen extends StatefulWidget {
  const InviteScreen({
    super.key,
    this.circleName,
    this.onDone,
    this.doneLabel = 'Done',
    this.step,
    this.createCode,
    this.shareCode,
    this.circleId,
  });

  final String? circleName;

  /// The circle to invite to. Null means the primary one when [circleName] names it; without a name the person's only
  /// circle is used, or they are asked which one.
  final String? circleId;
  final VoidCallback? onDone;
  final String doneLabel;

  /// Onboarding step number (5 of 6). Null when reached outside onboarding.
  final int? step;

  /// Creates a code on the server. Defaults to [CircleService.createInvite]; injectable for tests.
  final Future<String> Function()? createCode;

  /// Opens the share sheet with the message. Defaults to `Share.share`;
  /// injectable for tests.
  final Future<void> Function(String message, String subject)? shareCode;

  @override
  State<InviteScreen> createState() => _InviteScreenState();
}

class _InviteScreenState extends State<InviteScreen> {
  String? _code;
  bool _creating = false;
  String? _error;

  /// The circle found or chosen when the screen was opened without one.
  Circle? _circle;

  /// Creates the code (once). The code is put on screen before anything else
  /// happens; sharing is a separate, optional step.
  Future<void> _create() async {
    if (_creating || _code != null) return;
    setState(() {
      _creating = true;
      _error = null;
    });
    try {
      final Future<String> Function()? createCode = widget.createCode;
      final String code;
      if (createCode != null) {
        code = await createCode();
      } else {
        String? circleId = widget.circleId ?? _circle?.id;
        if (circleId == null) {
          final Circle? chosen = await chooseInviteCircle(context, primary: widget.circleName != null);
          if (!mounted) return;
          if (chosen == null) {
            setState(() => _creating = false);
            return;
          }
          _circle = chosen;
          circleId = chosen.id;
        }
        code = (await CircleService.instance.createInvite(circleId)).code;
      }
      // Production path only: carry my key fingerprint in the link/QR.
      if (widget.createCode == null) {
        InviteService.inviterFingerprint = await InviteAnchor.myFingerprint();
      }
      if (!mounted) return;
      setState(() {
        _creating = false;
        _code = code;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = describeInviteError(e);
      });
    }
  }

  Future<void> _share() async {
    final String? code = _code;
    if (code == null) return;
    try {
      final Future<void> Function(String, String) share = widget.shareCode ??
          (String m, String s) => Share.share(m, subject: s);
      await share(InviteService.shareMessage(code), InviteService.shareSubject);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Could not open the share sheet. Your code is on screen: '
              'tap Copy code and paste it in a message.',
            ),
          ),
        );
      }
    }
  }

  Future<void> _copyCode() async {
    final String? code = _code;
    if (code == null) return;
    try {
      await Clipboard.setData(ClipboardData(text: code));
    } catch (_) {
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Code copied to clipboard')),
    );
  }

  void _done() {
    if (widget.onDone != null) {
      widget.onDone!();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final String? name = widget.circleName ?? _circle?.name;
    final String circle = name ?? 'your circle';
    final String? code = _code;
    // Outside a flow the back button is the way out; inside one, [onDone] goes to the next step.
    final bool showDone = widget.onDone != null || widget.step != null;
    return DsScreen(
      title: name == null ? 'Invite' : 'Invite to $circle',
      step: widget.step,
      totalSteps: widget.step == null ? null : 6,
      gap: AppSpace.lg,
      topGap: AppSpace.lg,
      backSize: 46,
      notice: _error == null ? null : DsMessage(_error!, topGap: 0),
      actions: <Widget>[
        if (code == null)
          DsBusyButton(
            label: _error == null ? 'Create invite code' : 'Try again',
            height: 56,
            busy: _creating,
            onPressed: _create,
          )
        else ...<Widget>[
          DsButton(label: 'Share invite', height: 56, onPressed: _share),
          DsButton.secondary(label: 'Copy code', onPressed: _copyCode),
        ],
        if (showDone)
          code == null
              ? DsButton.secondary(label: widget.doneLabel, onPressed: _done)
              : DsButton.text(label: widget.doneLabel, onPressed: _done),
      ],
      children: <Widget>[
        if (code == null) ...<Widget>[
          const DsGap(AppSpace.xxl),
          const Center(child: DsHeroIcon(OrbIcons.personAddLow, size: 96, iconSize: 44, round: false)),
          DsHeading(
            'Invite people',
            center: true,
            padding: EdgeInsets.zero,
            subtitle: 'Share a code so people can join $circle and appear on your map.',
          ),
        ] else
          _CodeCard(code: code),
        const CircleNote(
          'Anyone with this code can join the circle and see where its members are. Share it only with people you trust.',
          center: true,
          line: 19.5,
        ),
      ],
    );
  }
}

/// The QR code of the invite link with the code to type under it.
class _CodeCard extends StatelessWidget {
  const _CodeCard({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final DsColors c = DsColors.of(context);
    final String? link = InviteService.inviteLink(code);
    return DsCard(
      radius: AppRadius.xl,
      padding: const EdgeInsets.all(AppSpace.xxl),
      child: Column(
        children: <Widget>[
          if (link != null) ...<Widget>[
            Semantics(
              key: const Key('invite-qr-slot'),
              label: 'QR code for the invite link. Scan it with the Orbitly app or a camera.',
              image: true,
              child: Container(
                width: 196,
                height: 196,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  // Always dark on light, in both themes: scanners need it.
                  color: const Color(0xFFFAFAFA),
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                // The painter rounds each module to half a pixel, which made a 168 code 174 wide.
                // Drawn at twice the size and scaled down it stays within the quiet zone.
                child: SizedBox.square(
                  dimension: 168,
                  child: FittedBox(
                    child: QrImageView(
                      data: link,
                      size: 336,
                      padding: EdgeInsets.zero,
                      backgroundColor: const Color(0xFFFAFAFA),
                      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xFF0A0A0A)),
                      dataModuleStyle: const QrDataModuleStyle(
                        dataModuleShape: QrDataModuleShape.square,
                        color: Color(0xFF0A0A0A),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],
          Text(
            link == null ? 'Type this code' : 'Or type this code',
            style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted),
          ),
          const SizedBox(height: AppSpace.xs),
          Semantics(
            container: true,
            label: 'Invite code ${code.split('').join(' ')}',
            excludeSemantics: true,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                code,
                style: AppType.rootTitle.copyWith(
                  fontSize: 32,
                  height: AppType.normalLine,
                  letterSpacing: 6,
                  color: c.text,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
