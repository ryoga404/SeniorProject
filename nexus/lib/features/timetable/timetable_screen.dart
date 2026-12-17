import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../auth/mono_form_theme.dart';
import '../auth/user.dart';
import '../school_class/class_repository.dart';
import '../school_class/school_class.dart';
import '../shell/app_shell.dart';
import '../shell/app_sidebar.dart';
import '../shell/mono_list_widgets.dart';
import '../subject/subject_repository.dart';
import 'timetable_dialogs.dart';
import 'timetable_entry.dart';
import 'timetable_period_config.dart';
import 'timetable_repository.dart';
import 'timetable_viewer.dart';

/// 今日の列を囲む枠の太さ（目立つが、太すぎない程度）
const double _kTodayBorderWidth = 2;

const Color _kExamBackground = Color(0xFFDCEBFF);
const Color _kExamForeground = Color(0xFF174EA6);
const Color _kDarkExamBackground = Color(0xFF132D4F);
const Color _kDarkExamForeground = Color(0xFF93C5FD);
const Color _kDarkExamBorder = Color(0xFF60A5FA);

/// この幅以上ならサイドバーを常時表示し、未満ならドロワーにする
const double _kWideBreakpoint = 700;

/// マス（クラス × 日付 × 時限）のキー。テストでマスを探すのに使う。
Key timetableCellKey(String classId, DateTime date, int period) {
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return ValueKey('cell_${classId}_${date.year}$m${d}_$period');
}

/// 時間割の表示の単位。週間（1週間の一覧）・日別（1日だけ）・月間（1か月のカレンダー）
enum _TimetableViewMode { week, day, month }

/// 月間表示の日付のマス（クラス × 日付）のキー。テストでマスを探すのに使う。
Key timetableMonthCellKey(String classId, DateTime date) {
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return ValueKey('month_cell_${classId}_${date.year}$m$d');
}

/// 行事のマス（クラス × 日付）のキー。テストでマスを探すのに使う。
Key timetableEventCellKey(String classId, DateTime date) {
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return ValueKey('event_cell_${classId}_${date.year}$m$d');
}

/// 時間割画面。クラスごとにタブで切り替える。
///
/// 画面は左のサイドバー（ホーム・チャット・時間割・通知・その他機能・アカウント名）と、
/// 右の時間割で構成する。サイドバーの「ホーム」以外のボタンは、今は表示するだけで何も起きない。
///
/// タブになるのは、クラス機能で登録済みのクラスだけ。時間割の画面からクラスを
/// 追加・削除することはできない。表示中の週の年度（4月始まり）のクラスが並び、
/// 週を送って年度が変わると、その年度のクラスに切り替わる。
///
/// グリッドは左右スワイプ（または < > ボタン）で前後の週に移動でき、曜日の下に
/// その週の日付が出る。授業は日付ごとに登録でき、週ごとに内容が違ってよい。
/// 右上の「週間 / 日別 / 月間」で、1週間の一覧・1日だけの表示・1か月のカレンダーを切り替える。
/// 月間表示では、日付をタップするとその日の日別表示に移る。
///
/// 各タブは曜日 × 時限のグリッド。曜日の見出しと1限のあいだに「行事」の行があり、
/// 何限かは決まっていないその日の予定（遠足・健康診断など）を、クラス × 日付に1件載せられる。
/// - 閲覧: 授業・行事の入っているマスをタップすると、詳細をポップアップで表示する
/// - 編集: マスをタップすると、その授業・行事を登録・更新・削除できる
///
/// [canEdit] が false のときは編集モードへの切り替え自体を出さない（閲覧のみ）。
/// [viewer] が全員対象でないときは、初期状態で自分に関連するクラスのタブだけを表示し、
/// 「自分に関連のみ」を外すと全クラスを見られる。
class TimetableScreen extends StatefulWidget {
  const TimetableScreen({
    super.key,
    required this.repository,
    required this.classRepository,
    required this.subjectRepository,
    this.canEdit = true,
    this.viewer = const TimetableViewer.everyone(),
    this.initialClassId,
    this.initialDate,
    this.initialDayView = false,
    this.accountName = 'アカウント名',
    this.notificationCount = 0,
    this.onEntrySaved,
    this.onEventSaved,
    this.embedded = false,
    this.loadTeachers,
    this.personalEditing = false,
    this.periodSettings,
  });

  final TimetableRepository repository;

  /// 時間割を作れるクラス（クラス機能で登録済みのもの）の取得元
  final ClassRepository classRepository;

  /// 時間割に入れられる科目（科目機能で登録済みのもの）の取得元
  final SubjectRepository subjectRepository;

  /// 登録・編集・削除を許可するか（現段階では全員 true）
  final bool canEdit;

  /// 時間割を見る人（学生・教員）。ロール対応までは全クラス対象
  final TimetableViewer viewer;

  /// 最初に開くクラスのタブ（クラスルームから開くときに指定する）。
  /// 今週の年度に無いクラスや、絞り込みで非表示のクラスのときは先頭のタブを開く。
  final String? initialClassId;

  /// 最初に表示する日付。省略すると今日
  final DateTime? initialDate;

  /// 最初から日別表示にするか
  final bool initialDayView;

  /// サイドバー下部に表示するアカウント名
  final String accountName;

  /// サイドバーの「通知」に出す未読件数のバッジ。0 なら非表示
  final int notificationCount;

  /// 授業を保存（追加・更新）できたときに呼ぶ処理。対象クラスのユーザーへの通知の作成に使う。
  /// 削除では呼ばない。ここで例外が起きても保存は取り消されない
  final TimetableSavedCallback? onEntrySaved;

