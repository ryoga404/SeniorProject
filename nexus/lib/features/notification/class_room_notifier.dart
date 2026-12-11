import 'package:flutter/foundation.dart';

import '../chat/chat.dart' show chatPreview;
import '../class_room/class_room.dart';
import '../class_room/class_room_repository.dart';
import '../school_class/class_repository.dart';
import 'app_notification.dart';
import 'notification_repository.dart';

/// クラスルームでの操作を、関係する人への通知にする。
///
/// 誰に送るか:
/// - 新しい投稿・投稿の編集 → クラスのメンバー全員（[ClassRoomRepository.members]）。
///   特定の学生だけに公開した投稿は、その学生（[ClassPost.recipientIds]）だけ
/// - 投稿へのコメント → その投稿をした人
/// - コメントへの返信 → そのコメントをした人
/// - 投稿・コメントへのリアクション → その投稿・コメントをした人
///
/// どの場合も、操作した本人には送らない（自分でしたことは知っているため）。
/// 投稿者が分からない古いデータ（投稿者IDが空）には送れないので、何も作らない。
///
/// 作るのは通知のデータ（[NotificationRepository] への保存）まで。端末のOSの通知として表示するのは、
/// 受信者がログインしているときに `NotificationCenter` が定期更新で行う。
/// 通知を作れなくても、操作そのものは成功させたいので、失敗はログに残すだけで例外にしない（0 を返す）。
class ClassRoomNotifier {
  ClassRoomNotifier({
    required this.classRoomRepository,
    required this.classRepository,
    required this.notifications,
  });

  final ClassRoomRepository classRoomRepository;
  final ClassRepository classRepository;
  final NotificationRepository notifications;

  /// 新しい投稿を、クラスのメンバー全員（投稿者を除く）に通知する。通知を作った人数を返す
  Future<int> notifyPostCreated(ClassPost post) async {
    final className = await _className(post.classId);
    return _toMembers(
      post,
      kind: NotificationKind.classPostCreated,
      title: '$classNameに新しい投稿',
      body: '${post.author}: ${post.title}',
    );
  }

  /// 投稿の編集を、クラスのメンバー全員（編集した人を除く）に通知する。
  /// 編集できるのは投稿者本人だけなので、編集した人は [ClassPost.authorId]
  Future<int> notifyPostEdited(ClassPost post) async {
    final className = await _className(post.classId);
    return _toMembers(
      post,
      kind: NotificationKind.classPostEdited,
      title: '$classNameの投稿が編集されました',
      body: '${post.author}さんが「${post.title}」を編集しました',
    );
  }

  /// コメントを通知する。投稿へのコメントなら投稿者に、コメントへの返信なら返信先のコメントをした人に送る。
  ///
  /// [post] は、コメントを付ける前の状態でもよい（返信先のコメントが見つからなければ読み直す）
  Future<int> notifyComment({
    required ClassPost post,
    required ClassReply reply,
  }) async {
    try {
      final parentId = reply.parentReplyId;
      final String recipient;
      final NotificationKind kind;
      final String title;
      if (parentId == null) {
        recipient = post.authorId;
        kind = NotificationKind.classPostComment;
        title = '${reply.author}さんがコメントしました';
      } else {
        final parent = await _findReply(post, parentId);
        recipient = parent?.authorId ?? '';
        kind = NotificationKind.classReplyReply;
        title = '${reply.author}さんがあなたのコメントに返信しました';
      }
      if (!_shouldSend(recipient, actorId: reply.authorId)) return 0;
      await notifications.addAll([
        NewNotification(
          userId: recipient,
          classId: post.classId,
          refId: '${post.id}',
          kind: kind,
          title: title,
          body: '「${post.title}」\n${chatPreview(reply.body)}',
          isImportant: post.tags.contains(ClassPostTag.important),
        ),
      ]);
      return 1;
    } catch (e, stack) {
      debugPrint('[クラスルーム通知] コメントの通知を作れませんでした: $e\n$stack');
      return 0;
    }
  }

  /// リアクションを、その投稿（[reply] が null のとき）・コメントをした人に通知する。
  /// リアクションを外したときは呼ばない
  Future<int> notifyReaction({
    required ClassPost post,
    required String emoji,
    required String actorId,
    required String actorName,
    ClassReply? reply,
  }) async {
    try {
      final recipient = reply?.authorId ?? post.authorId;
      if (!_shouldSend(recipient, actorId: actorId)) return 0;
      await notifications.addAll([
        NewNotification(
          userId: recipient,
          classId: post.classId,
          refId: '${post.id}',
          kind: NotificationKind.classReaction,
          title: '$actorNameさんが$emojiを付けました',
          body: reply == null
              ? 'あなたの投稿「${post.title}」'
              : 'あなたのコメント「${chatPreview(reply.body)}」',
          isImportant: post.tags.contains(ClassPostTag.important),
        ),
      ]);
      return 1;
    } catch (e, stack) {
      debugPrint('[クラスルーム通知] リアクションの通知を作れませんでした: $e\n$stack');
      return 0;
    }
  }

  /// 通知を送る相手か。投稿者が分からない（空）・操作した本人には送らない
  bool _shouldSend(String recipient, {required String actorId}) =>
      recipient.isNotEmpty && recipient != actorId;

  Future<int> _toMembers(
    ClassPost post, {
    required NotificationKind kind,
    required String title,
    required String body,
  }) async {
    try {
      final members = await classRoomRepository.members(post.classId);
      // 特定の学生だけに公開した投稿は、その学生だけに通知する（他のメンバーにタイトルを見せない）
      final recipients = <String>{
        for (final member in members)
          if (_shouldSend(member.userId, actorId: post.authorId) &&
              (!post.isRestricted || post.recipientIds.contains(member.userId)))
            member.userId,
      };
      if (recipients.isEmpty) return 0;
      await notifications.addAll([
        for (final userId in recipients)
          NewNotification(
            userId: userId,
            classId: post.classId,
            refId: '${post.id}',
            kind: kind,
            title: title,
            body: body,
            isImportant: post.tags.contains(ClassPostTag.important),
          ),
      ]);
      return recipients.length;
    } catch (e, stack) {
      debugPrint('[クラスルーム通知] 投稿の通知を作れませんでした: $e\n$stack');
      return 0;
    }
  }

  /// 返信先のコメントを探す。渡された投稿に無ければ、最新の投稿を読み直して探す
  Future<ClassReply?> _findReply(ClassPost post, int replyId) async {
    for (final reply in post.replies) {
      if (reply.id == replyId) return reply;
    }
    final fresh = await classRoomRepository.posts(post.classId);
    for (final p in fresh) {
      if (p.id != post.id) continue;
      for (final reply in p.replies) {
        if (reply.id == replyId) return reply;
      }
    }
    return null;
  }

  /// 通知に載せるクラス名。クラスが見つからなければIDをそのまま使う
  Future<String> _className(String classId) async {
    try {
      final schoolClass = await classRepository.findById(classId);
      return schoolClass?.name ?? classId;
    } catch (_) {
      return classId;
    }
  }
}
