import 'package:flutter/material.dart';

import '../../core/engine/core_download_service.dart';
import '../../core/models/app_settings.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_motion.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';
import '../widgets/meridian_dialog.dart';

/// 核心下载页。
///
/// 职责：
///   * 展示本地已安装核心的版本、体积与安装时间；
///   * 并排展示 Release / Alpha 两条通道的最新发布，一键下载；
///   * 与远端最新版比对，提示是否已是最新；
///   * 允许修改核心来源仓库（默认官方 SagerNet/sing-box）。
class CoreDownloadScreen extends StatefulWidget {
  const CoreDownloadScreen({
    super.key,
    required this.controller,
    this.embedded = false,
  });

  final AppController controller;
  final bool embedded;

  @override
  State<CoreDownloadScreen> createState() => _CoreDownloadScreenState();
}

class _CoreDownloadScreenState extends State<CoreDownloadScreen> {
  late TextEditingController _repoCtrl;
  late TextEditingController _mirrorCtrl;
  late bool _viaProxy;

  InstalledCore? _installed;
  bool _hasBackup = false;
  Map<CoreChannel, CoreRelease?> _latest = const {};
  CoreUpdateStatus _updateStatus = CoreUpdateStatus.unknown;
  CoreReleaseSource? _source;

  bool _checking = false;

  /// 正在下载的通道。null 表示空闲。
  ///
  /// 进度必须按通道区分：两条通道并排渲染，若共用一份进度状态，
  /// 点 Release 下载时 Alpha 卡片也会跟着显示进度条。
  CoreChannel? _downloadingChannel;
  CoreDownloadProgress? _progress;
  String? _error;
  String? _notice;

  bool get _downloading => _downloadingChannel != null;

  @override
  void initState() {
    super.initState();
    final settings = widget.controller.settings;
    _repoCtrl = TextEditingController(
      text: settings.coreRepo.trim().isEmpty
          ? CoreDownloadService.defaultRepo
          : settings.coreRepo.trim(),
    );
    _mirrorCtrl =
        TextEditingController(text: settings.coreDownloadMirrorPrefix);
    _viaProxy = settings.coreDownloadViaProxy;
    _refreshInstalled();
  }

  @override
  void dispose() {
    _repoCtrl.dispose();
    _mirrorCtrl.dispose();
    super.dispose();
  }

  String get _repo {
    final raw = _repoCtrl.text.trim();
    return raw.isEmpty ? CoreDownloadService.defaultRepo : raw;
  }

  Future<void> _refreshInstalled() async {
    final dir = await widget.controller.resolveManagedCoreDir();
    final installed = await widget.controller.coreDownloader.inspect(dir);
    final hasBackup = widget.controller.coreDownloader.hasBackup(dir);
    if (!mounted) return;
    setState(() {
      _installed = installed;
      _hasBackup = hasBackup;
    });
    if (installed != null) {
      await _checkUpdate(silent: true);
    }
  }

  /// 每次下载前把当前设置同步给下载器，避免页面打开后改设置不生效。
  void _applyDownloadOptions() {
    final settings = widget.controller.settings;
    final downloader = widget.controller.coreDownloader;
    downloader.mirrorPrefix = settings.coreDownloadMirrorPrefix;
    downloader.viaProxy = settings.coreDownloadViaProxy;
    downloader.proxyPort = settings.mixedPort;
  }

  Future<void> _updateDownloadOptions({
    bool? viaProxy,
    String? mirrorPrefix,
  }) async {
    final settings = widget.controller.settings;
    final updated = settings.copyWith(
      coreDownloadViaProxy: viaProxy ?? settings.coreDownloadViaProxy,
      coreDownloadMirrorPrefix:
          mirrorPrefix ?? settings.coreDownloadMirrorPrefix,
    );
    await widget.controller.updateSettings(updated);
    if (!mounted) return;
    setState(() {
      _viaProxy = updated.coreDownloadViaProxy;
      if (mirrorPrefix != null && _mirrorCtrl.text != mirrorPrefix) {
        _mirrorCtrl.text = mirrorPrefix;
      }
    });
    _applyDownloadOptions();
  }

