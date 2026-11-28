import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../auth/user_avatar.dart';
import '../chat/chat_markup.dart';
import 'class_room.dart';

/// テスト用のキー
const Key kClassBoldKey = ValueKey('class_room_format_bold');
const Key kClassItalicKey = ValueKey('class_room_format_italic');
const Key kClassUnderlineKey = ValueKey('class_room_format_underline');
const Key kClassImageButtonKey = ValueKey('class_room_image_button');
const Key kPostCommentButtonKey = ValueKey('class_room_post_comment_button');

Key classPostCardKey(int postId) => ValueKey('class_post_$postId');
Key classPostRestrictedKey(int postId) =>
    ValueKey('class_post_restricted_$postId');
Key classPostImageKey(int imageId) => ValueKey('class_post_image_$imageId');
Key classPendingImageKey(int index) => ValueKey('class_pending_image_$index');
Key classPendingImageRemoveKey(int index) =>
    ValueKey('class_pending_image_remove_$index');
Key classExistingImageKey(int imageId) =>
    ValueKey('class_existing_image_$imageId');
Key classExistingImageRemoveKey(int imageId) =>
    ValueKey('class_existing_image_remove_$imageId');
Key classReactionKey(String target, String emoji) =>
    ValueKey('class_reaction_${target}_$emoji');
Key classReactionAddKey(String target) => ValueKey('class_reaction_add_$target');
Key classReactionPickKey(String target, String emoji) =>
    ValueKey('class_reaction_pick_${target}_$emoji');
Key classReplyButtonKey(int replyId) => ValueKey('class_reply_button_$replyId');

/// 添付画像の中身を読み込む窓口（通常は `ClassRoomRepository.postImage`）
typedef ClassPostImageLoader = Future<ClassPostImage?> Function(int imageId);

LogicalKeyboardKey _formatKey(ChatFormat format) => switch (format) {
  ChatFormat.bold => LogicalKeyboardKey.keyB,
  ChatFormat.italic => LogicalKeyboardKey.keyI,
  ChatFormat.underline => LogicalKeyboardKey.keyU,
};

/// 文字装飾（太字・斜体・下線）のボタンが付いた入力欄。投稿の本文とコメントに使う。
///
/// 装飾はチャットと同じ記号（`[b]太字[/b]` など）で本文に入る。入力欄の中でも、その場で装飾が見える
/// （[ChatRichTextController]）。Ctrl+B / I / U（Mac は Command）でも装飾できる。
/// [controller] は呼び出し側で [ChatRichTextController] として作って渡す
class ClassRoomMarkupField extends StatelessWidget {
  const ClassRoomMarkupField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.fieldKey,
    required this.label,
    this.minLines = 4,
    this.maxLines = 10,
    this.maxLength,
    this.validator,
    this.autofocus = false,
  });

  final ChatRichTextController controller;
  final FocusNode focusNode;

  /// 入力欄そのもののキー（テストで文字を入れるときに使う）
  final Key fieldKey;
  final String label;
  final int minLines;
  final int maxLines;
  final int? maxLength;
  final String? Function(String?)? validator;
  final bool autofocus;

  void _toggle(ChatFormat format) {
    controller.value = toggleChatFormat(controller.value, format);
    focusNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    Widget formatButton(Key key, String tooltip, IconData icon, ChatFormat f) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        iconSize: 20,
        visualDensity: VisualDensity.compact,
        icon: Icon(icon),
        onPressed: () => _toggle(f),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            formatButton(
              kClassBoldKey,
              '太字（Ctrl+B）',
              Icons.format_bold,
              ChatFormat.bold,
            ),
            formatButton(
              kClassItalicKey,
              '斜体（Ctrl+I）',
              Icons.format_italic,
              ChatFormat.italic,
            ),
            formatButton(
              kClassUnderlineKey,
              '下線（Ctrl+U）',
              Icons.format_underlined,
              ChatFormat.underline,
            ),
          ],
        ),
        CallbackShortcuts(
          bindings: {
            for (final format in ChatFormat.values) ...{
              SingleActivator(_formatKey(format), control: true): () =>
                  _toggle(format),
              SingleActivator(_formatKey(format), meta: true): () =>
                  _toggle(format),
            },
          },
          child: TextFormField(
            key: fieldKey,
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            minLines: minLines,
            maxLines: maxLines,
            maxLength: maxLength,
            decoration: InputDecoration(
              labelText: label,
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
            ),
            validator: validator,
          ),
        ),
      ],
    );
  }
}

