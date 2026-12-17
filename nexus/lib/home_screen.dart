import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import 'features/auth/auth_session.dart';
import 'features/auth/image_picker_service.dart';
import 'features/auth/mono_form_theme.dart';
import 'features/auth/user.dart';
import 'features/auth/user_avatar.dart';
import 'features/auth/user_create_screen.dart';
import 'features/auth/user_list_screen.dart';
import 'features/auth/user_profile_screen.dart';
import 'features/application/application_repository.dart';
import 'features/application/application_screen.dart';
import 'features/records/records_repository.dart';
import 'features/records/records_screen.dart';
import 'features/records/attendance_rules.dart';
import 'features/records/attendance_screen.dart';
import 'features/class_room/class_room.dart';
import 'features/class_room/class_room_repository.dart';
import 'features/class_room/class_room_screen.dart';
import 'features/class_room/local_file_service.dart';
import 'features/call/call_center.dart';
import 'features/call/incoming_call_overlay.dart';
import 'features/chat/chat.dart' show ChatException;
import 'features/chat/chat_center.dart';
import 'features/chat/chat_online_avatar.dart';
import 'features/chat/chat_screen.dart';
import 'features/home/home_dashboard.dart';
import 'features/notification/notification_center.dart';
import 'features/notification/class_room_notifier.dart';
import 'features/notification/notifications_screen.dart';
import 'features/notification/timetable_change_notifier.dart';
import 'features/school_class/class_list_screen.dart';
import 'features/school_class/class_repository.dart';
import 'features/school_class/school_class.dart';
import 'features/settings/academic_config.dart';
import 'features/settings/app_feature.dart';
import 'features/settings/attendance_settings.dart';
import 'features/settings/chat_settings.dart';
import 'features/settings/feature_settings.dart';
import 'features/settings/grade_settings.dart';
import 'features/settings/settings_screen.dart';
import 'features/settings/theme_color_settings.dart';
import 'features/shell/app_shell.dart';
import 'features/shell/app_sidebar.dart';
import 'features/shell/app_url.dart';
import 'features/shell/mobile_more_menu.dart';
import 'features/shell/mono_list_widgets.dart';
import 'features/shell/resizable_sidebar.dart';
import 'features/subject/course_subject_screen.dart';
import 'features/subject/subject.dart';
import 'features/subject/subject_repository.dart';
import 'features/timetable/timetable_entry.dart';
import 'features/timetable/timetable_repository.dart';
import 'features/timetable/timetable_screen.dart';
import 'features/timetable/timetable_period_config.dart';
import 'features/timetable/timetable_viewer.dart';

/// テスト用のキー
const Key kHomeTabUserListKey = ValueKey('home_tab_user_list');

/// サイドバー下部のユーザー名メニューの「ログアウト」
const Key kHomeLogoutKey = ValueKey('home_logout');

/// サイドバーの「設定」の見出し（「その他機能」の下にあるアコーディオン）。
/// 押すと設定の項目が開閉する
const Key kHomeSettingsKey = ValueKey('home_settings');

/// 設定アコーディオンの中の項目（`home_settings_attendance` など）
Key homeSettingsSectionKey(SettingsSection section) =>
    ValueKey('home_settings_${section.name}');

/// 機能ごとの URL
String _featurePath(AppFeature feature) => switch (feature) {
  AppFeature.timetable => '/timetable',
  AppFeature.subject => '/subjects',
  AppFeature.schoolClass => '/classes',
  AppFeature.applications => '/applications',
  AppFeature.academicRecords => '/records',
  AppFeature.userCreate => '/users/new',
};

/// サイドバーで同時に開けるアコーディオン。どちらか1つだけが開く
/// （「その他機能」が開いていれば「設定」は閉じ、「設定」を開けば「その他機能」は閉じる）
enum _SidebarMenu { other, settings }

/// この幅以上ならサイドバーを常時表示し、未満ならドロワーにする
const double _kWideBreakpoint = kSidebarWideBreakpoint;