  /// 检查是否有新版本。
  ///
  /// [silent] 为 true 时不显示 loading 动画，用于初始化阶段的静默检测。
  Future<void> _checkUpdate({bool silent = false}) async {
    if (!mounted) return;
    if (!silent) setState(() => _checking = true);
    try {
      final downloader = widget.controller.coreDownloader;
      downloader.repo = _repo;
      final both = await downloader.fetchBothChannels();
      final latestRelease = both[CoreChannel.release];
      if (!mounted) return;
      setState(() {
        _latest = both;
        _source = downloader.lastSource;
        _updateStatus = downloader.compareVersion(
          _installed?.version ?? '',
          latestRelease,
        );
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '获取版本失败：$e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _download(CoreRelease release) async {
    if (_downloading) return;
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '下载 ${release.tag}',
      icon: Icons.download_rounded,
      message: '将从 GitHub 下载 ${release.channel.label} 通道的核心，'
          '覆盖当前托管目录下的核心文件。\n\n'
          '下载完成后需要重启隧道才会生效。',
      confirmLabel: '开始下载',
    );
    if (confirmed != true) return;

    setState(() {
      _downloadingChannel = release.channel;
      _error = null;
      _notice = null;
      _progress = null;
    });

    try {
      final dir = await widget.controller.resolveManagedCoreDir();
      final downloader = widget.controller.coreDownloader;
      downloader.repo = _repo;
      _applyDownloadOptions();
      final receipt = await downloader.downloadWithReceipt(
        release: release,
        managedDir: dir,
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      final verifyText = receipt.verified
          ? 'SHA256 校验通过'
          : '未取得官方校验值（已记录本地摘要）';
      setState(
        () => _notice = '已安装 ${release.tag}，$verifyText\n'
            'SHA256: ${receipt.sha256}',
      );
      await _refreshInstalled();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '下载失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _downloadingChannel = null;
          _progress = null;
        });
      }
    }
  }

