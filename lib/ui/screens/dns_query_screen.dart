import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models/dns_query_result.dart';
import '../../state/app_controller.dart';
import '../theme/meridian_theme.dart';
import '../widgets/meridian_components.dart';

/// DNS 查询页。
///
/// 职责：接收域名与记录类型，调用 [AppController.runDnsQuery] 经当前内核的
/// Clash API /dns/query 接口发起查询，并把答案 / 授权 / 附加记录渲染成可复制的表格。
/// 所有状态由 [AppController] 持有，本页只做展示与交互编排。
class DnsQueryScreen extends StatefulWidget {
  const DnsQueryScreen({super.key, required this.controller});

  final AppController controller;

  @override
  State<DnsQueryScreen> createState() => _DnsQueryScreenState();
}

class _DnsQueryScreenState extends State<DnsQueryScreen> {
  /// 支持的记录类型：与 sing-box DNS 查询常见类型保持一致，默认 A。
  static const List<String> _recordTypes = <String>[
    'A',
    'AAAA',
    'CNAME',
    'MX',
    'TXT',
    'NS',
    'SOA',
    'SRV',
    'PTR',
    'CAA',
    'HTTPS',
  ];

  final TextEditingController _domainCtrl = TextEditingController();
  String _recordType = 'A';

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    // 恢复上一次查询的输入，便于对同一域名重复查询不同类型。
    final lastDomain = widget.controller.dnsQueryLastDomain;
    if (lastDomain.isNotEmpty) {
      _domainCtrl.text = lastDomain;
    }
    final lastType = widget.controller.dnsQueryLastType;
    if (_recordTypes.contains(lastType)) {
      _recordType = lastType;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _domainCtrl.dispose();
    super.dispose();
  }

  void _onChange() {
    if (mounted) setState(() {});
  }

