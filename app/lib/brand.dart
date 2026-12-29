/// Product name, tagline and the project links, in one place so a repository
/// rename or a rebrand only touches this file (and scripts/rebrand.sh).
///
/// Internal identifiers (Android applicationId / iOS bundle id `app.openfamily`,
/// the Dart package name `openfamily`, the `openfamily://` link scheme) stay
/// unchanged on purpose; see docs/developers/naming.md.
class Brand {
  const Brand._();

  static const String name = 'Orbitly';
  static const String tagline = 'Your people, in orbit.';
  static const String description =
      'Self-hosted location sharing for your circles.';

  /// This project's source (AGPL-3.0 section 13: source offer for network users).
  static const String sourceUrl = 'https://github.com/TheTractorHacker/openfamily';

  /// The source of the running [version]: the `v<version>` tag of [sourceUrl],
  /// which release builds are made from. Anything that is not a released plain
  /// x.y.z (empty, a suffix such as -rc.1, or the placeholder of a local or
  /// untagged build) gets the repository front page instead.
  static String sourceUrlFor(String version) {
    if (!_plainVersion.hasMatch(version) || _untaggedVersions.contains(version)) return sourceUrl;
    return '$sourceUrl/tree/v$version';
  }

  static final RegExp _plainVersion = RegExp(r'^\d+\.\d+\.\d+$');

  /// Versions that have no tag: `version:` in pubspec.yaml (local and manual
  /// builds) and the iOS CI build of an untagged commit.
  static const Set<String> _untaggedVersions = <String>{'0.1.0', '0.0.0'};

  /// The project Orbitly is a fork of. Credit must stay visible in the app.
  static const String upstreamName = 'OpenFamily';
  static const String upstreamUrl = 'https://github.com/wheresfrank/openfamily';
  static const String upstreamCredit =
      'Based on OpenFamily by wheresfrank and contributors (AGPL-3.0)';

  static const String licenseName = 'GNU AGPL-3.0';
}