  Future<void> _rollback() async {
    final confirmed = await showMeridianConfirmDialog(
      context,
      title: '回滚到上一版本',
      icon: Icons.restore_rounded,
      message: '将把托管目录里的备份核心恢复为正式二进制。\n\n'
          '回滚完成后需要重启隧道才会生效。',
      confirmLabel: '回滚',
    );
    if (confirmed != true) return;
    try {
      final dir = await widget.controller.resolveManagedCoreDir();
      final restored =
          await widget.controller.coreDownloader.rollback(dir);
      if (!mounted) return;
      if (restored == null) {
        setState(() => _error = '未找到可回滚的备份核心');
        return;
      }
      setState(() => _notice = '已回滚到上一版本核心，重启隧道后生效');
      await _refreshInstalled();
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = '回滚失败：$e');
    }
  }

  Future<void> _saveRepo() async {
    final ctrl = widget.controller;
    await ctrl.updateCoreRepo(_repo);
    await _checkUpdate();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('核心来源已切换为 $_repo')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    if (AppSettings.isMobileHost) return _buildMobileReadOnly(context);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!widget.embedded) ...[
          MeridianPageHeader(
            title: '核心管理',
            subtitle: '单独下载与更新 sing-box 核心，不依赖系统安装或 PATH 探测',
            badge: _statusBadge(mc),
            actions: [
              OutlinedButton.icon(
                onPressed: _checking || _downloading ? null : _checkUpdate,
                icon: _checking
                    ? const SizedBox(
                        width: 13,
                        height: 13,
                        child: CircularProgressIndicator(strokeWidth: 1.8),
                      )
                    : const Icon(Icons.refresh_rounded, size: 16),
                label: Text(_checking ? '检测中' : '检查更新'),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ] else ...[
          Row(
            children: [
              if (_statusBadge(mc) case final badge?) ...[
                badge,
                const SizedBox(width: 8),
              ],
              const Spacer(),
              OutlinedButton.icon(
                onPressed: _checking || _downloading ? null : _checkUpdate,
                icon: _checking
                    ? const SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh_rounded, size: 16),
                label: Text(_checking ? '检测中' : '检查更新'),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        MeridianAnimatedVisibility(
          visible: _error != null,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _Banner(message: _error ?? '', isError: true),
          ),
        ),
        MeridianAnimatedVisibility(
          visible: _notice != null,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _Banner(message: _notice ?? '', isError: false),
          ),
        ),
        MeridianAnimatedVisibility(
          visible: _source == CoreReleaseSource.htmlFallback,
          child: const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: _Banner(
              message: 'GitHub API 触发限流，已回退到发布页解析，'
                  '版本号仍可用但缺少发布时间',
              isError: false,
            ),
          ),
        ),
        _InstalledCard(
          installed: _installed,
          status: _updateStatus,
          latest: _latest[CoreChannel.release],
          downloader: widget.controller.coreDownloader,
          onOpenFolder: _installed == null ? null : _showPath,
          hasBackup: _hasBackup,
          onRollback: _hasBackup ? _rollback : null,
        ),
        const SizedBox(height: 16),
        for (final channel in CoreChannel.values) ...[
          _ChannelCard(
            channel: channel,
            release: _latest[channel],
            installedVersion: _installed?.version ?? '',
            downloader: widget.controller.coreDownloader,
            // 进度只属于正在下载的那个通道，另一张卡保持常态。
            busy: _downloadingChannel == channel,
            blocked: _downloading && _downloadingChannel != channel,
            progress: _downloadingChannel == channel ? _progress : null,
            checking: _checking,
            onCheckUpdate: _checking || _downloading ? null : _checkUpdate,
            onDownload: _download,
            onOpenUrl: _openUrl,
          ),
          if (channel != CoreChannel.values.last) const SizedBox(height: 12),
        ],
        const SizedBox(height: 16),
        _DownloadOptionsCard(
          viaProxy: _viaProxy,
          proxyPort: widget.controller.settings.mixedPort,
          mirrorController: _mirrorCtrl,
          onViaProxyChanged: _downloading
              ? null
              : (value) => _updateDownloadOptions(viaProxy: value),
          onApplyMirror: _downloading
              ? null
              : () => _updateDownloadOptions(
                    mirrorPrefix: _mirrorCtrl.text.trim(),
                  ),
        ),
        const SizedBox(height: 16),
        _SourceCard(
          controller: _repoCtrl,
          onSave: _downloading ? null : _saveRepo,
          onReset: () {
            _repoCtrl.text = CoreDownloadService.defaultRepo;
            _saveRepo();
          },
        ),
      ],
    );
    if (widget.embedded) {
      return content;
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: content,
    );
  }

  /// 移动端只读内核信息：内核随安装包（gomobile）分发，无法在应用内替换。
  Widget _buildMobileReadOnly(BuildContext context) {
    final mc = context.mc;
    final status = widget.controller.engineStatus;
    final version =
        status.coreVersion.isEmpty ? '随应用打包' : status.coreVersion;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianPageHeader(
            title: '核心管理',
            subtitle: '移动端内核随安装包分发，仅展示只读版本信息',
          ),
          const SizedBox(height: 16),
          MeridianCard(
            radius: 12,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MeridianSectionHeader(
                  icon: Icons.memory_rounded,
                  iconColor: mc.accent,
                  title: '内置 sing-box 内核',
                ),
                const SizedBox(height: 12),
                _MobileInfoLine(label: '驱动', value: status.driverName),
                const SizedBox(height: 8),
                _MobileInfoLine(label: 'sing-box', value: version),
                const SizedBox(height: 8),
                FutureBuilder<String>(
                  future: widget.controller.mobileEngine.getDeviceAbi(),
                  builder: (context, snapshot) => _MobileInfoLine(
                    label: 'ABI',
                    value: snapshot.data?.isNotEmpty == true
                        ? snapshot.data!
                        : '由原生端提供',
                  ),
                ),
                const SizedBox(height: 8),
                const _MobileInfoLine(
                  label: '编译特性',
                  value:
                      'with_clash_api · with_gvisor · with_quic · with_utls · with_wireguard',
                ),
                const SizedBox(height: 12),
                Text(
                  '下载、替换与回滚按钮在移动端不可用。',
                  style: TextStyle(fontSize: 12, color: mc.inkMuted),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget? _statusBadge(MeridianColors mc) {
    if (_downloading) {
      return MeridianPill(
        text: '下载中',
        fg: mc.accent,
        bg: mc.accentSoft,
      );
    }
    if (_installed == null) {
      return MeridianPill(
        text: '未安装',
        fg: mc.inkMuted,
        dotColor: mc.inkMuted,
      );
    }
    return switch (_updateStatus) {
      CoreUpdateStatus.upToDate => MeridianPill(
          text: '已是最新',
          fg: mc.signalUp,
          bg: mc.signalUpSoft,
          dotColor: mc.signalUp,
        ),
      CoreUpdateStatus.updateAvailable => MeridianPill(
          text: '有新版本',
          fg: mc.warning,
          bg: mc.warningSoft,
          dotColor: mc.warning,
        ),
      CoreUpdateStatus.unknown => MeridianPill(
          text: '已安装',
          fg: mc.inkSecondary,
          dotColor: mc.inkSecondary,
        ),
    };
  }

  void _showPath() {
    final path = _installed?.path;
    if (path == null) return;
    showDialog<void>(
      context: context,
      builder: (ctx) => MeridianDialog(
        title: '核心路径',
        icon: Icons.folder_open_rounded,
        maxWidth: 460,
        content: SelectableText(
          path,
          style: MeridianTheme.mono(size: 12, color: ctx.mc.inkPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  void _openUrl(String url) {
    // 页面内不自带 URL 打开能力，交由外部浏览器处理（由 shell 层提供）。
    showDialog<void>(
      context: context,
      builder: (ctx) => MeridianDialog(
        title: '发布页地址',
        icon: Icons.link_rounded,
        maxWidth: 460,
        content: SelectableText(
          url,
          style: MeridianTheme.mono(size: 12, color: ctx.mc.inkPrimary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final fg = isError ? mc.danger : mc.signalUp;
    final bg = isError ? mc.dangerSoft : mc.signalUpSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Icon(
            isError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
            size: 16,
            color: fg,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12, color: mc.inkPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _InstalledCard extends StatelessWidget {
  const _InstalledCard({
    required this.installed,
    required this.status,
    required this.latest,
    required this.downloader,
    required this.onOpenFolder,
    this.hasBackup = false,
    this.onRollback,
  });

  final InstalledCore? installed;
  final CoreUpdateStatus status;
  final CoreRelease? latest;
  final CoreDownloadService downloader;
  final VoidCallback? onOpenFolder;
  final bool hasBackup;
  final VoidCallback? onRollback;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final hasCore = installed != null;

    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      highlighted: hasCore && status == CoreUpdateStatus.updateAvailable,
      highlightColor: mc.warning,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            icon: Icons.memory_rounded,
            iconColor: mc.accent,
            title: '本地核心',
            trailing: hasCore
                ? TextButton(
                    onPressed: onOpenFolder,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      '查看路径',
                      style: TextStyle(fontSize: 12),
                    ),
                  )
                : null,
          ),
          const SizedBox(height: 12),
          if (!hasCore)
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 16,
              ),
              decoration: BoxDecoration(
                color: mc.surfaceRecessed,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.download_rounded,
                    size: 16,
                    color: mc.inkMuted,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      '尚未安装核心，请从下方任一通道下载',
                      style: TextStyle(fontSize: 12, color: mc.inkMuted),
                    ),
                  ),
                ],
              ),
            )
          else
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      installed!.version.isEmpty
                          ? '未知版本'
                          : 'v${installed!.version}',
                      style: MeridianTheme.mono(
                        size: 16,
                        weight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    MeridianPill(
                      text: _formatSize(installed!.sizeBytes),
                      fg: mc.inkSecondary,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  installed!.path,
                  maxLines: 2,
                  style: MeridianTheme.mono(
                    size: 12,
                    color: mc.inkMuted,
                  ),
                ),
                if (status == CoreUpdateStatus.updateAvailable &&
                    latest != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    '可更新至 v${latest!.version}（${latest!.tag}）',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: mc.warning,
                    ),
                  ),
                ],
                if (hasBackup && onRollback != null) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: onRollback,
                      icon: const Icon(Icons.restore_rounded, size: 16),
                      label: const Text(
                        '回滚到上一版本',
                        style: TextStyle(fontSize: 12),
                      ),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        minimumSize: const Size(0, 32),
                      ),
                    ),
                  ),
                ],
              ],
            ),
        ],
      ),
    );
  }

  static String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB'];
    var value = bytes / 1024.0;
    var i = 0;
    while (value >= 1024 && i < units.length - 1) {
      value /= 1024;
      i++;
    }
    return '${value.toStringAsFixed(1)} ${units[i]}';
  }
}

