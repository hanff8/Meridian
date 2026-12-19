# AGENTS.md — Meridian 编码智能体指南

本文件面向在本仓库工作的编码智能体（Claude Code、Codex 等）与协作者，记录项目的真实技术栈、模块边界、硬性约束和验证命令。改代码前先读本文件；它与代码冲突时以代码为准，并顺手更新本文件。

最后核对：2026-12-13。本文只描述当前代码中真实存在的结构与命令；未合入的改造不写入。

---

## 1. 项目概览

**Meridian** 是 sing-box 的跨平台图形客户端，支持 macOS、Windows、Linux、Android、iOS。Flutter 负责界面与领域逻辑，Go 负责把 sing-box 内核嵌入应用。

| 项目 | 版本 / 约束 |
| --- | --- |
| Flutter / Dart | 3.38.4 / 3.10.3（`pubspec.yaml` 要求 Dart `^3.10.3`） |
| Go | `core/go.mod` 为 `go 1.27.3` |
| sing-box | `v1.14.6`，版本由 `scripts/build_core.sh` 的 ldflags 注入 |
| 状态管理 | 原生 `ChangeNotifier`（`AppController`）+ `ListenableBuilder`，没有 Provider/Bloc/Riverpod |
| 路由 | 命名枚举 `MeridianTab`（`meridian_shell.dart`）+ `AnimatedSwitcher`；移动端二级页面用 `Navigator.push`，没有 go_router |
| 序列化 | 手写 `toJson` / `fromJson` / `copyWith`，没有 build_runner / json_serializable |
| 国际化 | 没有 l10n 框架；界面文案直接写中文 |
| 依赖 | `ffi`、`http`、`crypto`、`collection`、`intl`、`cupertino_icons`，原生插件仅 `window_manager`（桌面窗口）与 `webview_windows`（Windows 内嵌 Sub-Store） |

### 1.1 混合内核架构

- **桌面端 FFI（默认优先）**：`core/` 编译为 C shared library（`native/macos/libboxcore.dylib`、`native/linux/libboxcore.so`、`native/windows/boxcore.dll`），Dart 通过 `dart:ffi` 进程内加载。
- **桌面端外部进程（备选）**：`SubprocessSingBoxEngine` 启动独立 `sing-box` 可执行文件。只接受用户在设置里显式指定的路径，或应用托管目录 `<appData>/core`；**绝不扫描系统 `PATH`**，避免把同名进程误当核心拉起。
- **移动端系统 VPN**：`gomobile bind` 生成 `boxcore.aar` / `Boxcore.xcframework`；Flutter 通过 `MethodChannel('dev.meridian.singbox/vpn')` 驱动 Android `VpnService` 与 iOS `NEPacketTunnelProvider`。
- **统一控制面**：所有平台共用 sing-box 的 `experimental.clash_api`（默认 `127.0.0.1:19090`），HTTP REST + WebSocket 完成策略组切换、延迟测试、流量、连接和日志订阅。
- **内嵌 Sub-Store**：本地 Node 子进程托管 `tool/substore/substore.js` 与预构建前端，默认单端口 `3001`；Windows 用 `webview_windows` 内嵌，其他平台只显示提示。
- **OpenWrt 部署**：通过 SSH 把生成的配置推到路由器，支持备份、远端 JSON 校验和服务启停。

### 1.2 数据流

```
页面 (lib/ui/screens)
  → AppController (lib/state/app_controller.dart)
      → Subscription（纯节点） + KernelConfig（托管/直通） + DeviceRuntimeSettings（本机端口/TUN）
      → SingBoxCompilerRegistry → SingBoxV114Compiler（版本隔离编译层）
      → SingBoxEngine (ffi / process / mobile)
      → ClashApiClient (状态、测速、流量、连接、日志)
      → StorageService（subscriptions.json / kernel_configs.json / app_settings.json + StorageMigrator 无损迁移）
```

界面不直接持有业务状态：所有跨页面状态由 `AppController` 持有，页面通过 `ListenableBuilder` 或 `addListener` 跟随刷新。

---

## 2. 常用命令

以下命令均在仓库根目录执行。`.sh` 脚本用 Git Bash / WSL 运行。

### 2.1 依赖、静态检查与测试

```bash
flutter pub get
flutter analyze                      # 提交前必须 0 error / 0 warning

# 全量 Dart / Widget / Golden 测试（较慢）
flutter test

# 按领域分组跑（推荐）
flutter test test/singbox_v114_compiler_test.dart test/storage_migrator_test.dart test/three_layer_controller_test.dart test/subscriptions_and_kernel_configs_ui_test.dart
flutter test test/core_domain_test.dart test/dns_route_synthesizer_test.dart
flutter test test/config_policy_test.dart test/config_importer_test.dart
flutter test test/template_deploy_actions_test.dart
flutter test test/route_editor_test.dart test/routing_screen_smoke_test.dart
flutter test test/builtin_template_test.dart
flutter test test/config_generator_test.dart test/generator_routing_test.dart test/template_config_store_test.dart test/config_document_test.dart
flutter test test/openwrt_deployer_test.dart test/port_inspector_test.dart
flutter test test/core_download_test.dart test/core_download_screen_test.dart
flutter test test/clash_api_client_test.dart
flutter test test/strategy_group_domain_test.dart test/strategy_group_persistence_test.dart test/custom_strategy_group_test.dart
flutter test test/state_breakdown_test.dart test/telemetry_polling_test.dart test/tunnel_lifecycle_test.dart
flutter test test/widget_test.dart test/android_layout_test.dart

# 有意修改 UI 后才更新基准图，并检查 diff
flutter test test/golden_test.dart --update-goldens
flutter test test/ui_snapshot_test.dart --update-goldens
```

`test/builtin_template_test.dart` 中的「真实内核校验」会断言 `engine.isAvailable()` 并调用已构建的 `boxcore.dll` / `libboxcore.*`。没有本地核心时先构建（见 2.3）。

### 2.2 Go 内核测试

Go 1.23+ 限制了 `go:linkname`，并且控制面需要 `with_clash_api`。标签和 ldflags 缺一不可：

```bash
cd core
go test -tags "with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,badlinkname,tfogo_checklinkname0" -ldflags "-checklinkname=0" ./bridge
cd ..
```

### 2.3 构建 Go 内核

```bash
bash scripts/build_core.sh host      # 自动识别宿主平台
bash scripts/build_core.sh windows   # -> native/windows/boxcore.dll（需要 CGO + MinGW gcc）
bash scripts/build_core.sh macos     # -> native/macos/libboxcore.dylib + meridian-tun-helper
bash scripts/build_core.sh linux     # -> native/linux/libboxcore.so

# 移动端：每台机器首次构建前先修补 gomobile v0.1.12 的环境变量继承问题
bash scripts/ci_patch_gomobile.sh
bash scripts/build_core.sh android   # -> android/app/libs/boxcore.aar
bash scripts/build_core.sh ios       # -> ios/Frameworks/Boxcore.xcframework
```

### 2.4 端到端冒烟与运行

