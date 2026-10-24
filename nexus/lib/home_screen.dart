import 'package:flutter/material.dart';

import 'features/auth/auth_session.dart';
import 'features/auth/image_picker_service.dart';
import 'features/auth/user.dart';
import 'features/auth/user_avatar.dart';
import 'features/auth/user_create_screen.dart';
import 'features/auth/user_list_screen.dart';
import 'features/auth/user_profile_screen.dart';
import 'features/application/application_repository.dart';
import 'features/application/application_screen.dart';
import 'features/records/records_repository.dart';
import 'features/records/records_screen.dart';
import 'features/records/attendance_screen.dart';
import 'features/class_room/class_room.dart';
import 'features/class_room/class_room_repository.dart';
import 'features/class_room/class_room_screen.dart';
import 'features/class_room/local_file_service.dart';
import 'features/home/home_dashboard.dart';
import 'features/notification/notification_center.dart';
import 'features/notification/notifications_screen.dart';
import 'features/notification/timetable_change_notifier.dart';
import 'features/school_class/class_list_screen.dart';
import 'features/school_class/class_repository.dart';
import 'features/settings/app_feature.dart';
import 'features/settings/feature_settings.dart';
import 'features/settings/settings_screen.dart';
import 'features/shell/app_sidebar.dart';
import 'features/subject/subject_list_screen.dart';
import 'features/subject/subject_repository.dart';
import 'features/timetable/timetable_entry.dart';
import 'features/timetable/timetable_repository.dart';
import 'features/timetable/timetable_screen.dart';
import 'features/timetable/timetable_viewer.dart';

/// テスト用のキー
const Key kHomeTabUserListKey = ValueKey('home_tab_user_list');

/// この幅以上ならサイドバーを常時表示し、未満ならドロワーにする
const double _kWideBreakpoint = 700;

