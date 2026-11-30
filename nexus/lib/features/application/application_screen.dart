import 'package:flutter/material.dart';

import '../auth/auth_session.dart';
import '../auth/user.dart';
import 'application.dart';
import 'application_detail_screen.dart';
import 'application_repository.dart';
import 'classroom_status_screen.dart';

class ApplicationScreen extends StatefulWidget {
  const ApplicationScreen({
    super.key,
    required this.repository,
    required this.session,
  });

  final ApplicationRepository repository;
  final AuthSession session;

  @override
  State<ApplicationScreen> createState() => _ApplicationScreenState();
}

class _ApplicationScreenState extends State<ApplicationScreen>
    with SingleTickerProviderStateMixin {
  /// 0: 申請一覧、1: 教室使用状況。申請作成ボタンの内容を切り替えるのに使う
  late final TabController _tabs = TabController(length: 2, vsync: this)
    ..addListener(() {
      if (mounted) setState(() {});
    });
  List<StudentApplication> _applications = const [];
  bool _loading = true;

  /// 閉じているステータスのセクション。見出しを押すと、そのステータスの申請を開閉する（初期はすべて開いている）
  final Set<ApplicationStatus> _collapsed = {};

  /// 申請一覧のセクションの並べ順
  static const List<ApplicationStatus> _statusOrder = [
    ApplicationStatus.pending,
    ApplicationStatus.approved,
    ApplicationStatus.issued,
    ApplicationStatus.received,
    ApplicationStatus.rejected,
  ];

  /// 教室使用状況タブの再読み込みボタンを押したときに、タブを作り直すための番号
  int _statusVersion = 0;

  /// 学生以外（申請を見て審査できる側）。実際に承認できる種類は [_canReview] で絞る
  bool get _isReviewer => widget.session.currentUser?.role.isStaff ?? false;

  /// ログイン中の人が、この申請をいま承認・却下できるか。
  /// 多段承認では「次の次数」を担当するロールの人だけで、すでに承認した人は除く
  bool _canReview(StudentApplication application) {
    final user = widget.session.currentUser;
    return user != null && application.canBeReviewedBy(user.id, user.role);
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final user = widget.session.currentUser;
    if (user == null) return;
    // 初回だけ読み込み中の表示にする（再読み込みでタブの状態を作り直さない）
    if (_applications.isEmpty && _loading) setState(() => _loading = true);
    final applications = await widget.repository.find(
      applicantUserId: _isReviewer ? null : user.id,
      pendingOnly: false,
    );
    if (!mounted) return;
    setState(() {
      _applications = applications;
      _loading = false;
    });
  }

  /// 申請フォームで選べる種類。教室使用状況タブからは教室使用届だけ、
  /// 申請一覧からは教室使用届以外（編集のときは、その申請の種類の側）
  List<ApplicationType> _typesFor({required bool classroom}) => [
        for (final type in ApplicationType.all)
          if ((type.value == 'classroom') == classroom) type,
      ];

  Future<void> _openForm({
    StudentApplication? application,
    required bool classroom,
  }) async {
    final user = widget.session.currentUser;
    if (user == null) return;
    final result = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ApplicationFormScreen(
          repository: widget.repository,
          applicantUserId: user.id,
          applicantName: user.displayName,
          applicantNumber: user.number,
          application: application,
          allowedTypes: _typesFor(classroom: classroom),
        ),
      ),
    );
    if (result == true) {
      _reload();
      setState(() => _statusVersion++);
    }
  }

  /// 本人が申請を取り下げる（確認後に削除）
  Future<void> _withdraw(StudentApplication application) async {
    final user = widget.session.currentUser;
    if (user == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('申請の取り下げ'),
        content: Text(
          '「${application.title.isEmpty ? application.typeLabel : application.title}」を取り下げますか？\nこの操作は元に戻せません。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('取り下げる'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.repository.withdraw(
        applicationId: application.id,
        applicantUserId: user.id,
      );
      _reload();
    } on ApplicationPermissionException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _review(StudentApplication application, bool approve) async {
    final reviewer = widget.session.currentUser;
    if (reviewer == null) return;
    final reason = approve ? '' : await _askReason();
    if (!approve && reason == null) return;
    try {
      if (approve) {
        await widget.repository.approve(
          applicationId: application.id,
          reviewerUserId: reviewer.id,
        );
      } else {
        await widget.repository.reject(
          applicationId: application.id,
          reviewerUserId: reviewer.id,
          reason: reason!,
        );
      }
      _reload();
    } on ApplicationPermissionException catch (error) {
      _showError(error.message);
    }
  }

  Future<void> _openDetail(StudentApplication application) async {
    // 確認者・承認者はIDではなく名前で見せる
    String? reviewerName;
    var approverNames = const <String>[];
    final reviewerId = application.reviewerUserId;
    if (reviewerId != null || application.approverUserIds.isNotEmpty) {
      try {
        final users = await widget.session.repository.allUsers();
        String? nameOf(String id) {
          for (final u in users) {
            if (u.id == id) return u.displayName;
          }
          return null;
        }

        if (reviewerId != null) reviewerName = nameOf(reviewerId);
        approverNames = [
          for (final id in application.approverUserIds) nameOf(id) ?? '（不明）',
        ];
      } catch (_) {
        // 名前を引けなければ「不明」と表示する
      }
    }
    if (!mounted) return;
    // 教室使用届は教室IDではなく教室名で見せる（無効化された教室も含めて引く）
    String? classroomName;
    final classroomId = application.payload['classroomId'];
    if (classroomId != null && classroomId.isNotEmpty) {
      try {
        for (final c
            in await widget.repository.classrooms(enabledOnly: false)) {
          if (c.id == classroomId) {
            classroomName = c.name;
            break;
          }
        }
      } catch (_) {
        // 名前を引けなければ教室IDをそのまま表示する
      }
    }
    if (!mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ApplicationDetailScreen(
          application: application,
          reviewerName: reviewerName,
          approverNames: approverNames,
          classroomName: classroomName,
        ),
      ),
    );
  }

  Future<String?> _askReason() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('却下理由'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(labelText: '理由（任意）'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('却下'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('各種申請'),
          // 学生も教室の空きを確認できる（登録・無効化は学生以外のみ）
          bottom: TabBar(
            controller: _tabs,
            tabs: const [
              Tab(text: '申請一覧'),
              Tab(text: '教室使用状況'),
            ],
          ),
        ),
        floatingActionButton: _isReviewer
            ? null
            : FloatingActionButton.extended(
                // 教室使用状況タブでは教室使用届だけ、申請一覧では教室使用届以外を作る
                onPressed: () => _openForm(classroom: _tabs.index == 1),
                icon: const Icon(Icons.add),
                label: const Text('申請作成'),
              ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(
                controller: _tabs,
                children: [
                  _buildApplicationList(),
                  ClassroomStatusScreen(
                    key: ValueKey('classroom_status_$_statusVersion'),
                    repository: widget.repository,
                    creatorUserId: widget.session.currentUser!.id,
                    canManage: _isReviewer,
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildApplicationList() {
    return Column(
      children: [
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
            child: IconButton(
              key: const ValueKey('application_list_reload'),
              tooltip: '再読み込み',
              onPressed: _reload,
              icon: const Icon(Icons.refresh),
            ),
          ),
        ),
        Expanded(child: _buildApplicationItems()),
      ],
    );
  }

  Widget _buildApplicationItems() {
    if (_applications.isEmpty) {
      return const Center(child: Text('申請はありません'));
    }
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.all(16),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          for (final status in _statusOrder) ..._buildStatusSection(status),
        ],
      ),
    );
  }

  /// ステータスごとのセクション。見出し（「申請中 (3)」など）を押すと、その下の申請が開閉する
  List<Widget> _buildStatusSection(ApplicationStatus status) {
    final items = [
      for (final a in _applications)
        if (a.status == status) a,
    ];
    final expanded = !_collapsed.contains(status);
    return [
      InkWell(
        key: ValueKey('application_section_${status.name}'),
        onTap: () => setState(() {
          if (!_collapsed.remove(status)) _collapsed.add(status);
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
          child: Row(
            children: [
              Text(
                '${status.label} (${items.length})',
                style: const TextStyle(fontSize: 18),
              ),
              const SizedBox(width: 8),
              Icon(
                expanded ? Icons.expand_less : Icons.expand_more,
                size: 24,
              ),
            ],
          ),
        ),
      ),
      if (expanded)
        if (items.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 0, 4, 12),
            child: Text('申請はありません', style: TextStyle(color: Colors.black54)),
          )
        else
          for (final application in items) _buildTile(application),
    ];
  }

  Widget _buildTile(StudentApplication application) {
    return _ApplicationTile(
      application: application,
      reviewer: _isReviewer,
      onTap: () => _openDetail(application),
      onEdit: application.canApplicantEdit && !_isReviewer
          ? () => _openForm(
                application: application,
                classroom: application.type == 'classroom',
              )
          : null,
      onWithdraw: application.canApplicantEdit && !_isReviewer
          ? () => _withdraw(application)
          : null,
      onApprove: application.status == ApplicationStatus.pending &&
              _canReview(application)
          ? () => _review(application, true)
          : null,
      onReject: application.status == ApplicationStatus.pending &&
              _canReview(application)
          ? () => _review(application, false)
          : null,
    );
  }
}

