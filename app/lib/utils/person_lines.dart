import '../models/member.dart';
import '../services/driving_presence.dart';
import '../services/speed_units.dart';
import 'member_status.dart';

/// The two lines under a name in the People list: what the person is doing and the detail
/// that goes with it ("At Home" / "Since 5:40 pm", "Driving on Cedar Ave" / "32 mph").
class PersonLines {
  const PersonLines(this.main, [this.detail]);

  final String main;
  final String? detail;
}

/// Labels the address field carries when it is not an address.
const Set<String> _notAStreet = <String>{'', 'Driving', 'Biking', 'Stationary', 'Position on map'};

String? _street(Member m) => _notAStreet.contains(m.address) || m.address.startsWith('Position from') ? null : m.address;

String _lowerClock(String s) =>
    s.replaceAllMapped(RegExp(r'(\d{1,2}:\d{2}) (AM|PM)'), (Match x) => '${x[1]} ${x[2]!.toLowerCase()}');

String _sentence(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

/// [memberStatusLine] in two parts. Same rules, same words; nothing is decided here.
PersonLines personLines(
  Member m, {
  bool sharingPaused = false,
  double? speedMps,
  UnitSystem units = UnitSystem.imperial,
  DateTime? now,
}) {
  final String line = memberStatusLine(m, sharingPaused: sharingPaused, speedMps: speedMps, units: units, now: now);
  if (sharingPaused || m.position == null) return PersonLines(line);
  if (m.status == MemberStatus.stopped) {
    final int i = line.indexOf(RegExp(r'( · |, )last seen '));
    if (i < 0) return PersonLines(line);
    return PersonLines(line.substring(0, i), _sentence(line.substring(line.indexOf('last seen ', i))));
  }
  final DrivingView d = m.drivingView(liveSpeedMps: speedMps, now: now);
  if (d.isDriving) {
    final String? on = _street(m);
    final double? v = d.speedMps;
    return PersonLines(
      on == null ? d.word : '${d.word} on $on',
      d.isStopped || v == null ? null : units.formatSpeed(v),
    );
  }
  final PlacePresence? p = m.placePresence;
  if (p != null && p.isAt && m.movement != MovementType.bike && m.movement != MovementType.boat && m.movement != MovementType.plane) {
    final String at = 'At ${p.placeName}';
    final String rest = placePresenceLabel(p, now: now).substring(at.length).trim();
    return PersonLines(at, _sentence(_lowerClock(rest)));
  }
  return PersonLines(_lowerClock(line));
}

/// One line for the header of the person view: "At Work since 9:02 am", "Driving 42 mph".
String personSentence(Member m, {double? speedMps, UnitSystem units = UnitSystem.imperial, DateTime? now}) =>
    _lowerClock(memberStatusLine(m, speedMps: speedMps, units: units, now: now));

/// "now", "2 min ago", "3 h ago": the age of a report, for the end of a row.
String agoLabel(DateTime seen, DateTime now) => now.difference(seen).inMinutes < 1 ? 'now' : lastSeenAgo(seen, now);
