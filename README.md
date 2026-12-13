# Meridian — 跨平台 sing-box GUI 客户端

Meridian 是一个基于 **Flutter 3.38 + Go 1.27** 的 sing-box v1.14.6 图形客户端，目标是覆盖 macOS、Windows、Linux、Android 与 iOS，提供订阅管理、节点测速、实时流量/连接/日志监控、系统代理与 TUN 开关。

核心设计是 **混合内核 + 统一控制面**：

- 桌面端：Go 编译为 `C shared library`，通过 `dart:ffi` 进程内加载（`libboxcore.dylib` / `.so` / `.dll`）；也可切换到外部 `sing-box` 可执行文件子进程模式。
- 移动端：`gomobile bind` 生成 `boxcore.aar` / `Boxcore.xcframework`，Android 使用 `VpnService`，iOS 使用 `NEPacketTunnelProvider`，避免 iOS 禁止子进程与内存限制问题。
- 控制面：所有平台共用 sing-box 的 `experimental.clash_api`（HTTP + WebSocket），用于策略组、节点选择、延迟测试、实时流量、连接管理与日志流。

## 功能

- **订阅与配置**：导入订阅链接（自动解析 `Subscription-Userinfo` 配额）、本地 JSON、Base64 订阅；支持 VLESS / VMess / Trojan / Shadowsocks / Hysteria2 / TUIC / 原生 sing-box JSON。
- **节点与测速**：策略组视图、节点列表、URL-test 延迟、离线 TCP RTT 回退测速、排序与搜索。
- **实时监控**：双通道实时流量、活跃 TCP/UDP 连接列表（可单条或全部断开）、核心日志流与等级过滤。
- **代理控制**：规则/全局/直连模式、一键系统代理（macOS `networksetup`、Windows `reg`、Linux `gsettings`）、TUN 模式配置与失败回滚。
- **跨端适配**：桌面侧边栏布局 + 移动底部导航布局，冷色铝合金浅色主题与深色航海主题。

## 平台支持矩阵

| 功能 | macOS | Windows | Linux | Android | iOS |
| --- | :---: | :---: | :---: | :---: | :---: |
| 内嵌核心（FFI / AAR / XCFramework） | ✅ | ✅ | ✅ | ✅ | ⚠️ 需先本地构建 |
| 外部 `sing-box` 进程模式 | ✅ | ✅ | ✅ | ❌ | ❌ |
| Clash API 控制面（策略组 / 测速 / 流量 / 连接 / 日志） | ✅ | ✅ | ✅ | ✅ | ⚠️ 未在真机验证 |
| 系统代理 | ✅ `networksetup` | ✅ `reg` | ✅ `gsettings` | ❌ | ❌ |
| TUN 模式 | ✅ setuid-root 助手 | ✅ 需管理员 | ⚠️ 需 root | ✅ `VpnService` | ⚠️ 需签名验证 |
| 内嵌 Sub-Store WebView | ❌ | ✅ `webview_windows` | ❌ | ❌ | ❌ |
| 核心下载（Release / Alpha 双通道） | ✅ | ✅ | ✅ | ❌ | ❌ |
| OpenWrt SSH 部署 | ✅ | ✅ | ✅ | ❌ | ❌ |
| 订阅导入 / 模板生成 / 路由与 DNS 编辑 | ✅ | ✅ | ✅ | ✅ | ✅ |
| 预编译包 | ⚠️ ad-hoc 签名 | ⚠️ MSI 待验证 | ✅ tar.gz | ⚠️ debug 签名 | ❌ 无 CI |

**iOS 为实验性支持**：`PacketTunnelProvider`、`Boxcore.xcframework` 与 App Group 已接入
`ios/Runner.xcodeproj`，`flutter build ios --release --no-codesign` 可编译；但
`ios/Frameworks/` 不入库（需先跑 `scripts/build_core.sh ios`），真机 VPN 授权与签名
仍需在 Apple Developer 账号下验证，且 CI 不覆盖 iOS。

## 目录结构

```
core/                 Go 桥接层（bridge/manager.go、cmd/ffi、mobile）
lib/core/             Dart 领域层（models、parser、config、clash_api、engine、system_proxy、storage）
lib/core/config/      运行配置合成、策略组解析与编辑、DNS 和路由策略
lib/state/            AppController 编排配置与内核生命周期，独立管理遥测、日志和节点延迟
lib/ui/              主题、Shell、Dashboard、节点、订阅、连接、日志、设置页面
macos/ windows/ linux/ android/ ios/   Flutter 原生工程
scripts/build_core.sh 各平台内核构建脚本
tool/ffi_smoke.dart   Dart FFI → sing-box → Clash API 端到端冒烟测试
test/                 单元测试、Widget 测试、Golden 截图测试
```

