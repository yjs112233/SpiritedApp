/// QianClouds 服务协议与使用须知弹窗（App 端）
///
/// 对应订阅流程底部「阅读并同意《QianClouds服务说明》」中的详情弹窗。
library;

import 'package:flutter/material.dart';

import '../theme.dart';

/// 弹出服务说明弹窗（只读展示，点「我知道了」关闭）。
Future<void> showServiceNotes(BuildContext context) {
  return showDialog(
    context: context,
    builder: (_) => const _ServiceNotesDialog(),
  );
}

/// 服务说明三要点
const List<Map<String, String>> _kNotePoints = [
  {
    'title': '合规安全通道',
    'desc': '本产品基于官方API开发，不提供任何绕过官方限速的破解服务。您的实际传输速度和单文件大小上限，取决于您在对应云盘的官方会员权益以及QianClouds的通过权益。'
  },
  {
    'title': '按量消耗配额，透明计费',
    'desc': '数据传输（上传/下载/同步/备份等）按实际流量 1:1 消耗配额（如传输 1GB 文件，扣除 1GB 配额）。配额包支持随时叠加购买。'
  },
  {
    'title': '受官方接口稳定性影响',
    'desc': '云存储服务受各平台政策及接口波动影响，偶尔可能出现连接延迟，我们会第一时间跟进适配。'
  }
];

/// 各云盘传输限制对照表
const List<List<String>> _kLimitRules = [
  ['阿里云盘', '受官方第三方权益包限制', '需在阿里云盘官方开通第三方应用流量包'],
  ['123云盘', '官方会员上限 (10GB)', '受您 123云盘 官方会员等级影响'],
  ['百度网盘', '官方SVIP上限 (20GB)', '受您 百度网盘 官方SVIP等级影响'],
  ['115网盘', '受 QianClouds 订阅权益限制', '受115官方权益及本站通过权益影响'],
  ['夸克网盘', '受 QianClouds 订阅权益限制', '受夸克官方权益及本站通过权益影响'],
  ['迅雷网盘', '受 QianClouds 订阅权益限制', '受迅雷官方权益及本站通过权益影响'],
  ['OneDrive', '受 QianClouds 订阅权益限制', '受Onedrive官方权益及本站通过权益影响'],
  ['光鸭', '受 QianClouds 订阅权益限制', '受光鸭官方权益及本站通过权益影响'],
];

class _ServiceNotesDialog extends StatelessWidget {
  const _ServiceNotesDialog();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: SizedBox(
        height: MediaQuery.of(context).size.height * 0.75,
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 20, 20, 12),
              child: Text(
                'QianClouds 服务协议与使用须知',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: _buildBody(),
              ),
            ),
            const Divider(height: 1, color: AppColors.border),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('我知道了', style: TextStyle(color: AppColors.primary)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    TextSpan bold(String s) => TextSpan(
          text: s,
          style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.textMain),
        );
    Widget text(String s) => Text(s,
        style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        text('请您在订阅前了解我们的服务机制。QianClouds 致力于提供合规、安全的云端数据备份与同步通道：'),
        for (final p in _kNotePoints) ...[
          const SizedBox(height: 10),
          Text(p['title']!,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textMain)),
          const SizedBox(height: 3),
          text(p['desc']!),
        ],
        const Divider(height: 28, color: AppColors.border),
        text('感谢您选择 QianClouds。为了让您获得最佳的数据备份与同步体验，并保障您的账号安全，请仔细阅读以下服务说明：'),
        const SizedBox(height: 10),
        const Text('一、 服务定位与安全机制',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textMain)),
        const SizedBox(height: 3),
        text('QianClouds 是一款纯云端的多云存储数据资产安全服务平台，通过各云盘官方授权的 API 接口为您提供文件备份、同步与传输服务。'),
        Text.rich(TextSpan(children: [
          bold('不破解、不存数据：'),
          const TextSpan(
              text: '我们绝不提供任何绕过云存储官方限制或破解会员权益的服务。QianClouds 仅作为数据传输通道，不私自存储您的任何文件内容，保障您的隐私安全。'),
        ]), style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub)),
        Text.rich(TextSpan(children: [
          bold('速度与权限规则：'),
          const TextSpan(
              text: 'QianClouds 提供传输通道和带宽配额，但具体的下载/上传速度以及单文件大小限制，需遵循您所在云盘的官方规则。若需提升传输速度或解除大文件限制，请前往对应云盘官方购买相关权益。'),
        ]), style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub)),
        const SizedBox(height: 10),
        const Text('二、 计费与配额消耗规则',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textMain)),
        const SizedBox(height: 3),
        Text.rich(TextSpan(children: [
          bold('配额消耗逻辑：'),
          const TextSpan(
              text: '在您使用产品的备份、同步、上传或下载等传输功能时，系统将按文件实际大小，1:1 消耗您的数据传输配额。（例如：成功传输一个 5GB 的视频，将扣除 5GB 配额）。'),
        ]), style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub)),
        Text.rich(TextSpan(children: [
          bold('配额有效期：'),
          const TextSpan(
              text: '所有订阅许可均按年计费。配额包支持重复购买且叠加使用，配额包自购买之日起有效期为 1 年，到期未使用完的配额将自动清零。'),
        ]), style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub)),
        Text.rich(TextSpan(children: [
          bold('任务重试提示：'),
          const TextSpan(
              text: '如因网络波动或接口异常导致任务失败并自动重试，自动重试不会消耗你的配额，仅当文件传输成功后扣减配额。但为了传输可靠性，建议您在进行大批量数据同步前，先使用少量文件测试通道连通性。'),
        ]), style: const TextStyle(fontSize: 12.5, height: 1.6, color: AppColors.textSub)),
        const SizedBox(height: 10),
        const Text('三、 各大云盘传输限制对照表',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textMain)),
        const SizedBox(height: 3),
        text('为避免因官方规则调整带来的误解，以下为目前各云盘在第三方工具（即本平台）调用时的常见限制参考。具体限制以云盘官方最新政策为准。'),
        const SizedBox(height: 8),
        _buildLimitTable(),
        const SizedBox(height: 8),
        text('若您遇到提示"文件过大"或"限速"，通常是由于云盘官方限制了非会员或第三方调用权限，建议检查您在该云盘的官方会员状态。'),
      ],
    );
  }

  Widget _buildLimitTable() {
    return Table(
      border: TableBorder.all(color: AppColors.border, width: 0.5),
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      columnWidths: const <int, TableColumnWidth>{
        0: FixedColumnWidth(70),
        1: FlexColumnWidth(1.1),
        2: FlexColumnWidth(1.4),
      },
      children: [
        TableRow(
          decoration: BoxDecoration(color: AppColors.primaryLight),
          children: const [
            _LimitCell('云盘平台', header: true),
            _LimitCell('单文件大小限制\n（第三方API）', header: true),
            _LimitCell('传输速度影响说明', header: true),
          ],
        ),
        for (final row in _kLimitRules)
          TableRow(
            children: [
              _LimitCell(row[0]),
              _LimitCell(row[1]),
              _LimitCell(row[2]),
            ],
          ),
      ],
    );
  }
}

/// 云盘限制对照表单元格
class _LimitCell extends StatelessWidget {
  const _LimitCell(this.text, {this.header = false});

  final String text;
  final bool header;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 10.5,
          height: 1.4,
          fontWeight: header ? FontWeight.w600 : FontWeight.normal,
          color: header ? AppColors.textMain : AppColors.textSub,
        ),
      ),
    );
  }
}