class _ChannelCard extends StatelessWidget {
  const _ChannelCard({
    required this.channel,
    required this.release,
    required this.installedVersion,
    required this.downloader,
    required this.busy,
    required this.progress,
    required this.onDownload,
    required this.onOpenUrl,
    this.blocked = false,
    this.checking = false,
    this.onCheckUpdate,
  });

  final CoreChannel channel;
  final CoreRelease? release;
  final String installedVersion;
  final CoreDownloadService downloader;
  /// 本通道正在下载。
  final bool busy;

  /// 另一条通道正在下载，本通道的下载按钮需禁用（核心目录只有一份）。
  final bool blocked;

  final bool checking;
  final VoidCallback? onCheckUpdate;
  final CoreDownloadProgress? progress;
  final void Function(CoreRelease) onDownload;
  final void Function(String) onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final isAlpha = channel == CoreChannel.alpha;
    final tint = isAlpha ? mc.warning : mc.accent;
    final rel = release;

    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  isAlpha ? Icons.science_rounded : Icons.verified_rounded,
                  size: 16,
                  color: tint,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                channel.label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: mc.inkPrimary,
                ),
              ),
              const SizedBox(width: 8),
              MeridianPill(
                text: channel.description,
                fg: mc.inkMuted,
                mono: false,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (rel == null)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '未获取到该通道的发布信息',
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: onCheckUpdate,
                  icon: checking
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh_rounded, size: 16),
                  label: Text(checking ? '检测中' : '检查更新'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 32),
                  ),
                ),
              ],
            )
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  rel.tag,
                  style: MeridianTheme.mono(
                    size: 16,
                    weight: FontWeight.w600,
                    color: mc.inkPrimary,
                  ),
                ),
                const SizedBox(width: 12),
                if (rel.publishedAt != null)
                  Text(
                    _formatDate(rel.publishedAt!),
                    style: TextStyle(fontSize: 12, color: mc.inkMuted),
                  ),
                const Spacer(),
                if (installedVersion.isNotEmpty &&
                    downloader.compareVersion(installedVersion, rel) ==
                        CoreUpdateStatus.upToDate)
                  MeridianPill(
                    text: '当前版本',
                    fg: mc.signalUp,
                    bg: mc.signalUpSoft,
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (busy && progress != null) ...[
              LinearProgressIndicator(
                value: progress!.totalBytes > 0 ? progress!.ratio : null,
                minHeight: 6,
                borderRadius: BorderRadius.circular(999),
                backgroundColor:
                    Theme.of(context).colorScheme.secondaryContainer,
                color: tint,
              ),
              const SizedBox(height: 8),
              Text(
                progress!.label,
                style: MeridianTheme.mono(size: 12, color: mc.inkMuted),
              ),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.icon(
                  onPressed: busy || blocked ? null : () => onDownload(rel),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: Text(
                    blocked ? '其他通道下载中' : '下载安装',
                  ),
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 34),
                    backgroundColor: tint,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: () => onOpenUrl(rel.htmlUrl),
                  icon: const Icon(Icons.open_in_new_rounded, size: 16),
                  label: const Text('发布页'),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(0, 34),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static String _formatDate(DateTime d) {
    final local = d.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
        '${local.day.toString().padLeft(2, '0')}';
  }
}

class _MobileInfoLine extends StatelessWidget {
  const _MobileInfoLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: mc.inkSecondary),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
          ),
        ),
      ],
    );
  }
}

