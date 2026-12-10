import 'package:flutter/material.dart';

import '../shell/app_shell.dart';
import '../shell/mono_list_widgets.dart';
import 'auth_repository.dart';
import 'icon_image.dart';
import 'image_picker_service.dart';
import 'sensitive_info_value.dart';
import 'user.dart';
import 'user_avatar.dart';

/// アイコンの変更・削除ボタン、ロール表示をテストで探すためのキー
const Key kProfileIconChangeKey = ValueKey('profile_icon_change');
const Key kProfileIconRemoveKey = ValueKey('profile_icon_remove');
const Key kProfileRoleKey = ValueKey('profile_role');

/// ユーザー画面。ログイン中の本人が、自分の情報とロールを確認し、アイコンを設定する。
///
/// - 上: アイコン・氏名・ロール。アイコンは画像を選んで変更・削除できる（端末のローカルDBに保存し、
///   再起動しても残る。クラスルームの投稿者名の横にも出る）
/// - アカウント: ロール、管理者名または学籍番号／教員番号、作れるユーザーの種類
/// - 基本情報: 氏名・ふりがな・性別・生年月日・住所（管理者は登録済みの情報を表示）
/// - 連絡先: 電話番号と、登録しているメールアドレス。住所・電話番号・ログイン用メールは初期状態で非表示
///
/// 見られるのは本人の情報だけ。
class UserProfileScreen extends StatefulWidget {
  const UserProfileScreen({
    super.key,
    required this.user,
    required this.repository,
    required this.icons,
    this.imagePicker = const FilePickerImagePicker(),
  });

  final AppUser user;
  final AuthRepository repository;
  final UserIconCache icons;
  final ImagePickerService imagePicker;

  @override
  State<UserProfileScreen> createState() => _UserProfileScreenState();
}

class _UserProfileScreenState extends State<UserProfileScreen> {
  late final Future<UserProfile> _profile = widget.repository.profile(
    widget.user.id,
  );