/// アプリのホーム画面。
///
/// 左のサイドバーから、有効な機能・設定・ユーザー関連の画面を開く。
/// 本体には、重要・お知らせ・今日の時間割・未読チャットのカードを並べる。
/// このうち「今日の時間割」は時間割のデータから、「未読チャット」はチャットの会話一覧から、
/// 「お知らせ」は各クラスの掲示板の未読の投稿から、「重要」は掲示板でタグ（重要・締切）を付けた
/// 投稿から、それぞれ動的に作る。機能の有効／無効は設定画面で切り替える。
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
    this.chatSettings,
    this.themeColorSettings,
    this.attendanceSettings,
    this.timetablePeriodSettings,
    this.gradeSettings,
    this.session,
    this.institutionName,
    this.notificationCenter,
    this.timetableNotifier,
    this.chatCenter,
    this.callCenter,
    this.classRoomNotifier,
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

  /// ユーザー画面・チャット（画像の添付、グループのアイコン）で画像を選ぶ端末側の窓口
  final ImagePickerService imagePicker;

  /// 時間割の登録・編集を許可するか（ユーザロール対応までは全員 true）
  final bool canEditTimetable;

  /// 時間割を見る人（学生・教員）。ロール対応までは全クラス対象
  final TimetableViewer timetableViewer;

  /// 機能の有効／無効。省略するとすべて有効で始まる
  final FeatureSettings? featureSettings;

  /// 端末内だけで保存するテーマカラー設定
  final ThemeColorSettings? themeColorSettings;

  /// 端末内だけで保存するチャット送信キー設定
  final ChatSettings? chatSettings;

  /// 出席設定（遅刻・早退→欠課、欠課→欠席の換算ルール）。管理者の設定画面の「出席設定」タブで変え、
  /// 出席管理・出席・成績の集計と評価不可の判定に使う。省略するとメモリ上の既定値で始める
  final AttendanceSettings? attendanceSettings;

  /// 管理者が設定した時限数と授業時間帯
  final TimetablePeriodSettings? timetablePeriodSettings;

  /// 成績設定（評価段階・評価名・基準点）。管理者の設定画面の「成績設定」タブで変え、
  /// 成績表（PDF）の評価に使う。省略するとメモリ上の既定値で始める
  final GradeSettings? gradeSettings;

  /// ログイン状態。省略するとログインなしで動く（ユーザー作成・ログアウトの項目も出ない）
  final AuthSession? session;

  /// ログイン前に選択した教育機関名。
  final String? institutionName;

  /// ログイン中のユーザーの通知。サイドバーの「通知」の未読バッジと、通知一覧に使う。
  /// 省略するとバッジは出ず、「通知」を押しても何も起きない
  final NotificationCenter? notificationCenter;

  /// 時間割を追加・更新したときに、そのクラスのユーザーへの通知を作る。省略すると作らない
  final TimetableChangeNotifier? timetableNotifier;

  /// クラスルームの投稿・編集・コメント・リアクションを通知にする。省略すると通知は作らない
  final ClassRoomNotifier? classRoomNotifier;

  /// チャット（1対1のテキスト）。サイドバーの「チャット」の未読バッジと、チャット画面に使う。
  /// 省略するか、ログインしていないときは、「チャット」を押しても何も起きない
  final ChatCenter? chatCenter;

  /// チャット通話（1対1・グループ）とリアルタイム着信ポップアップの窓口
  final CallCenter? callCenter;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final FeatureSettings _settings;
  late final bool _ownsSettings;

  /// 出席設定。渡されていないときだけ、ここで作って捨てる
  AttendanceSettings? _ownedAttendanceSettings;
  AttendanceSettings get _attendanceSettings =>
      widget.attendanceSettings ??
      (_ownedAttendanceSettings ??= AttendanceSettings());

  /// 成績設定。渡されていないときだけ、ここで作って捨てる
  GradeSettings? _ownedGradeSettings;
  GradeSettings get _gradeSettings =>
      widget.gradeSettings ?? (_ownedGradeSettings ??= GradeSettings());

  /// 時間割を見る人。学生は所属クラスだけに絞る（渡された viewer が全員対象でも）。
  /// 所属クラスが変わることがあるので、ホームに戻るたびに作り直す
  late Future<TimetableViewer> _viewerFuture = _resolveViewer();

  Future<TimetableViewer> _resolveViewer() async {
    final user = widget.session?.currentUser;
    if (user == null || !user.role.isStudent) return widget.timetableViewer;
    try {
      final classes = await widget.classRoomRepository.accessibleClasses(
        query: const ClassQuery(),
        userId: user.id,
        role: user.role,
      );
      return TimetableViewer.student(classIds: {for (final c in classes) c.id});
    } catch (_) {
      // 取得できないときも他クラスは見せない
      return const TimetableViewer.student(classIds: {});
    }
  }

  /// 時間割画面。viewer が決まるまで（学生の所属クラスの取得中）は読み込み表示
  Widget _timetableScreen({
    String? initialClassId,
    DateTime? initialDate,
    bool initialDayView = false,
  }) {
    return FutureBuilder<TimetableViewer>(
      future: _viewerFuture,
      builder: (context, snapshot) {
        final viewer = snapshot.data;
        if (viewer == null) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        return TimetableScreen(
          repository: widget.timetableRepository,
          classRepository: widget.classRepository,
          subjectRepository: widget.subjectRepository,
          canEdit: _canEditTimetable,
          viewer: viewer,
          initialClassId: initialClassId,
          initialDate: initialDate,
          initialDayView: initialDayView,
          accountName: _accountLabel,
          notificationCount: widget.notificationCenter?.unreadCount ?? 0,
          onEntrySaved: _onTimetableSaved,
          onEventSaved: _onTimetableEventSaved,
          embedded: true,
          loadTeachers: widget.session?.repository.allUsers,
          personalEditing: !_isStaff,
          periodSettings: widget.timetablePeriodSettings,
        );
      },
    );
  }

  /// 今日の授業（時限順）。読み込み中は null
  final ValueNotifier<List<TimetableEntry>?> _today = ValueNotifier(null);

  /// 今日の行事（今日の授業があるクラス、学生なら所属クラスのもの）
  final ValueNotifier<List<TimetableEvent>> _todayEvents = ValueNotifier(
    const [],
  );

  /// ホームに戻ってきたときに増やす。重要（タグ付きの投稿）・お知らせ（未読の投稿）のカードが、
  /// これを受けて読み直す（掲示板で読んだ・タグを付け外しした結果をホームに反映する）
  final ValueNotifier<int> _boardRefresh = ValueNotifier(0);

  /// 幅が広いとき、サイドバーの右側で画面を切り替える Navigator。
  /// サイドバーは作り直さず、この中身だけが変わる
  final GlobalKey<NavigatorState> _contentKey = GlobalKey<NavigatorState>();
  final GlobalKey<ScaffoldState> _mobileScaffoldKey =
      GlobalKey<ScaffoldState>();
  late final _HomeRouteObserver _observer = _HomeRouteObserver(_onReturnedHome);

  /// 現在表示しているトップレベル画面（ホーム時は null）。広い画面と狭い画面で共有する。
  /// GlobalKey を持つので、画面幅が変わってレイアウトが切り替わっても状態ごと引き継がれる
  Widget? _activeScreen;
  String _mobileTitle = 'NEXUS';

  /// [_activeScreen] の URL（ホームは '/'）
  String _screenPath = '/';

  /// サイドバーで選択中の項目（下線付き）。ホームなら [_homeSelected]、機能なら [_currentFeature]、
  /// 通知なら [_notificationsSelected]、チャットなら [_chatSelected]。設定・ユーザー系の画面ではどれも選ばれない
  bool _homeSelected = true;
  AppFeature? _currentFeature;
  bool _notificationsSelected = false;
  bool _chatSelected = false;

  /// 設定で選択中の項目（「設定」アコーディオンの中で背景を濃くする）
  SettingsSection? _settingsSection;

  /// 開いているアコーディオン（「その他機能」「設定」のどちらか1つだけ。どちらも閉じているなら null）
  _SidebarMenu? _expandedMenu;

  /// 狭い画面で、下部メニューの「その他」から出す、下から上に開くメニューを開いているか
  bool _moreOpen = false;

  @override
  void initState() {
    super.initState();
    _ownsSettings = widget.featureSettings == null;
    _settings = widget.featureSettings ?? FeatureSettings();
    _loadToday();
    AppUrl.instance.attach(_applyPath);
    // URL を直接開いた・再読み込みしたときは、その画面を開く
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && AppUrl.instance.path != '/') {
        _openPath(AppUrl.instance.path);
      }
    });
  }

  @override
  void dispose() {
    AppUrl.instance.detach(_applyPath);
    if (_ownsSettings) _settings.dispose();
    _ownedAttendanceSettings?.dispose();
    _ownedGradeSettings?.dispose();
    _today.dispose();
    _todayEvents.dispose();
    _boardRefresh.dispose();
    super.dispose();
  }

  /// 今日の授業を時間割のデータから読み込む。
  ///
  /// 学生は所属クラス、教員は自分が担当する授業に絞る（[TimetableViewer.isMyEntry]）。
  /// 全員対象のときは、複数クラスが混ざらないよう先頭のクラスだけを出す。
  Future<void> _loadToday() async {
    // 管理者にはホーム（今日の時間割）がないので読み込まない
    if (_isAdminUser) return;
    List<TimetableEntry> mine;
    var events = <TimetableEvent>[];
    try {
      final viewer = await (_viewerFuture = _resolveViewer());
      final today = timetableDateOnly(DateTime.now());
      final all = await widget.timetableRepository.findAll(
        from: today,
        to: today,
      );
      mine = all.where(viewer.isMyEntry).toList();
      if (viewer.isEveryone && mine.isNotEmpty) {
        final classId = mine.first.classId;
        mine = mine.where((e) => e.classId == classId).toList();
      }
      mine.sort((a, b) => a.period.compareTo(b.period));
      // 行事は、今日の授業があるクラスと、学生なら所属するクラスのものを出す
      final classIds = {for (final e in mine) e.classId, ...viewer.classIds};
      final todays = await widget.timetableRepository.findEvents(
        from: today,
        to: today,
      );
      events = [
        for (final e in todays)
          if (classIds.contains(e.classId)) e,
      ];
    } catch (_) {
      // 読み込めないときは「授業なし」として表示を続ける（ホーム全体は止めない）
      mine = const [];
      events = const [];
    }
    if (!mounted) return;
    _todayEvents.value = events;
    _today.value = mine;
    // 掲示板の投稿のカードも読み直す（ホームに戻るたびにここを通る）
    _boardRefresh.value++;
  }

  /// サイドバーを常時表示する幅か
  bool get _isWide => MediaQuery.sizeOf(context).width >= _kWideBreakpoint;

  /// 右側の画面がホームに戻ったときの後始末（戻るボタンで戻った場合も含む）。
  /// サイドバーの選択をホームに戻し、今日の時間割を読み直す
  void _onReturnedHome() {
    // 画面遷移の最中に setState しないよう、次のフレームで行う
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _homeSelected = true;
        _currentFeature = null;
        _notificationsSelected = false;
        _chatSelected = false;
        _settingsSection = null;
        _activeScreen = null;
        _mobileTitle = 'NEXUS';
      });
      _screenPath = '/';
      AppUrl.instance.go('/');
      _loadToday();
    });
  }

  /// アニメーションなしのルート（右側の画面を、サイドバーはそのままで即座に切り替える）
  PageRoute<void> _plainRoute(Widget screen) => PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => screen,
  );

  /// 学生以外か。未ログイン（開発用にログインなしで動かす場合）は制限しない
  bool get _isStaff {
    final user = widget.session?.currentUser;
    return user == null || user.role.isStaff;
  }

  /// ログイン中のユーザーが管理者か。管理者はホーム・チャット・通知・時間割・学科科目・クラス・
  /// 各種申請・出席成績を使えず、ユーザー一覧・ユーザー作成・設定（機能追加・チャットを除く）・
  /// ユーザー情報だけを使う（ロール別機能使用可能一覧）。未ログイン（開発用）は false
  bool get _isAdminUser => widget.session?.currentUser?.role.isAdmin ?? false;

  /// 管理者には通知・チャットを見せない
  ChatCenter? get _chatCenter => _isAdminUser ? null : widget.chatCenter;
  NotificationCenter? get _notificationCenter =>
      _isAdminUser ? null : widget.notificationCenter;

  /// [all]（有効な機能）のうち、[user] に見せるもの。
  /// 管理者は機能追加の切り替えを使えないので、ユーザー作成は有効・無効にかかわらず出す
  List<AppFeature> _visibleFeatures(List<AppFeature> all, AppUser? user) {
    final result = [
      for (final f in all)
        if (_featureVisibleTo(f, user)) f,
    ];
    if (user != null &&
        user.role.isAdmin &&
        !result.contains(AppFeature.userCreate) &&
        _featureVisibleTo(AppFeature.userCreate, user)) {
      result.add(AppFeature.userCreate);
    }
    return result;
  }

  /// このユーザーに、機能をサイドバーで見せるか。
  /// 「科目」は学生と教員（広報）には不要、「学科」は学生には不要なので出さない。
  /// 教員（広報）・教員（事務）は、どの機能も出さない（ホーム・チャット・通知・設定・ログアウトだけ）。
  /// 教員（就職）は、時間割と各種申請だけ（クラス・科目・学科・出席・成績は出さない）
  bool _featureVisibleTo(AppFeature feature, AppUser? user) {
    // ユーザー作成は、ユーザーを作れるロールだけ（機能追加の切り替えにも同じ条件で出る）。
    // ログインなし（開発用）では出さない。他の機能のロール別の絞り込みより先に判定する
    if (feature == AppFeature.userCreate) {
      return user != null &&
          widget.session != null &&
          user.role != UserRole.publicityTeacher &&
          user.role.creatableRoles.isNotEmpty;
    }
    if (user == null) return true;
    // 管理者は、ユーザー作成（上で判定済み）以外の機能を使わない。
    // 出席・成績は設定（出席設定・成績設定）だけ
    if (user.role.isAdmin) return false;
    // 教員（広報）・教員（事務）は、ホーム・チャット・通知・設定・ログアウトだけ（機能はひとつも出さない）
    if (user.role == UserRole.publicityTeacher ||
        user.role == UserRole.clerkTeacher) {
      return false;
    }
    if (user.role == UserRole.careerTeacher) {
      return feature == AppFeature.timetable ||
          feature == AppFeature.applications;
    }
    // 出席・成績は各教員が操作・登録する。管理者は設定（出席設定・成績設定）だけで、この機能は使わない
    if (user.role.isAdmin && feature == AppFeature.academicRecords) {
      return false;
    }
    // 学科・科目はひとつの画面（学生には不要なので出さない）
    if (feature == AppFeature.subject) {
      return !user.role.isStudent && user.role != UserRole.publicityTeacher;
    }
    return true;
  }

  /// 時間割を編集できるか。学生は自分用の登録だけ（[TimetableScreen.personalEditing]）
  bool get _canEditTimetable => widget.canEditTimetable;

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

  /// 行事を保存（追加・更新）したときも、同じようにそのクラスのユーザーへの通知を作る
  Future<void> _onTimetableEventSaved(
    TimetableEvent event,
    TimetableEvent? previous,
  ) async {
    await widget.timetableNotifier?.notifyEventSaved(
      event: event,
      previous: previous,
      actorId: widget.session?.currentUser?.id,
    );
  }

  /// クラスのクラスルーム（掲示板・ファイル・メンバー・時間割）。クラス一覧と、ホームの
  /// 重要・お知らせの投稿から開く
  Widget _classRoomScreen(SchoolClass schoolClass, String? courseName) {
    return ClassRoomScreen(
      schoolClass: schoolClass,
      courseName: courseName,
      repository: widget.classRoomRepository,
      fileService: widget.localFileService,
      authRepository: widget.session?.repository,
      iconCache: widget.session?.icons,
      actorId: widget.session?.currentUser?.id,
      actorRole: widget.session?.currentUser?.role,
      authorName: widget.session?.currentUser?.displayName ?? kSystemUserName,
      notifier: widget.classRoomNotifier,
      onOpenChat: _canChat ? _openMemberChat : null,
      // 時間割は、すでにある時間割画面をそのクラスのタブで開く
      onOpenTimetable: () => _push(
        _timetableScreen(initialClassId: schoolClass.id),
        path: _featurePath(AppFeature.timetable),
        current: AppFeature.timetable,
      ),
    );
  }

  /// ホームの重要・お知らせの投稿から、そのクラスのクラスルームを開く。
  /// クラスが見つからないとき（削除されたなど）は何もしない
  Future<void> _openClassRoom(String classId) async {
    if (_isAdminUser) return;
    final SchoolClass? schoolClass;
    try {
      schoolClass = await widget.classRepository.findById(classId);
    } catch (_) {
      return;
    }
    if (schoolClass == null || !mounted) return;
    final targetClass = schoolClass;
    final path =
        '${_featurePath(AppFeature.schoolClass)}/${Uri.encodeComponent(classId)}';
    if (!_isWide) {
      AppUrl.instance.go(path);
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => Theme(
            data: monoScreenTheme(Theme.of(context)),
            child: _classRoomScreen(targetClass, null),
          ),
        ),
      );
      // 画面の戻るボタンで閉じたときは、URL も戻す
      if (AppUrl.instance.path == path) {
        AppUrl.instance.go(_screenPath, replace: true);
      }
      if (mounted) await _loadToday();
      return;
    }
    await _push(
      _classRoomScreen(targetClass, null),
      path: path,
      current: AppFeature.schoolClass,
    );
  }

  /// 機能ボタンの遷移先
  Widget _screenFor(AppFeature feature) {
    switch (feature) {
      case AppFeature.timetable:
        return _timetableScreen();
      case AppFeature.subject:
        // 学科と科目はタブで切り替えるひとつの画面。
        // 学科の追加・修正・削除と科目の作成・編集は、学生以外だけができる
        return CourseSubjectScreen(
          classRepository: widget.classRepository,
          subjectRepository: widget.subjectRepository,
          canManage: _isStaff,
          showIds: !(widget.session?.currentUser?.role.isStudent ?? false),
          // 科目の学科名は、存在する学科＋「共通」から選ぶ
          loadDepartments: () async => [
            for (final course in await widget.classRepository.courses())
              course.name,
          ],
          // 科目の担当教員（最大3人）は、ユーザーの教員から選ぶ
          loadTeachers: widget.session?.repository.allUsers,
        );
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
          // 学生には、上部のクラス抽出（年度・学科・学年）は出さない
          showFilters: user == null || !user.role.isStudent,
          createdBy: user?.id,
          creatorRole: user?.role,
          // クラスをタップするとそのクラスのクラスルームを開く
          roomBuilder: (context, schoolClass, courseName) =>
              _classRoomScreen(schoolClass, courseName),
        );
      case AppFeature.applications:
        if (widget.session == null || widget.applicationRepository == null) {
          return const Scaffold(body: Center(child: Text('申請機能にはログインが必要です')));
        }
        return ApplicationScreen(
          repository: widget.applicationRepository!,
          session: widget.session!,
        );
      case AppFeature.userCreate:
        final creator = widget.session?.currentUser;
        if (creator == null || widget.session == null) {
          return const Scaffold(body: Center(child: Text('ユーザー作成にはログインが必要です')));
        }
        return _userCreateScreen(creator);
      case AppFeature.academicRecords:
        final user = widget.session?.currentUser;
        final repository = widget.academicRecordsRepository;
        if (user == null || repository == null) {
          return const Scaffold(body: Center(child: Text('ログインが必要です')));
        }
        // 出席設定・成績設定を変えたら、開いている画面の集計も即座に変わるよう、
        // 設定を購読して作り直す（狭い画面では設定画面の下に開いたままになるため）
        return ListenableBuilder(
          listenable: Listenable.merge([
            _attendanceSettings,
            _gradeSettings,
            AcademicSettings.shared,
          ]),
          builder: (context, _) {
            if (user.role != UserRole.student) {
              return AttendanceManagementScreen(
                records: repository,
                classRooms: widget.classRoomRepository,
                subjects: widget.subjectRepository,
                timetable: widget.timetableRepository,
                classRepository: widget.classRepository,
                user: user,
                rules: _attendanceSettings.rules,
                fileService: widget.localFileService,
                gradeScale: _gradeSettings.scale,
                loadProfile: widget.session?.repository.profile,
              );
            }
            return AcademicRecordsScreen(
              repository: repository,
              user: user,
              subjects: widget.subjectRepository,
              rules: _attendanceSettings.rules,
              fileService: widget.localFileService,
              gradeScale: _gradeSettings.scale,
              // 成績表（PDF）のヘッダー（氏名・生年月日・学科・クラス）と、学年ごとの出欠の集計に使う
              loadProfile: widget.session?.repository.profile,
              loadCourses: widget.classRepository.courses,
              loadClasses: () => widget.classRoomRepository.accessibleClasses(
                query: const ClassQuery(),
                userId: user.id,
                role: user.role,
              ),
            );
          },
        );
    }
  }

  /// 画面を開き、戻ってきたら今日の時間割を読み込み直す（時間割を編集した直後でも最新になる）
  ///
  /// 幅が広いときは、サイドバーはそのままで右パネルの中身だけを即座に切り替える。
  /// 幅が狭いときは、単一シェル（AppBar / Drawer / ボトムナビ）の中身を切り替える。
  /// [current] はサイドバーで選択中にする機能、[notifications] は「通知」を選択中にするか。
  Future<void> _push(
    Widget screen, {
    required String path,
    AppFeature? current,
    bool notifications = false,
    bool chat = false,
    SettingsSection? settingsSection,
    String? title,
  }) async {
    final featureScreen = KeyedSubtree(
      key: GlobalKey(),
      child: Builder(
        builder: (context) =>
            Theme(data: monoScreenTheme(Theme.of(context)), child: screen),
      ),
    );
    final resolvedTitle =
        title ??
        (settingsSection != null
            ? '設定 ・ ${settingsSection.label}'
            : notifications
            ? '通知'
            : chat
            ? 'チャット'
            : current?.label ?? 'NEXUS');
    // 設定の項目を開いたら「設定」を、その他の機能を開いたら「その他機能」を開いておく
    // （どちらか1つだけ開くので、もう一方は閉じる）
    final menu = settingsSection != null
        ? _SidebarMenu.settings
        : (current != null && current != AppFeature.timetable
              ? _SidebarMenu.other
              : _expandedMenu);
    if (menu != _expandedMenu) setState(() => _expandedMenu = menu);
    if (_isWide) {
      final navigator = _contentKey.currentState;
      if (navigator == null) return;
      setState(() {
        _homeSelected = false;
        _currentFeature = current;
        _notificationsSelected = notifications;
        _chatSelected = chat;
        _settingsSection = settingsSection;
        _activeScreen = featureScreen;
        _mobileTitle = resolvedTitle;
      });
      _screenPath = path;
      AppUrl.instance.go(path);
      // 重ねていくのではなく、ホーム以外を入れ替える（戻るとホーム）
      unawaited(
        navigator.pushAndRemoveUntil<void>(
          _plainRoute(featureScreen),
          (route) => route.isFirst,
        ),
      );
      return;
    }
    // 詳細画面などがルート上に積まれていれば戻してから単一シェルの中身を切り替える
    Navigator.of(context).popUntil((route) => route.isFirst);
    setState(() {
      _moreOpen = false;
      _homeSelected = false;
      _currentFeature = current;
      _notificationsSelected = notifications;
      _chatSelected = chat;
      _settingsSection = settingsSection;
      _activeScreen = featureScreen;
      _mobileTitle = resolvedTitle;
    });
    _screenPath = path;
    AppUrl.instance.go(path);
  }

  /// ブラウザの戻る・進むで URL が変わったとき
  void _applyPath(String path) {
    if (!mounted) return;
    // ダイアログや上に重ねた画面は閉じる
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_moreOpen) setState(() => _moreOpen = false);
    // 下に出ている画面と同じなら、作り直さずそのまま使う
    if (path != _screenPath) _openPath(path);
  }

  /// URL に対応する画面を開く。存在しない、またはこのロールで使えないときはホームにする
  void _openPath(String path) {
    final segments = Uri.parse(path).pathSegments;
    final first = segments.isEmpty ? '' : segments.first;
    final second = segments.length > 1 ? segments[1] : null;
    final user = widget.session?.currentUser;
    bool canUse(AppFeature feature) =>
        _visibleFeatures(_settings.enabledFeatures, user).contains(feature);

    for (final feature in AppFeature.values) {
      if (_featurePath(feature) != '/$first' || !canUse(feature)) continue;
      if (feature == AppFeature.schoolClass && second != null) {
        unawaited(_openClassRoomFromUrl(second));
      } else {
        _openFeature(feature);
      }
      return;
    }

    switch (first) {
      case 'chat' when _canChat:
        _openChat();
        return;
      case 'notifications' when _notificationCenter != null:
        _openNotifications();
        return;
      case 'settings':
        if (second == null) {
          _openSettings();
          return;
        }
        for (final section in _settingsSections(user)) {
          if (section.name == second) {
            _openSettings(section: section);
            return;
          }
        }
      case 'profile' when user != null:
        _openProfile(user);
        return;
      case 'users' when user != null && widget.session != null:
        // 管理者のホーム（最初の画面）がユーザー一覧
        if (second == null && user.role.isAdmin) {
          _goHome();
          _screenPath = '/';
          AppUrl.instance.go('/', replace: true);
          return;
        }
        // 機能追加でユーザー作成をオフにしているときは開かない
        if (second == 'new' && canUse(AppFeature.userCreate)) {
          _openUserCreate(user);
          return;
        }
    }

    _goHome();
    _screenPath = '/';
    AppUrl.instance.go('/', replace: true);
  }

  /// URL で指定されたクラスルームを開く。自分が入れないクラスは開かない
  Future<void> _openClassRoomFromUrl(String classId) async {
    final user = widget.session?.currentUser;
    var allowed = user == null;
    if (user != null) {
      try {
        final classes = await widget.classRoomRepository.accessibleClasses(
          query: const ClassQuery(),
          userId: user.id,
          role: user.role,
        );
        allowed = classes.any((c) => c.id == classId);
      } catch (_) {
        allowed = false;
      }
    }
    if (!mounted) return;
    if (allowed) {
      await _openClassRoom(classId);
    } else {
      _openFeature(AppFeature.schoolClass);
    }
  }

  /// ホームに戻す
  void _goHome() {
    if (_isWide) {
      _contentKey.currentState?.popUntil((route) => route.isFirst);
    } else {
      Navigator.of(context).popUntil((route) => route.isFirst);
      setState(() {
        _moreOpen = false;
        _homeSelected = true;
        _currentFeature = null;
        _notificationsSelected = false;
        _chatSelected = false;
        _settingsSection = null;
        _activeScreen = null;
        _mobileTitle = 'NEXUS';
      });
      _screenPath = '/';
      AppUrl.instance.go('/');
      unawaited(_loadToday());
    }
  }

  void _openFeature(AppFeature feature) =>
      _push(_screenFor(feature), path: _featurePath(feature), current: feature);

  void _openTodayTimetable() {
    final user = widget.session?.currentUser;
    if (!_settings.enabledFeatures.contains(AppFeature.timetable) ||
        !_featureVisibleTo(AppFeature.timetable, user)) {
      return;
    }
    _push(
      _timetableScreen(initialDate: DateTime.now(), initialDayView: true),
      path: _featurePath(AppFeature.timetable),
      current: AppFeature.timetable,
    );
  }

  /// 科目で使われている学期の値（学期を削除するときの確認用）
  Future<Set<String>> _loadUsedTermIds() async {
    final subjects = await widget.subjectRepository.search(
      const SubjectQuery(),
    );
    return {for (final s in subjects) s.term.name};
  }

  /// 科目で使われている学年の最大（学年の数を減らすときの確認用）
  Future<int> _loadMaxUsedGrade() async {
    final subjects = await widget.subjectRepository.search(
      const SubjectQuery(),
    );
    var max = 0;
    for (final s in subjects) {
      if (s.grade > max) max = s.grade;
    }
    return max;
  }

  /// PC クライアント（PC ネイティブアプリおよび PC ブラウザ）か。
  /// スマホアプリや iPhone / Android のモバイルブラウザでは false になる。
  static bool get _isDesktopClient =>
      defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS;

  /// サイドバーの「設定」アコーディオンに並べる項目。このロールで使えるものだけ。
  /// テーマカラー・チャット設定は全ユーザー共通で、各端末内だけに保存する。
  List<SettingsSection> _settingsSections(AppUser? user) {
    final isAdmin = user == null || user.role.isAdmin;
    // 管理者は、設定のうち機能追加とチャットは使えない
    final adminRole = user != null && user.role.isAdmin;
    return [
      if (widget.chatSettings != null && _isDesktopClient && !adminRole)
        SettingsSection.chat,
      if (widget.themeColorSettings != null) ...[
        SettingsSection.themeColor,
        SettingsSection.textSize,
      ],
      if (!(user?.role.isStudent ?? false) && !adminRole)
        SettingsSection.features,
      if (isAdmin) ...[
        SettingsSection.attendance,
        SettingsSection.grade,
        SettingsSection.academic,
        if (widget.timetablePeriodSettings != null) SettingsSection.timetable,
      ],
      if (isAdmin && user != null && widget.applicationRepository != null)
        SettingsSection.approval,
    ];
  }

  /// 設定画面。[section] を渡すと、その項目だけを開く（サイドバーの「設定」アコーディオンから）。
  /// テーマカラーは全ユーザーに渡し、管理者向けの設定は管理者だけに渡す。
  void _openSettings({SettingsSection? section}) {
    final user = widget.session?.currentUser;
    final isAdmin = user == null || user.role.isAdmin;
    _push(
      SettingsScreen(
        section: section,
        settings: _settings,
        chatSettings: _isDesktopClient && !_isAdminUser
            ? widget.chatSettings
            : null,
        themeColorSettings: widget.themeColorSettings,
        attendanceSettings: isAdmin ? _attendanceSettings : null,
        gradeSettings: isAdmin ? _gradeSettings : null,
        // 学期・学年（前期・後期や、1〜4年など）の設定も管理者だけが変えられる
        academicSettings: isAdmin ? AcademicSettings.shared : null,
        timetablePeriodSettings: isAdmin
            ? widget.timetablePeriodSettings
            : null,
        loadUsedTermIds: _loadUsedTermIds,
        loadMaxUsedGrade: _loadMaxUsedGrade,
        // 承認ルート（申請の2次承認以降）は管理者だけが設定できる
        applicationRepository: isAdmin && user != null
            ? widget.applicationRepository
            : null,
        approvalActorUserId: isAdmin ? user?.id : null,
        authRepository: isAdmin ? widget.session?.repository : null,
        // そのロールで使わない機能は、切り替えの項目にも出さない
        isFeatureVisible: (feature) => _featureVisibleTo(feature, user),
        // 学生は機能の切り替えをしない（設定画面は白紙）
        showFeatureToggles: !(user?.role.isStudent ?? false) && !_isAdminUser,
      ),
      path: section != null ? '/settings/${section.name}' : '/settings',
      settingsSection: section,
      title: section != null ? '設定 ・ ${section.label}' : '設定',
    );
  }

  /// 通知一覧を開く。通知をタップすると、その会話・クラスルーム・時間割を開く
  void _openNotifications() {
    final center = _notificationCenter;
    if (center == null) return;
    final user = widget.session?.currentUser;
    // 使えない機能（無効、またはそのロールに見せない機能）へは移動しない
    bool canOpen(AppFeature feature) =>
        _settings.enabledFeatures.contains(feature) &&
        _featureVisibleTo(feature, user);
    _push(
      NotificationsScreen(
        center: center,
        onOpenChatRoom: _canChat ? (roomId) => _openChat(roomId: roomId) : null,
        onOpenClassRoom: canOpen(AppFeature.schoolClass)
            ? _openClassRoom
            : null,
        onOpenTimetable: canOpen(AppFeature.timetable)
            ? (classId) => _push(
                _timetableScreen(initialClassId: classId),
                path: _featurePath(AppFeature.timetable),
                current: AppFeature.timetable,
              )
            : null,
      ),
      path: '/notifications',
      notifications: true,
    );
  }

  /// チャットを使えるか（チャットの仕組みとログインがあるとき）
  bool get _canChat => _chatCenter != null && widget.session?.currentUser != null;

  /// チャットを開く。[roomId] を渡すと、最初からその会話を開いておく
  void _openChat({String? roomId}) {
    final chat = widget.chatCenter;
    final session = widget.session;
    final user = session?.currentUser;
    if (chat == null || session == null || user == null) return;
    _push(
      ChatScreen(
        chat: chat,
        callCenter: widget.callCenter,
        user: user,
        chatSettings: widget.chatSettings,
        loadUsers: session.repository.allUsers,
        loadProfile: session.repository.profile,
        icons: session.icons,
        initialRoomId: roomId,
        pollInterval: chat.pollInterval,
        // 画像の添付・グループのアイコン変更で使う（ユーザー画面と同じ窓口）
        imagePicker: widget.imagePicker,
        // 画像以外のファイルの送信・保存（クラスルームと同じ窓口）
        fileService: widget.localFileService,
      ),
      path: '/chat',
      chat: true,
    );
  }

  /// クラスのメンバーとの1対1会話を取得（無ければ作成）して開く
  Future<void> _openMemberChat(String partnerId) async {
    final chat = widget.chatCenter;
    final user = widget.session?.currentUser;
    if (chat == null || user == null) return;
    try {
      final roomId = await chat.repository.openDirectRoom(
        userId: user.id,
        partnerId: partnerId,
      );
      if (!mounted) return;
      _openChat(roomId: roomId);
    } on ChatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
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
      path: '/profile',
      title: 'ユーザー情報',
    );
  }

  Widget _userCreateScreen(AppUser creator) {
    return UserCreateScreen(
      repository: widget.session!.repository,
      creator: creator,
      // CSV一括登録のファイル選択・ひな形保存も、クラスルームと同じ窓口を使う
      fileService: widget.localFileService,
      // 学生の所属学科（複数可）を選ぶための学科一覧
      classRepository: widget.classRepository,
    );
  }

  void _openUserCreate(AppUser creator) {
    _push(
      _userCreateScreen(creator),
      path: _featurePath(AppFeature.userCreate),
      title: 'ユーザー作成',
    );
  }

  /// ユーザー一覧。管理者のホーム（最初の画面）として使う
  Widget _userListScreen(AppUser user) {
    final session = widget.session!;
    return UserListScreen(
      repository: session.repository,
      currentUser: user,
      onUserUpdated: session.updateCurrentUser,
      icons: session.icons,
      classRepository: widget.classRepository,
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await showMonoDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.logout_outlined),
            ),
            const SizedBox(width: 12),
            const Expanded(child: Text('ログアウトしますか？')),
          ],
        ),
        content: const Text('ログアウトすると、次回は再度ログインが必要です。'),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(context).pop(true),
            icon: const Icon(Icons.logout, size: 18),
            label: const Text('ログアウト'),
          ),
        ],
      ),
    );
    if (ok == true) {
      // 次にログインした人はホームから始める
      AppUrl.instance.go('/', replace: true);
      widget.session?.logout();
    }
  }

  /// 左のサイドバー。「チャット」には未読メッセージのバッジが出て、押すとチャットを開く。
  /// 「通知」には未読件数のバッジが出て、押すと通知一覧を開く。
  /// 「その他機能」の下には、時間割以外の有効な機能と、設定・ユーザー関連を並べる。
  ///
  /// ホーム画面では [pushed] が false、各機能の画面（[_push] で開いたもの）の中では true。
  /// 機能の画面の中から選ぶと、いったんホームまで戻ってから選んだ画面を開く。
  /// 選択中の項目（下線付き）は、ホームなら [home]、機能なら [current]、通知なら [notifications]、
  /// チャットなら [chat]。
  Widget _buildSidebar(
    AppUser? user,
    List<AppFeature> allFeatures, {
    required bool inDrawer,
    bool home = false,
    AppFeature? current,
    bool notifications = false,
    bool chat = false,
    SettingsSection? settingsSection,
  }) {
    final settingsSections = _settingsSections(user);
    final features = _visibleFeatures(allFeatures, user);
    final adminSidebar = user != null && user.role.isAdmin;
    // 「その他機能」の下に並べる項目。時間割はトップレベルにあるので含めない。
    // ユーザー作成は機能追加でオフにできる（ユーザー一覧の後ろに出すため、ここでは別扱い）
    final otherFeatures = [
      for (final f in features)
        if (f != AppFeature.timetable && f != AppFeature.userCreate) f,
    ];
    final showUserCreate =
        user != null && features.contains(AppFeature.userCreate);
    // サブメニューがひとつもないときは、「その他機能」のボタン自体を出さない
    final showOtherMenu =
        otherFeatures.isNotEmpty || showUserCreate;
    // ドロワーから開くときは、先にドロワーを閉じる
    VoidCallback act(VoidCallback action) => () {
      if (inDrawer) _mobileScaffoldKey.currentState?.closeDrawer();
      action();
    };
    final avatar = user == null
        ? null
        : UserAvatar(
            userId: user.id,
            name: user.displayName,
            cache: widget.session?.icons,
            radius: 20,
          );
    final chatStatusCenter = _chatCenter;
    final accountAvatar =
        user == null || avatar == null || chatStatusCenter == null
        ? avatar
        : ChatOnlineAvatar(
            chat: chatStatusCenter,
            userId: user.id,
            child: avatar,
          );

    return AppSidebar(
      inDrawer: inDrawer,
      // 名前だけを出し、ロールはその下に小さく出す
      accountName: user?.displayName ?? 'アカウント名',
      accountRole: user?.role.label,
      accountInstitution: widget.institutionName,
      accountAvatar: accountAvatar,
      // ユーザー名をタップすると、ユーザー情報の表示とログアウトのメニューを出す
      accountMenu: user == null
          ? const []
          : [
              SidebarMenuAction(
                label: 'ユーザー情報',
                icon: Icons.person_outline,
                onTap: act(() => _openProfile(user)),
              ),
              SidebarMenuAction(
                key: kHomeLogoutKey,
                label: 'ログアウト',
                icon: Icons.logout,
                onTap: act(_confirmLogout),
              ),
            ],
      children: [
        // 管理者はホーム・チャットを使えない。最初の画面はユーザー一覧
        if (adminSidebar)
          SidebarItem(
            key: kHomeTabUserListKey,
            label: 'ユーザー一覧',
            selected: home,
            onTap: home ? null : act(_goHome),
          )
        else ...[
          SidebarItem(
            label: 'ホーム',
            selected: home,
            onTap: home ? null : act(_goHome),
          ),
          SidebarItem(
            label: 'チャット',
            badge: _chatCenter?.unreadCount ?? 0,
            selected: chat,
            onTap: !_canChat || chat ? null : act(_openChat),
          ),
        ],
        if (features.contains(AppFeature.timetable))
          SidebarItem(
            label: AppFeature.timetable.label,
            selected: current == AppFeature.timetable,
            onTap: current == AppFeature.timetable
                ? null
                : act(() => _openFeature(AppFeature.timetable)),
          ),
        if (!adminSidebar)
          SidebarItem(
            label: '通知',
            badge: _notificationCenter?.unreadCount ?? 0,
            selected: notifications,
            onTap: _notificationCenter == null || notifications
                ? null
                : act(_openNotifications),
          ),
        const SizedBox(height: 24),
        // 「その他機能」はアコーディオン。見出しを押すと開閉する。
        // 下の「設定」とは排他的で、どちらかを開くともう一方は閉じる。
        // 中身がひとつもないとき（広報・事務、機能をすべてオフにした教員など）は、見出しごと出さない
        if (showOtherMenu)
          SidebarAccordion(
            key: const ValueKey('sidebar_other_accordion'),
            label: 'その他機能',
            expanded: _expandedMenu == _SidebarMenu.other,
            onExpandedChanged: (open) => setState(
              () => _expandedMenu = open ? _SidebarMenu.other : null,
            ),
            children: [
              for (final feature in otherFeatures)
                SidebarItem(
                  label: feature.label,
                  compact: true,
                  selected: current == feature,
                  onTap: current == feature
                      ? null
                      : act(() => _openFeature(feature)),
                ),
              // 自分より下の役割のユーザーを作れる人（管理者・上位／通常の教員）で、
              // 機能追加でオフにしていないときだけ出す
              if (user != null && showUserCreate)
                SidebarItem(
                  label: AppFeature.userCreate.label,
                  compact: true,
                  onTap: act(() => _openUserCreate(user)),
                ),
            ],
          ),
        // 設定は全ロール共通で、「その他機能」の中ではなく、その下に置く。
        // 開ける項目があるときはアコーディオンにし、項目を選ぶとその設定だけが右に開く。
        // 項目がないとき（学生）は、これまでどおり押すと設定画面を開くだけ
        if (settingsSections.isEmpty)
          SidebarItem(
            key: kHomeSettingsKey,
            label: '設定',
            onTap: act(_openSettings),
          )
        else
          SidebarAccordion(
            key: const ValueKey('sidebar_settings_accordion'),
            headerKey: kHomeSettingsKey,
            label: '設定',
            expanded: _expandedMenu == _SidebarMenu.settings,
            onExpandedChanged: (open) => setState(
              () => _expandedMenu = open ? _SidebarMenu.settings : null,
            ),
            children: [
              for (final section in settingsSections)
                SidebarItem(
                  key: homeSettingsSectionKey(section),
                  label: section.label,
                  compact: true,
                  selected: settingsSection == section,
                  onTap: settingsSection == section
                      ? null
                      : act(() => _openSettings(section: section)),
                ),
            ],
          ),
      ],
    );
  }

  /// ホームの中身（重要・今日の時間割などのカード）。ほかの画面と同じモノトーンのテーマで出す。
  /// 機能の有効・無効と今日の授業の変更を自分で購読する。
  /// [showTitle] なら上部バー「ホーム」を出す（狭い画面は外側の上部バーがあるので出さない）
  Widget _buildHomeContent({required bool showTitle}) {
    // 管理者にはホームがなく、最初の画面はユーザー一覧
    final admin = widget.session?.currentUser;
    if (admin != null && admin.role.isAdmin) {
      return Theme(
        data: monoScreenTheme(Theme.of(context)),
        child: _userListScreen(admin),
      );
    }
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        appBar: showTitle ? AppBar(title: const Text('ホーム')) : null,
        body: _buildDashboard(),
      ),
    );
  }

  Widget _buildDashboard() {
    return ListenableBuilder(
      listenable: Listenable.merge([_settings, _today, _todayEvents]),
      builder: (context, _) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
        child: HomeDashboard(
          todayEntries: _today.value,
          todayEvents: _todayEvents.value,
          showTimetable: _settings.enabledFeatures.contains(
            AppFeature.timetable,
          ),
          onOpenTodayTimetable:
              _settings.enabledFeatures.contains(AppFeature.timetable) &&
                  _featureVisibleTo(
                    AppFeature.timetable,
                    widget.session?.currentUser,
                  )
              ? _openTodayTimetable
              : null,
          // 未読チャットは、チャットの会話一覧から作る。押すとその会話を開く
          chatCenter: widget.chatCenter,
          user: widget.session?.currentUser,
          loadUsers: widget.session?.repository.allUsers,
          onOpenChat: _canChat
              ? ({String? roomId}) => _openChat(roomId: roomId)
              : null,
          // 重要（タグ付きの投稿）・お知らせ（未読の投稿）は、クラスの掲示板から作る。
          // 押すとそのクラスのクラスルームを開く
          classRoom: widget.classRoomRepository,
          onOpenClassRoom: _openClassRoom,
          refresh: _boardRefresh,
        ),
      ),
    );
  }

  /// 狭い画面の「その他」から下から上に開くメニュー。サイドバーと同じ内容を、アイコン＋名前のグリッドで出す。
  ///
  /// - その他機能: 時間割以外の有効な機能（このロールで使えるものだけ）と、ユーザー一覧・ユーザー作成
  /// - 設定: このロールで開ける項目（学生のように項目がなければ、設定の見出しごと出さない）
  /// - アカウント: ユーザー情報・ログアウト（ハンバーガー（ドロワー）をなくしたので、ここから使う）
  Widget _buildMoreMenu(AppUser? user, List<AppFeature> allFeatures) {
    // 項目を押したら、メニューを閉じてから画面を開く
    void run(VoidCallback action) {
      setState(() => _moreOpen = false);
      action();
    }

    final visibleFeatures = _visibleFeatures(allFeatures, user);
    // ユーザー作成は機能追加でオフにできる。ユーザー一覧の後ろに出すため、下で別に足す
    final features = [
      for (final f in visibleFeatures)
        if (f != AppFeature.timetable && f != AppFeature.userCreate) f,
    ];
    final otherItems = <MoreMenuItem>[
      for (final feature in features)
        MoreMenuItem(
          label: feature.label,
          icon: feature.icon,
          selected: _currentFeature == feature,
          onTap: () => run(
            _currentFeature == feature ? () {} : () => _openFeature(feature),
          ),
        ),
      // 自分より下の役割のユーザーを作れる人で、機能追加でオフにしていないときだけ出す
      if (user != null && visibleFeatures.contains(AppFeature.userCreate))
        MoreMenuItem(
          label: AppFeature.userCreate.label,
          icon: CupertinoIcons.person_add,
          onTap: () => run(() => _openUserCreate(user)),
        ),
    ];

    final settingsItems = <MoreMenuItem>[
      for (final section in _settingsSections(user))
        MoreMenuItem(
          itemKey: homeSettingsSectionKey(section),
          label: section.label,
          icon: _settingsIcon(section),
          selected: _settingsSection == section,
          onTap: () => run(
            _settingsSection == section
                ? () {}
                : () => _openSettings(section: section),
          ),
        ),
    ];

    final accountItems = <MoreMenuItem>[
      if (user != null) ...[
        MoreMenuItem(
          label: 'ユーザー情報',
          icon: CupertinoIcons.person_crop_circle,
          onTap: () => run(() => _openProfile(user)),
        ),
        MoreMenuItem(
          itemKey: kHomeLogoutKey,
          label: 'ログアウト',
          icon: CupertinoIcons.arrow_right_square,
          onTap: () => run(_confirmLogout),
        ),
      ],
    ];

    return MobileMoreMenu(
      open: _moreOpen,
      onClose: () => setState(() => _moreOpen = false),
      header: user == null
          ? null
          : Row(
              children: [
                UserAvatar(
                  userId: user.id,
                  name: user.displayName,
                  cache: widget.session?.icons,
                  radius: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        user.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        user.role.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
      sections: [
        MoreMenuSection(title: 'その他機能', items: otherItems),
        MoreMenuSection(title: '設定', items: settingsItems),
        MoreMenuSection(title: 'アカウント', items: accountItems),
      ],
    );
  }

  /// 狭い画面用の下部ボトムナビゲーション。
  /// ホーム・チャット・時間割・通知（利用可能なもの）と、下から上に開くメニューを出す「その他」を並べる。
  Widget _buildMobileBottomNav(AppUser? user, List<AppFeature> allFeatures) {
    final visibleFeatures = _visibleFeatures(allFeatures, user);
    final tabs = <_MobileNavItem>[
      // 管理者はホームがなく、最初の画面はユーザー一覧
      if (user != null && user.role.isAdmin)
        _MobileNavItem(
          label: 'ユーザー一覧',
          icon: CupertinoIcons.person_2,
          selectedIcon: CupertinoIcons.person_2_fill,
          selected: _homeSelected,
          onTap: _homeSelected ? null : _goHome,
        )
      else
        _MobileNavItem(
          label: 'ホーム',
          icon: CupertinoIcons.house,
          selectedIcon: CupertinoIcons.house_fill,
          selected: _homeSelected,
          onTap: _homeSelected ? null : _goHome,
        ),
      if (_canChat)
        _MobileNavItem(
          label: 'チャット',
          icon: CupertinoIcons.chat_bubble,
          selectedIcon: CupertinoIcons.chat_bubble_fill,
          badge: _chatCenter?.unreadCount ?? 0,
          selected: _chatSelected,
          onTap: _chatSelected ? null : _openChat,
        ),
      if (visibleFeatures.contains(AppFeature.timetable))
        _MobileNavItem(
          label: AppFeature.timetable.label,
          icon: CupertinoIcons.calendar,
          selectedIcon: CupertinoIcons.calendar_today,
          selected: _currentFeature == AppFeature.timetable,
          onTap: _currentFeature == AppFeature.timetable
              ? null
              : () => _openFeature(AppFeature.timetable),
        ),
      if (_notificationCenter != null)
        _MobileNavItem(
          label: '通知',
          icon: CupertinoIcons.bell,
          selectedIcon: CupertinoIcons.bell_fill,
          badge: _notificationCenter?.unreadCount ?? 0,
          selected: _notificationsSelected,
          onTap: _notificationsSelected ? null : _openNotifications,
        ),
      _MobileNavItem(
        label: 'その他',
        icon: CupertinoIcons.square_grid_2x2,
        selectedIcon: CupertinoIcons.square_grid_2x2_fill,
        selected: false,
        isMore: true,
        onTap: null,
      ),
    ];

    // メニューを開いているとき、その他機能・設定・ユーザー系画面を開いているときは「その他」を選択状態にする
    var selectedIndex = _moreOpen
        ? tabs.length - 1
        : tabs.indexWhere((t) => t.selected);
    if (selectedIndex < 0) selectedIndex = tabs.length - 1;

    Widget badgeIcon(IconData icon, int badge) {
      if (badge <= 0) return Icon(icon);
      return Badge.count(count: badge, child: Icon(icon));
    }

    return Container(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: NavigationBar(
        selectedIndex: selectedIndex,
        onDestinationSelected: (index) {
          final tab = tabs[index];
          if (tab.isMore) {
            // 「その他」は押すたびにメニューを開閉する（もう一度押すと閉じる）
            setState(() => _moreOpen = !_moreOpen);
            return;
          }
          if (_moreOpen) setState(() => _moreOpen = false);
          tab.onTap?.call();
        },
        destinations: [
          for (final tab in tabs)
            NavigationDestination(
              icon: badgeIcon(tab.icon, tab.badge),
              selectedIcon: badgeIcon(tab.selectedIcon, tab.badge),
              label: tab.label,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = widget.session?.currentUser;
    final wide = MediaQuery.sizeOf(context).width >= _kWideBreakpoint;

    final body = ListenableBuilder(
      // 機能の有効・無効と、通知・チャットの未読数のどれが変わっても作り直す
      listenable: Listenable.merge([
        _settings,
        if (_notificationCenter != null) _notificationCenter!,
        if (_chatCenter != null) _chatCenter!,
      ]),
      builder: (context, _) {
        final features = _settings.enabledFeatures;

        if (wide) {
          // 「その他」メニューは狭い画面だけのもの
          _moreOpen = false;
          final sidebar = _buildSidebar(
            user,
            features,
            inDrawer: false,
            home: _homeSelected,
            current: _currentFeature,
            notifications: _notificationsSelected,
            chat: _chatSelected,
            settingsSection: _settingsSection,
          );
          return Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            body: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 右へは画面幅の6割程度まで（最低でも既定幅は確保する）、左へ狭めると非表示になる
                ResizableSidebar(
                  maxWidth: MediaQuery.sizeOf(context).width * 0.6,
                  child: sidebar,
                ),
                Expanded(
                  child: Navigator(
                    key: _contentKey,
                    observers: [_observer],
                    // 狭い画面から広げたときは、開いていた画面をホームの上に載せ直す
                    onGenerateInitialRoutes: (_, __) => [
                      _plainRoute(_buildHomeContent(showTitle: true)),
                      if (_activeScreen != null) _plainRoute(_activeScreen!),
                    ],
                  ),
                ),
              ],
            ),
          );
        }

        // 狭い画面（スマホ）: 単一の AppBar + ボトムナビで全トップレベル画面を切り替え。
        // 「その他」は、ボトムナビの上に重ねて下から上に開くメニュー（ハンバーガー・ドロワーは使わない）
        return Theme(
          data: monoScreenTheme(Theme.of(context)),
          child: PopScope(
            canPop: _homeSelected && !_moreOpen,
            onPopInvokedWithResult: (didPop, _) {
              if (didPop) return;
              // メニューを開いているときは、戻る操作でまずメニューを閉じる
              if (_moreOpen) {
                setState(() => _moreOpen = false);
              } else if (!_homeSelected) {
                _goHome();
              }
            },
            child: Scaffold(
              key: _mobileScaffoldKey,
              backgroundColor: Theme.of(context).colorScheme.surface,
              appBar: AppBar(
                automaticallyImplyLeading: false,
                title: Text(_mobileTitle),
                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(1),
                  child: Divider(
                    height: 1,
                    color: Theme.of(context).colorScheme.outlineVariant,
                  ),
                ),
              ),
              body: Stack(
                children: [
                  Positioned.fill(
                    child: MobileShellHost(
                      embedded: true,
                      child:
                          _activeScreen ?? _buildHomeContent(showTitle: false),
                    ),
                  ),
                  Positioned.fill(child: _buildMoreMenu(user, features)),
                ],
              ),
              bottomNavigationBar: _buildMobileBottomNav(user, features),
            ),
          ),
        );
      },
    );

    // 管理者はチャット・通話を使えないので、着信ポップアップも出さない
    final callCenter = _isAdminUser ? null : widget.callCenter;
    if (callCenter == null) return body;
    return IncomingCallOverlay(
      callCenter: callCenter,
      icons: widget.session?.icons,
      child: body,
    );
  }
}

/// 設定の項目ごとのアイコン（「その他」メニューで、名前の上に出す）
IconData _settingsIcon(SettingsSection section) => switch (section) {
  SettingsSection.features => CupertinoIcons.plus_app,
  SettingsSection.attendance => CupertinoIcons.check_mark_circled,
  SettingsSection.grade => CupertinoIcons.chart_bar,
  SettingsSection.academic => CupertinoIcons.calendar,
  SettingsSection.timetable => CupertinoIcons.time,
  SettingsSection.approval => CupertinoIcons.arrow_branch,
  SettingsSection.chat => CupertinoIcons.chat_bubble_text,
  SettingsSection.themeColor => Icons.palette_outlined,
  SettingsSection.textSize => Icons.format_size,
};

class _MobileNavItem {
  const _MobileNavItem({
    required this.label,
    required this.icon,
    required this.selectedIcon,
    required this.selected,
    required this.onTap,
    this.badge = 0,
    this.isMore = false,
  });

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final bool selected;
  final VoidCallback? onTap;
  final int badge;

  /// 「その他」（押すと、下から上に開くメニューを開閉する）
  final bool isMore;
}

/// 右側の Navigator で、画面が閉じられてホームに戻ったことを検知する。
///
/// サイドバーの「ホーム」だけでなく、画面上部の戻るボタンで戻ったときも、
/// サイドバーの選択中の表示をホームに合わせるために使う。
class _HomeRouteObserver extends NavigatorObserver {
  _HomeRouteObserver(this.onHome);

  final VoidCallback onHome;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && previousRoute.isFirst) onHome();
  }
}
