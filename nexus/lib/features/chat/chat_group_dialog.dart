import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/icon_image.dart';
import '../auth/image_picker_service.dart';
import '../auth/user.dart';
import '../auth/user_avatar.dart';
import '../auth/user_profile_dialog.dart';
import '../shell/mono_list_widgets.dart';
import 'chat.dart';
import 'chat_center.dart';
import 'chat_group_avatar.dart';
import 'chat_repository.dart';
import 'chat_online_avatar.dart';

/// テスト用のキー
const Key kChatGroupDialogKey = ValueKey('chat_group_dialog');
const Key kChatGroupNameEditKey = ValueKey('chat_group_name_edit');
const Key kChatGroupNameFieldKey = ValueKey('chat_group_name_field');
const Key kChatGroupNameSaveKey = ValueKey('chat_group_name_save');
const Key kChatGroupNameCancelKey = ValueKey('chat_group_name_cancel');
const Key kChatGroupIconChangeKey = ValueKey('chat_group_icon_change');
const Key kChatGroupIconRemoveKey = ValueKey('chat_group_icon_remove');
const Key kChatGroupInviteKey = ValueKey('chat_group_invite');
const Key kChatGroupInviteSubmitKey = ValueKey('chat_group_invite_submit');
const Key kChatGroupErrorKey = ValueKey('chat_group_error');
const Key kChatGroupRemoveConfirmKey = ValueKey('chat_group_remove_confirm');
const Key kChatGroupLeaveKey = ValueKey('chat_group_leave');
const Key kChatGroupLeaveConfirmKey = ValueKey('chat_group_leave_confirm');
Key chatGroupMemberKey(String userId) => ValueKey('chat_group_member_$userId');
Key chatGroupMemberRemoveKey(String userId) =>
    ValueKey('chat_group_member_remove_$userId');
Key chatGroupInviteCandidateKey(String userId) =>
    ValueKey('chat_group_invite_candidate_$userId');

/// グループの情報ポップアップを開く。
///
/// グループの参加者なら誰でも、グループ名・アイコンの変更とメンバーの招待、メンバー情報（名前・ふりがな・
/// ロール）の閲覧、グループからの退出ができる。メンバーを外せるのは、グループを作った人だけ。
///
/// グループから退出してポップアップを閉じたときは true を返す（呼び出し側は会話を閉じて一覧に戻る）。
/// それ以外（「閉じる」で閉じた）は false。
Future<bool> showChatGroupDialog(
  BuildContext context, {
  required ChatRepository repository,
  required ChatCenter chat,
  required AppUser user,
  required String roomId,
  required Future<List<AppUser>> Function() loadUsers,
  required ImagePickerService imagePicker,
  UserProfileLoader? loadProfile,
  UserIconCache? icons,
}) async {
  final left = await showDialog<bool>(
    context: context,
    builder: (_) => _GroupDialog(
      repository: repository,
      chat: chat,
      user: user,
      roomId: roomId,
      loadUsers: loadUsers,
      imagePicker: imagePicker,
      loadProfile: loadProfile,
      icons: icons,
    ),
  );
  return left == true;
}

class _GroupDialog extends StatefulWidget {
  const _GroupDialog({
    required this.repository,
    required this.chat,
    required this.user,
    required this.roomId,
    required this.loadUsers,
    required this.imagePicker,
    this.loadProfile,
    this.icons,
  });

  final ChatRepository repository;
  final ChatCenter chat;
  final AppUser user;
  final String roomId;
  final Future<List<AppUser>> Function() loadUsers;
  final ImagePickerService imagePicker;
  final UserProfileLoader? loadProfile;
  final UserIconCache? icons;

  @override
  State<_GroupDialog> createState() => _GroupDialogState();
}

class _GroupDialogState extends State<_GroupDialog> {
  final TextEditingController _name = TextEditingController();

  ChatRoomInfo? _info;
  Map<String, AppUser> _users = const {};
  bool _loading = true;
  bool _busy = false;
  bool _editingName = false;
  bool _reloading = false;
  bool _reloadAgain = false;

  /// 退出を実行中・完了した。退出後はグループ情報を読めなくなるので、読み直しでエラー表示にしない
  bool _leaving = false;

  /// 操作に失敗したときのメッセージ
  String? _error;

  /// グループの情報を読めない（外された・消えたなど）ときのメッセージ
  String? _fatal;

  @override
  void initState() {
    super.initState();
    widget.repository.changes.addListener(_reload);
    _loadUsers();
    _reload();
  }

