import 'package:flutter/material.dart';
import 'package:flutter_web_file_selector/flutter_web_file_selector.dart';

import '../auth/auth_repository.dart';
import '../auth/image_picker_service.dart';
import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../auth/user_avatar.dart';
import '../auth/user_profile_dialog.dart';
import '../chat/chat.dart' show stripChatMarkup;
import '../chat/chat_markup.dart';
import '../notification/class_room_notifier.dart';
import '../school_class/school_class.dart';
import '../shell/mono_list_widgets.dart';
import 'class_room.dart';
import 'class_room_files_screen.dart';
import 'class_room_post_widgets.dart';
import 'class_room_repository.dart';
import 'local_file_service.dart';

/// 投稿ボタン・投稿ダイアログなどをテストで探すためのキー
const Key kPostButtonKey = ValueKey('class_room_post_button');
const Key kPostTitleFieldKey = ValueKey('class_room_post_title');
const Key kPostBodyFieldKey = ValueKey('class_room_post_body');
const Key kPostSubmitKey = ValueKey('class_room_post_submit');
const Key kPostReplyFieldKey = ValueKey('class_room_post_reply');
const Key kPostReplySubmitKey = ValueKey('class_room_post_reply_submit');
const Key kPostImageErrorKey = ValueKey('class_room_post_image_error');
Key kPostTagKey(ClassPostTag tag) => ValueKey('class_room_post_tag_${tag.dbValue}');

/// 特定の学生だけに公開する設定（教員のみ）をテストで探すためのキー
const Key kPostRestrictKey = ValueKey('class_room_post_restrict');
const Key kPostRecipientsAllKey = ValueKey('class_room_post_recipients_all');
const Key kPostRecipientErrorKey = ValueKey('class_room_post_recipient_error');
Key kPostRecipientKey(String userId) =>
    ValueKey('class_room_post_recipient_$userId');
const Key kFilesButtonKey = ValueKey('class_room_files_button');
const Key kMembersButtonKey = ValueKey('class_room_members_button');
const Key kTimetableButtonKey = ValueKey('class_room_timetable_button');

/// 掲示板の中身の最大幅（広い画面で投稿が横に伸びすぎないように）
const double _kBoardMaxWidth = 900;

/// クラスルーム画面。
///
/// 上にクラス名、真ん中に掲示板（Teams のようにタイトルと本文の投稿）、
/// 下に「ファイル｜メンバー｜時間割」の入口が並ぶ。
///
/// - 掲示板: 新しい投稿が上。投稿者は、ログイン中のユーザー名（ログインしていないときは [kSystemUserName]）。
///   投稿には、文字装飾（太字・斜体・下線）と画像（4枚まで）を付けられ、投稿者本人は投稿後も編集できる。
///   投稿・コメントにはリアクションを付けられ、コメントには返信（コメントへのコメント）もできる
/// - ファイル: [ClassRoomFilesScreen] を開く（アップロード・ダウンロード・削除）
/// - 時間割: すでにある時間割画面へ移る。移動の中身は [onOpenTimetable] で渡す
///
/// [notifier] を渡すと、投稿・編集・コメント・リアクションの内容を関係する人への通知にする。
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
    this.onOpenChat,
    this.imagePicker = const FilePickerImagePicker(),
    this.notifier,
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

  /// クラスメンバーとの1対1チャットを開く。省略するとプロフィールにボタンを出さない
  final Future<void> Function(String userId)? onOpenChat;

  /// 投稿に添える画像を端末から選ぶ窓口（テストでは偽物に差し替える）
  final ImagePickerService imagePicker;

  /// 投稿・編集・コメント・リアクションの通知を作る。省略すると通知は作らない
  final ClassRoomNotifier? notifier;

  @override
  State<ClassRoomScreen> createState() => _ClassRoomScreenState();
}

class _ClassRoomScreenState extends State<ClassRoomScreen> {
  List<ClassPost> _posts = const [];
  bool _loading = true;
  String? _loadError;

