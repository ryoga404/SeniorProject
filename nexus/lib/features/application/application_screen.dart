import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/auth_session.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'application.dart';
import 'application_detail_dialog.dart';
import 'application_mono.dart';
import 'application_repository.dart';
import 'attendance_notice_sync.dart';
import 'classroom_status_screen.dart';

/// これ以上の幅なら、申請一覧を表形式（申請内容・申請日・状態・操作の列）で出す
const double _wideBreakpoint = 560;

String _two(int n) => n.toString().padLeft(2, '0');

IconData _statusIcon(ApplicationStatus status) => appStatusIcon(status);

IconData _typeIcon(String type) => switch (type) {
  'late' => Icons.schedule,
  'absence' => Icons.event_busy_outlined,
  'early_leave' => Icons.logout,
  'classroom' => Icons.meeting_room_outlined,
  'certificate' => Icons.workspace_premium_outlined,
  'commuting_pass' => Icons.train_outlined,
  'company_event' => Icons.business_outlined,
  'bicycle' => Icons.pedal_bike_outlined,
  'resume' => Icons.assignment_ind_outlined,
  'name_tag' => Icons.badge_outlined,
  'leave_of_absence' => Icons.pause_circle_outline,
  'return_to_school' => Icons.assignment_return_outlined,
  'withdrawal' => Icons.person_off_outlined,
  _ => Icons.description_outlined,
};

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

class _ApplicationScreenState extends State<ApplicationScreen> {
  List<StudentApplication> _applications = const [];
  bool _loading = true;
  DateTime? _lastUpdated;

  /// 上のカードで選んでいるステータス。null（未選択）のときは「申請一覧」（すべて）を出す
  ApplicationStatus? _selected;

