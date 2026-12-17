import 'package:flutter/material.dart';

import '../school_class/class_repository.dart';
import '../school_class/course.dart';
import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'auth_repository.dart';
import 'icon_image.dart';
import 'sensitive_info_value.dart';
import 'user.dart';
import 'user_avatar.dart';
import 'user_create_screen.dart';
import 'user_edit_screen.dart';

/// 画面をテストで探すためのキー
const Key kUserListSearchKey = ValueKey('user_list_search');
const Key kUserListCreateButtonKey = ValueKey('user_list_create_button');
const Key kUserListEditButtonKey = ValueKey('user_list_edit_button');
const Key kUserListCategoryAllKey = ValueKey('user_list_category_all');
const Key kUserListCategoryAdminKey = ValueKey('user_list_category_admin');
const Key kUserListCategoryTeacherKey = ValueKey('user_list_category_teacher');
const Key kUserListCategoryStudentKey = ValueKey('user_list_category_student');

Key userListTileKey(String userId) => ValueKey('user_list_tile_$userId');

/// ユーザーのロール分類（フィルタ用）
enum UserFilterCategory {
  all(label: 'すべて'),
  admin(label: '管理者'),
  teacher(label: '教員'),
  student(label: '学生');

  const UserFilterCategory({required this.label});
  final String label;

  bool matches(UserRole role) {
    switch (this) {
      case UserFilterCategory.all:
        return true;
      case UserFilterCategory.admin:
        return role.isAdmin;
      case UserFilterCategory.teacher:
        return role.isTeacher;
      case UserFilterCategory.student:
        return role.isStudent;
    }
  }
}

/// 管理者向けのユーザー一覧画面。
///
/// 登録されている全ユーザー（管理者・教員・学生）を一覧表示し、
/// キーワード検索やロールによる絞り込み、詳細プロフィールの確認、新規ユーザー作成ができる。
class UserListScreen extends StatefulWidget {
  const UserListScreen({
    super.key,
    required this.repository,
    required this.currentUser,
    this.onUserUpdated,
    this.icons,
    this.classRepository,
  });

  final AuthRepository repository;
  final AppUser currentUser;
  final ValueChanged<AppUser>? onUserUpdated;
  final UserIconCache? icons;

  /// 学生の所属学科の表示・選択に使う学科一覧の取得元。省略すると、所属学科の選択欄は出さない
  final ClassRepository? classRepository;

  @override
  State<UserListScreen> createState() => _UserListScreenState();
}

class _UserListScreenState extends State<UserListScreen> {
  final TextEditingController _searchController = TextEditingController();
  UserFilterCategory _selectedCategory = UserFilterCategory.all;
  late Future<List<AppUser>> _usersFuture;

  @override
  void initState() {
    super.initState();
    _loadUsers();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchChanged);
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged() {
    setState(() {});
  }

  void _loadUsers() {
    _usersFuture = widget.repository.allUsers();
  }

  Future<void> _refresh() async {
    setState(() {
      _loadUsers();
    });
    await _usersFuture;
  }