/// 下载选项：走本机代理 + GitHub 镜像加速前缀。
class _DownloadOptionsCard extends StatelessWidget {
  const _DownloadOptionsCard({
    required this.viaProxy,
    required this.proxyPort,
    required this.mirrorController,
    required this.onViaProxyChanged,
    required this.onApplyMirror,
  });

  final bool viaProxy;
  final int proxyPort;
  final TextEditingController mirrorController;
  final ValueChanged<bool>? onViaProxyChanged;
  final VoidCallback? onApplyMirror;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            icon: Icons.download_for_offline_rounded,
            iconColor: mc.accent,
            title: '下载选项',
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '通过当前代理下载',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '经本机 Mixed 入站 127.0.0.1:$proxyPort 访问 GitHub',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.5,
                        color: mc.inkSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: viaProxy,
                onChanged: onViaProxyChanged,
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: mirrorController,
            style: MeridianTheme.mono(size: 12),
            decoration: const InputDecoration(
              labelText: '自定义 GitHub 镜像加速前缀（可选）',
              hintText: 'https://ghproxy.net/',
              isDense: true,
            ),
            onSubmitted: (_) => onApplyMirror?.call(),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: OutlinedButton(
              onPressed: onApplyMirror,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: const Size(0, 32),
              ),
              child: const Text('应用镜像前缀'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.controller,
    required this.onSave,
    required this.onReset,
  });

  final TextEditingController controller;
  final VoidCallback? onSave;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      radius: 12,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            icon: Icons.link_rounded,
            iconColor: mc.accent,
            title: '核心来源',
          ),
          const SizedBox(height: 12),
          Text(
            'GitHub 仓库，格式 owner/repo。默认官方 '
            '${CoreDownloadService.defaultRepo}，可改为镜像或 fork。',
            style: TextStyle(
              fontSize: 12,
              height: 1.5,
              color: mc.inkMuted,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: controller,
                  style: MeridianTheme.mono(size: 12),
                  decoration: const InputDecoration(
                    hintText: 'SagerNet/sing-box',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: onReset,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 36),
                ),
                child: const Text('恢复默认'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: onSave,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 36),
                ),
                child: const Text('应用'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
