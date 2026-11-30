import 'package:sqflite/sqflite.dart';

/// 申請の入力値（`Map<String, String>`）と、ER図の「種別ごとの明細テーブル」を行き来させる。
///
/// ER図（ER_v6）では、申請(基幹)に共通項目だけを持ち、入力内容は種類ごとのテーブル
/// （出欠届・教室使用届・学割申請書…）に持つ。画面とリポジトリは入力値を従来どおり
/// `Map<String, String>` で扱うので、保存と読み出しのときにここで振り分ける。
///
/// - ER図に対応する列がある入力値 → その種類の明細テーブルの列
/// - 対応する列がない入力値（氏名・入力日・クラス名・年齢・履歴書のセット数など）
///   → `application_extra_fields`（申請番号 × キー）。ER図に無い追加テーブル。
///   入力値を1つも失わないために持つ
///
/// 明細テーブルを持たない種類（履歴書購入・その他）は、すべて `application_extra_fields` に入る。
/// DBのマイグレーション（[AppDatabase]）と [SqfliteApplicationRepository] の両方から使う。
class ApplicationDetailMapper {
  ApplicationDetailMapper._();

  static const Map<String, _DetailSpec> _specs = {
    'absence': _DetailSpec(
      'attendance_notices',
      {'absenceDate': 'target_date', 'reason': 'reason_detail'},
      fixed: {'notice_kind': 'absence'},
    ),
    'late': _DetailSpec(
      'attendance_notices',
      {
        'lateDate': 'target_date',
        'lateArrival': 'notice_time',
        'reason': 'reason_detail',
      },
      fixed: {'notice_kind': 'late'},
    ),
    'early_leave': _DetailSpec(
      'attendance_notices',
      {
        'earlyLeaveDate': 'target_date',
        'earlyLeaveTime': 'notice_time',
        'reason': 'reason_detail',
      },
      fixed: {'notice_kind': 'early_leave'},
    ),
    // 開始・終了時刻は分（0時からの経過分）として start_minute / end_minute に入る
    'classroom': _DetailSpec('classroom_requests', {
      'classroomId': 'classroom_id',
      'usageDate': 'usage_date',
      'purpose': 'activity',
    }),
    'certificate': _DetailSpec('certificate_requests', {
      'jobNumber': 'job_number',
      'companyName': 'company_name',
      'requiredDocuments': 'notes',
    }),
    'commuting_pass': _DetailSpec('student_discount_requests', {
      'ticketType': 'ticket_type',
      'route': 'route',
      'periodStart': 'period_start',
      'periodEnd': 'period_end',
      'ticketCount': 'ticket_count',
      'purpose': 'purpose',
    }),
    'company_event': _DetailSpec('company_event_requests', {
      'jobNumber': 'job_number',
      'companyName': 'company_name',
      'desiredJob': 'desired_job',
      'purpose': 'desired_content',
      'implementationDate': 'event_date',
      'documents': 'documents',
      'notes': 'notes',
    }),
    'bicycle': _DetailSpec('bicycle_registrations', {}),
    'name_tag': _DetailSpec('name_tag_reissue_requests', {}),
  };

  /// 入力値を持ちうるすべての明細テーブル（種類を変えて再提出したときに、古い方を消すのに使う）
  static const List<String> _detailTables = [
    'attendance_notices',
    'classroom_requests',
    'certificate_requests',
    'student_discount_requests',
    'company_event_requests',
    'bicycle_registrations',
    'name_tag_reissue_requests',
    'application_extra_fields',
  ];

  /// 教室使用届の開始時刻（分）。`startMinute`、無ければ旧形式の `startHour`（時）から求める
  static int? startMinute(Map<String, dynamic> payload) =>
      _minute(payload, 'startMinute', 'startHour');

  /// 教室使用届の終了時刻（分）。`endMinute`、無ければ旧形式の `endHour`（時）から求める
  static int? endMinute(Map<String, dynamic> payload) =>
      _minute(payload, 'endMinute', 'endHour');

  static int? _minute(
    Map<String, dynamic> payload,
    String minuteKey,
    String hourKey,
  ) {
    final minute = int.tryParse(payload[minuteKey]?.toString() ?? '');
    if (minute != null) return minute;
    final hour = int.tryParse(payload[hourKey]?.toString() ?? '');
    return hour == null ? null : hour * 60;
  }

  /// 申請 [applicationId] の入力値を保存する。すでにあれば入れ替える（編集して再提出するとき）。
  /// 申請(基幹)の行が先にあること
  static Future<void> write(
    DatabaseExecutor db, {
    required String applicationId,
    required String type,
    required Map<String, String> payload,
  }) async {
    for (final table in _detailTables) {
      await db.delete(
        table,
        where: 'application_id = ?',
        whereArgs: [applicationId],
      );
    }

    final used = <String>{};
    final spec = _specs[type];
    if (spec != null) {
      final row = <String, Object?>{
        'application_id': applicationId,
        ...spec.fixed,
      };
      spec.columns.forEach((key, column) {
        final value = payload[key];
        if (value == null) return;
        row[column] = value;
        used.add(key);
      });
      if (type == 'classroom') {
        final start = startMinute(payload);
        final end = endMinute(payload);
        if (start != null) row['start_minute'] = start;
        if (end != null) row['end_minute'] = end;
        // 分で持つので、分の指定そのものは「使った」扱い（旧形式の時の指定は追加項目に残る）
        used.addAll(const ['startMinute', 'endMinute']);
      }
      await db.insert(spec.table, row);
    }

    for (final entry in payload.entries) {
      if (used.contains(entry.key)) continue;
      await db.insert('application_extra_fields', {
        'application_id': applicationId,
        'field_key': entry.key,
        'field_value': entry.value,
      });
    }
  }

  /// 申請 [applicationId] の入力値を `Map<String, String>` に戻す
  static Future<Map<String, String>> read(
    DatabaseExecutor db, {
    required String applicationId,
    required String type,
  }) async {
    final payload = <String, String>{};
    final extras = await db.query(
      'application_extra_fields',
      where: 'application_id = ?',
      whereArgs: [applicationId],
      orderBy: 'rowid',
    );
    for (final row in extras) {
      payload[row['field_key']! as String] = row['field_value']! as String;
    }

    final spec = _specs[type];
    if (spec == null) return payload;
    final rows = await db.query(
      spec.table,
      where: 'application_id = ?',
      whereArgs: [applicationId],
      limit: 1,
    );
    if (rows.isEmpty) return payload;
    final row = rows.first;
    spec.columns.forEach((key, column) {
      final value = row[column];
      if (value != null) payload[key] = value.toString();
    });
    if (type == 'classroom') {
      final start = row['start_minute'];
      final end = row['end_minute'];
      if (start != null) payload['startMinute'] = start.toString();
      if (end != null) payload['endMinute'] = end.toString();
    }
    return payload;
  }
}

class _DetailSpec {
  const _DetailSpec(this.table, this.columns, {this.fixed = const {}});

  /// 明細テーブル名
  final String table;

  /// 入力値のキー → 明細テーブルの列
  final Map<String, String> columns;

  /// 種類で決まる固定の列の値（出欠届の届出区分など）
  final Map<String, Object?> fixed;
}
