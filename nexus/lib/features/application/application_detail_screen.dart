import 'package:flutter/material.dart';

import 'application.dart';

class ApplicationDetailScreen extends StatelessWidget {
  const ApplicationDetailScreen({
    super.key,
    required this.application,
    this.reviewerName,
    this.approverNames = const [],
    this.classroomName,
  });

  final StudentApplication application;

  /// 確認者（承認・却下した人）の名前。分からないときは null
  final String? reviewerName;

  /// これまでに承認した人の名前（承認した次数の順）。多段承認の申請でだけ表示する
  final List<String> approverNames;

  /// 教室使用届の教室名。分からないときは null（そのときは教室IDをそのまま出す）
  final String? classroomName;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(application.typeLabel)),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('ステータス'),
            trailing: Text(application.status.label),
          ),
          if (application.approvalProgressLabel.isNotEmpty)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('承認状況'),
              trailing: Text(application.approvalProgressLabel),
            ),
          if (application.isMultiStep && approverNames.isNotEmpty)
            _item(
              '承認者',
              [
                for (var i = 0; i < approverNames.length; i++)
                  '${i + 1}次: ${approverNames[i]}',
              ].join('\n'),
            ),
          _item('氏名', application.payload['applicantName']),
          _item('入力日', application.payload['inputDate']),
          for (final entry in application.payload.entries)
            if (!{'applicantName', 'inputDate'}.contains(entry.key))
              _item(_label(entry.key), _displayValue(entry.key, entry.value)),
          if (application.rejectionReason.isNotEmpty)
            _item('却下理由', application.rejectionReason),
          if (application.reviewerUserId != null)
            _item('確認者', reviewerName ?? '（不明）'),
        ],
      ),
    );
  }

  Widget _item(String label, String? value) {
    if (value == null || value.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: InputDecorator(
        decoration: InputDecoration(labelText: label),
        child: Text(value),
      ),
    );
  }

  String _label(String key) {
    const labels = {
      'absenceDate': '欠席日',
      'absenceDays': '欠席日数',
      'lateDate': '遅刻日',
      'lateArrival': '入室',
      'earlyLeaveDate': '早退日',
      'earlyLeaveTime': '退室',
      'classroomId': '教室',
      'usageDate': '使用日',
      'startMinute': '開始時刻',
      'endMinute': '終了時刻',
      'startHour': '開始時間',
      'endHour': '終了時間',
      'reason': '理由',
      'purpose': '使用目的',
      'jobNumber': '求人番号',
      'companyName': '会社名',
      'requiredDocuments': '必要書類・必要通数',
      'className': 'クラス',
      'attendanceNumber': '番号',
      'studentNumber': '学籍番号',
      'age': '年齢',
      'ticketType': '乗車券種類',
      'route': '使用区間',
      'periodStart': '使用開始日',
      'periodEnd': '使用終了日',
      'ticketCount': '使用枚数',
      'desiredJob': '希望職種名',
      'implementationDate': '実施日',
      'documents': '提出書類',
      'notes': '備考',
      'setCount': 'セット数',
      'details': '申請内容',
    };
    return labels[key] ?? key;
  }

  String _displayValue(String key, String value) {
    if (key == 'classroomId') return classroomName ?? value;
    if (key != 'startMinute' && key != 'endMinute') return value;
    final minutes = int.tryParse(value);
    if (minutes == null) return value;
    return '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
  }
}
