import 'package:flutter/material.dart';

import 'application.dart';
import 'application_mono.dart';

/// 申請の詳細をポップアップで開く
Future<void> showApplicationDetailDialog(
  BuildContext context, {
  required StudentApplication application,
  String? reviewerName,
  List<String> approverNames = const [],
  String? classroomName,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => ApplicationDetailDialog(
      application: application,
      reviewerName: reviewerName,
      approverNames: approverNames,
      classroomName: classroomName,
    ),
  );
}

/// 申請の詳細ポップアップ。「申請者」「申請内容」「承認」の3つに区切り、
/// 「項目名 | 内容」の表のように並べる（モノトーン）
class ApplicationDetailDialog extends StatelessWidget {
  const ApplicationDetailDialog({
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

  static const _applicantKeys = {'applicantName', 'inputDate'};

  @override
  Widget build(BuildContext context) {
    final applicant = <(String, String)>[
      ('氏名', application.payload['applicantName'] ?? ''),
      ('入力日', application.payload['inputDate'] ?? ''),
    ];
    final content = <(String, String)>[
      for (final entry in application.payload.entries)
        if (!_applicantKeys.contains(entry.key))
          (_label(entry.key), _displayValue(entry.key, entry.value)),
    ];
    final approval = <(String, String)>[
      if (application.approvalProgressLabel.isNotEmpty)
        ('承認状況', application.approvalProgressLabel),
      if (application.isMultiStep && approverNames.isNotEmpty)
        (
          '承認者',
          [
            for (var i = 0; i < approverNames.length; i++)
              '${i + 1}次: ${approverNames[i]}',
          ].join('\n'),
        ),
      if (application.rejectionReason.isNotEmpty)
        ('却下理由', application.rejectionReason),
      if (application.reviewerUserId != null)
        ('確認者', reviewerName ?? '（不明）'),
    ];

    final p = MonoPalette.of(context);
    return Dialog(
      backgroundColor: p.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 640),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _header(context),
            Divider(height: 1, color: p.line),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _section(context, '申請者', applicant),
                    _section(context, '申請内容', content),
                    _section(context, '承認', approval),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: p.line),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: p.ink,
                    side: BorderSide(color: p.line),
                  ),
                  child: const Text('閉じる'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final p = MonoPalette.of(context);
    final submitted = application.submittedAt;
    final date =
        '${submitted.year}/${_two(submitted.month)}/${_two(submitted.day)}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: p.soft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.description_outlined, color: p.ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  application.typeLabel,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: p.ink,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ApplicationStatusBadge(status: application.status),
                    Text(
                      '申請日 $date',
                      style: TextStyle(fontSize: 12, color: p.grey),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '閉じる',
            onPressed: () => Navigator.of(context).pop(),
            icon: Icon(Icons.close, color: p.ink),
          ),
        ],
      ),
    );
  }

  /// 見出し（薄いグレーの帯）と、「項目名 | 内容」の行。内容が空の行は出さず、行が1つも無ければ見出しごと出さない
  Widget _section(BuildContext context, String title, List<(String, String)> rows) {
    final p = MonoPalette.of(context);
    final shown = [
      for (final row in rows)
        if (row.$2.isNotEmpty) row,
    ];
    if (shown.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: p.soft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.grey,
            ),
          ),
        ),
        for (var i = 0; i < shown.length; i++) ...[
          if (i > 0) Divider(height: 1, color: p.line, indent: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 96,
                  child: Text(
                    shown[i].$1,
                    style: TextStyle(fontSize: 13, color: p.grey),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    shown[i].$2,
                    style: TextStyle(fontSize: 14, color: p.ink),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  String _label(String key) {
    if (application.type == 'leave_of_absence') {
      if (key == 'periodStart') return '休学開始日';
      if (key == 'periodEnd') return '休学終了日';
    }
    const labels = {
      'title': '件名',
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
      'returnDate': '復学日',
      'withdrawalDate': '退学希望日',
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
    return '${_two(minutes ~/ 60)}:${_two(minutes % 60)}';
  }
}
