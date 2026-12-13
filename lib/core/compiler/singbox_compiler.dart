import 'singbox_compile_input.dart';
import 'singbox_compile_result.dart';
import 'singbox_target_version.dart';
import 'v1_14/singbox_v114_compiler.dart';

/// 版本隔离的 sing-box 配置编译器抽象接口。
///
/// 所有与特定 sing-box 主/次版本绑定的 JSON schema 写法都必须收敛在具体
/// 实现类内；上层领域模型（`Subscription` / `KernelConfig` / `AppPreferences` /
/// `DeviceRuntimeSettings`）与 UI 不感知 sing-box JSON 细节。
abstract class SingBoxCompiler {
  const SingBoxCompiler();

  /// 该编译器主要面向的目标版本。
  SingBoxTargetVersion get targetVersion;

  /// 判断是否适配指定目标内核版本（例如 `1.14.x`）。
  bool supports(SingBoxTargetVersion version);

  /// 将版本无关的输入快照编译为合法的 sing-box JSON 配置。
  SingBoxCompileResult compile(SingBoxCompileInput input);
}

/// 编译器注册表：按目标 sing-box 版本分发到对应编译器。
class SingBoxCompilerRegistry {
  SingBoxCompilerRegistry({List<SingBoxCompiler>? compilers})
    : _compilers = List<SingBoxCompiler>.unmodifiable(
        compilers ?? const <SingBoxCompiler>[SingBoxV114Compiler()],
      );

  static final SingBoxCompilerRegistry instance = SingBoxCompilerRegistry();

  final List<SingBoxCompiler> _compilers;

  List<SingBoxCompiler> get compilers => _compilers;

  /// 解析最匹配 [version] 的编译器；找不到精确匹配时回退至默认最新版本编译器。
  SingBoxCompiler resolveFor(SingBoxTargetVersion? version) {
    final target = version ?? SingBoxTargetVersion.bundled;
    for (final compiler in _compilers) {
      if (compiler.supports(target)) return compiler;
    }
    return _compilers.first;
  }

  SingBoxCompileResult compile(
    SingBoxCompileInput input, {
    SingBoxTargetVersion? targetVersion,
  }) {
    return resolveFor(targetVersion).compile(input);
  }
}