## 环境要求

- Flutter 3.38.4（Dart 3.10.3）
- Go 1.27+
- macOS 13+（本机 Xcode 27.0；项目 `MACOSX_DEPLOYMENT_TARGET = 12.0`）
- Android SDK / Xcode（分别用于 Android / iOS 构建）

> 本项目故意只使用纯 Dart 依赖（`ffi`、`http`、`crypto`、`collection`、`intl`）与项目原生 MethodChannel，避免引入会生成 Podfile 的第三方插件，因此不依赖 CocoaPods。

## 快速开始

```bash
cd <本仓库目录>

# 1. 构建桌面端内嵌核心（macOS；Linux/Windows 换成对应参数）
./scripts/build_core.sh macos

# 2. 安装 Dart 依赖
flutter pub get

# 3. 运行 macOS 桌面应用
flutter run -d macos

# 4. 构建发布/调试包
flutter build macos --debug
build/macos/Build/Products/Debug/Meridian.app
```

移动内核（按需）：

```bash
./scripts/build_core.sh android   # -> android/app/libs/boxcore.aar
./scripts/build_core.sh ios       # -> ios/Frameworks/Boxcore.xcframework
```

> 构建标签：`with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,badlinkname,tfogo_checklinkname0`；sing-box 版本通过 ldflags 注入 `1.14.6`。移动端使用 `github.com/sagernet/gomobile v0.1.12`（由 `core/tools.go` 的 tools build tag 固定），并已在本机验证生成 `boxcore.aar` 与 `Boxcore.xcframework`。构建脚本会自动 `unset ANDROID_NDK_HOME`，让 gomobile 使用 `ANDROID_HOME/ndk` 下最新的 side-by-side NDK。

## 测试

```bash
# Go 核心集成测试（真实启动 sing-box + Clash API；必须带 with_clash_api 标签）
cd core && go test -tags "with_gvisor,with_quic,with_dhcp,with_wireguard,with_utls,with_acme,with_clash_api,badlinkname,tfogo_checklinkname0" -ldflags "-checklinkname=0" ./bridge && cd ..

# Dart 单元测试（订阅解析、配置合成）
flutter test test/core_domain_test.dart

# Widget 测试（Shell 渲染）
flutter test test/widget_test.dart

# Golden 截图（1440×900 浅/深色仪表盘）
flutter test test/golden_test.dart --update-goldens
```

真实内核校验（**配置类改动必跑**）：`check config` 不校验悬空引用，指向不存在
server / outbound 的 DNS 规则、路由规则、`dns.final`、`route.final`、
`domain_resolver` 只有真正 `start` 才报错。先构建本机核心库再跑：

```bash
bash scripts/build_core.sh host
flutter test test/builtin_template_test.dart test/config_policy_test.dart
```

> 没有本机核心库时该组用例会**静默跳过**，测试全绿不代表配置被真实内核验证过。
>
> `tool/ffi_smoke.dart` 保留但**当前无法用 `dart run` 执行**：它经
> `app_settings.dart` 间接引入 `package:flutter/foundation.dart`，`dart run`
> 下会报 `Dart library 'dart:ui' is not available on this platform`。等效验证
> 请用上面的 `flutter test` 真实内核 start 用例。

## 开源协议

Meridian 以 **GNU General Public License v3.0 or later** 发布，详见
[LICENSE](LICENSE)；第三方软件声明见 [NOTICE](NOTICE)。

