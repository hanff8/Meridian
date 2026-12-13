import 'app_preferences.dart';
import 'device_runtime_settings.dart';

/// 持久化到 `app_settings.json` 的顶层设置包：
/// 明确区分「软件偏好」与「本机内核运行约束」。
class AppSettingsBundle {
  const AppSettingsBundle({
    this.schemaVersion = currentSchemaVersion,
    this.preferences = const AppPreferences(),
    this.runtime = const DeviceRuntimeSettings(),
  });

  static const int currentSchemaVersion = 1;

  final int schemaVersion;
  final AppPreferences preferences;
  final DeviceRuntimeSettings runtime;

  AppSettingsBundle copyWith({
    int? schemaVersion,
    AppPreferences? preferences,
    DeviceRuntimeSettings? runtime,
  }) {
    return AppSettingsBundle(
      schemaVersion: schemaVersion ?? this.schemaVersion,
      preferences: preferences ?? this.preferences,
      runtime: runtime ?? this.runtime,
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'preferences': preferences.toJson(),
    'runtime': runtime.toJson(),
  };

  factory AppSettingsBundle.fromJson(Map<String, dynamic> json) {
    final prefMap = json['preferences'];
    final runtimeMap = json['runtime'];
    return AppSettingsBundle(
      schemaVersion:
          (json['schemaVersion'] as num?)?.toInt() ?? currentSchemaVersion,
      preferences: prefMap is Map
          ? AppPreferences.fromJson(Map<String, dynamic>.from(prefMap))
          : const AppPreferences(),
      runtime: runtimeMap is Map
          ? DeviceRuntimeSettings.fromJson(
              Map<String, dynamic>.from(runtimeMap),
            )
          : const DeviceRuntimeSettings(),
    );
  }
}