```bash
# FFI -> 内嵌 sing-box -> Clash API（先构建本机核心库）
# 注意：该脚本目前无法用 dart run 执行（dart:ui 不可用，见「6. 测试注意事项」第 5 条），
# 等效验证请用 flutter test 的真实内核 start 用例。
dart run tool/ffi_smoke.dart

# 桌面运行（先构建对应平台核心库）
flutter run -d windows
flutter run -d macos
flutter run -d linux

# 移动端
flutter run -d <android-device>
```

### 2.5 Android / Windows 打包

```bash
# Android：自动固定 local.properties、检查 NDK 完整性、复用本地 Gradle 缓存
bash scripts/build_android.sh              # debug APK
bash scripts/build_android.sh --release    # release APK
bash scripts/build_android.sh --aab        # release AAB

# Windows：便携 ZIP + 可选 Inno Setup EXE / WiX MSI
bash scripts/package_windows.sh --require-core --with-substore

# 推送后自动打包（推荐日常入口，见 7.1）
bash scripts/push_and_package.sh
```

`build_android.sh` 默认使用 `MERDIAN_DEV_ENV=/e/MyDevEnv`（Flutter、Android SDK、Gradle 缓存）。可用环境变量覆盖 `GRADLE_USER_HOME`、`ANDROID_HOME`、`JAVA_HOME`、`FLUTTER_BIN`。

### 2.6 CI

`.github/workflows/build.yml` **只在推送 `v*` 标签时触发**，并行构建 APK、DMG、MSI、EXE，并在 tag release 中上传。日常 push 不会出包。

---

## 3. 目录与职责

```text
core/                                  Go 内核桥接（module dev.meridian.singbox/core）
├── bridge/manager.go                  核心单例：CheckConfig / Start / Reload / Stop / StatusJSON + 600 条环形日志
├── bridge/manager_test.go             真实启动 sing-box + Clash API 的集成测试
├── cmd/ffi/main.go                    桌面 C-shared 导出（BoxVersion / BoxCheckConfig / BoxStart / ...）
├── cmd/tunhelper/main.go              macOS setuid-root TUN 助手入口
├── mobile/mobile.go                   gomobile bind 导出（Android AAR / iOS XCFramework）
└── tools.go                           tools build tag 固定 gomobile 依赖

lib/
├── main.dart                          应用入口：桌面窗口、AppController 初始化、退出时停核/停 Sub-Store
├── core/                              纯领域与基础设施（不要在这里 import UI）
│   ├── clash_api/                     Clash API HTTP/WS 客户端、批量测速
│   ├── compiler/                      版本隔离的 sing-box 编译器（SingBoxCompiler / SingBoxCompilerRegistry / v1_14/*）
│   ├── config/                        配置合成、共享配置策略、DNS/路由规则、模板、路由编辑
│   ├── deploy/                        OpenWrt SSH 部署
│   ├── engine/                        SingBoxEngine 抽象与 FFI/进程/移动端实现、核心下载
│   ├── models/                        Subscription、KernelConfig、AppPreferences、DeviceRuntimeSettings、AppSettingsBundle、ProxyNode、遥测模型
│   ├── net/                           端口占用探测、进程定位与经本地代理的出站节点 IP 检测
│   ├── parser/                        分享链接 / Base64 / 原生 JSON 订阅解析（parseNodesOnly 纯节点提取）
│   ├── storage/                       三层 JSON 原子持久化与首次启动无损迁移（StorageMigrator）
│   ├── substore/                      Sub-Store Node 子进程托管
│   ├── system_proxy/                  macOS/Windows/Linux 系统代理
│   └── tun/                           macOS setuid 与 Windows UAC 的 TUN 助手
├── state/
│   ├── app_controller.dart            全局低频状态编排（ChangeNotifier）
│   ├── telemetry_notifier.dart        高频遥测、连接速率差分、日志计数与 DNS 记录合并
│   ├── core_log_notifier.dart         内核日志流（600 条上限）
│   ├── node_latency_notifier.dart     节点延迟、测速中标记与批量测速开关
│   └── template_config_store.dart     配置生成任务、方案缓存与共享 JSON 草稿
└── ui/
    ├── shell/                         响应式主框架：≥820px 桌面侧边栏（独立「订阅」与「内核配置」），<820px 移动 4 项底部导航（控制台/策略组/配置/工具）
    ├── screens/                       页面：控制台、策略组、订阅、内核配置、移动端配置中心（双子页签）、实时连接、内核日志、DNS 查询、路由与 DNS、设置（本机内核运行 + 软件偏好）、模板与部署、Sub-Store、工具
    ├── widgets/                       通用组件、JSON 高亮折叠查看器、DNS/路由规则枚举编辑器、流量图、端口冲突对话框
    └── theme/                         MeridianColors 亮/暗双主题、等宽数字样式

scripts/                               构建与打包（build_core / ci_patch_gomobile / build_android / package_windows / push_and_package）
tool/                                  开发辅助：ffi_smoke.dart、verify_real_profile.dart、内嵌 Sub-Store 资源
test/                                  领域单测、Widget 测试、Golden 视觉回归
docs/                                  分组模板说明与完整示例
native/                                各平台生成的核心动态库与 macOS TUN 助手（不入库）
```

关键文件：