  /// 行事を保存（追加・更新）できたときに呼ぶ処理。対象クラスのユーザーへの通知の作成に使う。
  /// 削除では呼ばない。ここで例外が起きても保存は取り消されない
  final TimetableEventSavedCallback? onEventSaved;

  /// true のときは、外側の共通サイドバー（[AppShell]）の中で開かれている。
  /// この画面独自のサイドバー・ドロワーは出さず、時間割本体だけを表示する。
  final bool embedded;

  /// 教員（DBのユーザー）の取得元。科目の担当教員の名前を引くのに使う
  final Future<List<AppUser>> Function()? loadTeachers;

  /// true なら学生の編集。教員が設定していないマスに自分用の授業だけを登録でき、
  /// 行事は閲覧のみ
  final bool personalEditing;

  /// 管理者が設定した時限数と授業時間帯
  final TimetablePeriodSettings? periodSettings;

  @override
  State<TimetableScreen> createState() => _TimetableScreenState();
}

class _TimetableScreenState extends State<TimetableScreen>
    with TickerProviderStateMixin {
  static const double _sidebarWidth = 224;
  static const double _periodColumnWidth = 72;
  static const double _headerHeight = 52;
  static const double _minRowHeight = 64;

  /// 行事の行の高さ（授業の行より低い。題名が2行入る程度）
  static const double _eventRowHeight = 48;

  /// 登録済みの全クラス（全年度）
  List<SchoolClass> _allClasses = const [];
  Map<String, String> _courseNames = const {};
  Map<(String, DateTime, int), TimetableEntry> _entries = const {};

  /// 表示中の週の行事（クラス × 日付で、1件）
  Map<(String, DateTime), TimetableEvent> _events = const {};
  bool _loading = true;
  bool _refreshing = false;
  bool _editMode = false;
  bool _onlyMine = true;

  /// 表示の単位（週間・日別・月間）
  _TimetableViewMode _mode = _TimetableViewMode.week;
  bool get _dayView => _mode == _TimetableViewMode.day;
  bool get _monthView => _mode == _TimetableViewMode.month;

  /// 切り替えボタンを押したときに移る次の単位（週間 → 日別 → 月間 → 週間）
  _TimetableViewMode get _nextMode => switch (_mode) {
    _TimetableViewMode.week => _TimetableViewMode.day,
    _TimetableViewMode.day => _TimetableViewMode.month,
    _TimetableViewMode.month => _TimetableViewMode.week,
  };

  static String _modeLabel(_TimetableViewMode mode) => switch (mode) {
    _TimetableViewMode.week => '週間',
    _TimetableViewMode.day => '日別',
    _TimetableViewMode.month => '月間',
  };

  String get _prevTooltip => switch (_mode) {
    _TimetableViewMode.week => '前の週',
    _TimetableViewMode.day => '前の日',
    _TimetableViewMode.month => '前の月',
  };

  String get _nextTooltip => switch (_mode) {
    _TimetableViewMode.week => '次の週',
    _TimetableViewMode.day => '次の日',
    _TimetableViewMode.month => '次の月',
  };

  TabController? _tabController;
  List<String> _tabIds = const [];
  List<SchoolClass> _tabClasses = const [];
  String? _selectedClassId;

  /// 前後に移動できるページ数（週間表示では520週、日別では520日）
  static const int _pageRange = 520;

  /// 表示ページの中央。週間表示では週単位、日別表示では日単位で移動する
  final PageController _weekController = PageController(
    initialPage: _pageRange,
  );
  int _weekPage = _pageRange;
  DateTime _pageAnchorDate = DateTime.now();

  bool get _editing => widget.canEdit && _editMode;
  TimetablePeriodSettings get _periodSettings =>
      widget.periodSettings ?? TimetablePeriodSettings.shared;
  TimetablePeriodConfig get _periodConfig => _periodSettings.config;

  void _onPeriodSettingsChanged() {
    if (mounted) setState(() {});
  }

  /// 「自分に関連のみ」が効いているか
  /// 学生は常に効く（外せない）
  bool get _filtering =>
      !widget.viewer.isEveryone && (_onlyMine || widget.viewer.isStudent);

  /// 表示中の期間の年度。週間・日別は週の月曜日、月間は月の1日で決める
  int get _weekYear {
    final reference = _weekReference(_weekPage);
    if (_monthView) {
      return currentSchoolYear(DateTime(reference.year, reference.month, 1));
    }
    return currentSchoolYear(
      timetableDateOf(reference, TimetableDay.monday),
    );
  }

  /// 表示中の週の年度に登録されているクラス
  List<SchoolClass> get _yearClasses => [
    for (final c in _allClasses)
      if (c.year == _weekYear) c,
  ];

  List<SchoolClass> get _visibleClasses {
    final classes = _yearClasses;
    if (!_filtering) return classes;
    return [
      for (final c in classes)
        if (widget.viewer.isRelatedTo(
          c,
          _entries.values.where((e) => e.classId == c.id),
        ))
          c,
    ];
  }

  @override
  void initState() {
    super.initState();
    _periodSettings.addListener(_onPeriodSettingsChanged);
    _selectedClassId = widget.initialClassId;
    _mode = widget.initialDayView
        ? _TimetableViewMode.day
        : _TimetableViewMode.week;
    _pageAnchorDate = timetableDateOnly(widget.initialDate ?? DateTime.now());
    _load();
  }

  @override
  void didUpdateWidget(covariant TimetableScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldSettings =
        oldWidget.periodSettings ?? TimetablePeriodSettings.shared;
    if (!identical(oldSettings, _periodSettings)) {
      oldSettings.removeListener(_onPeriodSettingsChanged);
      _periodSettings.addListener(_onPeriodSettingsChanged);
    }
    if (!identical(oldWidget.viewer, widget.viewer)) {
      setState(_syncTabs);
    }
  }

  @override
  void dispose() {
    _periodSettings.removeListener(_onPeriodSettingsChanged);
    _tabController?.dispose();
    _weekController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final classes = await widget.classRepository.search(const ClassQuery());
    final courses = await widget.classRepository.courses();
    final all = await _loadEntriesForPage(_weekPage);
    final events = await _loadEventsForPage(_weekPage);
    if (!mounted) return;
    setState(() {
      _allClasses = classes;
      _courseNames = {for (final c in courses) c.id: c.name};
      _entries = {
        for (final e in all)
          (e.classId, timetableDateOnly(e.date), e.period): e,
      };
      _events = _eventMap(events);
      _loading = false;
      _syncTabs();
    });
  }

  Future<List<TimetableEntry>> _loadEntriesForPage(int page) {
    // 担当教員の関連クラス判定は全期間の授業を必要とするため、そこだけ従来どおり全件取得する。
    if (_filtering && widget.viewer.teacherName != null) {
      return widget.repository.findAll();
    }
    final (from, to) = _rangeForPage(page);
    return widget.repository.findAll(from: from, to: to);
  }

  /// [page] 週目の週（月〜日）の行事を読み込む
  Future<List<TimetableEvent>> _loadEventsForPage(int page) {
    final (from, to) = _rangeForPage(page);
    return widget.repository.findEvents(from: from, to: to);
  }

  static Map<(String, DateTime), TimetableEvent> _eventMap(
    List<TimetableEvent> events,
  ) => {for (final e in events) (e.classId, timetableDateOnly(e.date)): e};

  Future<void> _loadWeekEntries(int page) async {
    final entries = await _loadEntriesForPage(page);
    final events = await _loadEventsForPage(page);
    if (!mounted || page != _weekPage) return;
    setState(() {
      _entries = {
        for (final e in entries)
          (e.classId, timetableDateOnly(e.date), e.period): e,
      };
      _events = _eventMap(events);
      _syncTabs();
    });
  }

  Future<void> _refreshWeek() async {
    if (_refreshing) return;
    final page = _weekPage;
    setState(() => _refreshing = true);
    try {
      await _loadWeekEntries(page);
    } on Exception {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('時間割の再読み込みに失敗しました')));
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  /// 表示するクラスが変わったら、TabController を作り直す（setState の中で呼ぶ）
  void _syncTabs() {
    final classes = _visibleClasses;
    final ids = [for (final c in classes) c.id];
    // TabBar の見出しは、TabController を作ったときのクラスから作る（本数を必ず一致させる）
    _tabClasses = classes;
    if (listEquals(ids, _tabIds)) return;

    final old = _tabController;
    _tabIds = ids;

    if (ids.isEmpty) {
      _tabController = null;
      _selectedClassId = null;
    } else {
      // 選択中のクラスが残っていればそのタブを保つ。なければ先頭
      final index = math.max(0, ids.indexOf(_selectedClassId ?? ''));
      final controller = TabController(
        length: ids.length,
        vsync: this,
        initialIndex: index,
      )..addListener(_onTabChanged);
      _tabController = controller;
      _selectedClassId = ids[index];
    }

    // 古い controller は、TabBar が新しい方に差し替わった後で破棄する
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _onTabChanged() {
    final controller = _tabController;
    if (controller == null) return;
    final id = _tabIds[controller.index];
    if (id != _selectedClassId) setState(() => _selectedClassId = id);
  }

  Future<void> _onCellTap(String classId, DateTime date, int period) async {
    final entry = _entries[(classId, date, period)];

    // 学生は、教員が設定したマスは閲覧のみ
    final locked = widget.personalEditing && entry != null && !entry.isPersonal;
    if (_editing && !locked) {
      final changed = await showTimetableEditDialog(
        context,
        repository: widget.repository,
        subjectRepository: widget.subjectRepository,
        classId: classId,
        date: date,
        period: period,
        initial: entry,
        // 自分用の登録は、他の人に通知しない
        onSaved: widget.personalEditing ? null : widget.onEntrySaved,
        loadTeachers: widget.loadTeachers,
        personal: widget.personalEditing,
      );
      if (changed == true && mounted) await _load();
      return;
    }

    if (entry != null) {
      await showTimetableDetailDialog(context, entry);
    }
  }

  /// 行事のマスをタップしたとき。編集モードなら登録・更新・削除、閲覧モードなら詳細の表示
  Future<void> _onEventTap(String classId, DateTime date) async {
    final event = _events[(classId, date)];

    if (_editing && !widget.personalEditing) {
      final changed = await showTimetableEventEditDialog(
        context,
        repository: widget.repository,
        classId: classId,
        date: date,
        initial: event,
        onSaved: widget.onEventSaved,
      );
      if (changed == true && mounted) await _load();
      return;
    }

    if (event != null) {
      await showTimetableEventDetailDialog(context, event);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    final wide = MediaQuery.sizeOf(context).width >= _kWideBreakpoint;
    final shellEmbedded = MobileShellHost.isEmbedded(context);
    if (widget.embedded) {
      // 外側の単一シェル（AppBar / Drawer）内なら重複する AppBar を出さない
      return Scaffold(
        backgroundColor: p.bg,
        appBar: (wide || shellEmbedded)
            ? null
            : AppBar(title: const Text('時間割')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _buildMain(),
      );
    }
    final sidebar = AppSidebar(
      accountName: widget.accountName,
      children: [
        // 画面上部のバーが無いので、ホームへ戻る入口を兼ねる
        SidebarItem(
          label: 'ホーム',
          onTap: () => Navigator.of(context).maybePop(),
        ),
        const SidebarItem(label: 'チャット'),
        const SidebarItem(label: '時間割', selected: true),
        SidebarItem(label: '通知', badge: widget.notificationCount),
        const SizedBox(height: 24),
        const SidebarItem(label: 'その他機能'),
        const SidebarDots(),
      ],
    );

    return Scaffold(
      backgroundColor: p.bg,
      appBar: wide ? null : AppBar(title: const Text('時間割')),
      drawer: wide ? null : Drawer(child: sidebar),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (wide) SizedBox(width: _sidebarWidth, child: sidebar),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _buildMain(),
          ),
        ],
      ),
    );
  }

  /// サイドバーを除いた、時間割本体
  Widget _buildMain() {
    final controller = _tabController;
    final compact = isCompactViewport(context);
    return Padding(
      padding: compact
          ? const EdgeInsets.fromLTRB(12, 6, 12, 0)
          : const EdgeInsets.fromLTRB(24, 24, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (compact)
            _buildCompactToolbar()
          else ...[
            _buildWeekBar(),
            _buildControls(),
          ],
          if (compact && _editMode && widget.canEdit)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: MonoPalette.of(context).soft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  widget.personalEditing
                      ? '編集モード：空きのマスをタップして自分の授業を登録'
                      : '編集モード：マスをタップして授業・行事を登録・編集',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: MonoPalette.of(context).ink,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (controller != null) ...[
            SizedBox(height: compact ? 2 : 8),
            TabBar(
              controller: controller,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              labelPadding: compact
                  ? const EdgeInsets.symmetric(horizontal: 12)
                  : null,
              tabs: [for (final c in _tabClasses) _buildTab(c)],
            ),
          ],
          SizedBox(height: compact ? 6 : 12),
          Expanded(child: _buildWeekPager()),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: compact ? 6 : 12),
              child: Text(
                compact ? '※ 赤:休講・教室変更 / 青:科目試験（横スクロール・セルタップで詳細）' : '※ 休講は赤いマス・赤文字、教室変更は赤文字、科目試験は青いマス・青文字です。セルをタップすると詳細を表示します。',
                style: TextStyle(
                  fontSize: 11.5,
                  color: MonoPalette.of(context).grey,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// スマホ向けの1行コンパクトツールバー。
  /// 日付移動（< 日付 >）・週間／日別切替・編集切替・その他メニュー（再読み込み・自分に関連のみ）を1段に収める。
  Widget _buildCompactToolbar() {
    final p = MonoPalette.of(context);
    final reference = _weekReference(_weekPage);
    final monday = timetableDateOf(reference, TimetableDay.monday);
    final sunday = timetableDateOf(reference, TimetableDay.sunday);
    final day = TimetableDay.values[reference.weekday - 1];
    final label = _monthView
        ? '${reference.year}年${reference.month}月'
        : _dayView
        ? '${reference.month}/${reference.day}(${day.label})'
        : '${monday.month}/${monday.day}〜${sunday.month}/${sunday.day}';
    final showFilter = !widget.viewer.isEveryone && !widget.viewer.isStudent;

    Widget compactNavIcon({
      required String tooltip,
      required IconData icon,
      required VoidCallback onTap,
    }) => Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: SizedBox(
          width: 34,
          height: 40,
          child: Icon(icon, size: 20, color: p.ink),
        ),
      ),
    );

    return SizedBox(
      height: 40,
      child: Row(
        children: [
          compactNavIcon(
            tooltip: _prevTooltip,
            icon: Icons.chevron_left,
            onTap: () => _goToPage(_weekPage - 1),
          ),
          Expanded(
            child: Text(
              label,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: p.ink,
              ),
            ),
          ),
          compactNavIcon(
            tooltip: _nextTooltip,
            icon: Icons.chevron_right,
            onTap: () => _goToPage(_weekPage + 1),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: '${_modeLabel(_nextMode)}表示に切替',
            child: Material(
              color: p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: p.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _setMode(_nextMode),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Text(
                    _modeLabel(_mode),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: p.ink,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (widget.canEdit) ...[
            const SizedBox(width: 4),
            Material(
              color: _editMode ? p.ink : p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: BorderSide(color: _editMode ? p.ink : p.line),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() => _editMode = !_editMode),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Text(
                    _editMode ? '完了' : '編集',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _editMode ? p.onInk : p.ink,
                    ),
                  ),
                ),
              ),
            ),
          ],
          PopupMenuButton<String>(
            tooltip: '表示メニュー',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 168),
            onSelected: (value) {
              if (value == 'refresh') {
                _refreshWeek();
              } else if (value == 'filter') {
                setState(() {
                  _onlyMine = !_onlyMine;
                  _syncTabs();
                });
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem<String>(
                value: 'refresh',
                child: Row(
                  children: [
                    Icon(Icons.refresh, size: 18, color: p.ink),
                    const SizedBox(width: 10),
                    const Text('再読み込み'),
                  ],
                ),
              ),
              if (showFilter)
                PopupMenuItem<String>(
                  value: 'filter',
                  child: Row(
                    children: [
                      Icon(
                        _onlyMine
                            ? Icons.check_box
                            : Icons.check_box_outline_blank,
                        size: 18,
                        color: p.ink,
                      ),
                      const SizedBox(width: 10),
                      const Text('自分に関連のみ'),
                    ],
                  ),
                ),
            ],
            child: SizedBox(
              width: 34,
              height: 40,
              child: Center(
                child: _refreshing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Icon(Icons.more_vert, size: 20, color: p.ink),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Tab _buildTab(SchoolClass c) {
    final courseName = _courseNames[c.courseId] ?? c.courseId;
    return Tab(text: '$courseName ${c.name}');
  }

  Widget _buildEmpty() {
    final String message;
    if (_yearClasses.isEmpty) {
      message =
          '$_weekYear年度のクラスがありません\n'
          'ホームの「クラス」で作成すると、時間割を登録できます';
    } else if (_filtering) {
      message = widget.viewer.isStudent
          ? '所属しているクラスの時間割がありません'
          : '自分に関連する時間割がありません\n「自分に関連のみ」を外すと全クラスを表示します';
    } else {
      message = '表示できる時間割がありません';
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(message, textAlign: TextAlign.center),
      ),
    );
  }

  /// 閲覧／編集の切り替えと「自分に関連のみ」。どちらも不要なら何も出さない
  Widget _buildControls() {
    final theme = Theme.of(context);
    // 学生は所属クラスだけ見られるので、絞り込みの切り替えは出さない
    final showFilter = !widget.viewer.isEveryone && !widget.viewer.isStudent;
    if (!widget.canEdit && !showFilter) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (widget.canEdit)
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  label: Text('閲覧'),
                  icon: Icon(Icons.visibility_outlined),
                ),
                ButtonSegment<bool>(
                  value: true,
                  label: Text('編集'),
                  icon: Icon(Icons.edit_outlined),
                ),
              ],
              selected: {_editMode},
              onSelectionChanged: (selection) =>
                  setState(() => _editMode = selection.first),
            ),
          if (_editMode && widget.canEdit)
            Text(
              widget.personalEditing
                  ? '教員が設定していないマスに、自分だけに見える授業を登録できます'
                  : 'マスをタップして授業を登録・編集できます',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          if (showFilter)
            FilterChip(
              label: const Text('自分に関連のみ'),
              selected: _onlyMine,
              onSelected: (value) => setState(() {
                _onlyMine = value;
                _syncTabs();
              }),
            ),
        ],
      ),
    );
  }

  /// [page] に対応する日付。週間表示では週単位、日別表示では日単位で進める
  DateTime _weekReference(int page) {
    final pageOffset = page - _pageRange;
    if (_monthView) {
      // 月間表示は月単位。中央のページは今開いている日付、前後のページは月の1日
      return pageOffset == 0
          ? _pageAnchorDate
          : DateTime(
              _pageAnchorDate.year,
              _pageAnchorDate.month + pageOffset,
              1,
            );
    }
    final dayOffset = pageOffset * (_dayView ? 1 : 7);
    return DateTime(
      _pageAnchorDate.year,
      _pageAnchorDate.month,
      _pageAnchorDate.day + dayOffset,
    );
  }

  void _goToPage(int page) {
    if (page < 0 || page > _pageRange * 2) return;
    _weekController.animateToPage(
      page,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeInOut,
    );
  }

  /// [page] の表示で読み込む期間。週間・日別は週（月〜日）、
  /// 月間は、月の最初の週の月曜日から最後の週の日曜日まで（カレンダーに出る全日）
  (DateTime, DateTime) _rangeForPage(int page) {
    final reference = _weekReference(page);
    if (_monthView) {
      final first = DateTime(reference.year, reference.month, 1);
      final last = DateTime(reference.year, reference.month + 1, 0);
      return (
        timetableDateOf(first, TimetableDay.monday),
        timetableDateOf(last, TimetableDay.sunday),
      );
    }
    return (
      timetableDateOf(reference, TimetableDay.monday),
      timetableDateOf(reference, TimetableDay.sunday),
    );
  }

  /// 表示の単位を切り替える。[date] を渡すと、その日付を開く（省略すると今見ている日付のまま）
  void _setMode(_TimetableViewMode mode, {DateTime? date}) {
    if (_mode == mode && date == null) return;
    final reference = date == null
        ? _weekReference(_weekPage)
        : timetableDateOnly(date);
    setState(() {
      _pageAnchorDate = reference;
      _weekPage = _pageRange;
      _mode = mode;
    });
    if (_weekController.hasClients) {
      _weekController.jumpToPage(_pageRange);
    }
    // 月間は読み込む期間が違うので、読み直す
    _loadWeekEntries(_pageRange);
  }

  /// 日付と週間／日別の切り替え
  Widget _buildWeekBar() {
    final theme = Theme.of(context);
    final reference = _weekReference(_weekPage);
    final monday = timetableDateOf(reference, TimetableDay.monday);
    final sunday = timetableDateOf(reference, TimetableDay.sunday);
    final day = TimetableDay.values[reference.weekday - 1];
    final label = _monthView
        ? '${reference.year}年${reference.month}月'
        : _dayView
        ? '${reference.month}/${reference.day}（${day.label}）'
        : '${monday.month}/${monday.day}（月）〜'
              '${sunday.month}/${sunday.day}（日）';

    final compact = isCompactViewport(context);
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      runSpacing: 8,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SquareButton(
              tooltip: _prevTooltip,
              icon: Icons.chevron_left,
              onTap: () => _goToPage(_weekPage - 1),
            ),
            SizedBox(width: compact ? 8 : 12),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: compact
                    ? theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      )
                    : theme.textTheme.titleMedium,
              ),
            ),
            SizedBox(width: compact ? 8 : 12),
            _SquareButton(
              tooltip: _nextTooltip,
              icon: Icons.chevron_right,
              onTap: () => _goToPage(_weekPage + 1),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _SquareButton(
              tooltip: '時間割を再読み込み',
              icon: Icons.refresh,
              onTap: _refreshWeek,
              loading: _refreshing,
            ),
            SizedBox(width: compact ? 8 : 12),
            _ViewToggle(
              mode: _mode,
              compact: compact,
              onChanged: _setMode,
            ),
          ],
        ),
      ],
    );
  }

  /// 左右スワイプで週間表示は週単位、日別表示は日単位に移動するグリッド。
  /// 週が変わって年度が変わると、その年度のクラスのタブに切り替わる。
  Widget _buildWeekPager() {
    // 狭い画面の週間表示では曜日列を横スクロールするため、PageView 横スワイプとの競合を防ぐ
    final disablePageSwipe =
        _mode == _TimetableViewMode.week && isCompactViewport(context);
    return PageView.builder(
      controller: _weekController,
      physics: disablePageSwipe ? const NeverScrollableScrollPhysics() : null,
      itemCount: _pageRange * 2 + 1,
      onPageChanged: (page) {
        setState(() {
          _weekPage = page;
          _entries = const {};
          _events = const {};
          _syncTabs();
        });
        _loadWeekEntries(page);
      },
      itemBuilder: (context, page) {
        final classId = _selectedClassId;
        if (classId == null) return _buildEmpty();
        if (_monthView) return _buildMonthGrid(classId, _weekReference(page));
        return _buildGrid(classId, _weekReference(page));
      },
    );
  }

  static bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year &&
        date.month == now.month &&
        date.day == now.day;
  }

  /// 格子の1マス分の枠。右と下に線を引く。
  ///
  /// [highlight] のとき（今日の列）は、塗りつぶさず、左右に太め（2px）の枠線を重ねる。
  /// 授業のマスがテーマカラーで塗られるので、同じ色で塗ると見分けがつかないため。
  /// 列全体が1本の枠に見えるよう、一番上のマス（曜日の見出し）には [first]、
  /// 一番下のマス（最後の時限）には [last] を渡して、上辺・下辺も引く
  Widget _frame({
    required Widget child,
    bool highlight = false,
    bool first = false,
    bool last = false,
  }) {
    final p = MonoPalette.of(context);
    final side = BorderSide(color: p.line, width: 1);
    final base = DecoratedBox(
      decoration: BoxDecoration(border: Border(right: side, bottom: side)),
      child: child,
    );
    if (!highlight) return base;
    final mark = BorderSide(
      color: p.isDark ? Theme.of(context).colorScheme.primary : p.ink,
      width: _kTodayBorderWidth,
    );
    return DecoratedBox(
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          left: mark,
          right: mark,
          top: first ? mark : BorderSide.none,
          bottom: last ? mark : BorderSide.none,
        ),
      ),
      child: base,
    );
  }

  /// 曜日の見出し。曜日の下にその日の日付を出し、今日の列は枠で囲む
  Widget _buildDayHeader(TimetableDay day, DateTime date) {
    final theme = Theme.of(context);
    return _frame(
      highlight: _isToday(date),
      first: true,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            day.label,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          Text('${date.month}/${date.day}', style: theme.textTheme.labelSmall),
        ],
      ),
    );
  }

  Widget _periodHeader(int period, ThemeData theme) {
    final slot = _periodConfig.periods[period - 1];
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          '$period限',
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.bold,
          ),
        ),
        Text(
          slot.timeRangeLabel,
          style: theme.textTheme.labelSmall?.copyWith(fontSize: 9),
        ),
      ],
    );
  }

  /// 月間表示。クラスの1か月分をカレンダー（月〜日 × 週）で見せる。
  /// 各日には、行事と、その日の授業（時限と科目名）を出す。日付をタップすると、その日の日別表示に移る
  Widget _buildMonthGrid(String classId, DateTime reference) {
    final theme = Theme.of(context);
    final first = DateTime(reference.year, reference.month, 1);
    final last = DateTime(reference.year, reference.month + 1, 0);
    final start = timetableDateOf(first, TimetableDay.monday);
    final end = timetableDateOf(last, TimetableDay.sunday);
    final weeks = <List<DateTime>>[];
    for (
      var cursor = start;
      !cursor.isAfter(end);
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 7)
    ) {
      weeks.add([
        for (var i = 0; i < 7; i++)
          DateTime(cursor.year, cursor.month, cursor.day + i),
      ]);
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = isCompactViewport(context);
        const headerHeight = 36.0;
        final fitted = (constraints.maxHeight - headerHeight) / weeks.length;
        final rowHeight = math.max(compact ? 84.0 : 104.0, fitted);
        return SingleChildScrollView(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: MonoPalette.of(context).line, width: 1),
                left: BorderSide(color: MonoPalette.of(context).line, width: 1),
              ),
            ),
            position: DecorationPosition.foreground,
            child: Column(
              children: [
                SizedBox(
                  height: headerHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final day in TimetableDay.values)
                        Expanded(
                          child: _frame(
                            child: Center(
                              child: Text(
                                day.label,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (final week in weeks)
                  SizedBox(
                    height: rowHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final date in week)
                          Expanded(
                            child: _frame(
                              highlight: _isToday(date),
                              first: true,
                              last: true,
                              child: _TimetableMonthCell(
                                key: timetableMonthCellKey(classId, date),
                                date: date,
                                inMonth: date.month == reference.month,
                                compact: compact,
                                event: _events[(classId, date)],
                                entries: [
                                  for (
                                    var p = 1;
                                    p <= _periodConfig.periodCount;
                                    p++
                                  )
                                    if (_entries[(classId, date, p)] != null)
                                      _entries[(classId, date, p)]!,
                                ],
                                onTap: () => _setMode(
                                  _TimetableViewMode.day,
                                  date: date,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildGrid(String classId, DateTime weekReference) {
    final theme = Theme.of(context);
    final days = _dayView
        ? [TimetableDay.values[weekReference.weekday - 1]]
        : TimetableDay.values;
    final dates = [for (final day in days) timetableDateOf(weekReference, day)];

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = isCompactViewport(context);
        final periodColWidth = compact ? 78.0 : _periodColumnWidth;
        const minDayColWidth = 92.0;
        final needsHorizontalScroll = !_dayView && compact;

        // 画面に余裕があれば縦に引き伸ばし、足りなければスクロールさせる
        final fitted =
            (constraints.maxHeight - _headerHeight - _eventRowHeight) /
            _periodConfig.periodCount;
        final rowHeight = math.max(_minRowHeight, fitted);

        if (needsHorizontalScroll) {
          final daysTotalWidth = days.length * minDayColWidth;
          final periodColumn = SizedBox(
            width: periodColWidth,
            child: Column(
              children: [
                SizedBox(
                  height: _headerHeight,
                  child: _frame(child: const SizedBox.expand()),
                ),
                SizedBox(
                  height: _eventRowHeight,
                  child: _frame(
                    child: Center(
                      child: Text(
                        '行事',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                ),
                for (
                  var period = 1;
                  period <= _periodConfig.periodCount;
                  period++
                )
                  SizedBox(
                    height: rowHeight,
                    child: _frame(
                      child: Center(child: _periodHeader(period, theme)),
                    ),
                  ),
              ],
            ),
          );

          final daysGrid = SizedBox(
            width: daysTotalWidth,
            child: Column(
              children: [
                SizedBox(
                  height: _headerHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < days.length; i++)
                        SizedBox(
                          width: minDayColWidth,
                          child: _buildDayHeader(days[i], dates[i]),
                        ),
                    ],
                  ),
                ),
                SizedBox(
                  height: _eventRowHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final date in dates)
                        SizedBox(
                          width: minDayColWidth,
                          child: _frame(
                            highlight: _isToday(date),
                            child: _TimetableEventCell(
                              key: timetableEventCellKey(classId, date),
                              event: _events[(classId, date)],
                              editing: _editing && !widget.personalEditing,
                              onTap: () => _onEventTap(classId, date),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (
                  var period = 1;
                  period <= _periodConfig.periodCount;
                  period++
                )
                  SizedBox(
                    height: rowHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final date in dates)
                          SizedBox(
                            width: minDayColWidth,
                            child: _frame(
                              highlight: _isToday(date),
                              last: period == _periodConfig.periodCount,
                              child: _TimetableCell(
                                key: timetableCellKey(classId, date, period),
                                entry: _entries[(classId, date, period)],
                                editing: _editing,
                                onTap: () => _onCellTap(classId, date, period),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          );

          return SingleChildScrollView(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: MonoPalette.of(context).line, width: 1),
                  left: BorderSide(color: MonoPalette.of(context).line, width: 1),
                ),
              ),
              position: DecorationPosition.foreground,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  periodColumn,
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: daysGrid,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return SingleChildScrollView(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(color: MonoPalette.of(context).line, width: 1),
                left: BorderSide(color: MonoPalette.of(context).line, width: 1),
              ),
            ),
            position: DecorationPosition.foreground,
            child: Column(
              children: [
                SizedBox(
                  height: _headerHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: periodColWidth,
                        child: _frame(child: const SizedBox.expand()),
                      ),
                      for (var i = 0; i < days.length; i++)
                        Expanded(child: _buildDayHeader(days[i], dates[i])),
                    ],
                  ),
                ),
                // 曜日の見出しと1限のあいだ：何限かは決まっていないその日の行事
                SizedBox(
                  height: _eventRowHeight,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SizedBox(
                        width: periodColWidth,
                        child: _frame(
                          child: Center(
                            child: Text(
                              '行事',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                      for (final date in dates)
                        Expanded(
                          child: _frame(
                            highlight: _isToday(date),
                            child: _TimetableEventCell(
                              key: timetableEventCellKey(classId, date),
                              event: _events[(classId, date)],
                              editing: _editing && !widget.personalEditing,
                              onTap: () => _onEventTap(classId, date),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                for (
                  var period = 1;
                  period <= _periodConfig.periodCount;
                  period++
                )
                  SizedBox(
                    height: rowHeight,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(
                          width: periodColWidth,
                          child: _frame(
                            child: Center(child: _periodHeader(period, theme)),
                          ),
                        ),
                        for (final date in dates)
                          Expanded(
                            child: _frame(
                              highlight: _isToday(date),
                              last: period == _periodConfig.periodCount,
                              child: _TimetableCell(
                                key: timetableCellKey(classId, date, period),
                                entry: _entries[(classId, date, period)],
                                editing: _editing,
                                onTap: () => _onCellTap(classId, date, period),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 週送りに使う、角丸の枠付きボタン（< >）
class _SquareButton extends StatelessWidget {
  const _SquareButton({
    required this.tooltip,
    required this.icon,
    required this.onTap,
    this.loading = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback onTap;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final p = MonoPalette.of(context);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: p.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: p.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: loading ? null : onTap,
          child: SizedBox(
            width: 44,
            height: 44,
            child: loading
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(icon, size: 22, color: p.ink),
          ),
        ),
      ),
    );
  }
}

/// 「週間 / 日別 / 月間」の切り替え。選ばれている方を設定中のテーマカラーにする
class _ViewToggle extends StatelessWidget {
  const _ViewToggle({
    required this.mode,
    required this.onChanged,
    this.compact = false,
  });

  final _TimetableViewMode mode;
  final ValueChanged<_TimetableViewMode> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _segment(
          context,
          '週間',
          selected: mode == _TimetableViewMode.week,
          onTap: () => onChanged(_TimetableViewMode.week),
        ),
        _segment(
          context,
          '日別',
          selected: mode == _TimetableViewMode.day,
          onTap: () => onChanged(_TimetableViewMode.day),
        ),
        _segment(
          context,
          '月間',
          selected: mode == _TimetableViewMode.month,
          onTap: () => onChanged(_TimetableViewMode.month),
        ),
      ],
    );
  }

  Widget _segment(
    BuildContext context,
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    final p = MonoPalette.of(context);
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.secondaryContainer : p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: p.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: compact ? 72 : 88,
          height: 44,
          child: Center(
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: selected ? colors.onSecondaryContainer : p.ink,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimetableCell extends StatelessWidget {
  const _TimetableCell({
    super.key,
    required this.entry,
    required this.editing,
    required this.onTap,
  });

  final TimetableEntry? entry;
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entry = this.entry;
    final filled = entry != null;
    final notice = entry == null
        ? null
        : TimetableNotice.fromStored(entry.notice);
    final isCancelled = notice?.isCancelled ?? false;
    final isClassroomChanged = notice?.isClassroomChanged ?? false;
    final isExam = entry?.isExam ?? false;
    final dark = theme.brightness == Brightness.dark;
    final examBg = dark ? _kDarkExamBackground : _kExamBackground;
    final examFg = dark ? _kDarkExamForeground : _kExamForeground;
    final examBorder = dark ? _kDarkExamBorder : _kExamForeground;
    final background = isCancelled
        ? scheme.errorContainer
        : isExam
        ? examBg
        : scheme.primaryContainer;
    final foreground = isCancelled || isClassroomChanged
        ? scheme.error
        : isExam
        ? examFg
        : scheme.onPrimaryContainer;

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        // 空きマスは透明にする（今日の列の枠はマスの外側に引くので、塗りは使わない）
        color: filled ? background : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(4),
          side: isCancelled
              ? BorderSide(color: scheme.error)
              : isExam
              ? BorderSide(color: examBorder)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // 閲覧時は空きマスに反応しない
          onTap: (filled || editing) ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: filled
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          entry.subjectName,
                          maxLines: 4,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: foreground,
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              entry.room,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: foreground,
                              ),
                            ),
                          ),
                          if (entry.isPersonal)
                            Icon(
                              Icons.person_outline,
                              size: 12,
                              color: foreground,
                            ),
                          if (entry.notice.isNotEmpty)
                            Icon(
                              Icons.campaign_outlined,
                              size: 12,
                              color: foreground,
                            ),
                        ],
                      ),
                    ],
                  )
                : editing
                ? Center(
                    child: Icon(Icons.add, size: 16, color: scheme.outline),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

/// 月間表示の1日分のマス。日付・行事・その日の授業（時限と科目名）を出す。
/// 休講は赤、科目試験は青で、週間表示と同じ色分け。タップするとその日の日別表示に移る
class _TimetableMonthCell extends StatelessWidget {
  const _TimetableMonthCell({
    super.key,
    required this.date,
    required this.inMonth,
    required this.compact,
    required this.event,
    required this.entries,
    required this.onTap,
  });

  final DateTime date;

  /// 表示中の月の日か。前後の月の日は薄く出す
  final bool inMonth;
  final bool compact;
  final TimetableEvent? event;

  /// その日の授業（時限の順）
  final List<TimetableEntry> entries;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fontSize = compact ? 9.0 : 10.5;
    final event = this.event;

    Widget line({
      required String text,
      required Color background,
      required Color foreground,
      IconData? icon,
      BorderSide? side,
    }) {
      return Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 2),
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 1),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(3),
          border: side == null ? null : Border.fromBorderSide(side),
        ),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, size: fontSize + 1, color: foreground),
              const SizedBox(width: 2),
            ],
            Expanded(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: fontSize,
                  fontWeight: FontWeight.w600,
                  color: foreground,
                ),
              ),
            ),
          ],
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      child: Opacity(
        opacity: inMonth ? 1 : 0.45,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${date.day}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Expanded(
                child: ClipRect(
                  child: SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: Column(
                      children: [
                        if (event != null)
                          line(
                            text: event.title,
                            background: scheme.tertiaryContainer,
                            foreground: scheme.onTertiaryContainer,
                            icon: Icons.flag_outlined,
                          ),
                        for (final entry in entries)
                          () {
                            final notice = TimetableNotice.fromStored(
                              entry.notice,
                            );
                            final cancelled = notice.isCancelled;
                            final exam = entry.isExam;
                            final dark = theme.brightness == Brightness.dark;
                            return line(
                              text: '${entry.period} ${entry.subjectName}',
                              background: cancelled
                                  ? scheme.errorContainer
                                  : exam
                                  ? (dark
                                      ? _kDarkExamBackground
                                      : _kExamBackground)
                                  : scheme.primaryContainer,
                              foreground: cancelled || notice.isClassroomChanged
                                  ? scheme.error
                                  : exam
                                  ? (dark
                                      ? _kDarkExamForeground
                                      : _kExamForeground)
                                  : scheme.onPrimaryContainer,
                            );
                          }(),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 行事のマス（クラス × 日付に1件）。行事があれば題名を、無ければ編集モードでだけ追加の目印を出す。
/// 授業のマスと見分けがつくよう、テーマの第3の色（tertiary）で表示する。
class _TimetableEventCell extends StatelessWidget {
  const _TimetableEventCell({
    super.key,
    required this.event,
    required this.editing,
    required this.onTap,
  });

  final TimetableEvent? event;
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final event = this.event;
    final filled = event != null;

    return Padding(
      padding: const EdgeInsets.all(2),
      child: Material(
        // 空きマスは透明にする（今日の列の枠はマスの外側に引くので、塗りは使わない）
        color: filled ? scheme.tertiaryContainer : Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          // 閲覧時は空きマスに反応しない
          onTap: (filled || editing) ? onTap : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            child: filled
                ? Row(
                    children: [
                      Icon(
                        Icons.flag_outlined,
                        size: 12,
                        color: scheme.onTertiaryContainer,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          event.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                            color: scheme.onTertiaryContainer,
                          ),
                        ),
                      ),
                    ],
                  )
                : editing
                ? Center(
                    child: Icon(
                      Icons.flag_outlined,
                      size: 16,
                      color: scheme.outline,
                    ),
                  )
                : null,
          ),
        ),
      ),
    );
  }
}