  /// 操作する人のID（ログインしていないときは名前で代用する）
  String get _actorId => effectiveActorId(widget.actorId, widget.authorName);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      // 特定の学生だけに公開された投稿は、見られる人（本人・対象の学生・管理者）にだけ返る
      final posts = await widget.repository.posts(
        widget.schoolClass.id,
        viewerId: widget.actorId,
        viewerRole: widget.actorRole,
      );
      if (!mounted) return;
      setState(() {
        _posts = posts;
        _loading = false;
        _loadError = null;
      });
      await _markBoardRead();
    } on ClassRoomException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadError = e.message;
      });
    }
  }

  /// 掲示板を開いたら、ログイン中のユーザーはこのクラスの投稿を読んだことにする
  /// （ホーム画面の「お知らせ」＝未読の投稿から消える）。
  /// 既読にできなくても掲示板は使えるので、失敗は無視する
  Future<void> _markBoardRead() async {
    final actorId = widget.actorId;
    if (actorId == null) return;
    try {
      await widget.repository.markClassPostsRead(
        classId: widget.schoolClass.id,
        userId: actorId,
        displayName: widget.authorName,
        role: widget.actorRole,
      );
    } catch (_) {}
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  /// 特定の学生だけに公開するときの、公開先の候補（このクラスに所属する学生）
  Future<List<ClassMember>> _loadRecipientCandidates() async {
    try {
      final members = await widget.repository.members(widget.schoolClass.id);
      return [
        for (final member in members)
          if (member.role.isStudent) member,
      ];
    } catch (_) {
      // 読めなくても、全員に公開する投稿は書ける
      return const [];
    }
  }

  /// 投稿を書く（[existing] を渡すと、その投稿の編集）。保存できたら、関係する人への通知も作る
  Future<void> _compose([ClassPost? existing]) async {
    // 特定の学生だけに公開できるのは教員（学生以外）だけ
    final canRestrict = effectiveRole(widget.actorRole).isStaff;
    final candidates =
        canRestrict ? await _loadRecipientCandidates() : const <ClassMember>[];
    if (!mounted) return;
    final input = await showMonoDialog<_PostInput>(
      context: context,
      builder: (_) => _PostComposeDialog(
        existing: existing,
        imageLoader: widget.repository.postImage,
        imagePicker: widget.imagePicker,
        canRestrict: canRestrict,
        recipientCandidates: candidates,
      ),
    );
    if (input == null) return;
    try {
      if (existing == null) {
        final created = await widget.repository.addPost(
          classId: widget.schoolClass.id,
          author: widget.authorName,
          title: input.title,
          body: input.body,
          authorId: widget.actorId,
          authorRole: widget.actorRole,
          images: input.addImages,
          tags: input.tags,
          recipientIds: input.recipientIds ?? const [],
        );
        await widget.notifier?.notifyPostCreated(created);
      } else {
        final updated = await widget.repository.updatePost(
          id: existing.id,
          title: input.title,
          body: input.body,
          actorId: widget.actorId,
          actorRole: widget.actorRole,
          removeImageIds: input.removeImageIds,
          addImages: input.addImages,
          tags: input.tags,
          recipientIds: input.recipientIds,
        );
        // 何も変えずに保存したときは編集扱いにならないので、通知もしない
        if (updated.editedAt != existing.editedAt) {
          await widget.notifier?.notifyPostEdited(updated);
        }
      }
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
      return;
    }
    if (mounted) await _load();
  }

  Future<void> _delete(ClassPost post) async {
    final ok = await showMonoDialog<bool>(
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

  /// 投稿にコメントする。[parent] を渡すと、そのコメントへの返信になる
  Future<void> _comment(ClassPost post, [ClassReply? parent]) async {
    final body = await showMonoDialog<String>(
      context: context,
      builder: (_) => _ReplyDialog(replyTo: parent),
    );
    if (body == null) return;
    try {
      final reply = await widget.repository.addReply(
        postId: post.id,
        author: widget.authorName,
        body: body,
        authorId: widget.actorId,
        authorRole: widget.actorRole,
        parentReplyId: parent?.id,
      );
      await widget.notifier?.notifyComment(post: post, reply: reply);
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
      return;
    }
    if (mounted) await _load();
  }

  /// リアクションを付ける・外す。[reply] が null なら投稿へのリアクション。
  /// 付けたときだけ、その投稿・コメントをした人に通知する
  Future<void> _toggleReaction(
    ClassPost post,
    String emoji, {
    ClassReply? reply,
  }) async {
    try {
      final added = await widget.repository.toggleReaction(
        target: reply == null
            ? ClassReactionTarget.post
            : ClassReactionTarget.reply,
        targetId: reply?.id ?? post.id,
        userId: _actorId,
        emoji: emoji,
      );
      if (added) {
        await widget.notifier?.notifyReaction(
          post: post,
          reply: reply,
          emoji: emoji,
          actorId: _actorId,
          actorName: widget.authorName,
        );
      }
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
    await showMonoDialog<void>(
      context: context,
      builder: (context) {
        final p = MonoPalette.of(context);
        return AlertDialog(
        title: const Text('既読者'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${summary.readers.length} / ${summary.memberCount}人が既読',
                style: TextStyle(color: p.grey),
              ),
              const SizedBox(height: 8),
              const Divider(),
              if (summary.readers.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'まだ既読者はいません',
                    style: TextStyle(color: p.grey),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: summary.readers.length,
                    itemBuilder: (context, index) {
                      final reader = summary.readers[index];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: UserAvatar(
                          userId: reader.userId,
                          name: reader.displayName,
                          cache: widget.iconCache,
                          radius: 14,
                        ),
                        title: Text(
                          reader.displayName,
                          style: TextStyle(color: p.ink),
                        ),
                        subtitle: Text(
                          formatClassRoomDateTime(reader.readAt),
                          style: TextStyle(color: p.grey),
                        ),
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
      );
      },
    );
  }

  Future<void> _manageMembers() async {
    final auth = widget.authRepository;
    if (auth == null) return;
    final students = await auth.students();
    final current = await widget.repository.members(widget.schoolClass.id);
    if (!mounted) return;
    final selected = current.map((member) => member.userId).toSet();
    await showMonoDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => ResponsiveMonoDialog(
          title: const Text('クラス所属学生'),
          desktopWidth: 420,
          desktopMaxHeight: 420,
          body: students.isEmpty
              ? const MonoMessage('登録済みの学生がいません')
              : ListView(
                  children: [
                    for (final student in students)
                      CheckboxListTile(
                        value: selected.contains(student.id),
                        contentPadding: EdgeInsets.zero,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: Text(
                          student.displayName,
                          style: TextStyle(color: MonoPalette.of(context).ink),
                        ),
                        subtitle: Text(
                          student.number ?? student.email,
                          style: TextStyle(color: MonoPalette.of(context).grey),
                        ),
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

  /// メンバー一覧に出す人。参加メンバーに加えて、クラスを作った教員（所属教員）も出す。
  /// 作成者の名前はユーザー一覧から引く（引けないときは出さない）
  Future<List<ClassMember>> _membersWithTeachers() async {
    final members = await widget.repository.members(widget.schoolClass.id);
    final creatorId = widget.schoolClass.createdBy;
    final auth = widget.authRepository;
    if (creatorId == null ||
        auth == null ||
        members.any((m) => m.userId == creatorId)) {
      return members;
    }
    try {
      for (final user in await auth.allUsers()) {
        if (user.id == creatorId && user.role.isStaff) {
          return [
            ...members,
            ClassMember(
              classId: widget.schoolClass.id,
              userId: user.id,
              displayName: user.displayName,
              role: user.role,
            ),
          ];
        }
      }
    } catch (_) {}
    return members;
  }

  Widget _memberTile(ClassMember member) {
    final p = MonoPalette.of(context);
    final openChat = widget.onOpenChat;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: UserAvatar(
        userId: member.userId,
        name: member.displayName,
        radius: 14,
      ),
      title: Text(
        member.displayName,
        style: TextStyle(color: p.ink),
      ),
      subtitle: Text(
        member.role.label,
        style: TextStyle(color: p.grey),
      ),
      onTap: () => showUserProfileDialog(
        context,
        userId: member.userId,
        fallbackName: member.displayName,
        fallbackRole: member.role,
        loadProfile: widget.authRepository?.profile,
        icons: widget.iconCache,
        onOpenChat: openChat == null || member.userId == widget.actorId
            ? null
            : () async {
                Navigator.of(context).pop();
                await openChat(member.userId);
              },
      ),
    );
  }

  Future<void> _openMembers() async {
    var members = await _membersWithTeachers();
    if (!mounted) return;
    final canInvite = widget.actorRole?.isStaff ?? false;
    final email = TextEditingController();
    String? inviteError;
    await showMonoDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => ResponsiveMonoDialog(
          title: const Text('メンバー一覧'),
          desktopWidth: 420,
          desktopMaxHeight: 420,
          body: Column(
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
                      icon: Icon(
                        Icons.person_add_outlined,
                        color: MonoPalette.of(context).ink,
                      ),
                      onPressed: () async {
                        try {
                          await widget.repository.inviteMemberByEmail(
                            classId: widget.schoolClass.id,
                            email: email.text,
                          );
                          members = await _membersWithTeachers();
                          email.clear();
                          setDialogState(() => inviteError = null);
                        } on ClassRoomException catch (e) {
                          setDialogState(() => inviteError = e.message);
                        }
                      },
                    ),
                  ],
                ),
              if (inviteError != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      inviteError!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              if (canInvite) const Divider(),
              Expanded(
                child: members.isEmpty
                    ? const MonoMessage('参加メンバーがいません')
                    : ListView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        children: [
                          ..._memberSection(
                            '所属教員',
                            [
                              for (final m in members)
                                if (m.role.isStaff) m,
                            ],
                          ),
                          ..._memberSection(
                            '学生',
                            [
                              for (final m in members)
                                if (m.role.isStudent) m,
                            ],
                          ),
                        ],
                      ),
              ),
            ],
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
    // ここで email.dispose() はしない。showDialog が終わった直後も、ダイアログは閉じるアニメーションの
    // 間は描画され続け、破棄済みのコントローラを TextField が使ってエラーになるため。
    // リスナーも外部のリソースも持たないので、破棄しなくても漏れない（そのまま回収される）
  }

  /// 見出しつきのメンバー一覧（誰もいない章は出さない）
  List<Widget> _memberSection(String title, List<ClassMember> people) {
    if (people.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
        child: Text(
          '$title（${people.length}人）',
          style: monoColumnStyleOf(context),
        ),
      ),
      for (final member in people) _memberTile(member),
    ];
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
    return Theme(
      data: monoScreenTheme(Theme.of(context)),
      child: Scaffold(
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
        body: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _kBoardMaxWidth),
            child: Column(
              children: [
                _buildHeader(),
                _buildBoardHeader(),
                Expanded(child: _buildBoard()),
              ],
            ),
          ),
        ),
        bottomNavigationBar: _buildBottomBar(),
      ),
    );
  }

  /// クラス名と、年度・学科・学年
  Widget _buildHeader() {
    final p = MonoPalette.of(context);
    final c = widget.schoolClass;
    final detail = [
      '${c.year}年度',
      if (widget.courseName != null) widget.courseName!,
      '${c.grade}年',
    ].join(' ・ ');

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: MonoPanel(
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.name,
                style: TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: p.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                detail,
                style: TextStyle(fontSize: 13, color: p.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 「掲示板」の見出しと投稿ボタン
  Widget _buildBoardHeader() {
    final p = MonoPalette.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Text(
            '掲示板',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: p.ink,
            ),
          ),
          const SizedBox(width: 10),
          if (!_loading && _loadError == null)
            Text(
              '${_posts.length}件',
              style: TextStyle(fontSize: 13, color: p.grey),
            ),
          const Spacer(),
          FilledButton.icon(
            key: kPostButtonKey,
            style: kMonoCompactFilled,
            onPressed: _compose,
            icon: const Icon(Icons.edit_outlined, size: 18),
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
      return MonoMessage(error);
    }
    if (_posts.isEmpty) {
      return const MonoMessage('まだ投稿がありません');
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      itemCount: _posts.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final post = _posts[index];
        final actorRole = widget.actorRole ?? UserRole.admin;
        // 編集できるのは投稿者本人だけ。削除は本人か上位のロール
        final canEdit = post.authorId == _actorId;
        final canDelete = canManageClassRoomContent(
          ownerId: post.authorId,
          ownerRole: post.authorRole,
          actorId: _actorId,
          actorRole: actorRole,
        );
        return ClassPostCard(
          post: post,
          currentUserId: _actorId,
          iconCache: widget.iconCache,
          imageLoader: widget.repository.postImage,
          canEdit: canEdit,
          canDelete: canDelete,
          onEdit: () => _compose(post),
          onDelete: () => _delete(post),
          onComment: () => _comment(post),
          onReplyTo: (parent) => _comment(post, parent),
          onRead: () => _showReaders(post),
          onTogglePostReaction: (emoji) => _toggleReaction(post, emoji),
          onToggleReplyReaction: (reply, emoji) =>
              _toggleReaction(post, emoji, reply: reply),
        );
      },
    );
  }

  /// 下部の「ファイル｜メンバー｜時間割」
  Widget _buildBottomBar() {
    final p = MonoPalette.of(context);
    Widget item(Key key, IconData icon, String label, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          key: key,
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: p.ink),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: p.ink),
              ),
            ],
          ),
        ),
      );
    }

    final divider = VerticalDivider(
      width: 1,
      indent: 14,
      endIndent: 14,
      color: p.line,
    );

    return Material(
      color: p.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: p.line)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            // 文字を大きくした分だけ高くする
            height:
                60 +
                (MediaQuery.textScalerOf(context).scale(12) - 12).clamp(
                      0.0,
                      double.infinity,
                    ) *
                    1.5,
            child: Row(
              children: [
                item(
                  kFilesButtonKey,
                  Icons.folder_outlined,
                  'ファイル',
                  _openFiles,
                ),
                divider,
                item(
                  kMembersButtonKey,
                  Icons.group_outlined,
                  'メンバー',
                  _openMembers,
                ),
                divider,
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
      ),
    );
  }
}