  /// アイコンの変更中（二重操作を防ぐ）
  bool _busy = false;

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _changeIcon() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final picked = await widget.imagePicker.pickImage();
      if (picked == null) return;
      // 大きい画像は、読み込む前にサイズで断る
      if (picked.size > kMaxIconSourceBytes) {
        _showMessage(
          '画像が大きすぎます（${kMaxIconSourceBytes ~/ (1024 * 1024)}MB以内にしてください）',
        );
        return;
      }
      final icon = await prepareIconImage(await picked.readBytes());
      await widget.icons.set(widget.user.id, icon);
      if (mounted) _showMessage('アイコンを変更しました');
    } on IconImageException catch (e) {
      if (mounted) _showMessage(e.message);
    } on AuthException catch (e) {
      if (mounted) _showMessage(e.message);
    } catch (_) {
      if (mounted) _showMessage('画像を選べませんでした');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _removeIcon() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.icons.remove(widget.user.id);
      if (mounted) _showMessage('アイコンを削除しました');
    } on AuthException catch (e) {
      if (mounted) _showMessage(e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    final body = FutureBuilder<UserProfile>(
      future: _profile,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        final profile = snapshot.data;
        if (profile == null) {
          final error = snapshot.error;
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                error is AuthException ? error.message : 'ユーザー情報を読み込めませんでした',
                textAlign: TextAlign.center,
              ),
            ),
          );
        }
        return _buildContent(context, profile);
      },
    );
    return Scaffold(
      appBar: shellEmbedded
          ? null
          : AppBar(
              title: const Text('ユーザー'),
              bottom: _busy
                  ? const PreferredSize(
                      preferredSize: Size.fromHeight(2),
                      child: LinearProgressIndicator(minHeight: 2),
                    )
                  : null,
            ),
      body: shellEmbedded && _busy
          ? Column(
              children: [
                const LinearProgressIndicator(minHeight: 2),
                Expanded(child: body),
              ],
            )
          : body,
    );
  }

  Widget _buildContent(BuildContext context, UserProfile profile) {
    final theme = Theme.of(context);
    final user = profile.user;
    final creatable = user.role.creatableRoles;
    final compact = isCompactViewport(context);

    return ListView(
      padding: EdgeInsets.fromLTRB(
        compact ? 16 : 24,
        compact ? 16 : 24,
        compact ? 16 : 24,
        MediaQuery.paddingOf(context).bottom + 24,
      ),
      children: [
        _buildHeader(context, profile),
        const SizedBox(height: 24),
        _Section(
          title: 'アカウント',
          rows: [
            _Row(
              label: 'ロール',
              value: user.role.label,
              valueKey: kProfileRoleKey,
            ),
            if (user.role.isAdmin) _Row(label: '管理者名', value: user.displayName),
            if (!user.role.isAdmin)
              _Row(
                label: user.role.isStudent ? '学籍番号' : '教員番号',
                value: user.number ?? '',
              ),
            _Row(
              label: '作成できるユーザー',
              value: creatable.isEmpty
                  ? 'なし'
                  : creatable.map((role) => role.label).join('、'),
            ),
          ],
        ),
        if (!user.role.isAdmin ||
            profile.gender.isNotEmpty ||
            profile.birthDate.isNotEmpty ||
            profile.address.isNotEmpty) ...[
          const SizedBox(height: 16),
          _Section(
            title: '基本情報',
            rows: [
              if (!user.role.isAdmin) ...[
                _Row(label: '氏名', value: profile.fullName),
                _Row(label: 'ふりがな', value: profile.fullNameKana),
              ],
              _Row(label: '性別', value: profile.gender),
              _Row(label: '生年月日', value: profile.birthDateLabel),
              _Row(label: '住所', value: profile.address, sensitive: true),
            ],
          ),
        ],
        const SizedBox(height: 16),
        _Section(
          title: '連絡先',
          rows: [
            _Row(label: '電話番号①', value: profile.phone1, sensitive: true),
            _Row(label: '電話番号②', value: profile.phone2, sensitive: true),
            for (final email in profile.emails)
              _Row(
                label: email.kind.label,
                value: email.address,
                sensitive: email.kind == EmailKind.login,
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'この情報は本人だけに表示されます。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// アイコン・氏名・ロールと、アイコンの変更・削除ボタン
  Widget _buildHeader(BuildContext context, UserProfile profile) {
    final theme = Theme.of(context);
    final user = profile.user;
    final name = user.role.isAdmin ? user.displayName : profile.fullName;
    return Column(
      children: [
        UserAvatar(
          userId: user.id,
          name: name,
          cache: widget.icons,
          radius: 56,
        ),
        const SizedBox(height: 12),
        Text(
          name,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 4),
        Chip(label: Text(user.role.label)),
        const SizedBox(height: 12),
        ListenableBuilder(
          listenable: widget.icons,
          builder: (context, _) {
            final hasIcon = widget.icons.iconOf(user.id) != null;
            return Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonalIcon(
                  key: kProfileIconChangeKey,
                  onPressed: _busy ? null : _changeIcon,
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('アイコンを変更'),
                ),
                if (hasIcon)
                  TextButton.icon(
                    key: kProfileIconRemoveKey,
                    onPressed: _busy ? null : _removeIcon,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('アイコンを削除'),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 見出しと、項目の一覧（空の項目は出さない）
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.rows});

  final String title;
  final List<_Row> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = rows.where((row) => row.value.isNotEmpty).toList();
    if (visible.isEmpty) return const SizedBox.shrink();

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 4),
            for (final row in visible) row,
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.value,
    this.valueKey,
    this.sensitive = false,
  });

  final String label;
  final String value;
  final Key? valueKey;
  final bool sensitive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final stackNarrow = MediaQuery.sizeOf(context).width < 460;
    final valueWidget = sensitive
        ? SensitiveInfoValue(value: value, label: label)
        : Text(value, key: valueKey);

    if (stackNarrow) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 2),
            valueWidget,
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: valueWidget),
        ],
      ),
    );
  }
}
