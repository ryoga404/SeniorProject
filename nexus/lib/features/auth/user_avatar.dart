import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'auth_repository.dart';

/// ユーザーのアイコン画像を覚えておく入れ物。
///
/// クラスルームの投稿など、何人分ものアイコンを一覧に出すとき、人ごとにDBを読みに行かなくて済むよう、
/// 最近使った最大128人分の画像をメモリに持つ。アイコンを変えたり消したりすると通知されるので、
/// [UserAvatar] を置いた画面はそのまま新しい画像に変わる。
///
/// 画像の保存先は [AuthRepository]（端末のローカルDB）。この入れ物は表示を速くするだけで、
/// アプリを閉じるとメモリの分は消えるが、DBに残っているので次の起動で同じアイコンが出る。
class UserIconCache extends ChangeNotifier {
  UserIconCache(this._repository);

  /// メモリを使い続けないよう、最近使ったユーザー画像だけを保持する。
  static const int _maxCachedIcons = 128;

  final AuthRepository _repository;

  /// 読み込み済みの画像。値が null は「読み込んだが未設定」
  final LinkedHashMap<String, Uint8List?> _icons = LinkedHashMap();
  final Set<String> _loading = {};

  /// [userId] のアイコン。まだ読んでいなければ読み込みを始めて null を返し、読めたら通知する
  Uint8List? iconOf(String userId) {
    if (userId.isEmpty) return null;
    if (_icons.containsKey(userId)) {
      final cached = _icons.remove(userId);
      _icons[userId] = cached;
      return cached;
    }
    if (_loading.add(userId)) {
      _load(userId);
    }
    return null;
  }

  Future<void> _load(String userId) async {
    Uint8List? icon;
    try {
      icon = await _repository.userIcon(userId);
    } catch (_) {
      icon = null;
    }
    _loading.remove(userId);
    _icons.remove(userId);
    _icons[userId] = icon;
    _trimCache();
    notifyListeners();
  }

  void _trimCache() {
    while (_icons.length > _maxCachedIcons) {
      _icons.remove(_icons.keys.first);
    }
  }

  /// アイコンを設定する（DBに保存してから表示を更新する）
  Future<void> set(String userId, Uint8List image) async {
    await _repository.setUserIcon(userId, image);
    _icons.remove(userId);
    _icons[userId] = image;
    _trimCache();
    notifyListeners();
  }

  /// アイコンを消す（DBから消してから表示を更新する）
  Future<void> remove(String userId) async {
    await _repository.removeUserIcon(userId);
    _icons.remove(userId);
    _icons[userId] = null;
    _trimCache();
    notifyListeners();
  }
}

/// ユーザーの丸いアイコン。画像があればそれを、無ければ人型のマークを出す。
///
/// 投稿者名の横などに置く。[cache] を渡さない（ログインしていない）ときは、いつも人型のマーク。
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.userId,
    required this.name,
    this.cache,
    this.radius = 16,
  });

  /// アイコンを持つユーザーの固有識別子（users.user_id）
  final String userId;

  /// 表示名（読み上げ用）
  final String name;

  final UserIconCache? cache;

  /// 円の半径
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cache = this.cache;
    if (cache == null) return _fallback(context);
    return ListenableBuilder(
      listenable: cache,
      builder: (context, _) {
        final icon = cache.iconOf(userId);
        if (icon == null) return _fallback(context);
        final decodeWidth =
            (radius * 2 * MediaQuery.devicePixelRatioOf(context)).ceil();
        return Semantics(
          label: '$nameのアイコン',
          child: CircleAvatar(
            radius: radius,
            backgroundImage: ResizeImage(MemoryImage(icon), width: decodeWidth),
          ),
        );
      },
    );
  }

  Widget _fallback(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: '$nameのアイコン',
      child: CircleAvatar(
        radius: radius,
        backgroundColor: scheme.secondaryContainer,
        foregroundColor: scheme.onSecondaryContainer,
        child: Icon(Icons.person_outline, size: radius * 1.1),
      ),
    );
  }
}
