import 'package:flutter/material.dart';

import '../auth/auth_repository.dart';
import '../auth/user.dart';
import '../auth/user_avatar.dart';
import '../school_class/school_class.dart';
import 'class_room.dart';
import 'class_room_files_screen.dart';
import 'class_room_repository.dart';
import 'local_file_service.dart';

/// 投稿ボタン・投稿ダイアログなどをテストで探すためのキー
const Key kPostButtonKey = ValueKey('class_room_post_button');
const Key kPostTitleFieldKey = ValueKey('class_room_post_title');
const Key kPostBodyFieldKey = ValueKey('class_room_post_body');
const Key kPostSubmitKey = ValueKey('class_room_post_submit');
const Key kPostReplyFieldKey = ValueKey('class_room_post_reply');
const Key kPostReplySubmitKey = ValueKey('class_room_post_reply_submit');
const Key kFilesButtonKey = ValueKey('class_room_files_button');
const Key kMembersButtonKey = ValueKey('class_room_members_button');
const Key kTimetableButtonKey = ValueKey('class_room_timetable_button');

/// クラスルーム画面。
///
/// 上にクラス名、真ん中に掲示板（Teams のようにタイトルと本文の投稿）、
/// 下に「ファイル｜時間割」の入口が並ぶ。
///
/// - 掲示板: 新しい投稿が上。投稿者は、ログイン中のユーザー名（ログインしていないときは [kSystemUserName]）
/// - ファイル: [ClassRoomFilesScreen] を開く（アップロード・ダウンロード・削除）
/// - 時間割: すでにある時間割画面へ移る。移動の中身は [onOpenTimetable] で渡す
class ClassRoomScreen extends StatefulWidget {
  const ClassRoomScreen({
    super.key,
    required this.schoolClass,
    required this.repository,
    required this.fileService,
    required this.onOpenTimetable,
    this.authRepository,
    this.iconCache,
    this.actorId,
    this.actorRole,
    this.courseName,
    this.authorName = kSystemUserName,
  });

  /// このルームのクラス（クラス機能で登録済みのもの）
  final SchoolClass schoolClass;

  /// 学科名（分かっていればクラス名の下に表示する）
  final String? courseName;

  final ClassRoomRepository repository;
  final LocalFileService fileService;

  /// 「時間割」を押したときの動作（時間割画面へ移る）
  final VoidCallback onOpenTimetable;
  final AuthRepository? authRepository;

  /// 投稿者などの名前の横に出すアイコンの入れ物（ログインしていないときは null：人型のマーク）
  final UserIconCache? iconCache;

  final String? actorId;
  final UserRole? actorRole;

  /// 投稿・アップロードする人の名前（ログイン中のユーザー名。ログインしていないときは [kSystemUserName]）
  final String authorName;

  @override
  State<ClassRoomScreen> createState() => _ClassRoomScreenState();
}