  @override
  void dispose() {
    widget.repository.changes.removeListener(_reload);
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    try {
      final users = await widget.loadUsers();
      if (!mounted) return;
      setState(() => _users = {for (final u in users) u.id: u});
    } catch (_) {
      // 読めなくても、名前が「ユーザー」と出るだけ
    }
  }

  Future<void> _reload() async {
    if (_leaving) return;
    // 読み込み中に変更があったら、終わってからもう一度読む
    if (_reloading) {
      _reloadAgain = true;
      return;
    }
    _reloading = true;
    try {
      final info = await widget.repository.roomInfo(
        widget.roomId,
        userId: widget.user.id,
      );
      if (!mounted) return;
      final unknown = info.memberIds.any((id) => !_users.containsKey(id));
      setState(() {
        _info = info;
        _loading = false;
        _fatal = null;
      });
      if (unknown) unawaited(_loadUsers());
    } on ChatException catch (e) {
      if (mounted) {
        setState(() {
          _info = null;
          _loading = false;
          _fatal = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _fatal = 'グループの情報を読み込めませんでした';
        });
      }
    } finally {
      _reloading = false;
      if (_reloadAgain) {
        _reloadAgain = false;
        if (mounted) unawaited(_reload());
      }
    }
  }

  /// 操作を実行する。処理の間はボタンを押せなくし、失敗したらメッセージを出す
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      await _reload();
    } on ChatException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on IconImageException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = '操作できませんでした。もう一度お試しください');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _nameOf(String userId) => _users[userId]?.displayName ?? 'ユーザー';

  // ---- グループ名 ----

  void _startEditName() {
    final info = _info;
    if (info == null) return;
    setState(() {
      _name.text = info.name;
      _editingName = true;
      _error = null;
    });
  }

  void _cancelEditName() => setState(() {
        _editingName = false;
        _error = null;
      });

  Future<void> _saveName() => _run(() async {
        await widget.repository.renameGroup(
          roomId: widget.roomId,
          userId: widget.user.id,
          name: _name.text,
        );
        if (mounted) setState(() => _editingName = false);
      });

  // ---- アイコン ----

  Future<void> _changeIcon() => _run(() async {
        final picked = await widget.imagePicker.pickImage();
        if (picked == null) return;
        // 大きすぎる画像は、読み込む前に断る
        if (picked.size > kMaxIconSourceBytes) {
          throw IconImageException(
            '画像が大きすぎます（${kMaxIconSourceBytes ~/ (1024 * 1024)}MB以内にしてください）',
          );
        }
        final image = await prepareIconImage(await picked.readBytes());
        await widget.repository.setGroupIcon(
          roomId: widget.roomId,
          userId: widget.user.id,
          image: image,
        );
      });

  Future<void> _removeIcon() => _run(
        () => widget.repository.removeGroupIcon(
          roomId: widget.roomId,
          userId: widget.user.id,
        ),
      );

  // ---- メンバー ----

  Future<void> _invite() async {
    final info = _info;
    if (info == null || _busy) return;
    // 招待できる人は最新のユーザー一覧から選ぶ（作成直後のユーザーも出るように読み直す）
    await _loadUsers();
    if (!mounted) return;
    final candidates = _users.values
        .where((u) => !info.memberIds.contains(u.id))
        .toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
    final selected = await showDialog<List<String>>(
      context: context,
      builder: (_) => _InviteDialog(
        candidates: candidates,
        chat: widget.chat,
        icons: widget.icons,
        maxSelectable: kMaxChatGroupMembers - info.memberIds.length,
      ),
    );
    if (selected == null || selected.isEmpty || !mounted) return;
    await _run(
      () => widget.repository.addGroupMembers(
        roomId: widget.roomId,
        userId: widget.user.id,
        memberIds: selected,
      ),
    );
  }

  Future<void> _confirmRemove(String memberId) async {
    final name = _nameOf(memberId);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('メンバーを外す'),
        content: Text('「$name」をグループから外しますか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: kChatGroupRemoveConfirmKey,
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('外す'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(
      () => widget.repository.removeGroupMember(
        roomId: widget.roomId,
        userId: widget.user.id,
        memberId: memberId,
      ),
    );
  }

  // ---- 退出 ----

  /// 自分がグループから退出する。確認してから実行し、成功したらポップアップを true で閉じる
  Future<void> _confirmLeave(ChatRoomInfo info) async {
    if (_busy) return;
    final isCreator = info.createdBy == widget.user.id;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('グループから退出'),
        content: SingleChildScrollView(
          child: Text(
            '「${info.name}」から退出しますか？\n'
            '退出すると、このグループのメッセージは読めなくなり、会話一覧からも消えます。'
            '再び参加するには、メンバーに招待してもらう必要があります。'
            '${isCreator ? '\n\nあなたはグループの作成者です。退出すると、残ったメンバーの先頭の人に作成者の権限（メンバーを外す権限）が引き継がれます。' : ''}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('キャンセル'),
          ),
          FilledButton(
            key: kChatGroupLeaveConfirmKey,
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('退出する'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() {
      _busy = true;
      _leaving = true;
      _error = null;
    });
    try {
      await widget.repository.leaveGroup(
        roomId: widget.roomId,
        userId: widget.user.id,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ChatException catch (e) {
      if (!mounted) return;
      setState(() {
        _leaving = false;
        _busy = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _leaving = false;
        _busy = false;
        _error = '退出できませんでした。もう一度お試しください';
      });
    }
  }

  // ---- 表示 ----

  @override
  Widget build(BuildContext context) {
    return ResponsiveMonoDialog(
      key: kChatGroupDialogKey,
      title: const Text('グループ情報'),
      scrollable: true,
      desktopWidth: 420,
      body: _buildBody(context),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    final info = _info;
    if (info == null) {
      if (_loading) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text(_fatal ?? 'グループの情報を読み込めませんでした'),
      );
    }
    final theme = Theme.of(context);
    final isCreator = info.createdBy == widget.user.id;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(info, theme),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _error!,
              key: kChatGroupErrorKey,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        const Divider(height: 24),
        Row(
          children: [
            Expanded(
              child: Text(
                'メンバー（${info.memberIds.length}人）',
                style: theme.textTheme.titleSmall,
              ),
            ),
            TextButton.icon(
              key: kChatGroupInviteKey,
              onPressed: _busy ? null : _invite,
              icon: const Icon(Icons.person_add_alt_1_outlined),
              label: const Text('招待'),
            ),
          ],
        ),
        for (final id in info.memberIds) _buildMember(info, id, isCreator),
        const Divider(height: 24),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: kChatGroupLeaveKey,
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            onPressed: _busy ? null : () => _confirmLeave(info),
            icon: const Icon(Icons.logout),
            label: const Text('グループから退出'),
          ),
        ),
      ],
    );
  }

  /// アイコン・グループ名。名前は鉛筆ボタンで編集に切り替わる
  Widget _buildHeader(ChatRoomInfo info, ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            ChatGroupAvatar(
              repository: widget.repository,
              roomId: widget.roomId,
              userId: widget.user.id,
              iconUpdatedAt: info.iconUpdatedAt,
              radius: 32,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                info.name,
                style: theme.textTheme.titleLarge,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (!_editingName)
              IconButton(
                key: kChatGroupNameEditKey,
                tooltip: 'グループ名を変更',
                icon: const Icon(Icons.edit_outlined),
                onPressed: _busy ? null : _startEditName,
              ),
          ],
        ),
        if (_editingName) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: kChatGroupNameFieldKey,
                  controller: _name,
                  autofocus: true,
                  maxLength: kMaxChatGroupNameLength,
                  decoration: const InputDecoration(
                    labelText: 'グループ名',
                    border: OutlineInputBorder(),
                    isDense: true,
                    counterText: '',
                  ),
                  onSubmitted: (_) => _busy ? null : _saveName(),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: kChatGroupNameSaveKey,
                tooltip: '保存',
                icon: const Icon(Icons.check),
                onPressed: _busy ? null : _saveName,
              ),
              IconButton(
                key: kChatGroupNameCancelKey,
                tooltip: 'やめる',
                icon: const Icon(Icons.close),
                onPressed: _busy ? null : _cancelEditName,
              ),
            ],
          ),
        ],
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              key: kChatGroupIconChangeKey,
              onPressed: _busy ? null : _changeIcon,
              icon: const Icon(Icons.image_outlined),
              label: const Text('アイコンを変更'),
            ),
            if (info.iconUpdatedAt != null)
              TextButton.icon(
                key: kChatGroupIconRemoveKey,
                onPressed: _busy ? null : _removeIcon,
                icon: const Icon(Icons.hide_image_outlined),
                label: const Text('アイコンを削除'),
              ),
          ],
        ),
      ],
    );
  }

  /// メンバー1人分。押すと名前・ふりがな・ロールのポップアップ。
  /// グループを作った人には、作成者以外のメンバーに「外す」ボタンが付く
  Widget _buildMember(ChatRoomInfo info, String id, bool isCreator) {
    final user = _users[id];
    final name = _nameOf(id);
    final me = id == widget.user.id;
    final labels = [
      if (user != null) user.role.label,
      if (user?.number != null && user!.number!.isNotEmpty) user.number!,
      if (id == info.createdBy) '作成者',
    ];
    return ListTile(
      key: chatGroupMemberKey(id),
      contentPadding: EdgeInsets.zero,
      leading: ChatOnlineAvatar(
        chat: widget.chat,
        userId: id,
        child: UserAvatar(
          userId: id,
          name: name,
          cache: widget.icons,
          radius: 18,
        ),
      ),
      title: Text(me ? '$name（あなた）' : name),
      subtitle: labels.isEmpty ? null : Text(labels.join(' ・ ')),
      onTap: () => showUserProfileDialog(
        context,
        userId: id,
        fallbackName: name,
        fallbackRole: user?.role,
        loadProfile: widget.loadProfile,
        icons: widget.icons,
      ),
      trailing: isCreator && id != info.createdBy
          ? IconButton(
              key: chatGroupMemberRemoveKey(id),
              tooltip: 'グループから外す',
              icon: const Icon(Icons.person_remove_outlined),
              onPressed: _busy ? null : () => _confirmRemove(id),
            )
          : null,
    );
  }
}