  /// true のとき、申請一覧の代わりに教室使用状況を出す
  bool _showClassroom = false;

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
  bool get _isAdmin => widget.session.currentUser?.role.isAdmin ?? false;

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
      _lastUpdated = DateTime.now();
    });
  }

  /// 申請フォームで選べる種類。教室使用状況タブからは教室使用届だけ、
  /// 申請一覧からは教室使用届以外（編集のときは、その申請の種類の側）
  List<ApplicationType> _typesFor({
    required bool classroom,
    StudentApplication? editing,
  }) {
    final onLeave = widget.session.currentUser?.isOnLeave ?? false;
    return [
      for (final type in ApplicationType.all)
        if ((type.value == 'classroom') == classroom &&
            (editing != null ||
                (type.value != 'return_to_school' || onLeave) &&
                    (type.value != 'leave_of_absence' || !onLeave)))
          type,
    ];
  }

  Future<void> _openForm({
    StudentApplication? application,
    required bool classroom,
  }) async {
    final user = widget.session.currentUser;
    if (user == null) return;
    // ページを移動せずポップアップで開く。入力中の内容が消えないよう、外側を押しても閉じない
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => Theme(
        data: monoDialogTheme(Theme.of(dialogContext)),
        child: ApplicationFormScreen(
          repository: widget.repository,
          applicantUserId: user.id,
          applicantName: user.displayName,
          applicantNumber: user.number,
          application: application,
          allowedTypes: _typesFor(classroom: classroom, editing: application),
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
    final ok = await showMonoDialog<bool>(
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
        final syncedCount = await widget.repository.approve(
          applicationId: application.id,
          reviewerUserId: reviewer.id,
        );
        if (mounted &&
            syncedCount != null &&
            kAttendanceNoticeTypes.contains(application.type)) {
          final message = syncedCount > 0
              ? '承認しました（出席管理に$syncedCount件反映）'
              : '承認しました（対象日の時間割・所属クラスが見つからないため出席管理には未反映です）';
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(message)),
          );
        }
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
    await showApplicationDetailDialog(
      context,
      application: application,
      reviewerName: reviewerName,
      approverNames: approverNames,
      classroomName: classroomName,
    );
  }

  Future<String?> _askReason() async {
    final controller = TextEditingController();
    final result = await showMonoDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('却下理由'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          maxLength: kMaxRejectionReasonLength,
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

  int _count(ApplicationStatus status) =>
      _applications.where((a) => a.status == status).length;

  /// 一覧に出す申請。カード未選択ならカードのある5状態すべて、選択中ならその状態だけ（新しい順）
  List<StudentApplication> get _visibleApplications {
    final selected = _selected;
    return [
      for (final a in _applications)
        if (selected == null ? _statusOrder.contains(a.status) : a.status == selected)
          a,
    ]..sort((a, b) => b.submittedAt.compareTo(a.submittedAt));
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final showClassroomFab = !_isReviewer && _showClassroom;
    return Scaffold(
      backgroundColor: p.bg,
      // 教室使用状況の画面でだけ、右下から教室使用届を作る（一覧には「新規申請」ボタンがある）
      floatingActionButton: !showClassroomFab
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _openForm(classroom: true),
              backgroundColor: p.ink,
              foregroundColor: p.onInk,
              icon: const Icon(Icons.add),
              label: const Text('申請作成'),
            ),
      body: SafeArea(
        top: !shellEmbedded,
        child: _loading
            ? Center(child: CircularProgressIndicator(color: p.ink))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildHeader(shellEmbedded: shellEmbedded),
                  Expanded(
                    // 学生も教室の空きを確認できる（登録・無効化は学生以外のみ）
                    child: _showClassroom
                        ? ClassroomStatusScreen(
                            key: ValueKey('classroom_status_$_statusVersion'),
                            repository: widget.repository,
                            creatorUserId: widget.session.currentUser!.id,
                            canManage: _isReviewer,
                            canManageBlockedSlots: _isAdmin,
                            bottomInset: showClassroomFab ? 80 : 0,
                          )
                        : _buildDashboard(),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildHeader({bool shellEmbedded = false}) {
    final p = MonoPalette.of(context);
    final updated = _lastUpdated;
    final compact = isCompactViewport(context);
    final segmented = SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: false,
          icon: compact ? null : const Icon(Icons.list_alt, size: 18),
          label: const Text('申請管理', maxLines: 1),
        ),
        ButtonSegment(
          value: true,
          icon: compact
              ? null
              : const Icon(Icons.meeting_room_outlined, size: 18),
          label: const Text('教室使用状況', maxLines: 1),
        ),
      ],
      selected: {_showClassroom},
      onSelectionChanged: (value) =>
          setState(() => _showClassroom = value.first),
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? p.ink : p.surface,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? p.onInk : p.ink,
        ),
        side: WidgetStatePropertyAll(BorderSide(color: p.line)),
      ),
    );

    if (shellEmbedded) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 8, 4),
        child: Row(
          children: [
            Expanded(child: segmented),
            IconButton(
              key: const ValueKey('application_list_reload'),
              tooltip: updated == null
                  ? '再読み込み'
                  : '再読み込み（最終更新 ${_two(updated.hour)}:${_two(updated.minute)}）',
              onPressed: _reload,
              icon: Icon(Icons.refresh, color: p.ink),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.grid_view_rounded, color: p.ink),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '各種申請管理',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                    color: p.ink,
                  ),
                ),
              ),
              if (updated != null)
                Flexible(
                  flex: 0,
                  child: Text(
                    '最終更新：${_two(updated.hour)}:${_two(updated.minute)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: p.grey),
                  ),
                ),
              IconButton(
                key: const ValueKey('application_list_reload'),
                tooltip: '再読み込み',
                onPressed: _reload,
                icon: Icon(Icons.refresh, color: p.ink),
              ),
            ],
          ),
          const SizedBox(height: 4),
          segmented,
        ],
      ),
    );
  }

  Widget _buildDashboard() {
    return RefreshIndicator(
      color: MonoPalette.of(context).ink,
      onRefresh: _reload,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          _buildStatusCards(),
          const SizedBox(height: 16),
          _buildListPanel(_visibleApplications),
        ],
      ),
    );
  }

  /// 状態ごとの件数カード。押すと下の一覧がその状態に絞られ、もう一度押すと「申請一覧」に戻る
  Widget _buildStatusCards() {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final width = constraints.maxWidth;
        if (width < 480) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _statusOrder.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  SizedBox(
                    width: 128,
                    child: _StatusCard(
                      key: ValueKey('application_card_${_statusOrder[i].name}'),
                      status: _statusOrder[i],
                      count: _count(_statusOrder[i]),
                      selected: _selected == _statusOrder[i],
                      compact: true,
                      onTap: () => setState(
                        () => _selected = _selected == _statusOrder[i]
                            ? null
                            : _statusOrder[i],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          );
        }
        final perRow = width >= 720 ? 5 : 3;
        final cardWidth = ((width - gap * (perRow - 1)) / perRow).floorToDouble();
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final status in _statusOrder)
              SizedBox(
                width: cardWidth,
                child: _StatusCard(
                  key: ValueKey('application_card_${status.name}'),
                  status: status,
                  count: _count(status),
                  selected: _selected == status,
                  onTap: () => setState(
                    () => _selected = _selected == status ? null : status,
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildListPanel(List<StudentApplication> items) {
    final p = MonoPalette.of(context);
    final selected = _selected;
    return Container(
      decoration: BoxDecoration(
        color: p.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: p.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.list_alt, color: p.ink),
                    const SizedBox(width: 8),
                    Text(
                      selected == null ? '申請一覧' : '${selected.label}の申請',
                      key: const ValueKey('application_list_title'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: p.ink,
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (selected != null)
                      TextButton(
                        onPressed: () => setState(() => _selected = null),
                        style: TextButton.styleFrom(foregroundColor: p.ink),
                        child: const Text('絞り込み解除'),
                      ),
                    if (!_isReviewer)
                      FilledButton.icon(
                        onPressed: () => _openForm(classroom: false),
                        style: FilledButton.styleFrom(
                          backgroundColor: p.ink,
                          foregroundColor: p.onInk,
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('新規申請'),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const _ListHeaderRow(),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32),
              child: Center(
                child: Text('申請はありません', style: TextStyle(color: p.grey)),
              ),
            )
          else
            for (final application in items) ...[
              Divider(height: 1, color: p.line),
              _buildTile(application),
            ],
        ],
      ),
    );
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

/// 状態ごとの件数カード。選択中は黒地に白文字、未選択は白地にグレーの枠
class _StatusCard extends StatelessWidget {
  const _StatusCard({
    super.key,
    required this.status,
    required this.count,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final ApplicationStatus status;
  final int count;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final foreground = selected ? p.onInk : p.ink;
    final sub = selected
        ? (p.isDark ? p.onInk.withValues(alpha: 0.72) : const Color(0xFFCCCCCC))
        : p.grey;
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? p.ink : p.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: selected ? p.ink : p.line),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : 12,
              vertical: compact ? 10 : 14,
            ),
            child: Row(
              children: [
                Container(
                  width: compact ? 32 : 40,
                  height: compact ? 32 : 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected
                        ? (p.isDark
                            ? p.onInk.withValues(alpha: 0.14)
                            : const Color(0xFF3A3A3A))
                        : p.soft,
                  ),
                  child: Icon(
                    _statusIcon(status),
                    color: foreground,
                    size: compact ? 18 : 22,
                  ),
                ),
                SizedBox(width: compact ? 8 : 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: sub),
                      ),
                      Text.rich(
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        TextSpan(
                          text: '$count',
                          style: TextStyle(
                            fontSize: compact ? 20 : 26,
                            fontWeight: FontWeight.bold,
                            color: foreground,
                          ),
                          children: [
                            TextSpan(
                              text: ' 件',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.normal,
                                color: sub,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 状態バッジ（本体は application_mono.dart。詳細ポップアップと共通）
class _StatusBadge extends ApplicationStatusBadge {
  const _StatusBadge({required super.status});
}

/// 表形式の見出し行（幅が狭いときは出さない）
class _ListHeaderRow extends StatelessWidget {
  const _ListHeaderRow();

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < _wideBreakpoint) {
          return const SizedBox.shrink();
        }
        final style = TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.grey,
        );
        return Container(
          color: p.soft,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              Expanded(child: Text('申請内容', style: style)),
              SizedBox(width: 64, child: Text('申請日', style: style)),
              SizedBox(width: 104, child: Text('状態', style: style)),
              SizedBox(
                width: 120,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Text('操作', style: style),
                ),
              ),
            ],
          ),
        );
      },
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

  Widget _content(MonoPalette p) {
    final title =
        application.title.isEmpty ? application.typeLabel : application.title;
    final detail = [
      if (application.title.isNotEmpty) application.typeLabel,
      if (application.approvalProgressLabel.isNotEmpty)
        application.approvalProgressLabel,
      if (application.rejectionReason.isNotEmpty)
        '理由: ${application.rejectionReason}',
    ].join(' / ');
    return Row(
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
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: p.ink,
                ),
              ),
              if (detail.isNotEmpty)
                Text(
                  detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.grey),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _actions(MonoPalette p) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (reviewer) ...[
          if (onApprove != null)
            IconButton(
              tooltip: '承認',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: onApprove,
              icon: Icon(Icons.check, color: p.ink),
            ),
          if (onReject != null)
            IconButton(
              tooltip: '却下',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: onReject,
              icon: Icon(Icons.close, color: p.ink),
            ),
        ] else ...[
          if (onEdit != null)
            IconButton(
              tooltip: '編集',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: onEdit,
              icon: Icon(Icons.edit_outlined, color: p.ink),
            ),
          if (onWithdraw != null)
            IconButton(
              tooltip: '取り下げ',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              onPressed: onWithdraw,
              icon: Icon(Icons.delete_outline, color: p.ink),
            ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final submitted = application.submittedAt;
    final date = '${_two(submitted.month)}/${_two(submitted.day)}';
    return InkWell(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= _wideBreakpoint;
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: wide
                ? Row(
                    children: [
                      Expanded(child: _content(p)),
                      SizedBox(
                        width: 64,
                        child: Text(
                          date,
                          style: TextStyle(color: p.ink),
                        ),
                      ),
                      SizedBox(
                        width: 104,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: _StatusBadge(status: application.status),
                        ),
                      ),
                      SizedBox(
                        width: 120,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: _actions(p),
                        ),
                      ),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _content(p),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                date,
                                style: TextStyle(color: p.grey),
                              ),
                              const SizedBox(width: 12),
                              _StatusBadge(status: application.status),
                            ],
                          ),
                          _actions(p),
                        ],
                      ),
                    ],
                  ),
          );
        },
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
  ClassroomUsage _classroomUsage = const ClassroomUsage();
  bool _classroomUsageLoading = true;
  String? _classroomUsageError;
  String? _classroomId;
  bool _saving = false;

  /// ポップアップ内に出すエラー（SnackBar はポップアップの後ろに隠れるため）
  String? _error;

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
        'returnDate',
        'withdrawalDate',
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
    try {
      final classrooms = await widget.repository.classrooms();
      final usage = await widget.repository.classroomUsage();
      if (!mounted) return;
      setState(() {
        _classrooms = classrooms;
        _classroomUsage = usage;
        _classroomUsageLoading = false;
        _classroomUsageError = null;
      });
    } on ApplicationPermissionException catch (error) {
      if (!mounted) return;
      setState(() {
        _classroomUsageLoading = false;
        _classroomUsageError = error.message;
      });
    }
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
    setState(() => _error = null);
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
      if (mounted) setState(() => _error = error.message);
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
          final rawAbsenceDays = requiredValue(_absenceDays, '欠席日数');
          if (tryParseAbsenceDays(rawAbsenceDays) == null) {
            throw const FormatException(
              '欠席日数は1〜$kMaxAbsenceSyncDaysの整数で入力してください',
            );
          }
          payload['absenceDays'] = rawAbsenceDays;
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
          if (_classroomUsageLoading) {
            throw const FormatException('教室の使用状況を読み込んでいます');
          }
          if (_classroomUsageError != null) {
            throw FormatException(_classroomUsageError!);
          }
          final requested = ClassroomTimeSlot(
            classroomId: classroomId,
            usageDate: payload['usageDate']!,
            startMinute: startMinute,
            endMinute: endMinute,
          );
          if (_classroomUsage.approvedSlots.any(requested.overlaps)) {
            throw const FormatException('承認済みの利用時間です。別の時間帯を選択してください');
          }
          if (_classroomUsage.blockedSlots.any(requested.overlaps)) {
            throw const FormatException('使用禁止の時間帯です。別の時間帯を選択してください');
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
        case 'leave_of_absence':
          final start = requiredValue(_fields['periodStart']!, '休学開始日');
          final end = requiredValue(_fields['periodEnd']!, '休学終了日');
          final startDate = DateTime.tryParse(start);
          final endDate = DateTime.tryParse(end);
          if (startDate == null ||
              endDate == null ||
              endDate.isBefore(startDate)) {
            throw const FormatException('休学終了日は休学開始日以降の日付にしてください');
          }
          payload['periodStart'] = start;
          payload['periodEnd'] = end;
          payload['reason'] = requiredValue(_reason, '理由');
          final leaveNotes = _fields['notes']!.text.trim();
          if (leaveNotes.isNotEmpty) payload['notes'] = leaveNotes;
        case 'return_to_school':
          payload['returnDate'] = requiredValue(_fields['returnDate']!, '復学日');
          payload['reason'] = requiredValue(_reason, '理由');
          final returnNotes = _fields['notes']!.text.trim();
          if (returnNotes.isNotEmpty) payload['notes'] = returnNotes;
        case 'withdrawal':
          payload['withdrawalDate'] = requiredValue(
            _fields['withdrawalDate']!,
            '退学希望日',
          );
          payload['reason'] = requiredValue(_reason, '理由');
          final withdrawNotes = _fields['notes']!.text.trim();
          if (withdrawNotes.isNotEmpty) payload['notes'] = withdrawNotes;
        default:
          payload['details'] = requiredValue(_reason, '申請内容');
      }
      return payload;
    } on FormatException catch (error) {
      setState(() => _error = error.message);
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
    IconData? icon,
  }) {
    return TextField(
      controller: controller,
      enabled: !_saving,
      readOnly: readOnly,
      onTap: onTap,
      keyboardType: keyboardType,
      inputFormatters: [
        LengthLimitingTextInputFormatter(kMaxApplicationFieldLength),
      ],
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        suffixIcon: icon == null
            ? null
            : Icon(icon, size: 20, color: MonoPalette.of(context).grey),
      ),
    );
  }

  Widget _dateField(TextEditingController controller, String label) {
    return _field(
      controller,
      label,
      readOnly: true,
      onTap: () => _pickDate(controller),
      icon: Icons.calendar_today_outlined,
    );
  }

  Widget _timeField(TextEditingController controller, String label) {
    return _field(
      controller,
      label,
      readOnly: true,
      onTap: () => _pickTime(controller),
      icon: Icons.access_time,
    );
  }

  Future<void> _pickDate(TextEditingController controller) async {
    final selected = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      initialDate: DateTime.tryParse(controller.text) ?? DateTime.now(),
    );
    if (selected == null || !mounted) return;
    controller.text = _formatDate(selected);
    setState(() {});
  }

  Future<void> _pickTime(TextEditingController controller) async {
    final selected = await showTimePicker(
      context: context,
      initialTime:
          _parseTime(controller.text) ?? const TimeOfDay(hour: 9, minute: 0),
    );
    if (selected == null || !mounted) return;
    controller.text =
        '${selected.hour.toString().padLeft(2, '0')}:${selected.minute.toString().padLeft(2, '0')}';
    setState(() {});
  }

  int? _timeToMinutes(String value) {
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null || hour > 23 || minute > 59) return null;
    return hour * 60 + minute;
  }

  String? get _classroomSlotConflict {
    final classroomId = _classroomId;
    final date = _fields['implementationDate']!.text;
    final start = _timeToMinutes(_fields['periodStart']!.text);
    final end = _timeToMinutes(_fields['periodEnd']!.text);
    if (classroomId == null ||
        date.isEmpty ||
        start == null ||
        end == null ||
        end <= start) {
      return null;
    }
    final requested = ClassroomTimeSlot(
      classroomId: classroomId,
      usageDate: date,
      startMinute: start,
      endMinute: end,
    );
    if (_classroomUsage.approvedSlots.any(requested.overlaps)) {
      return '承認済みの利用時間です。別の時間帯を選択してください';
    }
    if (_classroomUsage.blockedSlots.any(requested.overlaps)) {
      return '使用禁止の時間帯です。別の時間帯を選択してください';
    }
    return null;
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
        final compact = isCompactViewport(context);
        return Column(
          children: [
            DropdownButtonFormField<String>(
              // 教室の読み込み前や、無効化された教室の申請を編集するときは未選択にする
              key: ValueKey('application_classroom_${_classrooms.length}'),
              initialValue: _classrooms.any((c) => c.id == _classroomId)
                  ? _classroomId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '教室'),
              items: [
                for (final classroom in _classrooms)
                  DropdownMenuItem(
                    value: classroom.id,
                    child: Text(
                      classroom.name,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: _saving
                  ? null
                  : (value) => setState(() => _classroomId = value),
            ),
            const SizedBox(height: 16),
            _dateField(_fields['implementationDate']!, '使用日'),
            const SizedBox(height: 16),
            if (compact) ...[
              _timeField(_fields['periodStart']!, '開始時間'),
              const SizedBox(height: 16),
              _timeField(_fields['periodEnd']!, '終了時間'),
            ] else
              Row(
                children: [
                  Expanded(child: _timeField(_fields['periodStart']!, '開始時間')),
                  const SizedBox(width: 12),
                  Expanded(child: _timeField(_fields['periodEnd']!, '終了時間')),
                ],
              ),
            if (_classroomUsageLoading) ...[
              const SizedBox(height: 8),
              Text(
                '教室の使用状況を確認しています',
                style: TextStyle(
                  fontSize: 12,
                  color: MonoPalette.of(context).grey,
                ),
              ),
            ] else if (_classroomUsageError != null) ...[
              const SizedBox(height: 8),
              Text(
                _classroomUsageError!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ] else if (_classroomSlotConflict != null) ...[
              const SizedBox(height: 8),
              Text(
                _classroomSlotConflict!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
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
      case 'leave_of_absence':
        return Column(
          children: [
            _dateField(_fields['periodStart']!, '休学開始日'),
            const SizedBox(height: 16),
            _dateField(_fields['periodEnd']!, '休学終了日'),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
            const SizedBox(height: 16),
            _field(_fields['notes']!, '備考（任意）'),
          ],
        );
      case 'return_to_school':
        return Column(
          children: [
            _dateField(_fields['returnDate']!, '復学日'),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
            const SizedBox(height: 16),
            _field(_fields['notes']!, '備考（任意）'),
          ],
        );
      case 'withdrawal':
        return Column(
          children: [
            _dateField(_fields['withdrawalDate']!, '退学希望日'),
            const SizedBox(height: 16),
            _field(_reason, '理由'),
            const SizedBox(height: 16),
            _field(_fields['notes']!, '備考（任意）'),
          ],
        );
      default:
        return _field(_reason, '申請内容', hint: '申請内容を入力してください');
    }
  }

  Widget _fieldsColumn(List<(String, String)> fields) {
    const numberFields = {
      'attendanceNumber',
      'age',
      'ticketCount',
      'setCount',
    };
    return Column(
      children: [
        for (var index = 0; index < fields.length; index++) ...[
          if ({
            'periodStart',
            'periodEnd',
            'implementationDate',
            'returnDate',
            'withdrawalDate',
          }.contains(fields[index].$1))
            _dateField(_fields[fields[index].$1]!, fields[index].$2)
          else
            _field(
              _fields[fields[index].$1]!,
              fields[index].$2,
              keyboardType: numberFields.contains(fields[index].$1)
                  ? TextInputType.number
                  : null,
            ),
          if (index < fields.length - 1) const SizedBox(height: 16),
        ],
      ],
    );
  }

  String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final compact = isCompactViewport(context);
    final formBody = SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.all(compact ? 16 : 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_types.length > 1) ...[
            _buildTypeSelect(),
            const SizedBox(height: 20),
          ],
          _sectionLabel('申請者'),
          _buildApplicant(),
          const SizedBox(height: 20),
          _sectionLabel('申請内容'),
          KeyedSubtree(key: ValueKey(_type), child: _typeFields()),
        ],
      ),
    );

    final p = MonoPalette.of(context);
    if (compact) {
      return Dialog.fullscreen(
        backgroundColor: p.surface,
        child: Scaffold(
          backgroundColor: p.surface,
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildDialogHeader(),
                Divider(height: 1, color: p.line),
                Expanded(child: formBody),
                Divider(height: 1, color: p.line),
                _buildDialogFooter(),
              ],
            ),
          ),
        ),
      );
    }

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildDialogHeader(),
            Divider(height: 1, color: p.line),
            Flexible(child: formBody),
            Divider(height: 1, color: p.line),
            _buildDialogFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildDialogHeader() {
    final p = MonoPalette.of(context);
    final editing = widget.application != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: p.soft,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(_typeIcon(_type), color: p.ink),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  editing ? '申請編集' : '申請作成',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: p.ink,
                  ),
                ),
                Text(
                  ApplicationType.fromValue(_type).label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: p.grey),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '閉じる',
            onPressed: _saving ? null : () => Navigator.pop(context),
            icon: Icon(Icons.close, color: p.ink),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: MonoPalette.of(context).grey,
      ),
    ),
  );

  Widget _buildTypeSelect() {
    return DropdownButtonFormField<String>(
      key: const ValueKey('application_type'),
      initialValue: _type,
      isExpanded: true,
      borderRadius: BorderRadius.circular(10),
      icon: Icon(Icons.expand_more, color: MonoPalette.of(context).grey),
      decoration: const InputDecoration(labelText: '申請種類'),
      items: [
        for (final type in _types)
          DropdownMenuItem(value: type.value, child: Text(type.label)),
      ],
      onChanged: _saving
          ? null
          : (value) => setState(() {
              _type = value!;
              _error = null;
            }),
    );
  }

  Widget _buildApplicant() {
    final p = MonoPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.soft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Wrap(
        spacing: 24,
        runSpacing: 4,
        children: [
          Text('氏名　$_applicantName', style: TextStyle(color: p.ink)),
          Text('入力日　$_inputDate', style: TextStyle(color: p.ink)),
        ],
      ),
    );
  }

  Widget _buildDialogFooter() {
    final error = _error;
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('キャンセル'),
              ),
              FilledButton.icon(
                onPressed: _saving ? null : _submit,
                icon: const Icon(Icons.send_outlined),
                label: Text(widget.application == null ? '提出' : '編集して再提出'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