class _ApplicationTile extends StatelessWidget {
  const _ApplicationTile({
    required this.application,
    required this.reviewer,
    required this.onTap,
    this.onEdit,
    this.onWithdraw,
    this.onApprove,
    this.onReject,
  });

  final StudentApplication application;
  final bool reviewer;
  final VoidCallback onTap;
  final VoidCallback? onEdit;
  final VoidCallback? onWithdraw;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) {
    final statusColor = switch (application.status) {
      ApplicationStatus.draft => Colors.grey,
      ApplicationStatus.pending => Colors.orange,
      ApplicationStatus.approved ||
      ApplicationStatus.issued ||
      ApplicationStatus.received => Colors.green,
      ApplicationStatus.rejected => Colors.red,
      ApplicationStatus.withdrawn => Colors.grey,
    };
    return Card(
      child: ListTile(
        onTap: onTap,
        title: Text(
          application.title.isEmpty ? application.typeLabel : application.title,
        ),
        subtitle: Text(
          [
            application.typeLabel,
            application.status.label,
            if (application.approvalProgressLabel.isNotEmpty)
              application.approvalProgressLabel,
            if (application.rejectionReason.isNotEmpty)
              '理由: ${application.rejectionReason}',
          ].join(' / '),
        ),
        leading: Icon(Icons.description_outlined, color: statusColor),
        trailing: reviewer
            ? Wrap(
                spacing: 4,
                children: [
                  if (onApprove != null)
                    IconButton(
                      tooltip: '承認',
                      onPressed: onApprove,
                      icon: const Icon(Icons.check),
                    ),
                  if (onReject != null)
                    IconButton(
                      tooltip: '却下',
                      onPressed: onReject,
                      icon: const Icon(Icons.close),
                    ),
                ],
              )
            : (onEdit == null && onWithdraw == null)
            ? null
            : Wrap(
                spacing: 4,
                children: [
                  if (onEdit != null)
                    IconButton(
                      tooltip: '編集',
                      onPressed: onEdit,
                      icon: const Icon(Icons.edit_outlined),
                    ),
                  if (onWithdraw != null)
                    IconButton(
                      tooltip: '取り下げ',
                      onPressed: onWithdraw,
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
      ),
    );
  }
}

class ApplicationFormScreen extends StatefulWidget {
  const ApplicationFormScreen({
    super.key,
    required this.repository,
    required this.applicantUserId,
    required this.applicantName,
    this.applicantNumber,
    this.application,
    this.allowedTypes,
  });

  final ApplicationRepository repository;
  final String applicantUserId;
  final String applicantName;

  /// 選べる申請の種類。省略するとすべて
  final List<ApplicationType>? allowedTypes;

  /// 学籍番号（学生）。あれば、学籍番号の欄に自動で入れる
  final String? applicantNumber;
  final StudentApplication? application;

  @override
  State<ApplicationFormScreen> createState() => _ApplicationFormScreenState();
}

class _ApplicationFormScreenState extends State<ApplicationFormScreen> {
  late String _type;
  late final TextEditingController _absenceDate;
  late final TextEditingController _absenceDays;
  late final TextEditingController _lateDate;
  late final TextEditingController _lateArrival;
  late final TextEditingController _earlyLeaveDate;
  late final TextEditingController _earlyLeaveTime;
  late final TextEditingController _reason;
  late final Map<String, TextEditingController> _fields;
  List<ApplicationClassroom> _classrooms = const [];
  String? _classroomId;
  bool _saving = false;

  List<ApplicationType> get _types =>
      widget.allowedTypes == null || widget.allowedTypes!.isEmpty
          ? ApplicationType.all
          : widget.allowedTypes!;

  String get _applicantName => widget.applicantName;

  String get _inputDate => _formatDate(DateTime.now());

  @override
  void initState() {
    super.initState();
    _type = widget.application?.type ?? _types.first.value;
    final payload = widget.application?.payload ?? const <String, String>{};
    _absenceDate = TextEditingController(text: payload['absenceDate']);
    _absenceDays = TextEditingController(text: payload['absenceDays']);
    _lateDate = TextEditingController(text: payload['lateDate']);
    _lateArrival = TextEditingController(text: payload['lateArrival']);
    _earlyLeaveDate = TextEditingController(text: payload['earlyLeaveDate']);
    _earlyLeaveTime = TextEditingController(text: payload['earlyLeaveTime']);
    _reason = TextEditingController(text: payload['reason']);
    _fields = {
      for (final key in [
        'purpose',
        'jobNumber',
        'companyName',
        'requiredDocuments',
        'ticketType',
        'route',
        'periodStart',
        'periodEnd',
        'ticketCount',
        'desiredJob',
        'implementationDate',
        'documents',
        'notes',
        'setCount',
        'className',
        'attendanceNumber',
        'studentNumber',
        'age',
      ])
        key: TextEditingController(
          text: payload[key] ??
              (key == 'studentNumber' ? widget.applicantNumber : null),
        ),
    };
    _classroomId = payload['classroomId'];
    _loadClassrooms();
  }

  Future<void> _loadClassrooms() async {
    final classrooms = await widget.repository.classrooms();
    if (!mounted) return;
    setState(() => _classrooms = classrooms);
  }

  @override
  void dispose() {
    _absenceDate.dispose();
    _absenceDays.dispose();
    _lateDate.dispose();
    _lateArrival.dispose();
    _earlyLeaveDate.dispose();
    _earlyLeaveTime.dispose();
    _reason.dispose();
    for (final controller in _fields.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final payload = _payload();
    if (payload == null) {
      return;
    }
    setState(() => _saving = true);
    try {
      await widget.repository.submit(
        applicantUserId: widget.applicantUserId,
        type: _type,
        applicationId: widget.application?.id,
        payload: payload,
      );
      if (mounted) Navigator.pop(context, true);
    } on ApplicationPermissionException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, String>? _payload() {
    String requiredValue(TextEditingController controller, String label) {
      final value = controller.text.trim();
      if (value.isEmpty) {
        throw FormatException('$labelを入力してください');
      }
      return value;
    }

    try {
      final payload = <String, String>{
        'applicantName': _applicantName,
        'inputDate': _inputDate,
      };
      switch (_type) {
        case 'absence':
          payload['absenceDate'] = requiredValue(_absenceDate, '欠席日');
          payload['absenceDays'] = requiredValue(_absenceDays, '欠席日数');
          payload['reason'] = requiredValue(_reason, '理由');
        case 'late':
          payload['lateDate'] = requiredValue(_lateDate, '遅刻日');
          payload['lateArrival'] = requiredValue(_lateArrival, '入室時刻');
          payload['reason'] = requiredValue(_reason, '理由');
        case 'early_leave':
          payload['earlyLeaveDate'] = requiredValue(_earlyLeaveDate, '早退日');
          payload['earlyLeaveTime'] = requiredValue(_earlyLeaveTime, '退室時刻');
          payload['reason'] = requiredValue(_reason, '理由');
        case 'classroom':
          final classroomId = _classroomId;
          if (classroomId == null) {
            throw const FormatException('教室を選択してください');
          }
          payload['classroomId'] = classroomId;
          payload['usageDate'] = requiredValue(
            _fields['implementationDate']!,
            '使用日',
          );
          final startTime = requiredValue(_fields['periodStart']!, '開始時間');
          final endTime = requiredValue(_fields['periodEnd']!, '終了時間');
          final startMinute = _timeToMinutes(startTime);
          final endMinute = _timeToMinutes(endTime);
          if (startMinute == null ||
              endMinute == null ||
              endMinute <= startMinute) {
            throw const FormatException('開始・終了時刻を正しく入力してください');
          }
          payload['startMinute'] = '$startMinute';
          payload['endMinute'] = '$endMinute';
          payload['purpose'] = requiredValue(_fields['purpose']!, '使用目的');
        case 'certificate':
          payload['jobNumber'] = _fields['jobNumber']!.text.trim();
          payload['companyName'] = requiredValue(
            _fields['companyName']!,
            '会社名',
          );
          payload['requiredDocuments'] = requiredValue(
            _fields['requiredDocuments']!,
            '必要書類',
          );
        case 'commuting_pass':
          for (final entry in {
            'className': 'クラス',
            'attendanceNumber': '番号',
            'studentNumber': '学籍番号',
            'age': '年齢',
            'ticketType': '乗車券種類',
            'route': '使用区間',
            'periodStart': '使用開始日',
            'periodEnd': '使用終了日',
            'ticketCount': '使用枚数',
            'purpose': '使用目的',
          }.entries) {
            payload[entry.key] = requiredValue(
              _fields[entry.key]!,
              entry.value,
            );
          }
        case 'company_event':
          payload['jobNumber'] = _fields['jobNumber']!.text.trim();
          for (final entry in {
            'className': 'クラス',
            'attendanceNumber': '番号',
            'companyName': '会社名',
            'desiredJob': '希望職種名',
            'purpose': '希望内容',
            'implementationDate': '実施日',
            'documents': '提出書類',
            'notes': '備考',
          }.entries) {
            payload[entry.key] = requiredValue(
              _fields[entry.key]!,
              entry.value,
            );
          }
        case 'resume':
          payload['className'] = requiredValue(_fields['className']!, 'クラス');
          payload['attendanceNumber'] = requiredValue(
            _fields['attendanceNumber']!,
            '番号',
          );
          payload['setCount'] = requiredValue(_fields['setCount']!, 'セット数');
        case 'name_tag':
          payload['className'] = requiredValue(_fields['className']!, 'クラス');
          payload['attendanceNumber'] = requiredValue(
            _fields['attendanceNumber']!,
            '番号',
          );
        default:
          payload['details'] = requiredValue(_reason, '申請内容');
      }
      return payload;
    } on FormatException catch (error) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(error.message)));
      return null;
    }
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    TextInputType? keyboardType,
    bool readOnly = false,
    VoidCallback? onTap,
  }) {
    return TextField(
      controller: controller,
      enabled: !_saving,
      readOnly: readOnly,
      onTap: onTap,
      keyboardType: keyboardType,
      decoration: InputDecoration(labelText: label, hintText: hint),
    );
  }

  Widget _dateField(TextEditingController controller, String label) {
    return _field(
      controller,
      label,
      readOnly: true,
      onTap: () => _pickDate(controller),
    );
  }

  Widget _timeField(TextEditingController controller, String label) {
    return _field(
      controller,
      label,
      readOnly: true,
      onTap: () => _pickTime(controller),
    );
  }

  Future<void> _pickDate(TextEditingController controller) async {
    final selected = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: DateTime.tryParse(controller.text) ?? DateTime.now(),
    );
    if (selected == null) return;
    controller.text = _formatDate(selected);
  }

  Future<void> _pickTime(TextEditingController controller) async {
    final selected = await showTimePicker(
      context: context,
      initialTime:
          _parseTime(controller.text) ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (selected == null) return;
    controller.text =
        '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
  }

  int? _timeToMinutes(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour > 23 || minute > 59) return null;
    return hour * 60 + minute;
  }

  TimeOfDay? _parseTime(String value) {
    final minutes = _timeToMinutes(value);
    return minutes == null
        ? null
        : TimeOfDay(hour: minutes ~/ 60, minute: minutes % 60);
  }

  Widget _typeFields() {
    switch (_type) {
      case 'absence':
        return Column(
          children: [
            _dateField(_absenceDate, '欠席日'),
            const SizedBox(height: 16),
            _field(
              _absenceDays,
              '欠席日数',
              hint: '例: 2日間',
              keyboardType: TextInputType.number,
            ),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
          ],
        );
      case 'late':
        return Column(
          children: [
            _dateField(_lateDate, '遅刻日'),
            const SizedBox(height: 16),
            _timeField(_lateArrival, '入室'),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
          ],
        );
      case 'early_leave':
        return Column(
          children: [
            _dateField(_earlyLeaveDate, '早退日'),
            const SizedBox(height: 16),
            _timeField(_earlyLeaveTime, '退室'),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
          ],
        );
      case 'classroom':
        return Column(
          children: [
            DropdownButtonFormField<String>(
              initialValue: _classroomId,
              decoration: const InputDecoration(labelText: '教室'),
              items: [
                for (final classroom in _classrooms)
                  DropdownMenuItem(
                    value: classroom.id,
                    child: Text(classroom.name),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _classroomId = value),
            ),
            const SizedBox(height: 16),
            _dateField(_fields['implementationDate']!, '使用日'),
            const SizedBox(height: 16),
            _timeField(_fields['periodStart']!, '開始時間'),
            const SizedBox(height: 16),
            _timeField(_fields['periodEnd']!, '終了時間'),
            const SizedBox(height: 16),
            _field(_fields['purpose']!, '使用目的'),
          ],
        );
      case 'certificate':
        return Column(
          children: [
            _field(_fields['jobNumber']!, '求人番号（任意）'),
            const SizedBox(height: 16),
            _field(_fields['companyName']!, '会社名'),
            const SizedBox(height: 16),
            _field(_fields['requiredDocuments']!, '必要書類・必要通数'),
          ],
        );
      case 'commuting_pass':
        return _fieldsColumn(const [
          ('className', 'クラス'),
          ('attendanceNumber', '番号'),
          ('studentNumber', '学籍番号'),
          ('age', '年齢'),
          ('ticketType', '乗車券種類（片道・往復・周遊）'),
          ('route', '使用区間'),
          ('periodStart', '使用開始日'),
          ('periodEnd', '使用終了日'),
          ('ticketCount', '使用枚数'),
          ('purpose', '使用目的'),
        ]);
      case 'company_event':
        return _fieldsColumn(const [
          ('className', 'クラス'),
          ('attendanceNumber', '番号'),
          ('jobNumber', '求人番号'),
          ('companyName', '会社名'),
          ('desiredJob', '希望職種名'),
          ('purpose', '希望内容'),
          ('implementationDate', '実施日'),
          ('documents', '提出書類'),
          ('notes', '備考'),
        ]);
      case 'resume':
        return _fieldsColumn(const [
          ('className', 'クラス'),
          ('attendanceNumber', '番号'),
          ('setCount', 'セット数'),
        ]);
      case 'name_tag':
        return _fieldsColumn(const [
          ('className', 'クラス'),
          ('attendanceNumber', '番号'),
        ]);
      default:
        return _field(_reason, '申請内容', hint: '申請内容を入力してください');
    }
  }

  Widget _fieldsColumn(List<(String, String)> fields) {
    return Column(
      children: [
        for (var index = 0; index < fields.length; index++) ...[
          if ({
            'periodStart',
            'periodEnd',
            'implementationDate',
          }.contains(fields[index].$1))
            _dateField(_fields[fields[index].$1]!, fields[index].$2)
          else
            _field(_fields[fields[index].$1]!, fields[index].$2),
          if (index < fields.length - 1) const SizedBox(height: 16),
        ],
      ],
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.application == null ? '申請作成' : '申請編集')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _type,
            decoration: const InputDecoration(labelText: '申請種類'),
            items: [
              for (final type in _types)
                DropdownMenuItem(value: type.value, child: Text(type.label)),
            ],
            onChanged: _saving
                ? null
                : (value) => setState(() => _type = value!),
          ),
          const SizedBox(height: 16),
          InputDecorator(
            decoration: const InputDecoration(labelText: '氏名'),
            child: Text(_applicantName),
          ),
          const SizedBox(height: 16),
          InputDecorator(
            decoration: const InputDecoration(labelText: '入力日'),
            child: Text(_inputDate),
          ),
          const SizedBox(height: 16),
          _typeFields(),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _saving ? null : _submit,
            icon: const Icon(Icons.send_outlined),
            label: Text(widget.application == null ? '提出' : '編集して再提出'),
          ),
        ],
      ),
    );
  }
}