/// グループに招待する人を選ぶダイアログ。名前・番号・ロールで絞り込める。
/// 「招待」を押すと、選んだ人のユーザーIDの一覧を返す
class _InviteDialog extends StatefulWidget {
  const _InviteDialog({
    required this.candidates,
    required this.chat,
    required this.maxSelectable,
    this.icons,
  });

  /// 招待できる人（まだグループにいない人）
  final List<AppUser> candidates;
  final ChatCenter chat;

  /// あと何人まで招待できるか（グループの人数の上限から）
  final int maxSelectable;
  final UserIconCache? icons;

  @override
  State<_InviteDialog> createState() => _InviteDialogState();
}

class _InviteDialogState extends State<_InviteDialog> {
  String _query = '';
  final Set<String> _selected = {};

  @override
  Widget build(BuildContext context) {
    final query = _query.trim().toLowerCase();
    final shown = [
      for (final u in widget.candidates)
        if (query.isEmpty ||
            u.displayName.toLowerCase().contains(query) ||
            (u.number ?? '').toLowerCase().contains(query) ||
            u.role.label.toLowerCase().contains(query))
          u,
    ];
    final full = _selected.length >= widget.maxSelectable;
    return ResponsiveMonoDialog(
      title: const Text('メンバーを招待'),
      desktopWidth: 420,
      desktopMaxHeight: 420,
      body: Column(
        children: [
          TextField(
            decoration: const InputDecoration(
              hintText: '名前・番号・ロールで検索',
              prefixIcon: Icon(Icons.search),
              border: OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '${_selected.length}人選択中',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: widget.candidates.isEmpty
                ? const Center(child: Text('招待できるユーザーがいません'))
                : shown.isEmpty
                    ? const Center(child: Text('該当するユーザーがいません'))
                    : ListView.builder(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final u = shown[i];
                          final checked = _selected.contains(u.id);
                          return CheckboxListTile(
                            key: chatGroupInviteCandidateKey(u.id),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 4),
                            controlAffinity: ListTileControlAffinity.leading,
                            secondary: ChatOnlineAvatar(
                              chat: widget.chat,
                              userId: u.id,
                              child: UserAvatar(
                                userId: u.id,
                                name: u.displayName,
                                cache: widget.icons,
                                radius: 18,
                              ),
                            ),
                            title: Text(
                              u.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              u.number == null || u.number!.isEmpty
                                  ? u.role.label
                                  : '${u.role.label} ・ ${u.number}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            value: checked,
                            // 上限に達したら、新しく選べない（外すことはできる）
                            onChanged: !checked && full
                                ? null
                                : (value) => setState(() {
                                      if (value == true) {
                                        _selected.add(u.id);
                                      } else {
                                        _selected.remove(u.id);
                                      }
                                    }),
                          );
                        },
                      ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('キャンセル'),
        ),
        FilledButton(
          key: kChatGroupInviteSubmitKey,
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected.toList()),
          child: const Text('招待'),
        ),
      ],
    );
  }
}