class _ClassRoomScreenState extends State<ClassRoomScreen> {
  List<ClassPost> _posts = const [];
  bool _loading = true;
  String? _loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final posts = await widget.repository.posts(widget.schoolClass.id);
      if (!mounted) return;
      setState(() {
        _posts = posts;
        _loading = false;
        _loadError = null;
      });
    } on ClassRoomException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _compose([ClassPost? existing]) async {
    final input = await showDialog<_PostInput>(
      context: context,
      builder: (_) => _PostComposeDialog(existing: existing),
    );
    if (input == null) return;
    try {
      if (existing == null) {
        await widget.repository.addPost(
          classId: widget.schoolClass.id,
          author: widget.authorName,
          title: input.title,
          body: input.body,
          authorId: widget.actorId,
          authorRole: widget.actorRole,
        );
      } else {
        await widget.repository.updatePost(
          id: existing.id,
          title: input.title,
          body: input.body,
          actorId: widget.actorId,
          actorRole: widget.actorRole,
        );
      }
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
      return;
    }
    if (mounted) await _load();
  }

  Future<void> _delete(ClassPost post) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('投稿を削除'),
        content: Text('「${post.title.isEmpty ? '(タイトルなし)' : post.title}」を削除しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('削除する'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await widget.repository.deletePost(
        post.id,
        actorId: widget.actorId,
        actorRole: widget.actorRole,
      );
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
    }
    if (mounted) await _load();
  }

  Future<void> _reply(ClassPost post) async {
    final body = await showDialog<String>(
      context: context,
      builder: (_) => const _ReplyDialog(),
    );
    if (body == null) return;
    try {
      await widget.repository.addReply(
        postId: post.id,
        author: widget.authorName,
        body: body,
        authorId: widget.actorId,
        authorRole: widget.actorRole,
      );
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
      return;
    }
    if (mounted) await _load();
  }

  Future<void> _showReaders(ClassPost post) async {
    final actorId = widget.actorId;
    if (actorId != null) {
      await widget.repository.markPostRead(
        postId: post.id,
        userId: actorId,
        displayName: widget.authorName,
      );
    }
    if (!mounted) return;
    final summary = await widget.repository.readSummary(
      postId: post.id,
      classId: widget.schoolClass.id,
    );
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('既読者'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${summary.readers.length} / ${summary.memberCount}人が既読'),
              const Divider(),
              if (summary.readers.isEmpty)
                const Text('まだ既読者はいません')
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: summary.readers.length,
                    itemBuilder: (context, index) {
                      final reader = summary.readers[index];
                      return ListTile(
                        dense: true,
                        leading: UserAvatar(
                          userId: reader.userId,
                          name: reader.displayName,
                          cache: widget.iconCache,
                          radius: 14,
                        ),
                        title: Text(reader.displayName),
                        subtitle: Text(formatClassRoomDateTime(reader.readAt)),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('閉じる'),
          ),
        ],
      ),
    );
  }

  Future<void> _manageMembers() async {
    final auth = widget.authRepository;
    if (auth == null) return;
    final students = await auth.students();
    final current = await widget.repository.members(widget.schoolClass.id);
    if (!mounted) return;
    final selected = current.map((member) => member.userId).toSet();
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('クラス所属学生'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: students.isEmpty
                ? const Center(child: Text('登録済みの学生がいません'))
                : ListView(
                    children: [
                      for (final student in students)
                        CheckboxListTile(
                          value: selected.contains(student.id),
                          title: Text(student.displayName),
                          subtitle: Text(student.number ?? student.email),
                          onChanged: (value) async {
                            if (value == true) {
                              await widget.repository.addMember(
                                classId: widget.schoolClass.id,
                                userId: student.id,
                                displayName: student.displayName,
                                role: student.role,
                              );
                              selected.add(student.id);
                            } else {
                              await widget.repository.removeMember(
                                classId: widget.schoolClass.id,
                                userId: student.id,
                              );
                              selected.remove(student.id);
                            }
                            setDialogState(() {});
                          },
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openMembers() async {
    var members = await widget.repository.members(widget.schoolClass.id);
    if (!mounted) return;
    final canInvite = widget.actorRole?.isStaff ?? false;
    final email = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('メンバー一覧'),
          content: SizedBox(
            width: 420,
            height: 420,
            child: Column(
              children: [
                if (canInvite)
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: email,
                          decoration: const InputDecoration(
                            labelText: '招待するメールアドレス',
                          ),
                          keyboardType: TextInputType.emailAddress,
                        ),
                      ),
                      IconButton(
                        tooltip: '招待',
                        icon: const Icon(Icons.person_add_outlined),
                        onPressed: () async {
                          try {
                            await widget.repository.inviteMemberByEmail(
                              classId: widget.schoolClass.id,
                              email: email.text,
                            );
                            members = await widget.repository
                                .members(widget.schoolClass.id);
                            email.clear();
                            setDialogState(() {});
                          } on ClassRoomException catch (e) {
                            if (mounted) _showMessage(e.message);
                          }
                        },
                      ),
                    ],
                  ),
                if (canInvite) const Divider(),
                Expanded(
                  child: members.isEmpty
                      ? const Center(child: Text('参加メンバーがいません'))
                      : ListView.builder(
                          itemCount: members.length,
                          itemBuilder: (context, index) {
                            final member = members[index];
                            return ListTile(
                              dense: true,
                              leading: UserAvatar(
                                userId: member.userId,
                                name: member.displayName,
                                cache: widget.iconCache,
                                radius: 14,
                              ),
                              title: Text(member.displayName),
                              subtitle: Text(member.role.label),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('閉じる'),
            ),
          ],
        ),
      ),
    );
    email.dispose();
  }

  void _openFiles() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ClassRoomFilesScreen(
          schoolClass: widget.schoolClass,
          repository: widget.repository,
          fileService: widget.fileService,
          authorName: widget.authorName,
          actorId: widget.actorId,
          actorRole: widget.actorRole,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('クラスルーム'),
        actions: [
          if (widget.authRepository != null &&
              (widget.actorRole?.isStaff ?? false))
            IconButton(
              tooltip: 'クラス所属',
              icon: const Icon(Icons.group_outlined),
              onPressed: _manageMembers,
            ),
        ],
      ),
      body: Column(
        children: [
          _buildHeader(),
          const Divider(height: 1),
          _buildBoardHeader(),
          Expanded(child: _buildBoard()),
        ],
      ),
      bottomNavigationBar: _buildBottomBar(),
    );
  }

  /// クラス名
  Widget _buildHeader() {
    final theme = Theme.of(context);
    final c = widget.schoolClass;
    final detail = [
      '${c.year}年度',
      if (widget.courseName != null) widget.courseName!,
      '${c.grade}年',
    ].join(' ・ ');

    return Container(
      width: double.infinity,
      color: theme.colorScheme.primaryContainer,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c.name,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: theme.colorScheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            detail,
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.onPrimaryContainer),
          ),
        ],
      ),
    );
  }

  /// 「掲示板」の見出しと投稿ボタン
  Widget _buildBoardHeader() {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 12, 0),
      child: Row(
        children: [
          Icon(Icons.forum_outlined, color: theme.colorScheme.primary),
          const SizedBox(width: 8),
          Text('掲示板', style: theme.textTheme.titleMedium),
          const Spacer(),
          FilledButton.tonalIcon(
            key: kPostButtonKey,
            onPressed: _compose,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('新しい投稿'),
          ),
        ],
      ),
    );
  }

  Widget _buildBoard() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    final error = _loadError;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(error, textAlign: TextAlign.center),
        ),
      );
    }
    if (_posts.isEmpty) {
      return const Center(child: Text('まだ投稿がありません'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _posts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final post = _posts[index];
        final actorId = widget.actorId ?? widget.authorName;
        final actorRole = widget.actorRole ?? UserRole.admin;
        final canEdit = post.authorId == actorId;
        final canDelete = canManageClassRoomContent(
          ownerId: post.authorId,
          ownerRole: post.authorRole,
          actorId: actorId,
          actorRole: actorRole,
        );
        return _PostCard(
          post: post,
          iconCache: widget.iconCache,
          canEdit: canEdit,
          canDelete: canDelete,
          onEdit: () => _compose(post),
          onDelete: () => _delete(post),
          onReply: () => _reply(post),
          onRead: () => _showReaders(post),
        );
      },
    );
  }

  /// 下部の「ファイル｜時間割」
  Widget _buildBottomBar() {
    final scheme = Theme.of(context).colorScheme;

    Widget item(Key key, IconData icon, String label, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon),
              const SizedBox(height: 2),
              Text(label, style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      );
    }

    return Material(
      color: scheme.surfaceContainer,
      elevation: 3,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              item(
                kFilesButtonKey,
                Icons.folder_outlined,
                'ファイル',
                _openFiles,
              ),
              VerticalDivider(
                width: 1,
                indent: 12,
                endIndent: 12,
                color: scheme.outlineVariant,
              ),
              item(
                kMembersButtonKey,
                Icons.group_outlined,
                'メンバー',
                _openMembers,
              ),
              VerticalDivider(
                width: 1,
                indent: 12,
                endIndent: 12,
                color: scheme.outlineVariant,
              ),
              item(
                kTimetableButtonKey,
                Icons.calendar_month_outlined,
                '時間割',
                widget.onOpenTimetable,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 掲示板の投稿1件（タイトル・本文・投稿者と日時）
class _PostCard extends StatelessWidget {
  const _PostCard({
    required this.post,
    required this.canEdit,
    required this.canDelete,
    required this.onEdit,
    required this.onDelete,
    required this.onReply,
    required this.onRead,
    this.iconCache,
  });

  final ClassPost post;
  final bool canEdit;
  final bool canDelete;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onReply;
  final VoidCallback onRead;

  /// 投稿者・返信者の名前の横に出すアイコンの入れ物
  final UserIconCache? iconCache;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // タイトルが無い古い投稿（タイトル追加前のデータ）は、本文だけを出す
    final hasTitle = post.title.isNotEmpty;

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                UserAvatar(
                  userId: post.authorId,
                  name: post.author,
                  cache: iconCache,
                  radius: 16,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(post.author, style: theme.textTheme.labelLarge),
                      Text(
                        formatClassRoomDateTime(post.createdAt),
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (canEdit)
                  IconButton(
                    tooltip: '編集',
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: onEdit,
                  ),
                if (canDelete)
                  IconButton(
                    tooltip: '削除',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: onDelete,
                  ),
                IconButton(
                  tooltip: '既読者',
                  icon: const Icon(Icons.visibility_outlined),
                  onPressed: onRead,
                ),
              ],
            ),
            if (hasTitle) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  post.title,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
            ],
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(post.body),
            ),
              if (post.replies.isNotEmpty)
                for (final reply in post.replies)
                  Padding(
                    padding: const EdgeInsets.only(top: 10, right: 12),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                UserAvatar(
                                  userId: reply.authorId,
                                  name: reply.author,
                                  cache: iconCache,
                                  radius: 10,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  reply.author,
                                  style: theme.textTheme.labelMedium,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(reply.body),
                          ],
                        ),
                      ),
                    ),
                  ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: onReply,
                  icon: const Icon(Icons.reply_outlined),
                  label: const Text('返信'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _PostInput {
  const _PostInput(this.title, this.body);

  final String title;
  final String body;
}

/// 新しい投稿の入力ダイアログ（タイトルと本文）
class _PostComposeDialog extends StatefulWidget {
  const _PostComposeDialog({this.existing});

  final ClassPost? existing;

  @override
  State<_PostComposeDialog> createState() => _PostComposeDialogState();
}

class _PostComposeDialogState extends State<_PostComposeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _body = TextEditingController();

  @override
  void initState() {
    super.initState();
    _title.text = widget.existing?.title ?? '';
    _body.text = widget.existing?.body ?? '';
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(_PostInput(_title.text, _body.text));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.existing == null ? '新しい投稿' : '投稿を編集'),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  key: kPostTitleFieldKey,
                  controller: _title,
                  autofocus: true,
                  textInputAction: TextInputAction.next,
                  maxLength: kMaxPostTitleLength,
                  decoration: const InputDecoration(
                    labelText: 'タイトル',
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? 'タイトルを入力してください' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: kPostBodyFieldKey,
                  controller: _body,
                  minLines: 5,
                  maxLines: 10,
                  maxLength: kMaxPostBodyLength,
                  decoration: const InputDecoration(
                    labelText: '本文',
                    alignLabelWithHint: true,
                    border: OutlineInputBorder(),
                  ),
                  validator: (value) =>
                      (value ?? '').trim().isEmpty ? '本文を入力してください' : null,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: kPostSubmitKey,
          onPressed: _submit,
          child: Text(widget.existing == null ? '投稿する' : '更新する'),
        ),
      ],
    );
  }
}

class _ReplyDialog extends StatefulWidget {
  const _ReplyDialog();

  @override
  State<_ReplyDialog> createState() => _ReplyDialogState();
}

class _ReplyDialogState extends State<_ReplyDialog> {
  final _body = TextEditingController();

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  void _submit() {
    if (_body.text.trim().isEmpty) return;
    Navigator.of(context).pop(_body.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('返信'),
      content: TextField(
        key: kPostReplyFieldKey,
        controller: _body,
        autofocus: true,
        minLines: 3,
        maxLines: 8,
        maxLength: kMaxPostBodyLength,
        decoration: const InputDecoration(
          labelText: '本文',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: kPostReplySubmitKey,
          onPressed: _submit,
          child: const Text('返信する'),
        ),
      ],
    );
  }
}