  Future<void> _submit() async {
    final domain = _domainCtrl.text.trim();
    if (domain.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('请输入要查询的域名')));
      return;
    }
    FocusScope.of(context).unfocus();
    await widget.controller.runDnsQuery(name: domain, type: _recordType);
  }

  Future<void> _copy(String text) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('已复制：${_ellipsis(text, 40)}')));
  }

  static String _ellipsis(String value, int max) {
    if (value.length <= max) return value;
    return '${value.substring(0, max)}…';
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = widget.controller;
    final hasResult = ctrl.dnsQueryResult != null;
    final hasError = ctrl.dnsQueryError != null;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianPageHeader(
            title: 'DNS 查询',
            subtitle: '通过当前内核的 Clash API 发起 DNS 解析，支持多种记录类型',
            badge: ctrl.isQueryingDns ? const MeridianPill(text: '查询中') : null,
            actions: [
              if (hasResult || hasError)
                OutlinedButton.icon(
                  onPressed: ctrl.isQueryingDns ? null : ctrl.clearDnsQuery,
                  icon: const Icon(Icons.clear_all_rounded, size: 16),
                  label: const Text('清空'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          _QueryCard(
            domainController: _domainCtrl,
            recordType: _recordType,
            recordTypes: _recordTypes,
            onRecordTypeChanged: (value) => setState(() => _recordType = value),
            isQuerying: ctrl.isQueryingDns,
            isConnected: ctrl.isConnected,
            onSubmit: _submit,
          ),
          const SizedBox(height: 14),
          _ResultArea(controller: ctrl, onCopy: _copy),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 输入卡：域名 + 记录类型 + 查询按钮
// -----------------------------------------------------------------------------

class _QueryCard extends StatelessWidget {
  const _QueryCard({
    required this.domainController,
    required this.recordType,
    required this.recordTypes,
    required this.onRecordTypeChanged,
    required this.isQuerying,
    required this.isConnected,
    required this.onSubmit,
  });

  final TextEditingController domainController;
  final String recordType;
  final List<String> recordTypes;
  final ValueChanged<String> onRecordTypeChanged;
  final bool isQuerying;
  final bool isConnected;
  final VoidCallback onSubmit;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final canSubmit = !isQuerying && isConnected;

    final field = TextField(
      controller: domainController,
      enabled: !isQuerying,
      textInputAction: TextInputAction.search,
      autocorrect: false,
      enableSuggestions: false,
      onSubmitted: (_) {
        if (canSubmit) onSubmit();
      },
      style: TextStyle(fontSize: 13, color: mc.inkPrimary),
      decoration: InputDecoration(
        labelText: '域名',
        hintText: '例如 example.com',
        prefixIcon: Icon(
          Icons.travel_explore_rounded,
          size: 16,
          color: mc.inkMuted,
        ),
      ),
    );

    final dropdown = DropdownButtonFormField<String>(
      isExpanded: true,
      initialValue: recordType,
      decoration: const InputDecoration(labelText: '记录类型'),
      icon: Icon(Icons.expand_more_rounded, size: 18, color: mc.inkMuted),
      items: [
        for (final type in recordTypes)
          DropdownMenuItem<String>(
            value: type,
            child: Text(
              type,
              style: TextStyle(
                fontSize: 13,
                color: mc.inkPrimary,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
      ],
      onChanged: isQuerying
          ? null
          : (value) {
              if (value != null) onRecordTypeChanged(value);
            },
    );

    final button = FilledButton.icon(
      onPressed: canSubmit ? onSubmit : null,
      icon: isQuerying
          ? SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: mc.accent,
              ),
            )
          : const Icon(Icons.search_rounded, size: 16),
      label: Text(isQuerying ? '查询中' : '查询'),
    );

    return MeridianCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const MeridianSectionHeader(title: '查询条件', icon: Icons.tune_rounded),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 560) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(flex: 3, child: field),
                    const SizedBox(width: 10),
                    SizedBox(width: 132, child: dropdown),
                    const SizedBox(width: 10),
                    button,
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  field,
                  const SizedBox(height: 10),
                  dropdown,
                  const SizedBox(height: 10),
                  Align(alignment: Alignment.centerRight, child: button),
                ],
              );
            },
          ),
          if (!isConnected) ...[
            const SizedBox(height: 12),
            _InlineNotice(
              icon: Icons.power_settings_new_rounded,
              message: '请先启动代理后再查询 DNS',
              tone: mc.warning,
            ),
          ],
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 结果区：加载 / 错误 / 空态 / 结果
// -----------------------------------------------------------------------------

class _ResultArea extends StatelessWidget {
  const _ResultArea({required this.controller, required this.onCopy});

  final AppController controller;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final result = controller.dnsQueryResult;
    final error = controller.dnsQueryError;

    if (controller.isQueryingDns) {
      return MeridianCard(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 30),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: mc.accent,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '正在查询…',
                style: TextStyle(fontSize: 13, color: mc.inkSecondary),
              ),
            ],
          ),
        ),
      );
    }

    if (error != null) {
      return MeridianCard(
        highlighted: true,
        highlightColor: mc.danger,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MeridianSectionHeader(
              title: '查询失败',
              icon: Icons.error_outline_rounded,
              iconColor: mc.danger,
            ),
            const SizedBox(height: 12),
            _InlineNotice(
              icon: Icons.error_outline_rounded,
              message: error,
              tone: mc.danger,
            ),
          ],
        ),
      );
    }

    if (result == null) {
      return const MeridianCard(
        child: MeridianEmptyState(
          icon: Icons.dns_outlined,
          title: '输入域名开始查询',
          subtitle: '选择记录类型后点击「查询」，解析结果会显示在这里',
        ),
      );
    }

    final hasRecords =
        result.answers.isNotEmpty ||
        result.authority.isNotEmpty ||
        result.additional.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ResultSummary(result: result),
        const SizedBox(height: 12),
        if (!hasRecords)
          const MeridianCard(
            child: MeridianEmptyState(
              icon: Icons.inbox_outlined,
              title: '无解析记录',
              subtitle: '该域名在当前记录类型下没有返回任何记录',
            ),
          )
        else ...[
          if (result.answers.isNotEmpty)
            _AnswerTable(
              title: '解析答案',
              icon: Icons.format_list_bulleted_rounded,
              answers: result.answers,
              onCopy: onCopy,
            ),
          if (result.authority.isNotEmpty) ...[
            if (result.answers.isNotEmpty) const SizedBox(height: 12),
            _AnswerTable(
              title: '授权记录（Authority）',
              icon: Icons.account_tree_outlined,
              answers: result.authority,
              onCopy: onCopy,
            ),
          ],
          if (result.additional.isNotEmpty) ...[
            if (result.answers.isNotEmpty || result.authority.isNotEmpty)
              const SizedBox(height: 12),
            _AnswerTable(
              title: '附加记录（Additional）',
              icon: Icons.add_circle_outline_rounded,
              answers: result.additional,
              onCopy: onCopy,
            ),
          ],
        ],
      ],
    );
  }
}

class _ResultSummary extends StatelessWidget {
  const _ResultSummary({required this.result});

  final DnsQueryResult result;

  @override
  Widget build(BuildContext context) {
    final question = <String>[
      if (result.questionName.isNotEmpty) result.questionName,
      if (result.questionType.isNotEmpty) result.questionType,
    ].join(' ');

    return MeridianCard(
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          _StatusBadge(status: result.status),
          MeridianPill(
            icon: Icons.help_outline_rounded,
            text: question.isEmpty ? '问题 -' : '问题 $question',
          ),
          MeridianPill(
            icon: Icons.dns_outlined,
            text: result.server.isEmpty ? '服务器 -' : '服务器 ${result.server}',
          ),
          MeridianPill(text: '答案 ${result.answers.length} 条'),
          if (result.authority.isNotEmpty)
            MeridianPill(text: '授权 ${result.authority.length} 条'),
          if (result.additional.isNotEmpty)
            MeridianPill(text: '附加 ${result.additional.length} 条'),
        ],
      ),
    );
  }
}

