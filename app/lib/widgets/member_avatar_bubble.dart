import 'dart:typed_data';
import '../services/perf/perf_profile.dart';
import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import '../models/member.dart';
import '../services/driving_presence.dart';
import '../services/member_avatar_cache.dart';
import '../services/member_motion_hub.dart';
import '../theme/app_theme.dart';
import '../services/speed_units.dart';
import 'ds/avatar.dart';
import 'live_speed.dart';
import 'movement_icon.dart';

/// A circular avatar bubble pinned to a member's location on the map.
///
/// The bubble is a circular photo avatar (or one letter on the person's colour) in a white
/// ring; you are a little bigger, in a soft halo. A phone that is not reporting normally has
/// its status colour as the ring. Movement is a small circular glyph on the ring
/// (icon only — never a card covering the face). Driving speed hangs *below*
/// the pin as a caption, matching the web map. A "location error" state adds
/// a red exclamation-mark badge. Tapping the bubble opens the member's details.
class MemberAvatarBubble extends StatelessWidget {
  const MemberAvatarBubble({
    super.key,
    required this.member,
    this.onTap,
    this.radius = 23,
    this.selected = false,
  });

  final Member member;
  final VoidCallback? onTap;

  /// Radius of the avatar circle in logical pixels, without its 3 dp ring and padding.
  final double radius;

  /// This person's view is open: a slightly bigger circle, without your own halo.
  final bool selected;

  /// Marker width — wide enough for a 3-digit speed caption ("128 mph").
  static const double markerWidth = 76;

  /// Height of the avatar box (circle + glyph overflow).
  static const double avatarBox = 60;

  /// Extra height hanging under the avatar for the speed caption.
  static const double speedCaptionH = 22;

  /// Gap between the avatar box and the speed caption.
  static const double speedGap = 6;

  static Size markerSizeFor(Member member) {
    return Size(
      markerWidth,
      member.hasDrivingSpeed
          ? avatarBox + speedGap + speedCaptionH
          : avatarBox,
    );
  }

  /// Alignment so the avatar center stays on the geographic point even when a
  /// speed caption hangs below.
  static Alignment markerAlignmentFor(Member member) {
    final double h = markerSizeFor(member).height;
    const double avatarCenterY = avatarBox / 2;
    return Alignment(0, (2 * avatarCenterY / h) - 1);
  }