- `lib/core/config/config_synthesizer.dart` — 运行配置的合成入口。
- `lib/core/config/config_policy.dart` — 所有合成路径共用的「设置 → sing-box 配置」策略单一真源（DNS/路由规则、TUN、clash_api、设置覆盖）。
- `lib/core/config/config_importer.dart` — 反方向的「sing-box 配置 → 设置」：应用配置文件时反向生成五个页签的设置，并收集界面无法编辑的规则。
- `lib/core/config/builtin_template.dart` — 分组增强模板（应用组 / connect / final / 地区组 / auto）。
- `lib/core/config/outbound_graph.dart` — 出站引用图校验（悬空引用、urltest 嵌套、引用方向、环、route.final）。
- `lib/core/config/strategy_groups.dart` — 从生效配置提取策略组，提供预览与配置注入共用的节点关键词匹配。
- `lib/core/config/strategy_group_resolver.dart` — 运行时组过滤、离线配置解析缓存与节点回退。
- `lib/core/config/strategy_group_editor.dart` — 候选成员、草稿校验、循环引用检查、保存归一化与删除时的引用清理。
- `lib/core/config/node_grouper.dart` — 17 个地区的关键字/缩写识别。
- `lib/core/config/app_grouper.dart` — 8 类应用的域名分组表。
- `lib/core/config/dns_route_builder.dart` — `DnsRule` / `RouteRule` 模型（sing-box v1.14 全量匹配字段与官方英文 `action` 枚举）、默认规则与规则构建。
- `lib/core/config/rule_set_catalog.dart` — 规则集预设目录与 `{tag}` / `{kind}` / `{ext}` URL 模板渲染（纯 Dart）。
- `lib/core/config/rule_set_service.dart` — `.srs` 多源回退下载、魔数校验、原子落盘与本地缓存扫描（纯 Dart）。
- `lib/core/models/dns_route_options.dart` — 自定义 DNS 服务器 (`CustomDnsServer`)、路由规则集 (`RouteRuleSetEntry`) 与规则集源/缓存状态模型与构建。
- `lib/ui/widgets/rule_set_panel.dart` — 「路由与 DNS · 规则集」页签：缓存状态、规则集中心模板、多源管理与规则集定义编辑。
- `lib/core/models/config_generator_recipe.dart` — 配置生成方案与内置预设目录。
- `lib/core/net/outbound_ip_detector.dart` — 经本地 Mixed 入站代理多源回退探测出站出口 IP 与归属地。
- `lib/ui/widgets/json_code_viewer.dart` — 纯 Flutter JSON 语法高亮与代码折叠预览/编辑组件。
- `lib/core/config/route_editor.dart` — 纯 Dart 的配置编辑器（策略组/路由规则增删改排序）。
- `lib/core/config/config_generator.dart` — 通过结构化方案合成入站、出站、DNS 与路由。
- `lib/core/config/generator_routing.dart` — 生成器共用的 DNS 与路由分流顺序。默认代理及独立 final 先匹配直连例外，默认直连先匹配代理例外。保留用户数组顺序，勿对完整规则表排序。`test/generator_routing_test.dart` 以回环 DNS 查询和 HTTP 请求验证真实内核的实际选择。
- `lib/core/config/config_document.dart` — 保存 JSON 原文，合并高级覆盖，比较字段路径，检查常用引用。数组按原序整体替换，null 删除对象键。
- `lib/core/config/config_compatibility.dart` — 版本识别、迁移计划、冲突和需人工确认的行为。更新内置内核时同步核对上游迁移文档及真实内核启动测试。
- `lib/ui/screens/template_deploy/config_workspace.dart` 与 `config_review.dart` — 载入配置、覆盖预览、本机生效结果与迁移确认。
- `lib/core/config/generator_nodes.dart` — 选择订阅、清洗节点、按完整出站参数去重，处理名称冲突。
- `lib/ui/screens/template_deploy/config_generator_tab.dart` — 组装方案、来源与策略组、入站与 DNS 参数和 JSON 预览。
- `lib/core/models/subscription.dart` — 纯节点来源模型（`Subscription`），含 `enabled` 开关、流量配额、自动更新，不混装 sing-box 路由/DNS。
- `lib/core/models/kernel_config.dart` — 多套可切换内核配置模型（`KernelConfig`：`managed` 托管配置 / `rawPassthrough` 原生直通配置、`ManagedStrategyGroup`、`InboundOverrideSpec`、`KernelConfigCatalog`）。
- `lib/core/models/app_preferences.dart` 与 `device_runtime_settings.dart` / `app_settings_bundle.dart` — 将客户端软件偏好与本机运行时端口/TUN/日志约束解耦。
- `lib/core/compiler/` — 版本隔离的 sing-box 编译器抽象（`SingBoxCompiler`、`SingBoxCompilerRegistry`、`v1_14/SingBoxV114Compiler` 及其 5 个职责发射器）。后续 sing-box 升版只需新增/切换对应版本 Compiler。
- `lib/core/storage/storage_migrator.dart` — 首次启动将旧 `profiles.json` / `settings.json` / `generator_recipes.json` 无损迁入三层文件，保留旧文件不删，旧激活完整 JSON 迁出原生直通配置以防断网。
- `lib/state/app_controller.dart` — 编排三层状态、存储与内核生命周期。所有运行配置统一经 `compileKernelConfig(...)` 走 `SingBoxCompilerRegistry`，已移除旧版反向导入同步与双覆盖开关。
- `lib/ui/shell/meridian_shell.dart` — 桌面/移动两套导航的唯一入口，页面枚举为 `MeridianTab`（桌面拆分独立「订阅」与「内核配置」，移动端 4 Tab：`控制台`/`策略组`/`配置`/`工具`）。
- `lib/ui/screens/tools_screen.dart` — 移动端「工具」聚合页：实时连接、内核日志、DNS 查询、路由与 DNS、模板与部署、Sub-Store、设置、核心版本信息。

---

## 4. 架构硬约束

### 4.1 运行配置只有一个合成入口

运行配置走 `ConfigSynthesizer.synthesize(...)`。配置生成器使用同一入口的方案分支 `ConfigSynthesizer.generateFromRecipe` 获取完整结果和统计数据。

`ConfigSynthesizer.synthesize` 的分支顺序是固定的：

1. `recipe != null` → `ConfigSynthesizer.generateFromRecipe` → `ConfigGenerator.generate`。
2. `profile.hasRawJson` → `_patchRawConfig`：保留用户/订阅自带配置，再做设置覆盖与安全清理。
3. 其他 → `buildConfigMap`：标准精简配置。

方案包括本机 TUN 分流、OpenWrt 网关、轻量规则和用户保存的方案。`TemplateConfigStore` 管理后台生成与共享草稿。手动编辑 JSON 或路由草稿后暂停自动生成，只有明确重新生成才会覆盖手动内容。预览、导入和部署使用同一份草稿，部署前仍按设备设置替换控制面参数。已有活动配置时，`importLocalContent(activate: false)` 只保存副本，保留当前设置和隧道。

`lib/core/config/config_policy.dart` 是所有路径共用的「设置 → sing-box 配置」规则，不要在某个合成器里再复制一份。

方案的 `overrides` 在生成末尾应用。导入原生 JSON 时保留原始文本，解析节点及运行时清理只操作副本。迁移必须显式发起，`TemplateConfigStore.migrate` 要确认草稿版本未变且所选内核通过校验才替换草稿，保留一次内存回退。切勿在读取或保存时静默迁移。iOS Runner 未链接内核，不能把 JSON 解析成功作为真实内核校验成功。

`_patchRawConfig` 不再只是清理 TLS：它先调用 `ProxyNode.sanitizeOutbound` 清理 outbound 的非法 `tls` 字段，再调用 `applySettingsOverlay(root, settings, origin: ConfigOrigin.raw)`。覆盖层会：

- 写入 `log.level`，并开启 `timestamp`；
- 移除已有的 Mixed/TUN inbound，按设置重建 `buildAppInbounds`（Mixed + 可选 TUN），保留其他 inbound；
- 覆盖 `experimental.clash_api` 的 App 管理字段（地址、secret、默认模式），保留 `external_ui` 等扩展项；
- 合并用户 DNS/route 规则（跳过指向不存在 server/outbound tag 的规则），校准 `dns.final` 与 `route.final`，同步 `independent_cache` 与 `auto_detect_interface`；
- `dnsEnabled == false` 时删除 `dns` 块、残留的 `route.default_domain_resolver`，并清掉 outbounds / inbounds / endpoints 上**所有** `domain_resolver`（整个 dns 块都没了，它们全是悬空引用，内核会报 `initialize outbound[0]: domain resolver not found: <tag>`）。
- 混合模式追加用户规则时，「代理」「直连」都写配置里的**真实出站 tag**：设置记录的 tag 在 outbounds 中存在就用它，否则按出站类型反查（`resolveProfileProxyOutbound` / `resolveProfileDirectOutbound`）。写死 `proxy` / `direct` 会让规则被存在性检查整条丢掉。

