import 'package:flutter/material.dart';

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
const Key kFilesButtonKey = ValueKey('class_room_files_button');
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

  Future<void> _compose() async {
    final input = await showDialog<_PostInput>(
      context: context,
      builder: (_) => const _PostComposeDialog(),
    );
    if (input == null) return;
    try {
      await widget.repository.addPost(
        classId: widget.schoolClass.id,
        author: widget.authorName,
        title: input.title,
        body: input.body,
      );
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
      await widget.repository.deletePost(post.id);
    } on ClassRoomException catch (e) {
      if (mounted) _showMessage(e.message);
    }
    if (mounted) await _load();
  }

  void _openFiles() {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ClassRoomFilesScreen(
          schoolClass: widget.schoolClass,
          repository: widget.repository,
          fileService: widget.fileService,
          authorName: widget.authorName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('クラスルーム')),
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
        return _PostCard(post: post, onDelete: () => _delete(post));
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
  const _PostCard({required this.post, required this.onDelete});

  final ClassPost post;
  final VoidCallback onDelete;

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
                CircleAvatar(
                  radius: 16,
                  backgroundColor: scheme.secondaryContainer,
                  foregroundColor: scheme.onSecondaryContainer,
                  child: const Icon(Icons.person_outline, size: 18),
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
                IconButton(
                  tooltip: '削除',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: onDelete,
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
  const _PostComposeDialog();

  @override
  State<_PostComposeDialog> createState() => _PostComposeDialogState();
}

class _PostComposeDialogState extends State<_PostComposeDialog> {
  final _formKey = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _body = TextEditingController();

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
      title: const Text('新しい投稿'),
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
          child: const Text('投稿する'),
        ),
      ],
    );
  }
}