  @override
  Widget build(BuildContext context) {
    final String tooltip = _tooltip();
    final Size size = markerSizeFor(member);
    final bool normal = member.status == MemberStatus.normal;
    final double circle = radius * 2 + (selected ? 9 : member.isSelf ? 14 : 6);

    return Tooltip(
      message: tooltip,
      child: Semantics(
        label: tooltip,
        button: true,
        child: GestureDetector(
          onTap: onTap,
          child: SizedBox(
            width: size.width,
            height: size.height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: avatarBox,
                  child: Center(
                    child: SizedBox(
                      width: circle,
                      height: circle,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          if (member.isSelf && !selected)
                            Positioned(
                              left: -12,
                              top: -12,
                              right: -12,
                              bottom: -12,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: DsColors.of(context).text.withValues(alpha: 0.08),
                                ),
                              ),
                            ),
                          StatusAvatar(
                            member: member,
                            size: circle,
                            plain: true,
                            ring: 3,
                            ringColor: normal ? null : member.status.color,
                            fontSize: selected ? 19 : member.isSelf ? 18 : 16,
                          ),
                          if (member.status == MemberStatus.error)
                            Positioned(top: -3, right: -3, child: _ErrorBadge(size: circle)),
                          // The caption below says the speed; being somewhere needs no badge.
                          if (member.showsMovementBadge &&
                              !member.hasDrivingSpeed &&
                              member.movement != MovementType.home)
                            Positioned(
                              right: -2,
                              bottom: -2,
                              child: _MovementGlyphBadge(member: member),
                            ),
                          if (member.showsCharging)
                            const Positioned(
                              left: -2,
                              bottom: -2,
                              child: ChargingBadge(),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (member.hasDrivingSpeed)
                  Positioned(
                    top: avatarBox + speedGap,
                    left: 0,
                    right: 0,
                    child: Center(child: _SpeedCaption(member: member)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Colorblind-safe, screen-reader-friendly description of this bubble.
  String _tooltip() {
    final StringBuffer sb = StringBuffer(member.displayName);
    sb.write(' — ${member.status.description}');
    if (member.movement == MovementType.car) {
      // The one driving rule: Driving / Stopped / (no longer driving: nothing).
      final DrivingView d = member.drivingView(
          liveSpeedMps: MemberMotionHub.shared.liveSpeedMps(member));
      if (d.isDriving) {
        sb.write(' · ${isSpeedingMps(d.speedMps) ? 'Speeding' : d.word}');
        if (d.speedMps != null) {
          sb.write(' ${UnitPreferenceService.units.value.formatSpeed(d.speedMps!)}');
        }
      }
    } else if (member.movement != MovementType.none) {
      sb.write(' · ${member.movement.label}');
    }
    if (member.showsCharging) {
      sb.write(' · Charging, ${member.batteryPercent}%');
    }
    return sb.toString();
  }
}

/// A circular photo avatar (or initials fallback) with a colored status
/// RING/OUTLINE around it — the bar's core "circular avatar bubble" +
/// "colored status circle/outline" visual.
///
/// The avatar is the member's photo (or initials on their accent color) at
/// full size; the status is a colored ring drawn *around* the photo, never a
/// fill behind it, so the ring stays visible even when a photo is present.
/// The red "location error" state additionally shows a red exclamation-mark
/// badge (not a filled disc) so the error is unmistakable.
class StatusAvatar extends StatefulWidget {
  const StatusAvatar({
    super.key,
    required this.member,
    this.size = 44,
    this.plain = false,
    this.ring = 0,
    this.ringColor,
    this.fontSize,
  });

  final Member member;
  final double size;

  /// The mockup avatar: photo or one dark letter on the person's colour (you: the accent),
  /// with no status ring, badge or glow. Use it wherever the status is said in words next to
  /// the avatar, and give it a [ring] (3 dp, #fafafa) on a map.
  final bool plain;
  final double ring;
  final Color? ringColor;

  /// Letter size of a [plain] avatar.
  final double? fontSize;

  @override
  State<StatusAvatar> createState() => _StatusAvatarState();
}

class _StatusAvatarState extends State<StatusAvatar> {
  Future<Uint8List?>? _avatarFuture;

  /// Bytes already cached when this widget was (re)configured, so the photo
  /// is part of the first frame.
  Uint8List? _initialBytes;

  /// Decoded images are cached by the framework's ImageCache under a
  /// [ResizeImage] key, so one decode serves every avatar widget of a member.
  static const int _decodeScale = 2;

  double _dpr = 1;

  @override
  void initState() {
    super.initState();
    _loadAvatar();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _dpr = MediaQuery.devicePixelRatioOf(context);
  }

  @override
  void didUpdateWidget(covariant StatusAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_avatarMetadataChanged(oldWidget.member, widget.member)) {
      _loadAvatar();
    }
  }

  void _loadAvatar() {
    _initialBytes = MemberAvatarCache.instance.peek(widget.member);
    _avatarFuture = widget.member.hasAvatar
        ? MemberAvatarCache.instance.load(widget.member)
        : null;
    // Decode as soon as the bytes land, so sibling avatar widgets of the same
    // member (marker, list row, cluster) find the decoded image in the cache.
    _avatarFuture?.then((Uint8List? bytes) {
      if (bytes == null || !mounted) return;
      precacheImage(_providerFor(bytes, _dpr), context, onError: (_, __) {});
    }, onError: (Object _) {});
  }

  /// Decodes at (about) display size instead of the file's native size: a
  /// multi-megapixel profile photo shown in a 44 dp circle used to be decoded
  /// to a 48 MB bitmap and held in the image cache.
  ImageProvider _providerFor(Uint8List bytes, double devicePixelRatio) {
    final int px = (widget.size * devicePixelRatio * _decodeScale).ceil();
    return ResizeImage(
      MemoryImage(bytes),
      width: px,
      height: px,
      policy: ResizeImagePolicy.fit,
      allowUpscaling: false,
    );
  }

  bool _avatarMetadataChanged(Member before, Member after) {
    return before.id != after.id ||
        before.hasAvatar != after.hasAvatar ||
        before.avatarVersion != after.avatarVersion;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.plain) return _plain();
    final Color statusColor = widget.member.status.color;
    final bool isError = widget.member.status == MemberStatus.error;
    final double ringWidth = _ringWidth(widget.size);

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: [
          // The avatar itself: photo or initials, at full size.
          Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              // The built-in default follows the chosen accent colour.
              color: widget.member.avatarColor == AppColors.purple
                  ? BrandTheme.of(context).accent
                  : widget.member.avatarColor,
              boxShadow: PerfProfile.current.reduceEffects
                  ? null
                  : [
                BoxShadow(
                  color: statusColor.withValues(alpha: 0.35),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: ClipOval(
              child: _avatarOrInitials(),
            ),
          ),
          // Status ring drawn on top, around the avatar (never behind it).
          Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: statusColor, width: ringWidth),
            ),
          ),
          // Red exclamation-mark badge for the location-error state.
          if (isError)
            Positioned(
              top: -ringWidth,
              right: -ringWidth,
              child: _ErrorBadge(size: widget.size),
            ),
        ],
      ),
    );
  }

  /// A colour set for this person wins over the shared palette.
  Color? get _ownColor => widget.member.avatarColor == AppColors.purple ? null : widget.member.avatarColor;

  Widget _plain() => DsAvatar(
        name: widget.member.name,
        id: widget.member.id,
        you: widget.member.isSelf,
        color: _ownColor,
        size: widget.size,
        fontSize: widget.fontSize,
        ring: widget.ring,
        ringColor: widget.ringColor,
        child: _avatarFuture == null ? null : SizedBox.square(dimension: widget.size, child: _avatarOrInitials()),
      );

  /// Loads only authenticated image bytes. Until that request completes (or
  /// if it fails), preserve the familiar initials fallback.
  Widget _avatarOrInitials() {
    final Future<Uint8List?>? avatarFuture = _avatarFuture;
    if (avatarFuture == null) return _initials();

    final double dpr = _dpr;
    return FutureBuilder<Uint8List?>(
      future: avatarFuture,
      initialData: _initialBytes,
      builder: (BuildContext context, AsyncSnapshot<Uint8List?> snapshot) {
        final Uint8List? bytes = snapshot.data;
        if (bytes == null) return _initials();
        return Image(
          image: _providerFor(bytes, dpr),
          fit: BoxFit.cover,
          gaplessPlayback: true,
          errorBuilder: (_, __, ___) => _initials(),
        );
      },
    );
  }

  Widget _initials() {
    if (widget.plain) {
      return DsAvatar(
        name: widget.member.name,
        id: widget.member.id,
        you: widget.member.isSelf,
        color: _ownColor,
        size: widget.size,
        fontSize: widget.fontSize,
      );
    }
    return Center(
      child: Text(
        widget.member.initials,
        style: TextStyle(
          color: widget.member.avatarColor == AppColors.purple
              ? BrandTheme.of(context).onAccent
              : Colors.white,
          fontWeight: FontWeight.w800,
          fontSize: widget.size * 0.4,
        ),
      ),
    );
  }

  /// Ring thickness scaled to the avatar size so it stays glanceable on the
  /// map (small) and in the profile (large).
  double _ringWidth(double s) {
    final double w = s * 0.08;
    if (w < 2.5) return 2.5;
    if (w > 4.5) return 4.5;
    return w;
  }
}

/// A small red exclamation-mark badge anchored to the top-right of an avatar,
/// used for the "location error" state. It is a red badge with a white
/// exclamation mark — not a filled disc replacing the avatar.
class _ErrorBadge extends StatelessWidget {
  const _ErrorBadge({required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final double raw = size * 0.42;
    final double badgeSize = raw < 16.0 ? 16.0 : (raw > 24.0 ? 24.0 : raw);
    return Container(
      width: badgeSize,
      height: badgeSize,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.statusRed,
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: Center(
        child: Text(
          '!',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w900,
            fontSize: badgeSize * 0.62,
            height: 1,
          ),
        ),
      ),
    );
  }
}

/// A cluster bubble shown when many members are near each other.
///
/// Instead of a bare "N" count, it renders an identity preview: up to three
/// stacked/overlapping member avatars plus a small count badge, so the user
/// can glance at *who* is clustered, not just how many. Each avatar keeps its
/// colored status ring (and error badge), and each moving member keeps its
/// movement glyph + speed caption below the stack — so driving / speeding
/// stay glanceable even when clustered.
class ClusterBubble extends StatelessWidget {
  const ClusterBubble({super.key, required this.members, this.onTap});

  final List<Member> members;
  final VoidCallback? onTap;

  static const double _avatarSize = 30;
  static const double _overlap = 14;

  @override
  Widget build(BuildContext context) {
    final int count = members.length;
    final List<Member> preview = members.take(3).toList();
    final double stackWidth = _avatarSize + _overlap * (preview.length - 1);
    final List<Member> moving =
        preview.where((m) => m.showsMovementBadge).toList();
    final String label = _label();

    return Tooltip(
      message: label,
      child: Semantics(
        label: label,
        button: true,
        child: GestureDetector(
          onTap: onTap,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Overlapping avatars, each with its status ring + error badge.
              SizedBox(
                width: stackWidth + 22,
                height: _avatarSize + 8,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (int i = 0; i < preview.length; i++)
                      Positioned(
                        left: i * _overlap,
                        top: 0,
                        // The same colours as the single pin and the People list.
                        child: Stack(
                          clipBehavior: Clip.none,
                          children: <Widget>[
                            StatusAvatar(
                              member: preview[i],
                              size: _avatarSize,
                              plain: true,
                              ring: 2,
                              ringColor: preview[i].status == MemberStatus.normal ? null : preview[i].status.color,
                              fontSize: 12,
                            ),
                            if (preview[i].status == MemberStatus.error)
                              const Positioned(top: -3, right: -3, child: _ErrorBadge(size: _avatarSize)),
                          ],
                        ),
                      ),
                    Positioned(
                      left: stackWidth - 4,
                      bottom: 0,
                      child: _CountBadge(count: count),
                    ),
                  ],
                ),
              ),
              // Movement glyphs (and speed captions) for each moving member.
              if (moving.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (int i = 0; i < moving.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        _MovementGlyphBadge(member: moving[i]),
                        if (moving[i].hasDrivingSpeed) ...[
                          const SizedBox(width: 4),
                          _SpeedCaption(member: moving[i]),
                        ],
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Colorblind-safe, screen-reader-friendly description of the cluster.
  String _label() {
    final StringBuffer sb = StringBuffer('${members.length} people here');
    for (final Member m in members.take(3)) {
      sb.write(' · ${m.name}: ${m.status.description}');
      if (m.movement == MovementType.car) {
        final DrivingView d = m.drivingView(
            liveSpeedMps: MemberMotionHub.shared.liveSpeedMps(m));
        if (d.isDriving) {
          sb.write(' ${d.line(UnitPreferenceService.units.value)}');
        }
      } else if (m.movement != MovementType.none) {
        sb.write(' ${m.movement.label}');
      }
    }
    return sb.toString();
  }
}

/// A small purple count badge anchored to a cluster bubble.
class _CountBadge extends StatelessWidget {
  const _CountBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: BrandTheme.of(context).accent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white, width: 1.5),
      ),
      child: Text(
        '$count',
        style: TextStyle(
          color: BrandTheme.of(context).onAccent,
          fontWeight: FontWeight.w800,
          fontSize: 11,
        ),
      ),
    );
  }
}

/// Small circular bolt on the avatar ring (bottom-left, opposite the movement
/// glyph): the member's phone is charging. Same chip style as the movement
/// glyph so the pin stays calm.
class ChargingBadge extends StatelessWidget {
  const ChargingBadge({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const Key('member_charging_badge'),
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: DsColors.of(context).card,
        border: Border.all(color: DsColors.of(context).borderStrong),
        boxShadow: PerfProfile.current.reduceEffects
            ? null
            : const [BoxShadow(color: Color(0x22000000), blurRadius: 3)],
      ),
      child: Center(
        child: Icon(
          OrbIcons.bolt,
          size: size * 0.7,
          color: DsColors.of(context).success,
        ),
      ),
    );
  }
}

/// Small circular glyph on the avatar ring — movement icon only, so the face
/// stays fully visible. Speeding uses the warning fill rather than a wide card.
class _MovementGlyphBadge extends StatelessWidget {
  const _MovementGlyphBadge({required this.member});

