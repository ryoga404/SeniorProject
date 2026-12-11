import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// 画面ごとのURL（`/timetable` など）とブラウザの履歴をつなぐ窓口。
///
/// - 画面を切り替えたら [go] で伝える（ブラウザの履歴が1件増える）
/// - ブラウザの戻る・進むは、[attach] した側に新しいパスとして届く
///
/// ブラウザ以外では履歴が無いので、実質何も起きない
class AppUrl with WidgetsBindingObserver {
  AppUrl._();

  static final AppUrl instance = AppUrl._();

  /// いまブラウザに出ているパス
  String get path => _path;
  String _path = '/';

  ValueChanged<String>? _listener;

  /// ホーム画面が出たときに呼ぶ。以降、戻る・進むが [listener] に届く
  void attach(ValueChanged<String> listener) {
    _listener = listener;
    // 履歴を1件ずつ積めるようにする（既定では「戻る」がすべて同じ扱いになる）
    SystemNavigator.selectMultiEntryHistory();
    _report(replace: true);
  }

  void detach(ValueChanged<String> listener) {
    if (_listener == listener) _listener = null;
  }

  /// 画面を切り替えたことをURLに反映する。[replace] なら履歴を増やさず置き換える
  void go(String path, {bool replace = false}) {
    if (path == _path) return;
    _path = path;
    _report(replace: replace);
  }

  void _report({required bool replace}) {
    SystemNavigator.routeInformationUpdated(
      uri: Uri.parse(_path),
      replace: replace,
    );
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    _path = _normalize(routeInformation.uri.path);
    _listener?.call(_path);
    // true を返して、MaterialApp が名前付きルートを積もうとするのを止める
    return true;
  }

  static String _normalize(String path) => path.isEmpty ? '/' : path;
}

/// [AppUrl] を使えるようにする外枠。
///
/// 戻る・進むを MaterialApp より先に受け取る必要があるので、MaterialApp の外側に置く
class AppUrlScope extends StatefulWidget {
  const AppUrlScope({super.key, required this.child});

  final Widget child;

  @override
  State<AppUrlScope> createState() => _AppUrlScopeState();
}

class _AppUrlScopeState extends State<AppUrlScope> {
  @override
  void initState() {
    super.initState();
    // アプリを開いたときのURL（直接開いた・再読み込みしたとき）を覚えておく
    final initial = Uri.parse(
      WidgetsBinding.instance.platformDispatcher.defaultRouteName,
    );
    AppUrl.instance._path = AppUrl._normalize(initial.path);
    WidgetsBinding.instance.addObserver(AppUrl.instance);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(AppUrl.instance);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