  Future<void> _openCreateUser() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => UserCreateScreen(
          repository: widget.repository,
          creator: widget.currentUser,
          classRepository: widget.classRepository,
        ),
      ),
    );
    _refresh();
  }

  Future<void> _openEditUser(AppUser user) async {
    final updated = await Navigator.of(context).push<AppUser>(
      MaterialPageRoute(
        builder: (_) => UserEditScreen(
          user: user,
          repository: widget.repository,
          updater: widget.currentUser,
          classRepository: widget.classRepository,
        ),
      ),
    );
    if (updated != null) {
      if (updated.id == widget.currentUser.id) {
        widget.onUserUpdated?.call(updated);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('ユーザー情報を更新しました')),
      );
      _refresh();
    }
  }

  void _showUserDetail(AppUser user) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => _UserDetailSheet(
        user: user,
        repository: widget.repository,
        icons: widget.icons,
        classRepository: widget.classRepository,
        onEdit: () {
          Navigator.of(sheetContext).pop();
          _openEditUser(user);
        },
      ),
    );
  }

  List<AppUser> _filterUsers(List<AppUser> users) {
    final query = _searchController.text.trim().toLowerCase();
    return users.where((u) {
      if (!_selectedCategory.matches(u.role)) return false;
      if (query.isEmpty) return true;

      final matchName = u.displayName.toLowerCase().contains(query);
      final matchEmail = u.email.toLowerCase().contains(query);
      final matchNumber = (u.number ?? '').toLowerCase().contains(query);
      final matchRole = u.role.label.toLowerCase().contains(query);

      return matchName || matchEmail || matchNumber || matchRole;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final canCreate = widget.currentUser.role.creatableRoles.isNotEmpty;

    return Scaffold(
      appBar: shellEmbedded
          ? null
          : AppBar(
              title: const Text('ユーザー一覧'),
              actions: [
                if (canCreate)
                  IconButton(
                    key: kUserListCreateButtonKey,
                    icon: const Icon(Icons.person_add),
                    tooltip: 'ユーザー作成',
                    onPressed: _openCreateUser,
                  ),
              ],
            ),
      body: Column(
        children: [
          // 検索バー
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              key: kUserListSearchKey,
              controller: _searchController,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: '氏名、番号、メールアドレスで検索',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () => _searchController.clear(),
                      )
                    : null,
                filled: true,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
              ),
            ),
          ),

          // ロール分類フィルターチップ
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              children: [
                _buildFilterChip(
                  UserFilterCategory.all,
                  kUserListCategoryAllKey,
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  UserFilterCategory.admin,
                  kUserListCategoryAdminKey,
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  UserFilterCategory.teacher,
                  kUserListCategoryTeacherKey,
                ),
                const SizedBox(width: 8),
                _buildFilterChip(
                  UserFilterCategory.student,
                  kUserListCategoryStudentKey,
                ),
              ],
            ),
          ),
          const Divider(height: 16),

          // ユーザーリスト
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: FutureBuilder<List<AppUser>>(
                future: _usersFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 48),
                        Icon(
                          Icons.error_outline,
                          size: 48,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'ユーザー情報の取得に失敗しました: ${snapshot.error}',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 12),
                        Center(
                          child: FilledButton.tonal(
                            onPressed: _refresh,
                            child: const Text('再試行'),
                          ),
                        ),
                      ],
                    );
                  }

                  final allUsers = snapshot.data ?? const [];
                  final filtered = _filterUsers(allUsers);

                  if (filtered.isEmpty) {
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(24),
                      children: [
                        const SizedBox(height: 64),
                        Text(
                          _searchController.text.isNotEmpty ||
                                  _selectedCategory != UserFilterCategory.all
                              ? '条件に一致するユーザーは見つかりませんでした'
                              : '登録されているユーザーはいません',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    );
                  }

                  return ListView.separated(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                      16,
                      8,
                      16,
                      MediaQuery.paddingOf(context).bottom +
                          (canCreate ? 88 : 16),
                    ),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final user = filtered[index];
                      return _UserListCard(
                        user: user,
                        icons: widget.icons,
                        onTap: () => _showUserDetail(user),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              key: shellEmbedded ? kUserListCreateButtonKey : null,
              onPressed: _openCreateUser,
              icon: const Icon(Icons.person_add),
              label: const Text('ユーザー作成'),
            )
          : null,
    );
  }

  Widget _buildFilterChip(UserFilterCategory category, Key key) {
    final isSelected = _selectedCategory == category;
    return FilterChip(
      key: key,
      label: Text(category.label),
      selected: isSelected,
      onSelected: (selected) {
        if (selected) {
          setState(() => _selectedCategory = category);
        }
      },
    );
  }
}

class _UserListCard extends StatelessWidget {
  const _UserListCard({
    required this.user,
    required this.onTap,
    this.icons,
  });

  final AppUser user;
  final VoidCallback onTap;
  final UserIconCache? icons;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final displayName = user.displayName;

    Color badgeColor;
    Color badgeTextColor;
    if (user.role.isAdmin) {
      badgeColor = scheme.errorContainer;
      badgeTextColor = scheme.onErrorContainer;
    } else if (user.role.isTeacher) {
      badgeColor = scheme.primaryContainer;
      badgeTextColor = scheme.onPrimaryContainer;
    } else {
      badgeColor = scheme.secondaryContainer;
      badgeTextColor = scheme.onSecondaryContainer;
    }