/// 投稿ダイアログの入力結果。
/// [addImages] はこれから付ける画像、[removeImageIds] は編集で外す、すでに付いていた画像のID
class _PostInput {
  const _PostInput({
    required this.title,
    required this.body,
    this.tags = const [],
    this.recipientIds,
    this.addImages = const [],
    this.removeImageIds = const [],
  });

  final String title;
  final String body;

  /// 付けるタグ（編集では、これに差し替える）
  final List<ClassPostTag> tags;

  /// 公開する学生のユーザーID。空なら全員に公開。null は、公開範囲を設定できない人（学生）で、
  /// 新規なら全員に公開、編集なら今のまま
  final List<String>? recipientIds;
  final List<ClassPostImage> addImages;
  final List<int> removeImageIds;
}

/// 投稿の入力ダイアログ（タイトル・文字装飾つきの本文・画像）。
/// [existing] を渡すと、その投稿の編集（今の内容が入った状態で開く）
class _PostComposeDialog extends StatefulWidget {
  const _PostComposeDialog({
    required this.imageLoader,
    required this.imagePicker,
    this.existing,
    this.canRestrict = false,
    this.recipientCandidates = const [],
  });

  final ClassPost? existing;

  /// 特定の学生だけに公開する設定を出すか（教員のみ）
  final bool canRestrict;