  final Member member;

  @override
  Widget build(BuildContext context) {
    if (member.movement != MovementType.car) return _glyph(context, false);
    return LiveSpeedBuilder(
      member: member,
      builder: (BuildContext _, double? mps, UnitSystem __) =>
          _glyph(context, isSpeedingMps(mps)),
    );
  }

  Widget _glyph(BuildContext context, bool speeding) {
    final DsColors c = DsColors.of(context);
    return Container(
      width: 20,
      height: 20,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: speeding ? c.warningSoft : c.card,
        border: Border.all(color: speeding ? c.warningBorder : c.borderStrong),
        boxShadow: PerfProfile.current.reduceEffects
            ? null
            : const [BoxShadow(color: Color(0x22000000), blurRadius: 3)],
      ),
      child: Center(
        child: MovementIcon(
          movement: member.movement,
          size: 12,
          color: speeding ? c.warningText : c.text,
        ),
      ),
    );
  }
}

/// Numeric speed caption that hangs under the pin (or beside a cluster glyph).
/// Number is the primary read; the unit is smaller — never a card on the
/// avatar face. It listens to the live speed itself, so the (cached) bubble
/// around it is not rebuilt when the number changes.
class _SpeedCaption extends StatelessWidget {
  const _SpeedCaption({required this.member});

