import 'singbox_target_version.dart';

/// [SingBoxCompiler] 编译输出的完整结果。
class SingBoxCompileResult {
  const SingBoxCompileResult({
    required this.targetVersion,
    required this.configJson,
    required this.configMap,
    required this.nodeCount,
    required this.filteredOutCount,
    this.duplicateCount = 0,
    required this.groupTags,
    required this.warnings,
  });

  final SingBoxTargetVersion targetVersion;
  final String configJson;
  final Map<String, dynamic> configMap;
  final int nodeCount;
  final int filteredOutCount;
  final int duplicateCount;
  final List<String> groupTags;
  final List<String> warnings;
}