  /// 公開先として選べる学生（このクラスに所属する学生）
  final List<ClassMember> recipientCandidates;
  final ClassPostImageLoader imageLoader;
  final ImagePickerService imagePicker;

  @override
  State<_PostComposeDialog> createState() => _PostComposeDialogState();
}

class _PostComposeDialogState extends State<_PostComposeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _body = ChatRichTextController();
  final _bodyFocus = FocusNode();

  /// 付けるタグ（重要・締切）
  late Set<ClassPostTag> _tags;

  /// 特定の学生だけに公開するか。公開先に選んだ学生のユーザーID
  late bool _restricted;
  late Set<String> _recipients;
  String? _recipientError;

  /// 編集前から付いていて、まだ外していない画像のID
  late List<int> _existingIds;

  /// 編集で外した画像のID
  final List<int> _removedIds = [];

  /// これから付ける画像
  final List<ClassPostImage> _added = [];

  String? _imageError;
  bool _picking = false;

  bool get _hasImages => _existingIds.isNotEmpty || _added.isNotEmpty;

  bool get _canAddImage =>
      _existingIds.length + _added.length < kMaxPostImages && !_picking;

  @override
  void initState() {
    super.initState();
    _title.text = widget.existing?.title ?? '';
    _body.text = widget.existing?.body ?? '';
    _tags = {...?widget.existing?.tags};
    _existingIds = [...?widget.existing?.imageIds];
    _restricted = widget.existing?.isRestricted ?? false;
    // クラスから外れた学生は、公開先の候補にないので引き継がない
    final candidateIds = {for (final m in widget.recipientCandidates) m.userId};
    _recipients = {
      for (final id in widget.existing?.recipientIds ?? const <String>[])
        if (candidateIds.contains(id)) id,
    };
  }

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    await _attachImage(widget.imagePicker.pickImage);
  }

  /// [pick] で選ばれた画像を添付する（選び方は端末ごとに違うので、呼び出し側が渡す）
  Future<void> _attachImage(Future<PickedLocalFile?> Function() pick) async {
    if (!_canAddImage) return;
    setState(() {
      _picking = true;
      _imageError = null;
    });
    try {
      final picked = await pick();
      if (picked == null) return;
      // 大きいファイルは、読み込む前にサイズで弾く
      if (picked.size > kMaxPostImageBytes) {
        throw InvalidClassRoomInputException(
          '画像が大きすぎます（${kMaxPostImageBytes ~/ (1024 * 1024)}MB以内にしてください）',
        );
      }
      final image = classPostImageFromBytes(await picked.readBytes());
      if (!mounted) return;
      setState(() => _added.add(image));
    } on ClassRoomException catch (e) {
      if (mounted) setState(() => _imageError = e.message);
    } catch (_) {
      if (mounted) setState(() => _imageError = '画像を選べませんでした');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  /// 「画像を添付」ボタン。
  ///
  /// iPhone の Safari では file_picker のメニューが謎の丸で出てしまうので、
  /// ボタンの位置に出る WebFileSelector で選ぶ（押せないときは包まない）。チャットと同じ対処
  Widget _buildImageButton() {
    final canAdd = _canAddImage;
    final iosWeb = WebFileSelector.isIOSWeb && canAdd;
    final button = TextButton.icon(
      key: kClassImageButtonKey,
      // iOS の Web では下の WebFileSelector がタップを受けて選択を開くので、押せる見た目にするだけ
      onPressed: !canAdd ? null : (iosWeb ? () {} : _pickImage),
      icon: const Icon(Icons.image_outlined),
      label: Text(
        '画像を添付（${_existingIds.length + _added.length}/$kMaxPostImages）',
      ),
    );
    if (!iosWeb) return button;
    return WebFileSelector(
      accept: 'image/*',
      multiple: false,
      onData: (files) => _attachImage(() async {
        if (files.isEmpty) return null;
        final file = files.first;
        return PickedLocalFile(
          name: file.name,
          size: await file.length(),
          readBytes: file.readAsBytes,
        );
      }),
      child: button,
    );
  }

  /// タグの選択肢。選んでいるものは強調表示
  Widget _tagChip(ClassPostTag tag) {
    final p = MonoPalette.of(context);
    final selected = _tags.contains(tag);
    return FilterChip(
      key: kPostTagKey(tag),
      label: Text(tag.label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      backgroundColor: p.surface,
      selectedColor: p.ink,
      side: BorderSide(color: selected ? p.ink : p.line),
      labelStyle: TextStyle(
        fontSize: 13,
        color: selected ? p.onInk : p.ink,
      ),
      onSelected: (value) => setState(() {
        if (value) {
          _tags.add(tag);
        } else {
          _tags.remove(tag);
        }
      }),
    );
  }

  /// 「特定の学生だけに公開」の設定（教員だけに出す）。オフならクラスの全員に公開
  List<Widget> _buildRestrictSection(ThemeData theme) {
    if (!widget.canRestrict) return const [];
    final p = MonoPalette.of(context);
    final candidates = widget.recipientCandidates;
    return [
      SwitchListTile(
        key: kPostRestrictKey,
        contentPadding: EdgeInsets.zero,
        title: Text(
          '特定の学生だけに公開',
          style: TextStyle(fontSize: 14, color: p.ink),
        ),
        subtitle: Text(
          _restricted ? '選んだ学生・自分・管理者だけが見られます' : 'オフならクラスの全員に公開します',
          style: TextStyle(fontSize: 12, color: p.grey),
        ),
        value: _restricted,
        onChanged: (value) => setState(() {
          _restricted = value;
          _recipientError = null;
        }),
      ),
      if (_restricted) ...[
        if (candidates.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'このクラスに所属する学生がいません。先に「クラス所属」で学生を追加してください',
              style: TextStyle(fontSize: 12, color: p.grey),
            ),
          )
        else ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '公開する学生（${_recipients.length}/${candidates.length}人）',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoColumnStyleOf(context),
                ),
              ),
              TextButton(
                key: kPostRecipientsAllKey,
                onPressed: () => setState(() {
                  _recipients = {for (final m in candidates) m.userId};
                  _recipientError = null;
                }),
                child: const Text('全員を選ぶ'),
              ),
            ],
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final member in candidates)
                CheckboxListTile(
                  key: kPostRecipientKey(member.userId),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    member.displayName,
                    style: TextStyle(color: p.ink),
                  ),
                  value: _recipients.contains(member.userId),
                  onChanged: (checked) => setState(() {
                    if (checked == true) {
                      _recipients.add(member.userId);
                    } else {
                      _recipients.remove(member.userId);
                    }
                    _recipientError = null;
                  }),
                ),
            ],
          ),
        ],
        if (_recipientError != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _recipientError!,
              key: kPostRecipientErrorKey,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
      ],
    ];
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    // 限定公開にしたのに、公開先が1人もいない投稿は作れない（誰にも見えなくなる）
    if (widget.canRestrict && _restricted && _recipients.isEmpty) {
      setState(() => _recipientError = '公開する学生を1人以上選んでください');
      return;
    }
    Navigator.of(context).pop(
      _PostInput(
        title: _title.text,
        body: _body.text,
        tags: [
          for (final tag in ClassPostTag.values)
            if (_tags.contains(tag)) tag,
        ],
        addImages: List.of(_added),
        removeImageIds: List.of(_removedIds),
        recipientIds: widget.canRestrict
            ? (_restricted ? _recipients.toList() : <String>[])
            : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final editing = widget.existing != null;
    final theme = Theme.of(context);
    final compact = isCompactViewport(context);
    return ResponsiveMonoDialog(
      title: Text(editing ? '投稿を編集' : '新しい投稿'),
      scrollable: true,
      desktopWidth: 480,
      body: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              key: kPostTitleFieldKey,
              controller: _title,
              autofocus: !compact,
              textInputAction: TextInputAction.next,
              maxLength: kMaxPostTitleLength,
              decoration: const InputDecoration(labelText: 'タイトル'),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? 'タイトルを入力してください' : null,
            ),
            const SizedBox(height: 8),
            // タグ。付けた投稿は、既読・未読にかかわらずホーム画面の「重要」に出る
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('タグ', style: monoColumnStyleOf(context)),
                for (final tag in ClassPostTag.values) _tagChip(tag),
              ],
            ),
            const SizedBox(height: 8),
            ..._buildRestrictSection(theme),
            const SizedBox(height: 8),
            ClassRoomMarkupField(
              controller: _body,
              focusNode: _bodyFocus,
              fieldKey: kPostBodyFieldKey,
              label: '本文',
              minLines: 5,
              maxLines: 10,
              maxLength: kMaxPostBodyLength,
              // 画像があれば、本文は空でもよい（装飾の記号だけの本文は空として扱う）
              validator: (value) =>
                  stripChatMarkup(value ?? '').trim().isEmpty && !_hasImages
                      ? '本文を入力してください'
                      : null,
            ),
            ClassComposeImages(
              existingIds: _existingIds,
              loader: widget.imageLoader,
              added: _added,
              enabled: !_picking,
              onRemoveExisting: (id) => setState(() {
                _existingIds.remove(id);
                _removedIds.add(id);
              }),
              onRemoveAdded: (index) =>
                  setState(() => _added.removeAt(index)),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: _buildImageButton(),
            ),
            if (_imageError != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  _imageError!,
                  key: kPostImageErrorKey,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ),
          ],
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
          child: Text(editing ? '更新する' : '投稿する'),
        ),
      ],
    );
  }
}

