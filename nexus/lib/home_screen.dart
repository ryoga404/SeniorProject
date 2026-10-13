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
import 'features/school_class/class_list_screen.dart';
import 'features/school_class/class_repository.dart';
import 'features/settings/app_feature.dart';
import 'features/settings/feature_settings.dart';
import 'features/settings/settings_screen.dart';
import 'features/subject/subject_list_screen.dart';
import 'features/subject/subject_repository.dart';
import 'features/timetable/timetable_repository.dart';
import 'features/timetable/timetable_screen.dart';
import 'features/timetable/timetable_viewer.dart';

/// テスト用のキー
const Key kHomeTabUserListKey = ValueKey('home_tab_user_list');

/// アプリのホーム画面。
///
/// 有効な機能がボタンとして縦に並び、タップするとその機能の画面を開く。
/// 下部のタブは「設定」のみ。機能の有効／無効は設定画面で切り替える。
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

  /// ログイン状態。省略するとログインなしで動く（ユーザー作成・ログアウトのタブも出ない）
  final AuthSession? session;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final FeatureSettings _settings;
  late final bool _ownsSettings;

  @override
  void initState() {
    super.initState();
    _ownsSettings = widget.featureSettings == null;
    _settings = widget.featureSettings ?? FeatureSettings();
  }

  @override
  void dispose() {
    if (_ownsSettings) _settings.dispose();
    super.dispose();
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

  void _openFeature(AppFeature feature) {
    Navigator.of(context)
        .push<void>(MaterialPageRoute(builder: (_) => _screenFor(feature)));
  }

  void _openSettings() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => SettingsScreen(settings: _settings)),
    );
  }

  /// ユーザー画面（自分の情報・ロールの確認とアイコンの設定）を開く
  void _openProfile(AppUser user) {
    final session = widget.session;
    if (session == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => UserProfileScreen(
          user: user,
          repository: session.repository,
          icons: session.icons,
          imagePicker: widget.imagePicker,
        ),
      ),
    );
  }

  void _openUserCreate(AppUser creator) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => UserCreateScreen(
          repository: widget.session!.repository,
          creator: creator,
        ),
      ),
    );
  }

  void _openUserList(AppUser user) {
    final session = widget.session;
    if (session == null) return;
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => UserListScreen(
          repository: session.repository,
          currentUser: user,
          icons: session.icons,
        ),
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

  @override
  Widget build(BuildContext context) {
    final user = widget.session?.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('NEXUS'),
        actions: [
          if (user != null)
            InkWell(
              onTap: () => _openProfile(user),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    UserAvatar(
                      userId: user.id,
                      name: user.displayName,
                      cache: widget.session?.icons,
                      radius: 14,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '${user.displayName}（${user.role.label}）',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      body: ListenableBuilder(
        listenable: _settings,
        builder: (context, _) {
          final features = _settings.enabledFeatures;
          if (features.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '有効な機能がありません\n設定から機能を有効にしてください',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              for (final feature in features)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: _FeatureButton(
                    feature: feature,
                    onPressed: () => _openFeature(feature),
                  ),
                ),
            ],
          );
        },
      ),
      bottomNavigationBar: _HomeTabBar(
        tabs: [
          // 管理者だけに出す（ユーザー一覧）
          if (user != null && user.role.isAdmin)
            _HomeTab(
              key: kHomeTabUserListKey,
              icon: Icons.people_alt_outlined,
              label: 'ユーザー一覧',
              onTap: () => _openUserList(user),
            ),
          // 自分より下の役割のユーザーを作れる人（管理者・教員）だけに出す
          if (user != null && user.role.creatableRoles.isNotEmpty)
            _HomeTab(
              icon: Icons.person_add_alt_outlined,
              label: 'ユーザー作成',
              onTap: () => _openUserCreate(user),
            ),
          if (user != null)
            _HomeTab(
              icon: Icons.account_circle_outlined,
              label: 'ユーザー',
              onTap: () => _openProfile(user),
            ),
          _HomeTab(
            icon: Icons.settings_outlined,
            label: '設定',
            onTap: _openSettings,
          ),
          if (user != null)
            _HomeTab(icon: Icons.logout, label: 'ログアウト', onTap: _confirmLogout),
        ],
      ),
    );
  }
}

class _FeatureButton extends StatelessWidget {
  const _FeatureButton({required this.feature, required this.onPressed});

  final AppFeature feature;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FilledButton.tonalIcon(
      onPressed: onPressed,
      icon: Icon(feature.icon, size: 32),
      label: Text(feature.label),
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(96),
        textStyle: Theme.of(context).textTheme.titleLarge,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    );
  }
}

class _HomeTab {
  const _HomeTab({
    this.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Key? key;
  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// ホーム下部のタブ。現在は「設定」のみで、タブが増えたら [tabs] に足すと均等に並ぶ。
class _HomeTabBar extends StatelessWidget {
  const _HomeTabBar({required this.tabs});

  final List<_HomeTab> tabs;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainer,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                if (i > 0)
                  VerticalDivider(
                    width: 1,
                    indent: 12,
                    endIndent: 12,
                    color: scheme.outlineVariant,
                  ),
                Expanded(
                  child: InkWell(
                    key: tabs[i].key,
                    onTap: tabs[i].onTap,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(tabs[i].icon),
                        const SizedBox(height: 2),
                        Text(
                          tabs[i].label,
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