/// 画像1枚分の小さな表示（右上に取り消しボタン付き）
class _Thumb extends StatelessWidget {
  const _Thumb({required this.child, required this.removeKey, this.onRemove});

  final Widget child;
  final Key removeKey;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(width: 72, height: 72, child: child),
        ),
        Positioned(
          top: -8,
          right: -8,
          child: IconButton.filledTonal(
            key: removeKey,
            tooltip: '画像を取り消す',
            iconSize: 14,
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close),
            onPressed: onRemove,
          ),
        ),
      ],
    );
  }
}

Widget _brokenImage() => const Center(child: Icon(Icons.broken_image_outlined));

/// 投稿を書く・編集するときの、添付画像の一覧（小さな画像と取り消しボタン）。
///
/// [existingIds] は編集中の投稿にすでに付いている画像（取り消すと投稿から外れる）、
/// [added] はこれから付ける画像。どちらも取り消しは呼び出し側が行う
class ClassComposeImages extends StatefulWidget {
  const ClassComposeImages({
    super.key,
    required this.existingIds,
    required this.loader,
    required this.added,
    required this.onRemoveExisting,
    required this.onRemoveAdded,
    this.enabled = true,
  });

  final List<int> existingIds;
  final ClassPostImageLoader loader;
  final List<ClassPostImage> added;
  final void Function(int imageId) onRemoveExisting;
  final void Function(int index) onRemoveAdded;
  final bool enabled;

  @override
  State<ClassComposeImages> createState() => _ClassComposeImagesState();
}

class _ClassComposeImagesState extends State<ClassComposeImages> {
  final Map<int, Future<ClassPostImage?>> _futures = {};

  Future<ClassPostImage?> _futureFor(int id) =>
      _futures.putIfAbsent(id, () => widget.loader(id));