因此原生 JSON 也会跟随 `AppSettings`，不要再假设它会完全绕过设置。

**「覆盖原配置」双开关**（`AppSettings.overrideProfileDns` / `AppSettings.overrideProfileRoute`，默认均为 false，入口分别在「路由与 DNS · DNS 设置」与「路由策略」页签顶部）各自独立改变上面第 4 条的行为：

- 两者都关闭（默认）：即上面的混合模式。
- 仅 `overrideProfileDns == true`（且 `origin != ConfigOrigin.generated`）：`dns` 块整体替换为按设置生成的结果，原配置自带的 DNS 服务器与 DNS 规则丢弃；`route` 仍走 `_overlayRoute` 混合模式。替换 DNS 后必须同步校准原配置 `route.default_domain_resolver` 与 `route.rules` 中 `action == 'resolve'` 的 `server`，并用 `dropStaleDomainResolvers` 清掉 outbounds / inbounds / endpoints 上悬空的 `domain_resolver`。
- 仅 `overrideProfileRoute == true`（且 `origin != ConfigOrigin.generated`）：`route.rules` / `route.final` 整体替换为按设置生成的结果，原配置自带的路由规则丢弃；`dns` 仍走 `_overlayDns` 混合模式。`route.default_domain_resolver` 必须基于原配置实际保留的 `dns.servers` tags 校验，避免写出不存在的 tag。
- 两者都打开：`dns` 与路由均整体替换。
- 旧键 `overrideProfileDnsRoute` 只做向后兼容：`fromJson` 时同时迁移到两个新字段，只读 getter 为 `overrideProfileDns && overrideProfileRoute`；`toJson` 同时写新旧键。新代码不要再依赖旧键控制行为。
- 导入配置的出站 tag 不受 App 控制，逻辑出站 `proxy` / `direct` 经 `resolveProfileProxyOutbound` / `resolveProfileDirectOutbound` 映射到真实出站（优先 `proxy` → `connect` → 第一个 selector/urltest → 第一个非直连类出站）。找不到代理出站就不生成 `dns-remote`，`dns.final` 退回 `dns-direct`，指向 `proxy` 的规则丢弃。
- 原 DNS 服务器被整体替换后，出站/入站/端点上残留的 `domain_resolver` 会悬空，必须由 `dropStaleDomainResolvers` 清掉（见 4.2 与第 8 节）。
- 精简合成 `ConfigSynthesizer.buildConfigMap` 与它共用 `buildGeneratedDnsBlock` / `buildGeneratedRouteBlock`（`config_policy.dart`）；改动这两个函数等于同时改动精简合成的输出。

**「不覆盖」时配置文件是唯一真源**（`lib/core/config/config_importer.dart`）。开关关闭时，配置文件被应用为当前配置的那一刻，`importDnsRouteFromConfig(config, base)` 会把它反向推导成「路由与 DNS」页五个页签（DNS 设置、DNS 规则、路由策略、路由规则、规则集）的内容：

- `dns.servers` 按 tag 名（`dns-direct` / `dns-remote` / `dns-local`）识别角色，tag 不同则按 `detour` 指向的出站类型兜底（direct 类型 → 直连 DNS，其余 → 远程 DNS）；地址还原成 `223.5.5.5` / `https://host/dns-query` 的字符串写法。识别不出的 server 保持 GUI 原值并记一条 note。
- `dns.rules` / `route.rules` 反解析成 `DnsRule` / `RouteRule`；与内置规则（按 `canonicalJson` 比对）等价的映射回内置 id，其余用 `import-dns-N` / `import-route-N`。App 每次合成都重新生成的固定前缀（`clash_mode` / `sniff` / `hijack-dns` / `ip_is_private`）在列表开头连续匹配时跳过。
- **无法表达的规则不丢弃**：带 `DnsRule` / `RouteRule` 模型没有的字段（`type`、`network`、`disable_cache`、`rewrite_ttl`、`client_subnet`、`protocol` 等）的条目收进 `unsupportedDnsRules` / `unsupportedRouteRules`，运行时原样保留，UI 在对应页签顶部提示「有 N 条配置文件自带的规则无法在界面中编辑」。
- **真实 tag 必须回写**：导入配置的出站往往不叫 `proxy`，DNS server 也不叫 `dns-direct`。`AppSettings.routeProxyOutboundTag` / `dnsRemoteServerTag` / `dnsDirectServerTag` / `dnsLocalServerTag` 记录「当前生效配置里对应角色的真实 tag」，`userRouteRules` / `dnsRulePrelude` / `routeRulePrelude` / `effectiveDnsFinal` / `buildGeneratedDnsBlock` / `buildGeneratedRouteBlock` 都读它们（空值回退默认名）。**否则用户一保存就写出 `outbound: proxy`，配置里没有这个 tag，内核 start 直接失败。**
- 接入点：`AppController.initialize`（恢复 activeProfile）、`selectProfile`、`importSubscriptionUrl`、`importLocalContent`、`refreshSubscription`、`saveCustomRawJson`、`deleteProfile`，都在 `reloadTunnelIfRunning` **之前**调用。只有 `profile.hasRawJson` 才导入；切回无 raw JSON 的配置时调用 `resetDnsRouteTagsToGenerated` 把 tag 与指向它们的引用一起复位（否则分组模板的 `final` 这类兜底 tag 会在精简配置里悬空）。
- 导入只写 DNS / 路由相关字段，端口、TUN、引擎偏好等一律不动，并强制 `overrideProfileDns = false` 与 `overrideProfileRoute = false`（导入即「以配置文件为准」）。
- 「路由编辑」页签编辑的是「模板与部署」共享的草稿，与运行配置无关，页签顶部有说明文字。

`check config` **不校验悬空引用**：指向不存在的 server/outbound 的 DNS 规则、路由规则、`dns.final`、`route.final`、`domain_resolver`，只有真正 `start` 才报错。验证这类改动必须跑真实 start（`test/builtin_template_test.dart` 的「真实内核校验」组），check 通过不代表没有悬空引用。

**`DnsRule.geosite` / `RouteRule.geoip` 不进配置**：前者会被写成 `rule_set`，但构建器输出前必须经 `knownRuleSetTags` 存在性过滤（`buildRouteRules` / `userDnsRules`），未知 tag 整条规则跳过，否则 `start` 报 `rule-set not found`；后者在 sing-box 1.12 起随 geoip 数据库移除。两个字段只为兼容旧 `settings.json` 保留，`fromJson` 仍能解析，但构建器不再输出。需要地理分组时用 `ip_cidr` 或域名列表。

