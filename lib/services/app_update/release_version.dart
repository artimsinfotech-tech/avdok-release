// ─────────────────────────────────────────────────────────────────────────────
// A release version as the `downloads` table and the app itself spell it.
//
// `downloads.version` is typed by hand (`1.2.4`, `v1.2.4`, `1.2.4+7`, maybe
// `1.3`), while the running app reports its pubspec version (`0.1.42+28`).
// Ported from Qodart (lib/services/app_update/release_version.dart): a
// forgiving parser used only for "is the published build newer".
//
// Ordering follows semver precedence for `major.minor.patch[-pre-release]`
// (`1.2.4-beta.1` < `1.2.4`). The numeric build after `+` is not part of semver
// precedence, but Avdok bumps it on every build (`1.2.3+4` → `1.2.3+5`), so
// it breaks ties; a missing build counts as 0.
// ─────────────────────────────────────────────────────────────────────────────

class ReleaseVersion implements Comparable<ReleaseVersion> {
  const ReleaseVersion._({
    required this.major,
    required this.minor,
    required this.patch,
    this.preRelease = const [],
    this.build,
  });

  final int major;
  final int minor;
  final int patch;

  /// Dot-separated pre-release identifiers (`beta.1` → `['beta', '1']`); empty
  /// for a stable release.
  final List<String> preRelease;

  /// The numeric build after `+`, when there is one.
  final int? build;

  static final _pattern = RegExp(
    r'^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?'
    r'(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?'
    r'(?:\+([0-9A-Za-z.-]+))?$',
  );

  /// Parses `1.2.4`, `v1.2.4`, `1.2`, `1.2.4-beta.1` or `1.2.4+7`; null when
  /// [raw] is not a version at all.
  static ReleaseVersion? tryParse(String? raw) {
    final match = _pattern.firstMatch(raw?.trim() ?? '');
    if (match == null) return null;
    final numbers = [
      for (var i = 1; i <= 3; i++) int.tryParse(match.group(i) ?? '0'),
    ];
    // `int.tryParse` only fails on absurdly long digit runs.
    if (numbers.contains(null)) return null;
    final pre = match.group(4);
    return ReleaseVersion._(
      major: numbers[0]!,
      minor: numbers[1]!,
      patch: numbers[2]!,
      preRelease: pre == null ? const [] : pre.split('.'),
      // Build metadata that is not a plain number (`+sha.abc`) carries no
      // ordering information here.
      build: int.tryParse(match.group(5) ?? ''),
    );
  }

  /// A version from the separate halves a bundle stores them in
  /// (`CFBundleShortVersionString` and `CFBundleVersion`).
  static ReleaseVersion? fromParts(String name, String? build) {
    final trimmed = build?.trim() ?? '';
    return tryParse(trimmed.isEmpty ? name : '$name+$trimmed');
  }

  bool isNewerThan(ReleaseVersion other) => compareTo(other) > 0;

  /// The version as a person says it — `1.2.4`, without the build number.
  String get name {
    final pre = preRelease.isEmpty ? '' : '-${preRelease.join('.')}';
    return '$major.$minor.$patch$pre';
  }

  /// The normalised spelling (`v1.2` → `1.2.0`), for display and for keys.
  String get canonical {
    final pre = preRelease.isEmpty ? '' : '-${preRelease.join('.')}';
    return '$major.$minor.$patch$pre${build == null ? '' : '+$build'}';
  }

  @override
  int compareTo(ReleaseVersion other) {
    var result = major.compareTo(other.major);
    if (result != 0) return result;
    result = minor.compareTo(other.minor);
    if (result != 0) return result;
    result = patch.compareTo(other.patch);
    if (result != 0) return result;
    result = _comparePreRelease(preRelease, other.preRelease);
    if (result != 0) return result;
    return (build ?? 0).compareTo(other.build ?? 0);
  }

  static int _comparePreRelease(List<String> a, List<String> b) {
    // A stable release outranks any pre-release of the same numbers.
    if (a.isEmpty || b.isEmpty) {
      return a.isEmpty == b.isEmpty ? 0 : (a.isEmpty ? 1 : -1);
    }
    for (var i = 0; i < a.length && i < b.length; i++) {
      final x = int.tryParse(a[i]);
      final y = int.tryParse(b[i]);
      final int result;
      if (x != null && y != null) {
        result = x.compareTo(y);
      } else if (x != null) {
        result = -1; // numeric identifiers sort below alphanumeric ones
      } else if (y != null) {
        result = 1;
      } else {
        result = a[i].compareTo(b[i]);
      }
      if (result != 0) return result;
    }
    return a.length.compareTo(b.length);
  }

  @override
  bool operator ==(Object other) =>
      other is ReleaseVersion && compareTo(other) == 0;

  @override
  int get hashCode =>
      Object.hash(major, minor, patch, Object.hashAll(preRelease), build ?? 0);

  @override
  String toString() => canonical;
}
