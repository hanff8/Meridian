/// sing-box 目标内核版本号解析与语义比较。
class SingBoxTargetVersion implements Comparable<SingBoxTargetVersion> {
  const SingBoxTargetVersion({
    required this.major,
    required this.minor,
    required this.patch,
    this.raw = '',
  });

  /// 与 core/go.mod 内置版本同步。
  static const SingBoxTargetVersion bundled = SingBoxTargetVersion(
    major: 1,
    minor: 14,
    patch: 6,
    raw: '1.14.6',
  );

  final int major;
  final int minor;
  final int patch;
  final String raw;

  String get normalized => '$major.$minor.$patch';
  String get minorSeries => '$major.$minor';

  /// 解析形如 `v1.14.6`、`1.14.6+custom`、`1.14` 的版本号字符串。
  /// 解析失败时回退到 [bundled]。
  static SingBoxTargetVersion parseOrBundled(String? input) {
    return tryParse(input) ?? bundled;
  }

  static SingBoxTargetVersion? tryParse(String? input) {
    if (input == null) return null;
    final cleaned = input.trim().replaceFirst(RegExp(r'^v(?=\d)'), '');
    if (cleaned.isEmpty) return null;
    final match = RegExp(r'^(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(cleaned);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    final patch = int.tryParse(match.group(3) ?? '0');
    if (major == null || minor == null || patch == null) return null;
    return SingBoxTargetVersion(
      major: major,
      minor: minor,
      patch: patch,
      raw: cleaned,
    );
  }

  @override
  int compareTo(SingBoxTargetVersion other) {
    final majorDiff = major.compareTo(other.major);
    if (majorDiff != 0) return majorDiff;
    final minorDiff = minor.compareTo(other.minor);
    if (minorDiff != 0) return minorDiff;
    return patch.compareTo(other.patch);
  }

  bool operator >=(SingBoxTargetVersion other) => compareTo(other) >= 0;
  bool operator <(SingBoxTargetVersion other) => compareTo(other) < 0;

  @override
  bool operator ==(Object other) =>
      other is SingBoxTargetVersion &&
      major == other.major &&
      minor == other.minor &&
      patch == other.patch;

  @override
  int get hashCode => Object.hash(major, minor, patch);

  @override
  String toString() => normalized;
}