/// コメントの入力ダイアログ（文字装飾つき）。[replyTo] を渡すと、そのコメントへの返信
class _ReplyDialog extends StatefulWidget {
  const _ReplyDialog({this.replyTo});

  final ClassReply? replyTo;

  @override
  State<_ReplyDialog> createState() => _ReplyDialogState();
}

class _ReplyDialogState extends State<_ReplyDialog> {
  final _formKey = GlobalKey<FormState>();
  final _body = ChatRichTextController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _body.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.of(context).pop(_body.text);
  }

  @override
  Widget build(BuildContext context) {
    final parent = widget.replyTo;
    final compact = isCompactViewport(context);
    return ResponsiveMonoDialog(
      title: Text(parent == null ? 'コメント' : '${parent.author}さんへの返信'),
      scrollable: true,
      desktopWidth: 480,
      body: Form(
        key: _formKey,
        child: ClassRoomMarkupField(
          controller: _body,
          focusNode: _focus,
          fieldKey: kPostReplyFieldKey,
          label: '本文',
          autofocus: !compact,
          minLines: 3,
          maxLines: 8,
          maxLength: kMaxPostBodyLength,
          validator: (value) => stripChatMarkup(value ?? '').trim().isEmpty
              ? '本文を入力してください'
              : null,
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
          child: Text(parent == null ? 'コメントする' : '返信する'),
        ),
      ],
    );
  }
}