  @override
  Widget build(BuildContext context) {
    if (widget.existingIds.isEmpty && widget.added.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final id in widget.existingIds)
              _Thumb(
                removeKey: classExistingImageRemoveKey(id),
                onRemove: widget.enabled
                    ? () => widget.onRemoveExisting(id)
                    : null,
                child: FutureBuilder<ClassPostImage?>(
                  key: classExistingImageKey(id),
                  future: _futureFor(id),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState != ConnectionState.done) {
                      return const Center(
                        child: SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      );
                    }
                    final image = snapshot.data;
                    if (image == null) return _brokenImage();
                    return Image.memory(
                      image.bytes,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => _brokenImage(),
                    );
                  },
                ),
              ),
            for (var i = 0; i < widget.added.length; i++)
              _Thumb(
                removeKey: classPendingImageRemoveKey(i),
                onRemove: widget.enabled
                    ? () => widget.onRemoveAdded(i)
                    : null,
                child: Image.memory(
                  widget.added[i].bytes,
                  key: classPendingImageKey(i),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _brokenImage(),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 投稿に添えた画像の表示。読み込みが終わるまでは読み込み中を出し、タップすると大きく表示する
class ClassPostImageGallery extends StatefulWidget {
  const ClassPostImageGallery({
    super.key,
    required this.imageIds,
    required this.loader,
  });

  final List<int> imageIds;
  final ClassPostImageLoader loader;

  @override
  State<ClassPostImageGallery> createState() => _ClassPostImageGalleryState();
}

class _ClassPostImageGalleryState extends State<ClassPostImageGallery> {
  final Map<int, Future<ClassPostImage?>> _futures = {};

  Future<ClassPostImage?> _futureFor(int id) =>
      _futures.putIfAbsent(id, () => widget.loader(id));

  void _showFull(ClassPostImage image) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => Dialog(
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image.memory(
                image.bytes,
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => _brokenImage(),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton.filledTonal(
                tooltip: '閉じる',
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(dialogContext).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.imageIds.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final id in widget.imageIds)
          FutureBuilder<ClassPostImage?>(
            future: _futureFor(id),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SizedBox(
                  width: 160,
                  height: 120,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                );
              }
              final image = snapshot.data;
              if (image == null) {
                return const SizedBox(
                  width: 160,
                  height: 80,
                  child: Center(child: Text('画像を表示できません')),
                );
              }
              return GestureDetector(
                key: classPostImageKey(id),
                onTap: () => _showFull(image),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: 240,
                      maxHeight: 240,
                    ),
                    child: Image.memory(
                      image.bytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const SizedBox(
                        width: 160,
                        height: 80,
                        child: Center(child: Text('画像を表示できません')),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }
}

/// 投稿・コメントのリアクション。付いている絵文字と人数を並べ、押すと自分のリアクションを付け外しする。
/// 右端の「＋」から、使える絵文字（[kClassReactionEmojis]）を選んで付ける。
///
/// [targetKey] は、投稿なら `post-3`、コメントなら `reply-5` のような、画面の中で一意な名前
class ClassReactionBar extends StatelessWidget {
  const ClassReactionBar({
    super.key,
    required this.targetKey,
    required this.reactions,
    required this.currentUserId,
    required this.onToggle,
  });

  final String targetKey;
  final ClassReactions reactions;

  /// 自分のユーザーID。自分が付けたリアクションを目立たせる
  final String currentUserId;
  final void Function(String emoji) onToggle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final entry in reactions.entries)
          Builder(
            builder: (context) {
              final mine = entry.value.contains(currentUserId);
              return Tooltip(
                message: '${entry.value.length}人',
                child: Material(
                  color: mine
                      ? scheme.primaryContainer
                      : scheme.surfaceContainerHighest,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: mine ? scheme.primary : scheme.outlineVariant,
                    ),
                  ),
                  child: InkWell(
                    key: classReactionKey(targetKey, entry.key),
                    customBorder: const StadiumBorder(),
                    onTap: () => onToggle(entry.key),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      child: Text(
                        '${entry.key} ${entry.value.length}',
                        style: theme.textTheme.labelLarge,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        PopupMenuButton<String>(
          key: classReactionAddKey(targetKey),
          tooltip: 'リアクションを追加',
          padding: EdgeInsets.zero,
          icon: Icon(
            Icons.add_reaction_outlined,
            size: 20,
            color: scheme.outline,
          ),
          onSelected: onToggle,
          itemBuilder: (_) => [
            for (final emoji in kClassReactionEmojis)
              PopupMenuItem<String>(
                key: classReactionPickKey(targetKey, emoji),
                value: emoji,
                child: Text(emoji, style: const TextStyle(fontSize: 20)),
              ),
          ],
        ),
      ],
    );
  }
}

/// 投稿のコメントの一覧。返信（コメントへのコメント）は、返信先の下に字下げして並べる。
///
/// 字下げは深さ [_maxIndentDepth] までで、それより深い返信は同じ位置に並べる。
/// 返信先のコメントが見つからないもの（消されたなど）は、投稿へのコメントとして出す
class ClassCommentThread extends StatelessWidget {
  const ClassCommentThread({
    super.key,
    required this.replies,
    required this.currentUserId,
    required this.onReply,
    required this.onToggleReaction,
    this.iconCache,
  });

  final List<ClassReply> replies;
  final String currentUserId;

  /// コメントの「返信」を押したとき（引数は返信先のコメント）
  final void Function(ClassReply parent) onReply;
  final void Function(ClassReply reply, String emoji) onToggleReaction;
  final UserIconCache? iconCache;

  static const int _maxIndentDepth = 3;

  @override
  Widget build(BuildContext context) {
    if (replies.isEmpty) return const SizedBox.shrink();

    final byId = {for (final r in replies) r.id: r};
    final children = <int, List<ClassReply>>{};
    final roots = <ClassReply>[];
    for (final reply in replies) {
      final parent = reply.parentReplyId;
      if (parent == null || !byId.containsKey(parent)) {
        roots.add(reply);
      } else {
        children.putIfAbsent(parent, () => []).add(reply);
      }
    }

    final tiles = <Widget>[];
    void add(ClassReply reply, int depth) {
      tiles.add(
        _CommentTile(
          key: ValueKey('class_reply_${reply.id}'),
          reply: reply,
          replyTo: reply.parentReplyId == null
              ? null
              : byId[reply.parentReplyId]?.author,
          indent: (depth > _maxIndentDepth ? _maxIndentDepth : depth) * 20.0,
          currentUserId: currentUserId,
          iconCache: iconCache,
          onReply: () => onReply(reply),
          onToggleReaction: (emoji) => onToggleReaction(reply, emoji),
        ),
      );
      for (final child in children[reply.id] ?? const <ClassReply>[]) {
        add(child, depth + 1);
      }
    }

    for (final root in roots) {
      add(root, 0);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: tiles,
    );
  }
}

class _CommentTile extends StatelessWidget {
  const _CommentTile({
    super.key,
    required this.reply,
    required this.replyTo,
    required this.indent,
    required this.currentUserId,
    required this.onReply,
    required this.onToggleReaction,
    this.iconCache,
  });

  final ClassReply reply;

  /// 返信先のコメントをした人の名前。投稿への直接のコメントなら null
  final String? replyTo;
  final double indent;
  final String currentUserId;
  final VoidCallback onReply;
  final void Function(String emoji) onToggleReaction;
  final UserIconCache? iconCache;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: 10, right: 12, left: indent),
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
                  Text(reply.author, style: theme.textTheme.labelMedium),
                  const SizedBox(width: 8),
                  Text(
                    formatClassRoomDateTime(reply.createdAt),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              if (replyTo != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    '$replyToさんへの返信',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const SizedBox(height: 4),
              Text.rich(
                chatMessageSpan(reply.body, style: theme.textTheme.bodyMedium),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: ClassReactionBar(
                      targetKey: 'reply-${reply.id}',
                      reactions: reply.reactions,
                      currentUserId: currentUserId,
                      onToggle: onToggleReaction,
                    ),
                  ),
                  TextButton(
                    key: classReplyButtonKey(reply.id),
                    onPressed: onReply,
                    child: const Text('返信'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 投稿のタグ（重要・締切）の小さな札。重要は赤系、締切はオレンジ系で、色だけに頼らず文字も出す
class ClassPostTagChips extends StatelessWidget {
  const ClassPostTagChips({super.key, required this.tags});

  final List<ClassPostTag> tags;

  static Color colorFor(ClassPostTag tag) => switch (tag) {
        ClassPostTag.important => const Color(0xFFC62828),
        ClassPostTag.deadline => const Color(0xFFE65100),
      };

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final tag in tags)
          Container(
            key: ValueKey('class_post_tag_${tag.dbValue}'),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: colorFor(tag).withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: colorFor(tag)),
            ),
            child: Text(
              tag.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colorFor(tag),
              ),
            ),
          ),
      ],
    );
  }
}

/// 掲示板の投稿1件。タイトル・本文（文字装飾つき）・添付画像・リアクション・コメントを出す。
///
/// 一度でも編集された投稿には、日時の横に「編集済み」と出す
class ClassPostCard extends StatelessWidget {
  const ClassPostCard({
    super.key,
    required this.post,
    required this.currentUserId,
    required this.imageLoader,
    required this.canEdit,
    required this.canDelete,
    required this.onEdit,
    required this.onDelete,
    required this.onComment,
    required this.onReplyTo,
    required this.onRead,
    required this.onTogglePostReaction,
    required this.onToggleReplyReaction,
    this.iconCache,
  });

  final ClassPost post;
  final String currentUserId;
  final ClassPostImageLoader imageLoader;
  final bool canEdit;
  final bool canDelete;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  /// 投稿へのコメントを書く
  final VoidCallback onComment;

  /// コメントに返信する（引数は返信先のコメント）
  final void Function(ClassReply parent) onReplyTo;
  final VoidCallback onRead;
  final void Function(String emoji) onTogglePostReaction;
  final void Function(ClassReply reply, String emoji) onToggleReplyReaction;

  /// 投稿者・コメントした人の名前の横に出すアイコンの入れ物
  final UserIconCache? iconCache;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    // タイトルが無い古い投稿（タイトル追加前のデータ）は、本文だけを出す
    final hasTitle = post.title.isNotEmpty;
    final hasBody = post.body.trim().isNotEmpty;

    return Card(
      key: classPostCardKey(post.id),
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
                        post.isEdited
                            ? '${formatClassRoomDateTime(post.createdAt)} ・ 編集済み'
                            : formatClassRoomDateTime(post.createdAt),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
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
            if (post.isRestricted) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    key: classPostRestrictedKey(post.id),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 14,
                          color: scheme.onSecondaryContainer,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '限定公開（${post.recipientIds.length}人）',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: scheme.onSecondaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
            if (post.tags.isNotEmpty) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ClassPostTagChips(tags: post.tags),
              ),
            ],
            if (hasTitle) ...[
              const SizedBox(height: 10),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text(
                  post.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
            if (hasBody) ...[
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: Text.rich(
                  chatMessageSpan(post.body, style: theme.textTheme.bodyMedium),
                ),
              ),
            ],
            if (post.imageIds.isNotEmpty) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: ClassPostImageGallery(
                  imageIds: post.imageIds,
                  loader: imageLoader,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: ClassReactionBar(
                targetKey: 'post-${post.id}',
                reactions: post.reactions,
                currentUserId: currentUserId,
                onToggle: onTogglePostReaction,
              ),
            ),
            ClassCommentThread(
              replies: post.replies,
              currentUserId: currentUserId,
              iconCache: iconCache,
              onReply: onReplyTo,
              onToggleReaction: onToggleReplyReaction,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: kPostCommentButtonKey,
                onPressed: onComment,
                icon: const Icon(Icons.mode_comment_outlined),
                label: const Text('コメント'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