/// 状态徽章：NOERROR 用成功色，NXDOMAIN 用告警色，其余异常码用危险色。
class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  Color _tone(MeridianColors mc) {
    final s = status.toUpperCase();
    if (s == 'NOERROR') return mc.signalUp;
    if (s == 'NXDOMAIN') return mc.warning;
    if (s.isEmpty) return mc.inkMuted;
    return mc.danger;
  }

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final tone = _tone(mc);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: tone.withValues(alpha: 0.30)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            status.isEmpty ? 'UNKNOWN' : status,
            maxLines: 1,
            style: MeridianTheme.mono(
              size: 11,
              weight: FontWeight.w700,
              color: tone,
            ),
          ),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 答案表：宽屏表格 / 窄屏卡片，数据可点击复制
// -----------------------------------------------------------------------------

class _AnswerTable extends StatelessWidget {
  const _AnswerTable({
    required this.title,
    required this.icon,
    required this.answers,
    required this.onCopy,
  });

  final String title;
  final IconData icon;
  final List<DnsQueryAnswer> answers;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return MeridianCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MeridianSectionHeader(
            title: title,
            icon: icon,
            trailing: Text(
              '${answers.length} 条',
              style: TextStyle(fontSize: 11.5, color: mc.inkMuted),
            ),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 560) {
                return _WideTable(answers: answers, onCopy: onCopy);
              }
              return _NarrowList(answers: answers, onCopy: onCopy);
            },
          ),
        ],
      ),
    );
  }
}

class _WideTable extends StatelessWidget {
  const _WideTable({required this.answers, required this.onCopy});

  final List<DnsQueryAnswer> answers;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    final headerStyle = TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w600,
      color: mc.inkMuted,
      letterSpacing: 0.2,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              SizedBox(width: 72, child: Text('类型', style: headerStyle)),
              const SizedBox(width: 10),
              Expanded(flex: 3, child: Text('名称', style: headerStyle)),
              const SizedBox(width: 10),
              SizedBox(
                width: 64,
                child: Text(
                  'TTL',
                  style: headerStyle,
                  textAlign: TextAlign.right,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(flex: 4, child: Text('数据', style: headerStyle)),
              const SizedBox(width: 20),
            ],
          ),
        ),
        Divider(height: 1, thickness: 1, color: mc.borderSubtle),
        for (var i = 0; i < answers.length; i++)
          _WideRow(answer: answers[i], striped: i.isOdd, onCopy: onCopy),
      ],
    );
  }
}

class _WideRow extends StatelessWidget {
  const _WideRow({
    required this.answer,
    required this.striped,
    required this.onCopy,
  });

  final DnsQueryAnswer answer;
  final bool striped;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Tooltip(
      message: '点击复制该条数据',
      waitDuration: const Duration(milliseconds: 500),
      child: InkWell(
        onTap: () => onCopy(answer.data),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          color: striped ? mc.surfaceRecessed : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 72,
                child: MeridianPill(
                  text: answer.type.isEmpty ? '-' : answer.type,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: Text(
                  answer.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, color: mc.inkPrimary),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                width: 64,
                child: Text(
                  '${answer.ttl}',
                  textAlign: TextAlign.right,
                  style: MeridianTheme.tabular(size: 12, color: mc.inkSecondary),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 4,
                child: Text(
                  answer.data.isEmpty ? '-' : answer.data,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.copy_rounded, size: 13, color: mc.inkMuted),
            ],
          ),
        ),
      ),
    );
  }
}

class _NarrowList extends StatelessWidget {
  const _NarrowList({required this.answers, required this.onCopy});

  final List<DnsQueryAnswer> answers;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < answers.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _NarrowCard(answer: answers[i], onCopy: onCopy),
        ],
      ],
    );
  }
}

class _NarrowCard extends StatelessWidget {
  const _NarrowCard({required this.answer, required this.onCopy});

  final DnsQueryAnswer answer;
  final ValueChanged<String> onCopy;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Material(
      color: mc.surfaceRecessed,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: () => onCopy(answer.data),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: mc.borderSubtle),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  MeridianPill(text: answer.type.isEmpty ? '-' : answer.type),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      answer.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: mc.inkPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.copy_rounded, size: 13, color: mc.inkMuted),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                answer.data.isEmpty ? '-' : answer.data,
                style: MeridianTheme.mono(size: 12, color: mc.inkPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                'TTL ${answer.ttl}s',
                style: TextStyle(fontSize: 11, color: mc.inkMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// 行内提示条
// -----------------------------------------------------------------------------

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.icon,
    required this.message,
    required this.tone,
  });

  final IconData icon;
  final String message;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final mc = context.mc;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tone.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 15, color: tone),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.4,
                color: mc.inkSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
