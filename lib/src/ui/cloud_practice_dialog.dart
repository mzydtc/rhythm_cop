import 'package:flutter/material.dart';

import '../services/account_client.dart';
import '../services/cloud_practice.dart';
import 'account_page.dart';

class CloudPracticeDialog extends StatefulWidget {
  const CloudPracticeDialog({
    super.key,
    required this.cloud,
    required this.statistics,
  });
  final CloudPractice cloud;
  final bool statistics;

  @override
  State<CloudPracticeDialog> createState() => _CloudPracticeDialogState();
}

class _CloudPracticeDialogState extends State<CloudPracticeDialog> {
  late Future<Json> _data = _load();

  Future<Json> _load({int? before, String? beforeId}) => widget.statistics
      ? widget.cloud.statistics()
      : widget.cloud.history(before: before, beforeId: beforeId);

  String _minutes(num ms) => '${(ms / 60000).toStringAsFixed(1)} 分钟';

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.statistics ? '云端练习统计' : '云端练习历史'),
    content: SizedBox(
      width: 470,
      height: 320,
      child: FutureBuilder<Json>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) return Text(accountError(snapshot.error!));
          final data = snapshot.requireData;
          if (widget.statistics) {
            final hits = data['hits'] as int;
            final rate = hits == 0
                ? '暂无数据'
                : '${(100 * (data['onTime'] as int) / hits).toStringAsFixed(1)}%';
            return ListView(
              children: [
                ListTile(
                  title: const Text('练习次数'),
                  trailing: Text('${data['sessions']}'),
                ),
                ListTile(
                  title: const Text('累计练习时长'),
                  trailing: Text(_minutes(data['durationMs'] as num)),
                ),
                ListTile(title: const Text('准时率'), trailing: Text(rate)),
              ],
            );
          }
          final entries = (data['entries'] as List).cast<Json>();
          if (entries.isEmpty && widget.cloud.pendingCount == 0) {
            return const Center(child: Text('暂无云端练习记录'));
          }
          final format = MaterialLocalizations.of(context);
          return ListView(
            children: [
              if (widget.cloud.pendingCount > 0)
                ListTile(
                  title: Text('待同步 ${widget.cloud.pendingCount} 条，刷新可重试'),
                ),
              for (final entry in entries)
                ListTile(
                  title: Text(entry['label'] as String),
                  subtitle: Text(
                    format.formatMediumDate(
                      DateTime.fromMillisecondsSinceEpoch(
                        (entry['endedAt'] as int) * 1000,
                      ),
                    ),
                  ),
                  trailing: Text(_minutes(entry['durationMs'] as num)),
                ),
              if (data['nextBefore'] != null)
                TextButton(
                  onPressed: () => setState(() {
                    _data = _load(
                      before: data['nextBefore'] as int,
                      beforeId: data['nextId'] as String,
                    );
                  }),
                  child: const Text('下一页'),
                ),
            ],
          );
        },
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => setState(() => _data = _load()),
        child: const Text('刷新'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('关闭'),
      ),
    ],
  );
}
