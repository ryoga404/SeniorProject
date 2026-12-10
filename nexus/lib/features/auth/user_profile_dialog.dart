import 'package:flutter/material.dart';

import 'user.dart';
import 'user_avatar.dart';

/// ユーザーの [UserProfile] を読み込む窓口（通常は `AuthRepository.profile`）
typedef UserProfileLoader = Future<UserProfile> Function(String userId);

/// テスト用のキー
const Key kUserProfileDialogKey = ValueKey('user_profile_dialog');
const Key kUserProfileNameKey = ValueKey('user_profile_dialog_name');
const Key kUserProfileKanaKey = ValueKey('user_profile_dialog_kana');
const Key kUserProfileRoleKey = ValueKey('user_profile_dialog_role');
const Key kUserProfileChatButtonKey = ValueKey('user_profile_dialog_chat');

/// 相手の名前（ふりがなつき）・アイコン・ロールを出すポップアップを開く。
///
/// チャットの相手やクラスのメンバーを選んだときに使う。
/// [loadProfile] で個人情報を読み、読めなかったとき（または渡さないとき）は、
/// 分かっている [fallbackName] と [fallbackRole] だけを出す。
/// 住所・電話番号などは出さない（名前・ふりがな・アイコン・ロールだけ）。
/// [onOpenChat] を渡すと、チャットを開くボタンも出す。
Future<void> showUserProfileDialog(
  BuildContext context, {
  required String userId,
  required String fallbackName,
  UserRole? fallbackRole,
  UserProfileLoader? loadProfile,
  UserIconCache? icons,
  Future<void> Function()? onOpenChat,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _UserProfileDialog(
      userId: userId,
      fallbackName: fallbackName,
      fallbackRole: fallbackRole,
      loadProfile: loadProfile,
      icons: icons,
      onOpenChat: onOpenChat,
    ),
  );
}

/// 押すと [showUserProfileDialog] を開く、丸いアイコン
class UserAvatarButton extends StatelessWidget {
  const UserAvatarButton({
    super.key,
    required this.userId,
    required this.name,
    this.role,
    this.loadProfile,
    this.icons,
    this.radius = 16,
  });

  final String userId;
  final String name;

  /// 分かっていれば渡す（個人情報を読めなかったときの表示に使う）
  final UserRole? role;
  final UserProfileLoader? loadProfile;
  final UserIconCache? icons;
  final double radius;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '$nameのプロフィール',
      child: Material(
        color: Colors.transparent,
        child: InkResponse(
          onTap: () => showUserProfileDialog(
            context,
            userId: userId,
            fallbackName: name,
            fallbackRole: role,
            loadProfile: loadProfile,
            icons: icons,
          ),
          radius: radius + 10,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: UserAvatar(
                userId: userId,
                name: name,
                cache: icons,
                radius: radius,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _UserProfileDialog extends StatefulWidget {
  const _UserProfileDialog({
    required this.userId,
    required this.fallbackName,
    this.fallbackRole,
    this.loadProfile,
    this.icons,
    this.onOpenChat,
  });

  final String userId;
  final String fallbackName;
  final UserRole? fallbackRole;
  final UserProfileLoader? loadProfile;
  final UserIconCache? icons;
  final Future<void> Function()? onOpenChat;

  @override
  State<_UserProfileDialog> createState() => _UserProfileDialogState();
}

class _UserProfileDialogState extends State<_UserProfileDialog> {
  UserProfile? _profile;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loader = widget.loadProfile;
    if (loader == null) {
      _loading = false;
      return;
    }
    try {
      final profile = await loader(widget.userId);
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _loading = false;
      });
    } catch (_) {
      // 読めなくても、分かっている名前とロールは出せる
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final profile = _profile;
    final name = profile?.fullName ?? widget.fallbackName;
    final kana = profile?.fullNameKana ?? '';
    final role = profile?.user.role ?? widget.fallbackRole;
    final onOpenChat = widget.onOpenChat;

    return AlertDialog(
      key: kUserProfileDialogKey,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(
                userId: widget.userId,
                name: name,
                cache: widget.icons,
                radius: 40,
              ),
              const SizedBox(height: 16),
              if (kana.isNotEmpty)
                Text(
                  kana,
                  key: kUserProfileKanaKey,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
              Text(
                name,
                key: kUserProfileNameKey,
                style: theme.textTheme.titleLarge,
                textAlign: TextAlign.center,
              ),
              if (role != null) ...[
                const SizedBox(height: 8),
                Chip(
                  key: kUserProfileRoleKey,
                  label: Text(role.label),
                  visualDensity: VisualDensity.compact,
                ),
              ],
              if (onOpenChat != null) ...[
                const SizedBox(height: 12),
                FilledButton.tonalIcon(
                  key: kUserProfileChatButtonKey,
                  onPressed: () async {
                    Navigator.of(context).pop();
                    await onOpenChat();
                  },
                  icon: const Icon(Icons.chat_bubble_outline, size: 18),
                  label: const Text('チャットを開く'),
                ),
              ],
              if (_loading)
                const Padding(
                  padding: EdgeInsets.only(top: 12),
                  child: SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('閉じる'),
        ),
      ],
    );
  }
}