**规则集（`.srs`）必须走本地缓存优先**：`lib/core/config/rule_set_service.dart` 按「规则集中心 URL 模板」（`AppSettings.ruleSetHubTemplate`，支持 `{tag}` / `{kind}` / `{ext}`）与多个自定义源（`ruleSetSources`）顺序回退下载，校验 `.srs` 魔数后原子落盘到 `<base>/rulesets/`。配置合成时若某 `remote` 规则集已有本地缓存，自动改写为 `type: local` 的绝对路径条目；未缓存的 `remote` 由 `AppController.saveRuleWithRuleSets` 在热重载前预下载，失败则不把失效规则集推给运行中的内核。精简合成与覆盖层默认补 `experimental.cache_file`，原配置已有值不覆盖。**绝不能让内核在 `start` 阶段同步下载 `.srs`**——曾因 `geosite-cn` 远程下载 i/o timeout 直接打挂热重载。

`RouteRuleAction.block` / `DnsRuleAction.direct` 已删除（输出与 `reject` / `route` 逐字节相同），`fromId` 分别回退到 `reject` / `route`；新写入的 JSON 不会出现旧 id。

### 4.2 配置必须能被真实内核接受

- 所有 outbound 在进入配置前经过 `ProxyNode.sanitizeOutbound`，剥离 Clash-Meta 专有字段（如 `certificate_sha256`）。新增订阅解析逻辑时不要绕过它。
- **禁止生成指向不存在的 tag 的引用**：`selector` 成员、`urltest` 成员、规则 `outbound`、`route.final`、DNS 服务器 tag 都必须真实存在。最小配置只有 `direct` 时，不要强行注入 `proxy`。
- 分组增强模板的出站图必须保持单向、非嵌套：`app-* → connect → auto / region-* → 真实节点`，`final` 作为 `route.final` 兜底；urltest 只能包含真实节点，app 分组在 outbounds 中排在 region 分组之前，禁止任何环与反向引用。改动后用 `findOutboundGraphIssues()`（`lib/core/config/outbound_graph.dart`）校验。
- DNS/路由规则的顺序有意义（如 `sniff` → `hijack-dns` → 私有网段直连 → `clash_mode` → 用户规则 → `final`），改动前先读 `config_policy.dart` 与 `config_synthesizer.dart` 中的注释。
- 改模板、DNS/路由构建器或字段归一化后，必须跑 `flutter test test/builtin_template_test.dart`（真实内核校验）。Dart 层看不出 `dns.servers[].strategy` 这类非法字段，只有内核能拒绝。

### 4.3 状态与存储

- `AppController` 是全局低频状态的单一事实源：设置、订阅、活动配置、内核状态、生命周期与横幅都在这里。
- **高频状态分层，根节点不得监听 `AppController`**：`lib/main.dart` 只用 `ValueListenableBuilder<bool>` 监听 `darkModeListenable`；`MeridianShell` 的页面容器监听 `AppController` 处理设置 / 配置文件 / 生命周期变化；页面内的实时块再监听各自的子 Notifier。不要恢复「`ListenableBuilder` 包住整个 `MaterialApp`」的写法。
- 高频数据（流量波形、活动连接、请求 / DNS 计数、内存）归 `TelemetryNotifier`，内核日志归 `CoreLogNotifier`，节点延迟归 `NodeLatencyNotifier`。`AppController` 只保留门面 getter（`trafficHistory`、`connections`、`logs`、`latencyForTag` 等）。轮询、日志追加、测速**不得**调用 `AppController.notifyListeners()`；新增页面需要实时数据时监听对应子 Notifier，而不是扩大 `AppController` 的通知范围。
- 高频读数必须放在最小 `ListenableBuilder` 内，并在 `builder` 内部读取数据；在外层 build 读完再套监听会捕获旧值。列表 / 波形等大块再加 `RepaintBoundary`，把重绘限制在局部。
- 页面不要直接 `StorageService()`。必须用 `controller.storage`，否则会丢掉测试注入的 `overrideBaseDir`，读写宿主机真实用户目录。`TemplateDeployScreen` 已按这个方式实现。
- 持久化文件位于应用数据目录（macOS `~/Library/Application Support/dev.meridian.singbox`、Windows `%APPDATA%\dev.meridian.singbox`、Linux `$XDG_DATA_HOME/dev.meridian.singbox`、移动端由原生 `getDataDir` 提供）：`settings.json`、`profiles.json`、`active_profile.txt`、`generator_recipes.json`、`deploy_settings.json`、`system_proxy_journal.json`，运行目录为 `<base>/runtime`。
- 写 JSON 用「临时文件 + rename」的原子写法（`*.tmp`），新增持久化文件时沿用。
- 落盘失败不再向上抛：`StorageService` 的目录创建与所有 `save*` 只记录 `lastWriteError`（受管环境/杀软会拦截未签名程序写 `%APPDATA%`）。`main` 用 try/catch 兜住 `initialize`，异常时仍 `runApp` 并在主界面顶部显示可关闭的启动告警条，避免白屏。
- 会缓存表单或预览的 `StatefulWidget`（路由、模板部署、设置等）要在 `initState` 里 `controller.addListener(...)`、`dispose` 里移除，保证跨页面修改后立即同步。
- **系统代理接管必须先落盘再改系统**：`AppController._takeOverSystemProxy` 先 `captureSnapshot` 并把 `SystemProxyJournal(dirty: true, snapshot)` 原子写入 `system_proxy_journal.json`，确认 `storage.lastWriteError == null` 后才 `enable`；落盘失败直接拒绝接管。`_restoreSystemProxy` 恢复快照原值（不是只关代理），并在 `stopTunnel` 的 `finally` 里执行。启动时 `_recoverDanglingSystemProxy` 只在系统当前状态仍与快照一致时才自动恢复，用户手工改过就保留其设置。不要改回「只写 ProxyEnable=0 / mode=none」的旧实现——那会丢掉用户原有的代理服务器与绕过列表。
- **退出路径要覆盖信号**：`AppController.shutdown()` 是统一清理入口，窗口关闭（`AppLifecycleListener.onExitRequested`）与 POSIX `SIGTERM`/`SIGINT`（`ProcessSignalGuard`）都调用它；Windows 无法拦截进程终止，靠启动时的 journal 兜底。
- **控制面看门狗**：`CoreWatchdog` 在隧道连接期间每 5 秒探测 Clash API，连续 3 次 `unreachable` 就停核并恢复系统代理；`401/403` 视为存活（由遥测轮询单独提示）。看门狗随 `_startTelemetryPolling` 启动、随停核/热重载/切换 TUN 停止。
- **含凭据的落盘文件必须收紧权限**：`runtime-config.json`、`check-config.json`、`tun-config.json` 都带节点凭据与 Clash API secret，POSIX 桌面平台上写完要 `chmod 600`（外部进程引擎走 `SubprocessSingBoxEngine.writeConfigFile`，macOS TUN 助手走 `macos_tun_helper.dart`）。Windows 上 `%APPDATA%` 本身就是用户专属目录，不需要也不该为此拉起 `chmod`。新增写配置文件的路径时沿用，不要退回裸 `writeAsString`。
- **Clash API 的 CORS 白名单不匹配任何真实 origin，这是有意的**：`core/bridge/security.go` 的 `allowedClashOrigins()` 返回 `http://127.0.0.1` / `http://localhost` 两个无端口条目，而浏览器 origin 必然带端口，所以它实际语义是「无任何跨域来源」。不能把列表清空——sing-box 把空 `access_control_allow_origin` 当作 `"*"`，反而会放开全部来源。Dart 的 `http.Client` / `WebSocket` 不发 `Origin` 头、不走预检，App 自身控制面不受 CORS 影响；`TestStartAppliesCORSAllowListOnRealCore` 用真实内核守住该行为。