  final Member member;

  @override
  Widget build(BuildContext context) {
    return LiveSpeedBuilder(
      member: member,
      builder: (BuildContext _, double? liveMps, UnitSystem units) {
        final DrivingView view = member.drivingView(liveSpeedMps: liveMps);
        final double? mps = view.speedMps;
        final bool speeding = isSpeedingMps(mps);
        final DsColors c = DsColors.of(context);
        final Color ink = speeding ? c.warningText : c.text;
        return Container(
          padding: const EdgeInsets.fromLTRB(7, 2, 7, 2),
          decoration: BoxDecoration(
            color: speeding ? c.warningSoft : c.card,
            borderRadius: BorderRadius.circular(AppRadius.sm),
            border: Border.all(color: speeding ? c.warningBorder : c.borderStrong),
            boxShadow: PerfProfile.current.reduceEffects
                ? null
                : const [BoxShadow(color: Color(0x22000000), blurRadius: 3)],
          ),
          child: Text.rich(
            maxLines: 1,
            softWrap: false,
            // It hangs in a fixed map marker; the People list says the same at full size.
            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
            TextSpan(
              children: [
                TextSpan(
                  text: view.isStopped
                      ? 'Stopped'
                      : mps == null
                          ? '—'
                          : '${units.speedFromMps(mps).round()}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    height: 1.4,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: ink,
                  ),
                ),
                TextSpan(
                  text: view.isStopped ? '' : ' ${units.speedLabel}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.4,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