/// アプリのホーム画面。
///
/// 左のサイドバーから、有効な機能・設定・ユーザー関連の画面を開く。
/// 本体には、お知らせ・重要系・今日の時間割・未読チャットのカードを並べる。
/// このうち「今日の時間割」だけは時間割のデータから動的に作り、他はデモ用の固定データ
/// （[home_demo_data.dart]）を表示する。機能の有効／無効は設定画面で切り替える。
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.subjectRepository,
    required this.timetableRepository,
    required this.classRepository,
    required this.classRoomRepository,
    this.applicationRepository,
    this.academicRecordsRepository,
    this.localFileService = const FilePickerLocalFileService(),
    this.imagePicker = const FilePickerImagePicker(),
    this.canEditTimetable = true,
    this.timetableViewer = const TimetableViewer.everyone(),
    this.featureSettings,
    this.session,
    this.notificationCenter,
    this.timetableNotifier,
  });

  final SubjectRepository subjectRepository;
  final TimetableRepository timetableRepository;
  final ClassRepository classRepository;

  /// クラスルーム（掲示板・ファイル）の保存先
  final ClassRoomRepository classRoomRepository;
  final ApplicationRepository? applicationRepository;
  final AcademicRecordsRepository? academicRecordsRepository;

  /// クラスルームのファイルを選んでアップロード・保存する端末側の窓口
  final LocalFileService localFileService;

  /// ユーザー画面でアイコンにする画像を選ぶ端末側の窓口
  final ImagePickerService imagePicker;

  /// 時間割の登録・編集を許可するか（ユーザロール対応までは全員 true）
  final bool canEditTimetable;

  /// 時間割を見る人（学生・教員）。ロール対応までは全クラス対象
  final TimetableViewer timetableViewer;

  /// 機能の有効／無効。省略するとすべて有効で始まる
  final FeatureSettings? featureSettings;

  /// ログイン状態。省略するとログインなしで動く（ユーザー作成・ログアウトの項目も出ない）
  final AuthSession? session;

  /// ログイン中のユーザーの通知。サイドバーの「通知」の未読バッジと、通知一覧に使う。
  /// 省略するとバッジは出ず、「通知」を押しても何も起きない
  final NotificationCenter? notificationCenter;

  /// 時間割を追加・更新したときに、そのクラスのユーザーへの通知を作る。省略すると作らない
  final TimetableChangeNotifier? timetableNotifier;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final FeatureSettings _settings;
  late final bool _ownsSettings;

  /// 今日の授業（時限順）。読み込み中は null
  List<TimetableEntry>? _todayEntries;

  @override
  void initState() {
    super.initState();
    _ownsSettings = widget.featureSettings == null;
    _settings = widget.featureSettings ?? FeatureSettings();
    _loadToday();
  }

  @override
  void dispose() {
    if (_ownsSettings) _settings.dispose();
    super.dispose();
  }

  /// 今日の授業を時間割のデータから読み込む。
  ///
  /// 学生は所属クラス、教員は自分が担当する授業に絞る（[TimetableViewer.isMyEntry]）。
  /// 全員対象のときは、複数クラスが混ざらないよう先頭のクラスだけを出す。
  Future<void> _loadToday() async {
    List<TimetableEntry> mine;
    try {
      final today = timetableDateOnly(DateTime.now());
      final all = await widget.timetableRepository.findAll(
        from: today,
        to: today,
      );
      mine = all.where(widget.timetableViewer.isMyEntry).toList();
      if (widget.timetableViewer.isEveryone && mine.isNotEmpty) {
        final classId = mine.first.classId;
        mine = mine.where((e) => e.classId == classId).toList();
      }
      mine.sort((a, b) => a.period.compareTo(b.period));
    } catch (_) {
      // 読み込めないときは「授業なし」として表示を続ける（ホーム全体は止めない）
      mine = const [];
    }
    if (!mounted) return;
    setState(() => _todayEntries = mine);
  }

  /// ログイン中のアカウントの表示名（未ログインならデモ用の名前）
  String get _accountLabel {
    final user = widget.session?.currentUser;
    return user == null ? 'アカウント名' : '${user.displayName}（${user.role.label}）';
  }

  /// 時間割を保存（追加・更新）したとき、そのクラスに所属するユーザー（操作した本人を除く）への通知を作る。
  /// 通知の作成に失敗しても、時間割の保存は取り消されない
  Future<void> _onTimetableSaved(
    TimetableEntry entry,
    TimetableEntry? previous,
  ) async {
    await widget.timetableNotifier?.notifySaved(
      entry: entry,
      previous: previous,
      actorId: widget.session?.currentUser?.id,
    );
  }

  /// 機能ボタンの遷移先
  Widget _screenFor(AppFeature feature) {
    switch (feature) {
      case AppFeature.timetable:
        return TimetableScreen(
          repository: widget.timetableRepository,
          classRepository: widget.classRepository,
          subjectRepository: widget.subjectRepository,
          canEdit: widget.canEditTimetable,
          viewer: widget.timetableViewer,
          accountName: _accountLabel,
          notificationCount: widget.notificationCenter?.unreadCount ?? 0,
          onEntrySaved: _onTimetableSaved,
        );
      case AppFeature.subject:
        return SubjectListScreen(repository: widget.subjectRepository);
      case AppFeature.schoolClass:
        final user = widget.session?.currentUser;
        return ClassListScreen(
          repository: widget.classRepository,
          searchOverride: user == null
              ? null
              : (query) => widget.classRoomRepository.accessibleClasses(
                    query: query,
                    userId: user.id,
                    role: user.role,
                  ),
          canCreate: user == null || user.role.isTeacher,
          createdBy: user?.id,
          creatorRole: user?.role,
          // クラスをタップするとそのクラスのクラスルームを開く
          roomBuilder: (context, schoolClass, courseName) => ClassRoomScreen(
            schoolClass: schoolClass,
            courseName: courseName,
            repository: widget.classRoomRepository,
            fileService: widget.localFileService,
            authRepository: widget.session?.repository,
            iconCache: widget.session?.icons,
            actorId: widget.session?.currentUser?.id,
            actorRole: widget.session?.currentUser?.role,
            authorName:
                widget.session?.currentUser?.displayName ?? kSystemUserName,
            // 時間割は、すでにある時間割画面をそのクラスのタブで開く
            onOpenTimetable: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => TimetableScreen(
                  repository: widget.timetableRepository,
                  classRepository: widget.classRepository,
                  subjectRepository: widget.subjectRepository,
                  canEdit: widget.canEditTimetable,
                  viewer: widget.timetableViewer,
                  initialClassId: schoolClass.id,
                  accountName: _accountLabel,
                  notificationCount:
                      widget.notificationCenter?.unreadCount ?? 0,
                  onEntrySaved: _onTimetableSaved,
                ),
              ),
            ),
          ),
        );
      case AppFeature.applications:
        if (widget.session == null || widget.applicationRepository == null) {
          return const Scaffold(body: Center(child: Text('申請機能にはログインが必要です')));
        }
        return ApplicationScreen(
          repository: widget.applicationRepository!,
          session: widget.session!,
        );
      case AppFeature.academicRecords:
        final user = widget.session?.currentUser;
        final repository = widget.academicRecordsRepository;
        if (user == null || repository == null) {
          return const Scaffold(body: Center(child: Text('ログインが必要です')));
        }
        if (user.role != UserRole.student) {
          return AttendanceManagementScreen(
            records: repository,
            classRooms: widget.classRoomRepository,
            subjects: widget.subjectRepository,
            timetable: widget.timetableRepository,
            user: user,
          );
        }
        return AcademicRecordsScreen(repository: repository, user: user);
    }
  }

  /// 画面を開き、戻ってきたら今日の時間割を読み込み直す（時間割を編集した直後でも最新になる）
  Future<void> _push(Widget screen) async {
    await Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => screen));
    if (mounted) await _loadToday();
  }

  void _openFeature(AppFeature feature) => _push(_screenFor(feature));

  void _openSettings() => _push(SettingsScreen(settings: _settings));

  /// 通知一覧を開く
  void _openNotifications() {
    final center = widget.notificationCenter;
    if (center == null) return;
    _push(NotificationsScreen(center: center));
  }

  /// ユーザー画面（自分の情報・ロールの確認とアイコンの設定）を開く
  void _openProfile(AppUser user) {
    final session = widget.session;
    if (session == null) return;
    _push(
      UserProfileScreen(
        user: user,
        repository: session.repository,
        icons: session.icons,
        imagePicker: widget.imagePicker,
      ),
    );
  }

  void _openUserCreate(AppUser creator) {
    _push(
      UserCreateScreen(
        repository: widget.session!.repository,
        creator: creator,
      ),
    );
  }

  void _openUserList(AppUser user) {
    final session = widget.session;
    if (session == null) return;
    _push(
      UserListScreen(
        repository: session.repository,
        currentUser: user,
        icons: session.icons,
      ),
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('ログアウト'),
        content: const Text('ログアウトしますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('ログアウト'),
          ),
        ],
      ),
    );
    if (ok == true) widget.session?.logout();
  }

  /// 左のサイドバー。「チャット」は今は表示するだけで何も起きない。
  /// 「通知」には未読件数のバッジが出て、押すと通知一覧を開く。
  /// 「その他機能」の下には、時間割以外の有効な機能と、設定・ユーザー関連を並べる。
  Widget _buildSidebar(
    AppUser? user,
    List<AppFeature> features, {
    required bool inDrawer,
  }) {
    // ドロワーから開くときは、先にドロワーを閉じる
    VoidCallback act(VoidCallback action) => () {
          if (inDrawer) Navigator.of(context).pop();
          action();
        };

    return AppSidebar(
      accountName: _accountLabel,
      accountAvatar: user == null
          ? null
          : UserAvatar(
              userId: user.id,
              name: user.displayName,
              cache: widget.session?.icons,
              radius: 20,
            ),
      onAccountTap: user == null ? null : act(() => _openProfile(user)),
      children: [
        const SidebarItem(label: 'ホーム', selected: true),
        const SidebarItem(label: 'チャット'),
        if (features.contains(AppFeature.timetable))
          SidebarItem(
            label: AppFeature.timetable.label,
            onTap: act(() => _openFeature(AppFeature.timetable)),
          ),
        SidebarItem(
          label: '通知',
          badge: widget.notificationCenter?.unreadCount ?? 0,
          onTap: widget.notificationCenter == null ? null : act(_openNotifications),
        ),
        const SizedBox(height: 24),
        const SidebarItem(label: 'その他機能'),
        for (final feature in features)
          if (feature != AppFeature.timetable)
            SidebarItem(
              label: feature.label,
              compact: true,
              onTap: act(() => _openFeature(feature)),
            ),
        if (features.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(52, 8, 16, 8),
            child: Text(
              '有効な機能がありません\n設定から機能を有効にしてください',
              style: TextStyle(fontSize: 13),
            ),
          ),
        // 管理者だけに出す（ユーザー一覧）
        if (user != null && user.role.isAdmin)
          SidebarItem(
            key: kHomeTabUserListKey,
            label: 'ユーザー一覧',
            compact: true,
            onTap: act(() => _openUserList(user)),
          ),
        // 自分より下の役割のユーザーを作れる人（管理者・教員）だけに出す
        if (user != null && user.role.creatableRoles.isNotEmpty)
          SidebarItem(
            label: 'ユーザー作成',
            compact: true,
            onTap: act(() => _openUserCreate(user)),
          ),
        if (user != null)
          SidebarItem(
            label: 'ユーザー',
            compact: true,
            onTap: act(() => _openProfile(user)),
          ),
        SidebarItem(
          label: '設定',
          compact: true,
          onTap: act(_openSettings),
        ),
        if (user != null)
          SidebarItem(
            label: 'ログアウト',
            compact: true,
            onTap: act(_confirmLogout),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.session?.currentUser;
    final wide = MediaQuery.sizeOf(context).width >= _kWideBreakpoint;

    return ListenableBuilder(
      // 機能の有効・無効と、通知の未読数のどちらが変わっても作り直す
      listenable: Listenable.merge([
        _settings,
        if (widget.notificationCenter != null) widget.notificationCenter!,
      ]),
      builder: (context, _) {
        final features = _settings.enabledFeatures;
        final sidebar = _buildSidebar(user, features, inDrawer: !wide);

        return Scaffold(
          backgroundColor: Colors.white,
          appBar: wide ? null : AppBar(title: const Text('NEXUS')),
          drawer: wide ? null : Drawer(child: sidebar),
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (wide) SizedBox(width: 224, child: sidebar),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: HomeDashboard(
                    todayEntries: _todayEntries,
                    showTimetable: features.contains(AppFeature.timetable),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