### 4.4 引擎抽象与选择

统一接口是 `lib/core/engine/sing_box_engine.dart`，实现有三个：

- `FfiSingBoxEngine` — 桌面内嵌；库路径在构造时解析一次（Go 核心启动时会 `chdir` 到 workDir，之后相对路径会失效）。
- `SubprocessSingBoxEngine` — 外部进程；只认显式路径和托管目录，禁止恢复 PATH 扫描。
- `MobileMethodChannelEngine` — Android/iOS 原生 VPN。

选择逻辑在 `AppController._resolveEngine()`：移动端宿主固定走 mobile；桌面 `auto` 优先 FFI，不可用再回退进程，最后仍返回 FFI（启动时会给出缺库错误）。测试里若要绕过 FFI 的 `Isolate.run`，把 `enginePreference` 设为 `externalProcess`。

### 4.5 平台差异

- 判断移动端用 `AppSettings.isMobileHost` / `effectiveMobilePlatform`，不要散落 `Platform.isAndroid || Platform.isIOS`。测试通过 `AppSettings.debugPlatformOverride` 注入平台，**必须在 `tearDown` 中复位为 `null`**。
- macOS TUN 需要真实 `euid 0`：通过一次性管理员授权安装 setuid-root 助手，之后普通用户启动。不要改回 `osascript` 直接运行核心——它只是认证用户，进程仍是 uid 501，创建 utun 会失败。
- TUN 助手加固（`lib/core/tun/macos_tun_helper.dart` + `core/cmd/tunhelper/main.go`）：安装/启动前校验目标是 **常规文件**（拒绝符号链接）、`uid 0`、`gid 0`、带 setuid 位；特权进程使用独立工作目录 `<base>/runtime/tun-helper`（拒绝符号链接、`chmod 700`），配置 `chmod 600`；Go 侧 `validatePrivilegedEnv` 再校验 `euid 0`、绝对路径、非符号链接；启动时传 `-parent-pid`，GUI 消失后助手自行退出，避免 root 孤儿进程一直持有 utun 与控制端口。
- Linux TUN 需要 root；Android/iOS 走系统 VPN 授权。
- **Android 分应用代理**：`AppSettings.perAppProxyMode`（`all` / `allowlist` / `disallowlist`）与 `perAppProxyPackages` 由 `AppController._syncEnginePaths` 同步到 `MobileMethodChannelEngine`，随 `startVpn` / `reloadVpn` 的 `perAppMode` / `perAppPackages` 参数下发；`BoxVpnService` 在 `VpnService.Builder` 上调用 `addAllowedApplication` / `addDisallowedApplication`。名单属于建立期参数，reload 时若名单变化必须重建 TUN。`allowlist` 必须至少命中一个已安装包（且排除自身包名），否则拒绝启动，不能退化为全局代理。
- Android 只读内核信息与原生能力经同一 `MethodChannel('dev.meridian.singbox/vpn')` 暴露：`getInstalledApps`（后台线程生成 48×48 PNG base64）、`getDeviceAbi`、`getBatteryOptimizationStatus`、`requestIgnoreBatteryOptimizations`。Dart 侧在非 Android 宿主上一律返回空 / false。`AndroidManifest.xml` 需要 `QUERY_ALL_PACKAGES` 与 `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS`。
- Sub-Store 的 WebView 仅 Windows 支持，其他平台显示「当前平台不支持内嵌 WebView（仅 Windows）」，不要新增跨平台 WebView 依赖。
- 系统代理实现按平台分派：macOS `networksetup`、Windows `reg`、Linux `gsettings`。

### 4.6 Sub-Store 与 OpenWrt

- `SubStoreService` 负责定位 Node、入口脚本和前端目录，启动前用 `PortInspector` 检查端口，退出时由 `main.dart` 优雅停止。健康检查实际顺序是 `/api/utils/env` → `/`。
- Sub-Store 的订阅和 token 存在它自己的数据目录，Meridian 不记录、不序列化任何密钥。
- `OpenWrtDeployer` 的密码只保存在本机 `deploy_settings.json`；SSH 密码通过 stdin/环境变量传递，不写入命令行参数、不写日志。Windows 用临时 `SSH_ASKPASS` 脚本，密码只经 `MERDIAN_SSH_PASSWORD` 环境变量传入。
- 托管核心目录由 `CoreDownloadService` 维护：`<base>/core`，仓库默认 `SagerNet/sing-box`，支持 Release/Alpha 双通道。

---

## 5. 代码与 UI 规范

### 5.1 Dart

- 遵循 `flutter_lints`；保持 2 空格缩进、尾随逗号、`const` 优先。`flutter analyze` 必须干净。
- `lib/core/` 是纯 Dart 领域层，不要 import `flutter/material.dart` 或任何 UI 页面；需要平台判断时用 `dart:io` / `AppSettings`。
- 业务逻辑放 `lib/core/`，页面只做展示与交互编排；可测试的纯逻辑（如 `route_editor.dart`）不要依赖 Flutter。
- 新增模型手写 `fromJson` / `toJson` / `copyWith`，不要引入代码生成。
- 库代码不要用 `print`；需要日志时通过 `AppController` 的日志入口或引擎日志。
- 注释解释「为什么」而非「做了什么」；涉及平台坑、字段兼容、顺序依赖的地方必须留注释。项目以中文注释和中文文案为主，专有名词保留英文。

### 5.2 UI 与主题