选择 GPL-3.0-or-later 的原因：Meridian 内嵌并分发
[sing-box](https://github.com/sagernet/sing-box)（v1.14.6，GPL-3.0-or-later）
编译出的动态库与移动端框架，二者构成 GPL 意义上的衍生作品，主协议必须与上游兼容。

> ⚠️ 随包分发的 **Sub-Store 后端是 AGPL-3.0**（前端为 GPL-3.0），与主体协议不同。
> 再分发含 Sub-Store 的 Windows 安装包时，AGPL-3.0 第 13 条随之适用。
> 详见 [NOTICE](NOTICE) 与 [tool/substore/README.md](tool/substore/README.md)。

### 上游致谢

- **[sing-box](https://github.com/sagernet/sing-box)** — Copyright (C) 2022 nekohasekai，
  GPL-3.0-or-later。Meridian 是基于 sing-box 内核的**独立第三方图形客户端**，
  与 sing-box 项目及其作者无隶属、无背书关系；sing-box 的名称与商标归其作者所有。
- **[sing](https://github.com/sagernet/sing)** — sing-box 的基础库，GPL-3.0-or-later。
- **[gomobile](https://github.com/sagernet/gomobile)** — 移动端绑定工具，BSD-3-Clause。
- **[Sub-Store](https://github.com/sub-store-org/Sub-Store)** — 订阅管理后端（AGPL-3.0）
  与前端（GPL-3.0）。Windows 安装包内嵌其官方未修改构建产物；Sub-Store 自身的
  订阅与 token 由其数据目录管理，Meridian 不记录、不序列化任何密钥。
- **Flutter / Dart** — Google 与 Dart 项目作者，BSD-3-Clause。

## CI 与出包

### PR 质量门禁（`.github/workflows/ci.yml`）

push 到 `main` 与每个 PR 都会跑：

| Job | Runner | 内容 |
| --- | --- | --- |
| `analyze` | ubuntu-latest | `flutter analyze --fatal-infos`（要求 0 error / 0 warning） |
| `dart-test` | ubuntu-latest | 领域单测 + Widget 测试（不含 golden，见下） |
| `golden` | **windows-latest** | golden / ui_snapshot / android_layout 基准图校验 |
| `go-test` | ubuntu-latest | `go test ./bridge`，带完整 build tags 与 `-checklinkname=0` |
| `real-core` | ubuntu-latest | 先 `build_core.sh linux`，再跑真实内核 start 校验 |

> golden job 必须在 Windows 上跑：`ui_snapshot_test.dart` 通过
> `C:\Windows\Fonts` 下的系统字体生成基准图，Linux / macOS runner 没有这些字体。

### 发布构建（`.github/workflows/build.yml`）

**仅在推送 `v*` 标签时触发**：

| 产物 | Runner | 说明 |
| --- | --- | --- |
| `Meridian-android.apk` | ubuntu-latest | JDK 17 + Android SDK 35 / NDK 28.2，patch gomobile 后构建 AAR 与 release APK |
| `Meridian-macos-<arch>.dmg` | macos-latest | 构建 dylib 与 release app，用 `hdiutil` 打包 DMG |
| `Meridian-windows-x64.msi` | windows-latest | MinGW 构建 DLL，WiX Toolset v6 打包 MSI |
| `Meridian-setup.exe` | windows-latest | Inno Setup 6 打包可安装 EXE |
| `Meridian-linux-x64.tar.gz` | ubuntu-22.04 | GTK3 构建，附带 `libboxcore.so`；钉在 22.04 以保证 glibc 兼容面 |
| `SHA256SUMS` + `*.sha256` | ubuntu-latest | 每个产物单独一份校验文件，另附汇总 |

工具链固定：Flutter `3.38.4`、Go `1.27.3`、JDK 17、Android SDK 35 / NDK `28.2.13676358`。

### 签名 Secrets（全部可选）

未配置任何 Secret 时构建照常成功，产物为未签名 / debug 签名状态，Release
说明会如实标注。配置后自动启用对应签名：

| 平台 | Secrets |
| --- | --- |
| Android | `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`、`ANDROID_STORE_PASSWORD` |
| macOS | `MACOS_CERT_BASE64`、`MACOS_CERT_PASSWORD`、`MACOS_SIGN_IDENTITY`、`APPLE_ID`、`APPLE_APP_SPECIFIC_PASSWORD`、`APPLE_TEAM_ID` |
| Windows | `WINDOWS_CERT_PFX_BASE64`、`WINDOWS_CERT_PASSWORD` |

> iOS 不在 CI 覆盖范围内：需要 Apple 签名证书与 Provisioning Profile，且
> `Boxcore.xcframework` 不入库（需先跑 `scripts/build_core.sh ios`）。
> 本地可执行 `flutter build ios --release --no-codesign` 验证编译。

## 配置生成器与版本迁移

在「模板与部署 → 配置生成器」选择一个方案，设置节点与分组、入站与 DNS、自动测速。窄屏可以在「方案参数」和「配置预览」之间切换。

在方案顶部选择「默认出站」。规则模式下，DNS 和路由共用下列域名优先级。遇到重叠时，以第一条终止匹配的规则为准。

| 默认出站 | 自动域名规则从先到后 | 未匹配时的路由与 DNS |
| --- | --- | --- |
| 默认代理 | 国内直连 → 自定义代理组 → 应用组 → 境外规则集 | `connect` 或 `proxy`，远程 DNS |
| 默认直连 | 自定义代理组 → 应用组 → 境外规则集 → 国内直连 | `direct`，直连 DNS |
| 独立兜底选择器 | 与默认代理相同 | 分组方案的 `final` 初始选择 `connect`，远程 DNS |

例如 `video.example.cn` 同时命中国内列表和自定义代理组，默认代理时直连，默认直连时走自定义代理组。只对启用且可用的规则分组。国内 IP 规则在域名规则之后处理，无可用节点时退回直连。开启 FakeIP 时，它只接管代理方向且已启用地址族的地址查询。运行时手动切换选择器不会重写 DNS 规则。

路由先执行嗅探和 DNS 劫持，再检查私网 IP、Clash 模式、局域网域名及广告。DNS 先精确匹配节点服务器域名并用直连 DNS 解析，再检查 Clash 模式、局域网和广告。局域网域名在规则模式下使用本地 DNS 和直连。开启「合并自定义规则」后，设置中手排的 DNS 和路由规则各自保序，优先于上表中的自动域名规则。高级 JSON 覆盖最后应用。

- **高级覆盖** 可调整日志、缓存等常用字段。切到「高级 JSON」可写任意配置片段，预览后再应用。例如 `{"log":{"level":"warn"},"ntp":{"enabled":false}}` 只覆盖两处设置。对象按键递归合并，数组整体替换并保留顺序，`null` 删除对应键。提供 `route.rules` 会替换整组规则，提供 `outbounds` 会替换订阅生成的全部出站。点击「保存方案」后，重新打开仍会应用覆盖。含密码或密钥的覆盖也会保存在本地方案文件中。
- **载入 JSON** 可粘贴完整原文，或选择已有的原生 JSON 配置。载入、手写或编辑路由后进入手动草稿模式，方案自动更新暂停。「编辑字段」仅修改草稿，「重新生成」需要确认。内置方案的「重置设置」恢复出厂参数和覆盖，自建方案恢复上次保存的版本。手动草稿独立保留。
- **检查与迁移** 可查看原始 JSON、迁移候选和本机应用后的结果。自动转换面向 sing-box 1.14.x 稳定版，覆盖可判定的旧 TUN 地址、DNS 地址、缓存字段及部分 block、dns 出站。请先核对 DNS 出站路径、缓存范围和路由顺序。版本未知、字段冲突、引用错误或内核校验失败时不会应用迁移。其他版本请参考 [sing-box 迁移指南](https://sing-box.sagernet.org/migration/) 手动处理。
- **回退原文** 在当前会话中保留最近一次替换前的草稿。迁移不会覆盖订阅、切换活动配置或启动隧道。需要长期保留时，请先保存副本。应用到本机时端口、TUN、控制接口等仍受本机设置管理。结构校验通过不能保证资源、网络和权限满足实际启动要求。iOS 主应用目前仅能检查 JSON 和引用，暂不支持自动应用迁移。

## OpenWrt 部署与 Sub-Store

- **一键部署**：通过 SSH 把生成的 `singbox.json` 推送到局域网 OpenWrt（默认 `root@192.168.31.1:/etc/sing-box/config.json`），支持连接测试、备份旧配置、远端 JSON 校验、启动 / 停止 / 重启 / 状态查询。密码仅保存在本机 `deploy_settings.json`，不写入日志。
- **平台适配**：macOS / Linux 优先使用 `sshpass`；Windows 使用 OpenSSH 的 `SSH_ASKPASS` 临时脚本（密码只经环境变量传递，不落盘）；两者缺失时回退到密钥认证并给出明确提示。


### 内嵌 Sub-Store（方案A）

Meridian 通过「Sub-Store」侧边栏页面把 [Sub-Store](https://github.com/sub-store-org/Sub-Store) 的完整前后端内嵌为本地服务：

- **随包运行时**：`tool/substore/` 提供 `substore.js`（官方 2.44.35 Node 后端 bundle）与预构建的 `frontend/`（Vue 前端 dist）。打包时 `scripts/package_windows.sh --with-substore` 会把它们连同便携 `node.exe` 一起拷入安装包的 `substore/` 子目录。
- **单端口托管**：`SubStoreService` 以 `node substore.js` 启动后端，并用 `SUB_STORE_BACKEND_MERGE=true` + `SUB_STORE_FRONTEND_PATH` + `SUB_STORE_FRONTEND_BACKEND_PATH=/` 让其 UI 与 `/api/` 在同一端口（默认 `3001`）服务；健康检查命中 `/api/utils/env`。
- **页面**：`Sub-Store` 页用 `webview_windows` 内嵌 `http://127.0.0.1:3001`，提供启动/停止/重启、端口与状态徽章、外部浏览器打开、进程日志控制台；未启动时显示「启动服务」空状态。
- **数据与安全**：Sub-Store 的订阅与 token 存储在其自身数据目录（`<appSupport>/substore`），Meridian 不记录、不序列化任何密钥。

打包命令（Windows，需 Flutter + Go + MinGW + Inno Setup）：

```bash
bash scripts/package_windows.sh --require-core --with-substore
```

产物位于 `dist/windows/`：`Meridian-setup.exe`、`Meridian-windows-x64-portable.zip`。`node.exe` 因体积较大不入库，`--with-substore` 会从本机 Node 安装或 `NODE_EXE` 指定路径自动拷贝。

## 已知限制

- macOS 的 utun 虚拟网卡要求进程具备 **真实 euid 0**。注意：`do shell script ... with administrator privileges` 只会"认证"用户，命令仍以登录用户（uid 501）身份运行，无法创建 utun（会报 `Connect: operation not permitted`）。Meridian 因此采用与 FlClash 相同的 **setuid-root 助手**方案：
  - 首次开启 TUN 时，把随包打包的 `native/macos/meridian-tun-helper` 复制到 `~/Library/Application Support/dev.meridian.singbox/bin/`，并通过一次管理员授权执行 `chown root:wheel && chmod 4755`，使其成为 setuid-root 可执行文件（仅首次或升级时才弹窗）。
  - 助手加固：安装/启动前校验目标为常规文件（拒绝符号链接）、`uid 0`、`gid 0` 且带 setuid 位；特权进程使用独立工作目录 `<runtime>/tun-helper`（拒绝符号链接、`chmod 700`），配置 `chmod 600`；启动时传入 GUI 的 pid，GUI 退出或被强杀后助手会自行收尾，不会留下持有 utun 的 root 孤儿进程。
  - 之后以普通用户身份直接启动该 setuid 助手：进程真实 uid 仍是 501、有效 uid 变为 0，因此能创建 utun；GUI 保持普通权限，并通过 Clash API 控制核心。
  - 因为助手真实 uid 仍为 501，停止时可直接 `kill`，无需再次授权。取消授权会自动回滚到普通 Mixed 代理。
  - Linux 仍需要以 root 运行；Android/iOS 通过系统 VPN 能力实现，需要在原生侧完成用户授权。
- iOS `PacketTunnelProvider`、`Boxcore.xcframework` 与 App Group 已接入 `ios/Runner.xcodeproj`，`flutter build ios --debug --no-codesign` 可生成含 `PacketTunnel.appex` 的应用包；真机 VPN 授权与签名配置仍需在 Apple Developer 账号下最终验证。本机未安装 CocoaPods，项目未使用任何依赖 Pod 的插件。
- Golden 截图测试使用 Flutter 测试字体，中文会显示为方块；真机/桌面应用使用系统字体，中文正常。
- 测试环境中 `Directory.systemTemp.createTemp()` 在 `testWidgets` 内会挂起，Widget/Golden 测试改用固定 `/tmp/merdian-*` 目录。
- `github.com/sagernet/gomobile` 的 `gomobile bind` 在调用 `gobind` 时只传递 `GOOS`/`CGO_ENABLED`，会丢失 `GOPATH`/`GOMODCACHE` 导致 `unable to import bind`。本机已在 `/tmp/gomobile-patched` 将 `cmd/gomobile/bind_iosapp.go` 与 `bind_androidapp.go` 的 `cmd.Env` 改为从 `os.Environ()` 继承后重建 `~/go/bin/gomobile`；CI 中由 `scripts/ci_patch_gomobile.sh` 自动完成同样处理。换机器手动构建移动端前也需执行该脚本。

## 设计语言

Meridian 采用「仪器控制台」视觉：冷色铝合金浅色画布（`#EEF2F6`）与深色航海底色（`#0B111B`），信号蓝（`#0F62FE` / `#3B82F6`）作为唯一强强调色；表格数字统一使用等宽 tabular figures。首页的 **信号链路（Inbound → Router → Outbound）** 与 **双通道实时流量** 是视觉与信息中心。