    return Card(
      key: userListTileKey(user.id),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: scheme.outlineVariant),
      ),
      child: ListTile(
        onTap: onTap,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: UserAvatar(
          userId: user.id,
          name: displayName,
          cache: icons,
          radius: 22,
        ),
        title: Row(
          children: [
            Expanded(
              child: Text(
                displayName,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            if (user.enrollmentStatusLabel != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: user.isWithdrawn
                      ? scheme.errorContainer
                      : scheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  user.enrollmentStatusLabel!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: user.isWithdrawn
                        ? scheme.onErrorContainer
                        : scheme.onTertiaryContainer,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: badgeColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                user.role.label,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: badgeTextColor,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (user.number != null && user.number!.isNotEmpty)
                Text(
                  '${user.role.isStudent ? '学籍番号' : '教員番号'}: ${user.number}',
                  style: theme.textTheme.bodySmall,
                ),
              SensitiveInfoValue(
                value: user.email,
                label: 'ログイン用メールアドレス',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
                compact: true,
                maxLines: 1,
              ),
            ],
          ),
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

/// ユーザー詳細シート
class _UserDetailSheet extends StatelessWidget {
  const _UserDetailSheet({
    required this.user,
    required this.repository,
    this.icons,
    this.classRepository,
    this.onEdit,
  });

  final AppUser user;
  final AuthRepository repository;
  final UserIconCache? icons;
  final ClassRepository? classRepository;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        return FutureBuilder<UserProfile>(
          future: repository.profile(user.id),
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: Text('詳細情報の取得に失敗しました: ${snapshot.error}'),
              );
            }

            final profile = snapshot.data;
            if (profile == null) {
              return const Center(child: Text('情報が見つかりません'));
            }
            final profileName =
                user.role.isAdmin ? user.displayName : profile.fullName;

            return Material(
              color: scheme.surface,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
              child: SelectionArea(
                child: ListView(
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(
                  isCompactViewport(context) ? 16 : 24,
                  16,
                  isCompactViewport(context) ? 16 : 24,
                  MediaQuery.paddingOf(context).bottom + 32,
                ),
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (onEdit != null)
                        IconButton(
                          key: kUserListEditButtonKey,
                          icon: const Icon(Icons.edit),
                          tooltip: '編集',
                          onPressed: onEdit,
                        )
                      else
                        const SizedBox(width: 48),
                      Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: scheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: '閉じる',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: UserAvatar(
                      userId: user.id,
                      name: profileName,
                      cache: icons,
                      radius: 36,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Center(
                    child: Text(
                      profileName,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (profile.fullNameKana.isNotEmpty)
                    Center(
                      child: Text(
                        profile.fullNameKana,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Chip(
                        label: Text(user.role.label),
                        backgroundColor: scheme.surfaceContainerHighest,
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),

                  // アカウント情報
                  _buildSectionHeader(context, 'アカウント情報'),
                  _buildInfoGroup(
                    context,
                    [
                      _buildInfoTile(context, 'ロール', user.role.label),
                      if (user.enrollmentStatusLabel != null)
                        _buildInfoTile(
                          context,
                          '在籍状態',
                          user.enrollmentStatusLabel!,
                        ),
                      if (user.number != null && user.number!.isNotEmpty)
                        _buildInfoTile(
                          context,
                          user.role.isStudent ? '学籍番号' : '教員番号',
                          user.number!,
                        ),
                    ],
                  ),
                  // 個人情報（学生・教員）
                  if (!user.role.isAdmin) ...[
                    const SizedBox(height: 16),
                    _buildSectionHeader(context, '基本情報'),
                    _buildInfoGroup(
                      context,
                      [
                        if (profile.gender.isNotEmpty)
                          _buildInfoTile(context, '性別', profile.gender),
                        if (profile.birthDateLabel.isNotEmpty)
                          _buildInfoTile(context, '生年月日', profile.birthDateLabel),
                        if (profile.address.isNotEmpty)
                          _buildInfoTile(context, '住所', profile.address, sensitive: true),
                        if (profile.phone2.isNotEmpty)
                          _buildInfoTile(
                            context,
                            '電話番号（携帯）',
                            profile.phone2,
                            sensitive: true,
                          ),
                        if (profile.phone1.isNotEmpty)
                          _buildInfoTile(
                            context,
                            '電話番号（固定）',
                            profile.phone1,
                            sensitive: true,
                          ),
                        // 所属学科（学生のみ、登録順。先頭が主となる学科）
                        if (user.role.isStudent && profile.courseIds.isNotEmpty)
                          FutureBuilder<List<Course>>(
                            future: classRepository?.courses() ??
                                Future.value(const <Course>[]),
                            builder: (context, courses) {
                              final names = {
                                for (final c in
                                    courses.data ?? const <Course>[])
                                  c.id: c.name,
                              };
                              // IDは内部識別子のため、学科名が解決できない場合は表示しない。
                              final courseNames = [
                                for (final id in profile.courseIds)
                                  if (names[id] != null) names[id]!,
                              ];
                              return courseNames.isEmpty
                                  ? const SizedBox.shrink()
                                  : _buildInfoTile(
                                      context,
                                      '所属学科',
                                      courseNames.join('、'),
                                    );
                            },
                          ),
                      ],
                    ),
                  ],

                  // 登録メールアドレス
                  const SizedBox(height: 16),
                  _buildSectionHeader(context, '登録メールアドレス'),
                  _buildInfoGroup(
                    context,
                    [
                      for (final e in profile.emails)
                        _buildInfoTile(
                          context,
                          e.kind.label,
                          e.address,
                          sensitive: e.kind == EmailKind.login,
                        ),
                    ],
                  ),

                  const SizedBox(height: 24),
                  FilledButton.tonal(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('閉じる'),
                  ),
                ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        title,
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              color: Theme.of(context).colorScheme.primary,
              fontWeight: FontWeight.bold,
            ),
      ),
    );
  }

  Widget _buildInfoGroup(BuildContext context, List<Widget> children) {
    if (children.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .55)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(children: children),
    );
  }

  Widget _buildInfoTile(
    BuildContext context,
    String label,
    String value, {
    bool sensitive = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: sensitive
                ? SensitiveInfoValue(
                    value: value,
                    label: label,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  )
                : Text(
                    value,
                    style: const TextStyle(fontWeight: FontWeight.w500),
                  ),
          ),
        ],
      ),
    );
  }
}