- 颜色/边框/阴影一律取 `MeridianColors`（`context.mc`）的 token，不要硬编码颜色；亮暗主题都要成立。
- 数字使用等宽 tabular figures；主强调色是信号蓝，绿色/橙色/红色只用于状态语义（延迟、告警、错误）。
- 桌面断点 `820px`：以上是侧边栏布局，以下是移动底部导航。移动端 4 项为控制台、策略组、配置、工具，二级页面通过 `Navigator.push` 进入。改动顶栏、导航或卡片后，验证 `360×800` 无溢出，并检查滚动到底后悬浮栏没有遮挡最后一项。
- Liquid Glass 的背景与边缘高光由 `lib/ui/theme/meridian_glass.dart` 统一绘制。控制台的连接主卡和当前出口使用折射层，遥测、图表与开关底板使用 `MeridianCardSurface.solid`，避免逐项采样背景。修改后运行 `flutter test test/liquid_glass_theme_test.dart test/window_chrome_test.dart test/dashboard_layout_test.dart test/android_layout_test.dart`。
- 控制台按内容区可用宽度与文字缩放决定是否并排展示连接区和常用开关，窄屏优先显示当前出口。点击出口进入策略组，点击配置名进入订阅与配置。布局、字体缩放和快捷入口由 `test/dashboard_layout_test.dart` 覆盖。
- 截图测试共用 `test/support/ui_fonts.dart` 加载系统字体和 Material 图标。`test/golden/pages/connected_light.png` 使用模拟流量展示已连接状态，Android 截图在初始化控制器和渲染时均使用移动平台判定。
- 桌面侧边栏分组：运行监控（控制台、策略组、实时连接、内核日志、DNS 查询）、配置与工具（订阅与配置、路由与 DNS、模板与部署、Sub-Store）、系统（核心设置）。**核心管理不再是独立入口**，已内嵌在「核心设置 · 界面与内核驱动」里（移动端只显示只读内核版本 / ABI 卡片）。
- 页面标题与导航名称统一为：控制台、策略组、实时连接、内核日志、DNS 查询、订阅与配置、路由与 DNS、核心设置、模板与部署、Sub-Store、工具。不要在不同页面给同一功能起不同名字。
- 统一流量文案：实时流量图标题用「实时流量」，徽章用「最近 60 秒」；节点页与导航用「策略组」；不要恢复旧的「节点矩阵」「实时吞吐示波器」「出站节点快速矩阵」。
- 「路由与 DNS」页有 5 个页签：DNS 设置、DNS 规则、路由策略、路由规则、规则集；DNS 与路由覆盖开关彼此独立，DNS 规则只受前者锁定，路由策略与路由规则只受后者锁定；远程/直连 DNS 与绕过大陆只在「路由与 DNS」编辑，核心设置里只保留跳转说明。「模板与部署」页有 3 个页签：配置生成器、路由草稿编辑、OpenWrt 部署。改页签结构时同步更新测试和本文件。

### 5.3 依赖与打包

- **不要引入会在 `ios/` / `macos/` 生成 CocoaPods `Podfile` 的第三方插件**（如 `path_provider`、`shared_preferences`、`url_launcher`）。路径、存储、系统代理、VPN 都用 `dart:io` 或项目自有 MethodChannel。
- 需要新依赖时先确认是纯 Dart 且体积可控；不要为了一个工具函数引入大型包。
- 生成物不入库：`native/*/libboxcore.*`、`native/macos/meridian-tun-helper`、`android/app/libs/boxcore.aar`、`ios/Frameworks/Boxcore.xcframework/`、`build/`、`dist/`、`tool/substore/node.exe`。

---

## 6. 测试注意事项

1. **`testWidgets` 的 fake-async 陷阱**：真实文件 IO、子进程、`Isolate.run`（FFI）在测试体内直接 `await` 会挂起。需要初始化 `AppController` 或写种子数据时，放到 `setUpAll`，或用 `await tester.runAsync(() async { ... })` 包裹。
2. **不要读写真实用户目录**：用 `StorageService(overrideBaseDir: <测试目录>)` 注入。`Directory.systemTemp.createTemp()` 在 `testWidgets` 内可能挂起（README 已记录），优先用固定测试目录或 `createTempSync`。
3. **平台覆盖要复位**：`AppSettings.debugPlatformOverride = TargetPlatform.android` 后，在 `tearDown` 里设回 `null`。
4. **Golden 是视觉契约**：只有有意改 UI 时才 `--update-goldens`，提交前检查图片 diff，避免把布局回归一起提交。测试环境字体有限，中文可能显示为方块，这是已知现象。
5. **配置类改动要过真实内核**：模板、DNS/路由、订阅字段清理，至少跑 `test/builtin_template_test.dart`；发布前用 `flutter test` 里的真实内核 start 用例做等效验证（`test/builtin_template_test.dart` 与 `test/config_policy_test.dart` 中的 start 用例，需要本机已有 `native/<平台>/boxcore.*`）。注意 `dart run tool/ffi_smoke.dart` 目前**无法执行**：脚本经 `package:meridian` 间接引入 `lib/core/models/app_settings.dart` 的 `package:flutter/foundation.dart`，`dart run` 下会报 `Dart library 'dart:ui' is not available on this platform`。脚本保留但不可直接运行；将来要修复，需先把 `TargetPlatform` 从 `app_settings.dart` 剥离，或把脚本改写成 `flutter test` 用例。
6. **新增页面/页签**：补一个 smoke-render 或 golden 用例，并确认窄屏不溢出。

提交前的最低验证：

```bash
flutter analyze
flutter test test/core_domain_test.dart test/builtin_template_test.dart test/route_editor_test.dart
# 若改了 UI，再跑对应页面测试与 golden
```

---

## 7. 提交与协作

- 使用 Conventional Commits：`feat(scope): 中文摘要`、`fix(scope): ...`、`refactor(scope): ...`、`test: ...`、`chore(scope): ...`。scope 用模块名（`build`、`core`、`config`、`template`、`substore`、`ui`、`routing` 等）。
- 一个提交只做一件事；行为变化附带测试；修 bug 时在提交正文说明触发条件和验证方式。
- 提交前跑 `flutter analyze` 和相关测试；配置/模板改动必须包含真实内核校验结果。
- 不要提交密钥、订阅链接、`deploy_settings.json`、Sub-Store 数据或任何本地运行时文件。
- 除非用户明确要求，不要 force-push，不要改写共享分支历史。
- 行为、命令或架构约束变化时，同步更新 `README.md` / `docs/` / 本文件。

### 7.1 推送与打包

**每次推送后必须打包**，用一条命令完成，不要手工敲 `git push` 再分别跑两个打包脚本：

```bash
bash scripts/push_and_package.sh                  # 默认：Windows + Android
bash scripts/push_and_package.sh --windows-only
bash scripts/push_and_package.sh --android-only
bash scripts/push_and_package.sh --force          # 无新提交/仅文档变更也打包
bash scripts/push_and_package.sh --dry-run        # 只打印步骤，不推送不构建
```

规则：

- **工作区必须干净**。不干净直接中止——否则包里的 commit 和实际代码对不上。
- **纯文档提交自动跳过打包**：只改了 `*.md`、`docs/**`、`LICENSE`、`.gitignore` 这类路径的提交只 push，不构建。要强制打包加 `--force`。
- **没有新提交时**（`main` 与 `origin/main` 一致）直接退出 0；要补打包加 `--force`。
- **落后或分叉时中止**，脚本不做自动 merge/rebase，交给人处理。
- **绝不 force-push**。push 用 `git push <remote> <branch>:<远端分支>`，远端与分支名取自 upstream 配置（worktree 里的临时分支通常 track 着 `origin/main`，按同名推会凭空造出远端分支）。

打包细节：

