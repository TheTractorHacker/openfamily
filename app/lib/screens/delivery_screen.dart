import '../services/offline/server_reachability.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../models/circle.dart';
import '../services/delivery_status.dart';
import '../services/e2ee/private_runtime.dart';
import '../theme/app_theme.dart';
import '../widgets/ds/ds.dart';
import '../widgets/safety_kit.dart';

/// "Why can't I see everyone?" for a Private circle: for each member, in plain
/// words, why their updates are or are not arriving, what this phone itself has
/// done, and a one-tap "Fix this circle". See docs/troubleshooting/no-locations.md.
class DeliveryScreen extends StatefulWidget {
  const DeliveryScreen({super.key, required this.circle, this.runtime, this.loader});
  final Circle circle;
  final PrivateRuntime? runtime;

  /// Test hook: replaces the server call.
  final Future<CircleDelivery?> Function(String circleId)? loader;

  @override
  State<DeliveryScreen> createState() => _DeliveryScreenState();
}

class _DeliveryScreenState extends State<DeliveryScreen> {
  PrivateRuntime get _rt => widget.runtime ?? PrivateRuntime.instance;
  CircleDelivery? _report;
  LocalDelivery? _local;
  bool _loading = true;
  bool _unavailable = false;
  bool _fixing = false;
  List<String> _fixed = <String>[];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    final CircleDelivery? d = await (widget.loader ?? DeliveryMonitor.fetch)(widget.circle.id);
    LocalDelivery? l;
    try {
      l = await _rt.localDelivery(widget.circle.id);
    } catch (_) {}
    if (d != null) DeliveryHints.put(d);
    if (!mounted) return;
    setState(() {
      _report = d;
      _local = l;
      _unavailable = d == null;
      _loading = false;
    });
  }

  Future<void> _fix() async {
    setState(() {
      _fixing = true;
      _fixed = <String>[];
    });
    List<String> done;
    try {
      done = await _rt.fixCircle(widget.circle.id);
    } catch (_) {
      done = <String>["Something went wrong while fixing. Check the connection and try again."];
    }
    if (!mounted) return;
    setState(() {
      _fixing = false;
      _fixed = done;
    });
    await _load();
  }

  String _ago(DateTime? t) => t == null ? 'never' : deliveryTimeLabel(t);

  /// Things wrong on THIS phone, in words.
  List<String> _myProblems() {
    final LocalDelivery? l = _local;
    final List<String> out = <String>[];
    if (l == null) return out;
    // The phone's OWN key comes first: without it nothing else on this list can be fixed.
    if (l.sealProblem.isNotEmpty) out.add(l.sealProblem);
    if (!l.hasKey) out.add('This phone does not have the circle key yet, so it can neither send nor show positions.');
    if (l.parked > 0) {
      out.add('${l.parked} position${l.parked == 1 ? ' is' : 's are'} waiting to be encrypted.');
    }
    if (l.queued > 0) out.add('${l.queued} update${l.queued == 1 ? ' is' : 's are'} waiting for a connection.');
    if (l.undelivered > 0 && l.undeliveredCode == 'required_server') {
      out.add('${l.undelivered} update${l.undelivered == 1 ? ' was' : 's were'} refused because your family admin requires server processing and the server does not accept this phone\'s choice yet (it was not signed, it is out of date after a server key change, or an admin phone has to sign the circle policy again). '
          'The phone signs its own choice by itself and sends what is waiting; if that does not happen, update the app or ask an admin.');
    } else if (l.undelivered > 0) {
      out.add('${l.undelivered} update${l.undelivered == 1 ? ' was' : 's were'} refused by the server (${l.undeliveredCode}). Updating the app or asking an admin to approve this phone usually fixes it.');
    }
    final MemberDelivery? me = _report?.members.cast<MemberDelivery?>().firstWhere((MemberDelivery? m) => m!.you, orElse: () => null);
    if (me != null && me.reason == DeliveryReason.sharingPaused) out.add('You paused location sharing for this circle.');
    return out;
  }

  /// True for a step that worked; the runtime's other lines say what still has to happen.
  static bool _worked(String step) =>
      RegExp(r'^(Fetched|This phone already|Shared|Sealed|Sent|Uploaded|Received|No new)').hasMatch(step);

  @override
  Widget build(BuildContext context) {
    final CircleDelivery? r = _report;
    final List<String> mine = _myProblems();
    final List<MemberDelivery> others =
        r == null ? const <MemberDelivery>[] : r.members.where((MemberDelivery m) => !m.you).toList();
    return DsScreen(
      title: "Why can't I see everyone?",
      actions: <Widget>[
        DsPillButton(
          key: const Key('delivery-fix'),
          label: _fixing ? 'Fixing…' : 'Fix this circle',
          height: 56,
          onPressed: _fixing ? null : _fix,
        ),
      ],
      children: <Widget>[
        BodyText(widget.circle.name, muted: true),
        if (_fixed.isNotEmpty) _fixedCard(),
        if (_loading && r == null) const Center(child: CircularProgressIndicator()),
        if (r != null && r.nobodySending)
          const SafetyNotice(text: kNobodySendingText, textKey: Key('delivery-nobody')),
        if (_unavailable && !_loading)
          SafetyNotice(
            icon: OrbIcons.cloudOff,
            textKey: const Key('delivery-unavailable'),
            text: ServerReachability.instance.state.value == SyncState.signedOut
                ? 'Please sign in again. The server is working; this phone\'s login ran out, so it cannot ask about your circle.'
                : "The server could not tell us. It may be an older version, or you may be offline. Tap \"Fix this circle\" to refresh this phone anyway.",
          ),
        if (mine.isNotEmpty) ...<Widget>[
          const SectionLine('This phone'),
          SafetyNotice(icon: OrbIcons.warning, paragraphs: mine),
        ],
        if (_local != null)
          KeyedSubtree(
            key: const Key('delivery-mine-last'),
            child: BodyText.note(_local!.lastSealedAt == null
                ? 'This phone has not sent an update yet.'
                : 'This phone last sent an update ${_ago(_local!.lastSealedAt)}.'),
          ),
        if (others.isNotEmpty) ...<Widget>[
          const SectionLine('Everyone else in this circle'),
          BlockCard(children: <Widget>[for (final MemberDelivery m in others) _memberRow(m)]),
        ],
      ],
    );
  }

  Widget _fixedCard() {
    final DsColors c = DsColors.of(context);
    return Semantics(
      container: true,
      liveRegion: true,
      child: Material(
        color: c.card,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          side: BorderSide(color: c.accentInk.withValues(alpha: 0.35)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(17),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                'What we just did',
                style: AppType.body.copyWith(height: AppType.normalLine, color: c.text),
              ),
              for (final String f in _fixed)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpace.s10),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        _worked(f) ? OrbIcons.check : OrbIcons.warning,
                        size: 20,
                        color: _worked(f) ? c.accentInk : c.warningAccent,
                      ),
                      const SizedBox(width: AppSpace.md),
                      Expanded(child: BodyText(f, key: const Key('delivery-fixed'))),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// The member's state under their name, so without repeating it where the shared wording would.
  static String? _why(MemberDelivery m) {
    const String off = 'Their phone may be off or the app closed.';
    final DateTime? at = m.lastItemAt;
    return switch (m.reason) {
      DeliveryReason.quiet when at != null => 'No encrypted update since ${deliveryTimeLabel(at)}. $off',
      DeliveryReason.quiet => 'No encrypted update lately. $off',
      DeliveryReason.neverSent => 'No encrypted update yet. $off',
      _ => describeMemberDelivery(m),
    };
  }

  Widget _memberRow(MemberDelivery m) {
    final DsColors c = DsColors.of(context);
    final String? why = _why(m);
    final String? advice = deliveryAdvice(m);
    final String last = m.lastItemAt == null ? 'No encrypted update received yet' : 'Last encrypted update: ${deliveryTimeLabel(m.lastItemAt!)}';
    return Row(
      key: Key('delivery-member-${m.userId}'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        DsAvatar(name: m.name, id: m.userId, size: 40),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(m.name, style: AppType.body.copyWith(height: AppType.normalLine, color: c.text)),
              const SizedBox(height: AppSpace.xxs),
              Text(
                why ?? 'Sending normally',
                style: AppType.text.copyWith(height: 1.45, color: why == null ? c.accentInk : c.warningAccent),
              ),
              const SizedBox(height: 3),
              Text(last, style: AppType.helper.copyWith(height: AppType.normalLine, color: c.muted)),
              if (advice != null) ...<Widget>[
                const SizedBox(height: 6),
                BodyText(advice, size: 13),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