- 产物落在 `dist/windows/`（`Meridian-windows-x64-portable.zip`、`Meridian-setup.exe`、`Meridian-windows-x64.msi`、`manifest.txt`）和 `dist/android/`（`Meridian-android-release.apk`）。**`dist/` 不入库**。
- Windows 默认 `--skip-core --with-substore`，复用已构建的 `native/windows/boxcore.dll`，不重编 Go。**只有 `core/**` 有改动时才需要重编内核**；脚本会自动检测并改用 `--with-core`。
- Android 依赖 `android/app/libs/boxcore.aar`（gomobile 产物，不入库）。缺失时脚本会先跑 `bash scripts/ci_patch_gomobile.sh && bash scripts/build_core.sh android` 再 `bash scripts/build_android.sh --release`。
- **MSI 使用 WiX v6 构建**：`windows/packaging/Meridian.wxs` 已迁移至 WiX v6 语法，`scripts/package_windows.sh` 会自动探测 `WIX_EXE` / `PATH` / `C:\Program Files\WiX Toolset v6.0\bin\wix.exe` / `~/.dotnet/tools/wix.exe` 并以便携暂存目录（含 `boxcore.dll`、`substore/` 等）为输入生成 `Meridian-windows-x64.msi`；本机未安装 WiX v6 时跳过并告警。
- 脚本结束前会校验 `dist/` 下产物的 mtime 必须是本次运行产生的，并比对 `manifest.txt` 的 `commit:` 与当前 HEAD，防止把旧包当成本次结果报出去。

---

## 8. 已知坑位速查

| 症状 | 原因 / 处理 |
| --- | --- |
| `gomobile bind` 报 `unable to import bind` | gomobile v0.1.12 丢失 `GOPATH`/`GOMODCACHE`；先跑 `bash scripts/ci_patch_gomobile.sh` |
| Go 编译报 `linkname` 相关错误 | 缺 `badlinkname,tfogo_checklinkname0` 标签或 `-ldflags "-checklinkname=0"` |
| Android 构建卡在下载 NDK / 报缺 `source.properties` | `scripts/build_android.sh` 会钉住 `local.properties` 并校验 NDK；删除不完整 NDK 目录后重跑 |
| Gradle 卡在下载 `gradle-*-all.zip` | 使用 `scripts/build_android.sh`，复用 `MERDIAN_DEV_ENV/.gradle` 的本地发行版 |
| macOS 开 TUN 报 `Connect: operation not permitted` | 进程没有真实 `euid 0`；确认 setuid 助手已安装且权限为 `root:wheel` + `4755` |
| FFI 引擎找不到 `.dylib/.so/.dll` | 先 `bash scripts/build_core.sh host`；核心启动会 `chdir`，库路径只解析一次 |
| 内部配置看起来合法，sing-box 却拒绝 | 用真实内核校验；常见是 Clash 专有字段、非法 DNS 字段或不存在的 tag 引用 |
| `check config` 通过但启动报 `detour to an empty direct outbound makes no sense` | DNS server 的 `detour` 指向了没有任何拨号选项的 `direct` 出站；detour 在拨号器启动时才解析，`check` 抓不到。不要给 DNS 写 `detour: 'direct'`，模板自动 DNS 用 `config_policy.resolveDnsDetour` 判断（`test/builtin_template_test.dart` 有真实 start 用例） |
| `check config` 通过但启动报 `server not found` / `outbound not found` / `domain resolver not found` | `check` 完全不校验引用，悬空的 DNS 规则、路由规则、`dns.final`、`route.final`、`domain_resolver` 都只在 start 时报错。规则目标必须是配置里真实存在的 tag；验证改动要跑真实 start，不能只看 check |
| `dart run tool/ffi_smoke.dart` 报 `Dart library 'dart:ui' is not available on this platform` | 脚本经 `app_settings.dart` 间接引入 `package:flutter/foundation.dart`，`dart run` 无法加载 `dart:ui`。脚本无法直接运行，改用 `flutter test` 的真实内核 start 用例验证；详见「6. 测试注意事项」第 5 条 |
| 策略组里多出 `GLOBAL` | Clash API 自动注入的全局组；`displayGroups` 已过滤，不要在 UI 里重复展示 |
| Sub-Store 页空白 | 非 Windows 不支持内嵌 WebView；Windows 上检查 Node、`tool/substore/substore.js` 与端口占用 |
| Golden 中文变方块 | 测试字体限制，不是应用问题；基准图由 `ui_snapshot_test` 注册系统字体生成 |
| 测试挂起 | `testWidgets` 中 await 真实 IO / FFI；改用 `runAsync` / `setUpAll`，并检查 `overrideBaseDir` |
| 崩溃/强杀后整机断网，系统代理指向 `127.0.0.1:<旧端口>` | 上次接管系统代理后没走 `stopTunnel`。启动时 `_recoverDanglingSystemProxy` 会读 `system_proxy_journal.json`：系统状态仍与快照一致才自动恢复，否则保留用户修改。若 journal 损坏则视为未接管（不乱恢复）。 |
| 界面显示「已连接」但实际无法上网 | 控制面可能已失联。`CoreWatchdog` 连续 3 次（约 15 秒）探测不到 Clash API 会停核、恢复系统代理并报错；若仍显示已连接，检查 Clash API 端口与 secret 是否被外部实例占用。 |
| macOS 开启 TUN 报「TUN 助手校验失败：不是 setuid-root 常规文件」 | 安装路径被替换成符号链接/非 setuid 文件，或权限被改。删除 `<appSupport>/bin/meridian-tun-helper` 后重新开启 TUN，让 `ensureInstalled` 重新授权安装。 |
| 启动白屏（窗口纯白、无任何界面） | 数据目录写入被系统策略/杀软拦截时，`AppController.initialize` 里的 `saveSettings` 抛 `PathAccessException`，异常发生在 `runApp` 之前 → 只有窗口没有界面。现在 `main` 用 try/catch 兜底照常进入 UI，`StorageService` 写入失败只记录 `lastWriteError` 并在顶部显示可关闭告警条；根因仍需在安全软件/受管策略里放行 Meridian 对 `%APPDATA%\dev.meridian.singbox` 的写入 |
| Windows 上 `go test ./bridge` 报 `TestCheckStartClashAPIAndStop` FAIL（`testing.go: TempDir RemoveAll cleanup: unlinkat ... being used by another process`） | 既有基线问题，与改动无关：测试本体全部通过（内核启动、Clash API 应答、Stop 都成功），失败在 Go 测试框架清理临时目录时——内核 `chdir` 到 `t.TempDir()` 后锁住了该目录。已在未含改动的 `8ed44d3` 上实测对照确认。判断 Go 侧回归时以安全用例为准，不要把这个 FAIL 当成自己引入的问题。 |

---

## 9. 相关文档

- `README.md` — 功能、环境要求、平台限制与打包说明（部分段落可能滞后）。
- `docs/分组模板说明.md` — 分组增强模板的出站、DNS、路由结构与验证方式。
- `docs/template-example.json` — 完整模板示例。
- `tool/ffi_smoke.dart` — 真实内核端到端冒烟脚本（保留，但当前无法用 `dart run` 执行，见「6. 测试注意事项」第 5 条）。
- `.github/workflows/build.yml` — 发布流水线的唯一事实源。
