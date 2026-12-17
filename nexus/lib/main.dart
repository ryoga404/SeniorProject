import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'api/api_academic_config_store.dart';
import 'api/api_application_repository.dart';
import 'api/api_attendance_config_store.dart';
import 'api/api_auth_repository.dart';
import 'api/api_call_repository.dart';
import 'api/api_chat_repository.dart';
import 'api/api_class_repository.dart';
import 'api/api_class_room_repository.dart';
import 'api/api_client.dart';
import 'api/api_notification_repository.dart';
import 'api/api_records_repository.dart';
import 'api/api_subject_repository.dart';
import 'api/api_timetable_repository.dart';
import 'api/api_timetable_period_config_store.dart';
import 'features/auth/auth_session.dart';
import 'features/auth/emailjs_config.dart';
import 'features/auth/emailjs_otp_sender.dart';
import 'features/auth/image_picker_service.dart';
import 'features/auth/institution_code_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/mono_form_theme.dart';
import 'features/auth/native_otp_sender_factory.dart';
import 'features/auth/otp.dart';
import 'features/auth/session_store.dart';
import 'features/auth/user.dart';
import 'features/auth/web_otp_sender.dart';
import 'features/application/application_repository.dart';
import 'features/application/attendance_notice_sync.dart';
import 'features/application/in_memory_application_repository.dart';
import 'features/call/call_center.dart';
import 'features/call/livekit_call_session.dart';
import 'features/chat/chat_center.dart';
import 'features/class_room/class_room_repository.dart';
import 'features/class_room/local_file_service.dart';
import 'features/notification/class_room_notifier.dart';
import 'features/notification/local_system_notifier.dart';
import 'features/notification/notification_center.dart';
import 'features/notification/live_notification_toasts.dart';
import 'features/notification/notification_repository.dart';
import 'features/notification/system_notifier.dart';
import 'features/notification/timetable_change_notifier.dart';
import 'features/school_class/class_repository.dart';
import 'features/settings/academic_config.dart';
import 'features/settings/attendance_settings.dart';
import 'features/settings/chat_settings.dart';
import 'features/settings/feature_settings.dart';
import 'features/settings/grade_settings.dart';
import 'features/settings/theme_color_settings.dart';
import 'features/shell/app_url.dart';
import 'features/records/records_repository.dart';
import 'features/subject/subject_repository.dart';
import 'features/timetable/timetable_repository.dart';
import 'features/timetable/timetable_period_config.dart';
import 'features/timetable/timetable_viewer.dart';
import 'home_screen.dart' deferred as home_screen;

/// 認証コードのメールを送るサーバー（`server/`）の送信URL。省略するとサーバーは使わず、
/// アプリからGmailへ直接送る（`SmtpOtpSender`）。
/// サーバー経由にするときは `--dart-define=OTP_ENDPOINT=http://127.0.0.1:8000/send-otp` のように指定する。
const String _otpEndpoint = String.fromEnvironment('OTP_ENDPOINT');

/// サーバーを呼ぶためのAPIキー（サーバー側の `OTP_API_KEY` と同じ値）。
/// `--dart-define=OTP_API_KEY=...` で変えられる。既定はデモ用（サーバー側のデモ用の既定値と同じ）。
const String _otpApiKey = String.fromEnvironment(
  'OTP_API_KEY',
  defaultValue: 'nexus-demo-key',
);

/// `--dart-define=OTP_DEBUG=true` のときだけ、メールを送らずコードをコンソールに出す開発用にする。
const bool _otpDebug = bool.fromEnvironment('OTP_DEBUG');

/// Web（ブラウザ）で `OTP_ENDPOINT` を省略したときの、メール送信サーバーの送信URL。
/// `server/send_otp_server.py` を既定の設定で起動した場合のアドレス。
const String _defaultWebOtpEndpoint = 'http://127.0.0.1:8000/send-otp';

/// 認証コードの送信役を決める。
///
/// 以前は何も渡していなかったため、既定の開発用（コードをコンソールに出すだけ）になり、
/// メールが一切送られなかった。通常は必ず実際にメールを送る。
/// 送れなかったときは送ったふりをせず、ログイン画面に送信失敗として表示される。
///
/// - Linux など: 既定はアプリから Gmail（SMTP）へ直接送る。`OTP_ENDPOINT` を指定するとサーバー経由
/// - Web: ブラウザは SMTP（生のTCP接続）を開けない。`emailjs_config.dart` に EmailJS の設定があれば
///   サーバーなしで EmailJS 経由（[EmailJsOtpSender]）、無ければサーバー経由（[WebOtpSender]。
///   `server/send_otp_server.py` を先に起動しておく）
/// - `OTP_DEBUG=true`: どちらでもメールを送らず、コードをコンソールに出す開発用
OtpSender _createOtpSender() {
  if (_otpDebug) return const DebugOtpSender();
  if (kIsWeb) {
    if (isEmailJsConfigured) {
      return EmailJsOtpSender(
        serviceId: kEmailJsServiceId,
        templateId: kEmailJsTemplateId,
        publicKey: kEmailJsPublicKey,
      );
    }
    return WebOtpSender(
      endpoint: Uri.parse(
        _otpEndpoint.isNotEmpty ? _otpEndpoint : _defaultWebOtpEndpoint,
      ),
      apiKey: _otpApiKey,
    );
  }
  return createNativeOtpSender(endpoint: _otpEndpoint, apiKey: _otpApiKey);
}

/// AWS バックエンド API のベース URL。
/// `--dart-define=API_BASE_URL=https://...` で上書きできる。
const String _apiBaseUrl = String.fromEnvironment(
  'API_BASE_URL',
  defaultValue: 'https://r44m43sy32.execute-api.ap-southeast-2.amazonaws.com',
);

/// ログイン中に、通知・チャットの新着を読み直す間隔。
/// Aurora Serverless の 0 ACU 自動一時停止を節約するため 15 秒にする。
const Duration _pollInterval = Duration(seconds: 15);

/// アプリ全体で SnackBar を出すためのキー。ログイン中に別の端末でログインされたときなど、
/// 画面の外（API 通信の層）からお知らせを出すのに使う。
final GlobalKey<ScaffoldMessengerState> _messengerKey =
    GlobalKey<ScaffoldMessengerState>();

/// アプリがバックグラウンドへ移った際や通話中にポーリングを一時停止し、
/// Aurora Serverless の自動一時停止（0 ACU）と通話中の音声・UIレスポンスを守る。
class _PollingLifecycleObserver with WidgetsBindingObserver {
  _PollingLifecycleObserver(
    this.notificationCenter,
    this.chatCenter,
    this.callCenter,
  ) {
    callCenter.addListener(_syncPollingState);
  }

  final NotificationCenter notificationCenter;
  final ChatCenter chatCenter;
  final CallCenter callCenter;
  bool _appBackgrounded = false;

  void _syncPollingState() {
    final pausePolling = _appBackgrounded || callCenter.isInCall;
    notificationCenter.setPollingPaused(pausePolling);
    chatCenter.setPollingPaused(pausePolling);
    chatCenter.setPresenceForeground(!_appBackgrounded);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      unawaited(callCenter.handleAppDetached());
    }
    _appBackgrounded =
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached;
    _syncPollingState();
    callCenter.setLifecyclePaused(_appBackgrounded);
  }
}

Future<void> main() async {
  // Web の URL を `/#/timetable` ではなく `/timetable` の形にする（Web 以外では何もしない）
  usePathUrlStrategy();
  WidgetsFlutterBinding.ensureInitialized();

  // 機能の有効／無効は端末に保存されているものを復元する
  final featureSettingsFuture = FeatureSettings.load();
  final chatSettingsFuture = ChatSettings.load();
  final themeColorSettingsFuture = ThemeColorSettings.load();
  // 成績設定（評価段階・評価名・基準点）も端末に保存されているものを復元する
  final gradeSettingsFuture = GradeSettings.load();

  const sessionStore = SharedPreferencesSessionStore();
  final apiClient = ApiClient(baseUrl: _apiBaseUrl.trim());
  final savedToken = await sessionStore.loadToken();
  apiClient.setToken(savedToken);

  // 出席設定（換算ルール・遅刻/早退の上限分数）は端末キャッシュを復元し、ログイン後にAWSと同期する
  final attendanceSettingsFuture = AttendanceSettings.load(
    store: ApiAttendanceConfigStore(apiClient),
  );

  final classRepository = ApiClassRepository(apiClient);
  final subjectRepository = ApiSubjectRepository(apiClient);

  // 学期・学年の設定。科目・成績・成績表など、アプリ全体で同じものを使う。
  // 起動直後は端末に保存した前回の設定、ログイン後にAWSの共通設定を読み直す
  final academicSettings = AcademicSettings(
    store: ApiAcademicConfigStore(apiClient),
  );
  AcademicSettings.shared = academicSettings;
  await academicSettings.loadCached();
  final session = AuthSession(
    ApiAuthRepository(apiClient, onTokenIssued: sessionStore.saveToken),
    sender: _createOtpSender(),
    store: sessionStore,
    onLogout: () => apiClient.setToken(null),
  );
  final configuredClassRoomRepository = ApiClassRoomRepository(apiClient);

  // ログイン中にトークンが拒否されたら（別の端末でログインされた・期限切れ）、ログアウトして知らせる。
  // 学生以外のアカウントは同時に1台でしかログインできず、あとからログインした端末が有効になる。
  // 通知・チャットの定期更新で、数十秒以内に気づく。複数のAPI呼び出しが同時に失敗しても、
  // ログアウトは1回だけ（ログイン中のときだけ処理する）
  apiClient.onSessionInvalid = (code, message) {
    if (session.currentUser == null) return;
    session.logout();
    _messengerKey.currentState
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            code == 'SESSION_REPLACED'
                ? message
                : 'ログインの有効期限が切れました。もう一度ログインしてください',
          ),
          duration: const Duration(seconds: 10),
        ),
      );
  };
  final notificationRepository = ApiNotificationRepository(apiClient);
  final chatRepository = ApiChatRepository(apiClient);
  final callRepository = ApiCallRepository(apiClient);
  final applicationRepository = ApiApplicationRepository(apiClient);
  final academicRecordsRepository = ApiAcademicRecordsRepository(apiClient);
  final timetablePeriodSettings = TimetablePeriodSettings(
    store: ApiTimetablePeriodConfigStore(apiClient),
  );
  TimetablePeriodSettings.shared = timetablePeriodSettings;
  final timetableRepository = ApiTimetableRepository(
    apiClient,
    periodSettings: timetablePeriodSettings,
  );

  // 起動時の認証確認（GET /auth/status）は UI 描画をブロックせずバックグラウンドで開始する。
  // NotificationCenter / ChatCenter は session の変更通知を購読して自動で追従する。
  final initFuture = session.initialize();

  final featureSettings = await featureSettingsFuture;
  final chatSettings = await chatSettingsFuture;
  final themeColorSettings = await themeColorSettingsFuture;
  final attendanceSettings = await attendanceSettingsFuture;
  AttendanceSettings.shared = attendanceSettings;
  final gradeSettings = await gradeSettingsFuture;

  // ログイン中のユーザーの未読数を数え、まだ表示していないものを
  // OSの通知として出す（Android / Linux。それ以外の環境ではアプリ内の一覧だけ）。
  // ログイン状態の変化は session を見て自動で追いかける
  final notificationCenter = NotificationCenter(
    repository: notificationRepository,
    systemNotifier: isSystemNotificationSupported
        ? LocalSystemNotifier()
        : const NoopSystemNotifier(),
    session: session,
    pollInterval: _pollInterval,
  );

  // チャット（1対1・グループ）を管理する窓口。送信すると相手への通知を作る
  final chatCenter = ChatCenter(
    repository: chatRepository,
    notifications: notificationRepository,
    session: session,
    notificationCenter: notificationCenter,
    pollInterval: _pollInterval,
  );

  // チャット通話（1対1・グループ）と WebSocket リアルタイム着信を管理する窓口
  final callCenter = CallCenter(
    repository: callRepository,
    sessionFactory: LiveKitCallSession.new,
    notificationRepository: notificationRepository,
    session: session,
    apiBaseUrl: apiClient.baseUrl,
    authTokenProvider: () => apiClient.token,
    pollInterval: _pollInterval,
  );

  WidgetsBinding.instance.addObserver(
    _PollingLifecycleObserver(notificationCenter, chatCenter, callCenter),
  );

  // ログインしたとき（起動時の自動ログインを含む）に、学期・学年・時間割・出席の共通設定を読み直す
  void refreshAcademicSettings() {
    if (session.currentUser != null) {
      unawaited(academicSettings.refresh());
      unawaited(
        timetablePeriodSettings.refresh().catchError((Object error) {
          debugPrint('[起動初期化] 時間割設定の取得に失敗: $error');
        }),
      );
      unawaited(
        attendanceSettings.refresh().catchError((Object error) {
          debugPrint('[起動初期化] 出席設定の取得に失敗: $error');
        }),
      );
    }
  }

  session.addListener(refreshAcademicSettings);
  unawaited(
    initFuture.then((_) => refreshAcademicSettings()).catchError((Object _) {}),
  );

  unawaited(
    initFuture.catchError((Object e, StackTrace stack) {
      debugPrint('[起動初期化] セッション初期化に失敗: $e\n$stack');
    }),
  );

  runApp(
    NexusApp(
      scaffoldMessengerKey: _messengerKey,
      session: session,
      featureSettings: featureSettings,
      chatSettings: chatSettings,
      themeColorSettings: themeColorSettings,
      attendanceSettings: attendanceSettings,
      timetablePeriodSettings: timetablePeriodSettings,
      gradeSettings: gradeSettings,
      classRepository: classRepository,
      classRoomRepository: configuredClassRoomRepository,
      notificationRepository: notificationRepository,
      notificationCenter: notificationCenter,
      chatCenter: chatCenter,
      callCenter: callCenter,
      applicationRepository: applicationRepository,
      academicRecordsRepository: academicRecordsRepository,
      subjectRepository: subjectRepository,
      timetableRepository: timetableRepository,
      // ログイン・ロールが決まるまでは全クラスを表示する。
      // 絞り込みの動作確認は、例えば次のように差し替える（IDは登録したクラスIDに合わせる）:
      //   学生: const TimetableViewer.student(classIds: {'IS1A-2026'})
      //   教員: const TimetableViewer.teacher(name: '山田太郎')
      timetableViewer: const TimetableViewer.everyone(),
    ),
  );
}

/// 日本語を読みやすく表示するための、端末に入っている日本語フォントの候補（先頭から順に探す）。
/// フォントを同梱しなくても、各OSの標準の日本語フォントが使われる
const List<String> _kJapaneseFontFallback = [
  'Noto Sans JP',
  'Noto Sans CJK JP',
  'Hiragino Sans',
  'Hiragino Kaku Gothic ProN',
  'Yu Gothic UI',
  'Yu Gothic',
  'Meiryo',
  'IPAexGothic',
  'sans-serif',
];

/// アプリ全体の見た目。選択状態のアクセントカラーと、読みやすい日本語表示を設定する。
ThemeData _buildTheme(
  ThemeColorOption option, {
  required Brightness brightness,
}) {
  final isDark = brightness == Brightness.dark;
  final base = isDark
      ? ThemeData(
          brightness: Brightness.dark,
          useMaterial3: true,
          colorScheme: ColorScheme.dark(
            primary: option.darkAccentColor,
            onPrimary: kDarkMonoBackground,
            primaryContainer: option.darkColor,
            onPrimaryContainer: option.darkOnColor,
            secondary: kDarkMonoGrey,
            onSecondary: kDarkMonoBackground,
            secondaryContainer: option.darkColor,
            onSecondaryContainer: option.darkOnColor,
            tertiary: option.darkAccentColor,
            onTertiary: kDarkMonoBackground,
            tertiaryContainer: option.darkColor,
            onTertiaryContainer: option.darkOnColor,
            surface: kDarkMonoBackground,
            surfaceContainerLowest: const Color(0xFF0C0D0F),
            surfaceContainerLow: const Color(0xFF15171B),
            surfaceContainer: kDarkMonoSurface,
            surfaceContainerHigh: kDarkMonoSurface,
            surfaceContainerHighest: kDarkMonoSoft,
            onSurface: kDarkMonoInk,
            onSurfaceVariant: kDarkMonoGrey,
            outline: const Color(0xFF4B5260),
            outlineVariant: kDarkMonoLine,
            error: const Color(0xFFF87171),
            onError: const Color(0xFF2B0B0E),
            errorContainer: const Color(0xFF3A1D21),
            onErrorContainer: const Color(0xFFFFD6D9),
            surfaceTint: Colors.transparent,
          ),
        )
      : ThemeData(
          colorSchemeSeed: Colors.indigo,
          brightness: Brightness.light,
          useMaterial3: true,
        );
  final colorScheme = isDark
      ? base.colorScheme
      : base.colorScheme.copyWith(
          primaryContainer: option.color,
          secondaryContainer: option.color,
          tertiaryContainer: option.color,
        );
  final text = base.textTheme
      .copyWith(
        // 日本語は行間を少し広めに取ると読みやすい
        bodyLarge: base.textTheme.bodyLarge?.copyWith(height: 1.5),
        bodyMedium: base.textTheme.bodyMedium?.copyWith(height: 1.5),
        bodySmall: base.textTheme.bodySmall?.copyWith(height: 1.45),
        titleMedium: base.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.4,
        ),
        titleLarge: base.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          height: 1.35,
        ),
        labelLarge: base.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      )
      .apply(fontFamilyFallback: _kJapaneseFontFallback);
  return base.copyWith(
    scaffoldBackgroundColor: isDark ? kDarkMonoBackground : null,
    colorScheme: colorScheme,
    textTheme: text,
    primaryTextTheme: base.primaryTextTheme.apply(
      fontFamilyFallback: _kJapaneseFontFallback,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: isDark ? kDarkMonoBackground : null,
      foregroundColor: colorScheme.onSurface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleLarge?.copyWith(
        color: colorScheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
      scrolledUnderElevation: isDark ? 0 : 1,
    ),
    cardTheme: isDark
        ? CardThemeData(
            color: kDarkMonoSurface,
            surfaceTintColor: Colors.transparent,
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: kDarkMonoLine),
            ),
          )
        : null,
    dialogTheme: isDark
        ? DialogThemeData(
            backgroundColor: kDarkMonoSurface,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: kDarkMonoLine),
            ),
          )
        : null,
    popupMenuTheme: isDark
        ? PopupMenuThemeData(
            color: kDarkMonoElevated,
            surfaceTintColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: kDarkMonoLine),
            ),
          )
        : null,
    snackBarTheme: isDark
        ? SnackBarThemeData(
            behavior: SnackBarBehavior.floating,
            backgroundColor: kDarkMonoElevated,
            contentTextStyle: const TextStyle(color: kDarkMonoInk),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: kDarkMonoLine),
            ),
          )
        : null,
    listTileTheme: const ListTileThemeData(minVerticalPadding: 8),
    dividerTheme: DividerThemeData(
      thickness: 0.8,
      color: isDark ? kDarkMonoLine : null,
    ),
  );
}

class NexusApp extends StatelessWidget {
  /// [classRepository] を省略するとメモリ上のクラス保存先を使う。
  /// [timetableRepository] を省略したときの時間割は、その [classRepository] に
  /// 登録されたクラス、[subjectRepository] に登録された科目にだけ作れる。
  factory NexusApp({
    Key? key,
    required SubjectRepository subjectRepository,
    TimetableRepository? timetableRepository,
    ClassRepository? classRepository,
    ClassRoomRepository? classRoomRepository,
    ApplicationRepository? applicationRepository,
    AcademicRecordsRepository? academicRecordsRepository,
    LocalFileService localFileService = const FilePickerLocalFileService(),
    ImagePickerService imagePicker = const FilePickerImagePicker(),
    bool canEditTimetable = true,
    TimetableViewer timetableViewer = const TimetableViewer.everyone(),
    FeatureSettings? featureSettings,
    ChatSettings? chatSettings,
    ThemeColorSettings? themeColorSettings,
    AttendanceSettings? attendanceSettings,
    TimetablePeriodSettings? timetablePeriodSettings,
    GradeSettings? gradeSettings,
    AuthSession? session,
    NotificationRepository? notificationRepository,
    NotificationCenter? notificationCenter,
    ChatCenter? chatCenter,
    CallCenter? callCenter,
    GlobalKey<ScaffoldMessengerState>? scaffoldMessengerKey,
  }) {
    final classes = classRepository ?? InMemoryClassRepository();
    final rooms =
        classRoomRepository ??
        InMemoryClassRoomRepository(classRepository: classes);
    // 時間割・クラスルームの通知は、同じ保存先に作る（省略時はメモリ上）
    final notifications =
        notificationRepository ?? InMemoryNotificationRepository();
    final resolvedPeriodSettings =
        timetablePeriodSettings ?? TimetablePeriodSettings.shared;
    final resolvedThemeColorSettings =
        themeColorSettings ?? ThemeColorSettings();
    final resolvedChatSettings = chatSettings ?? ChatSettings();
    final resolvedAttendanceSettings =
        attendanceSettings ?? AttendanceSettings.shared;
    final resolvedTimetable =
        timetableRepository ??
        InMemoryTimetableRepository(
          classRepository: classes,
          subjectRepository: subjectRepository,
          periodSettings: resolvedPeriodSettings,
          studentId: () {
            final user = session?.currentUser;
            return user != null && user.role.isStudent ? user.id : null;
          },
        );
    final resolvedRecords =
        academicRecordsRepository ?? InMemoryAcademicRecordsRepository();
    return NexusApp._(
      key: key,
      subjectRepository: subjectRepository,
      timetableRepository: resolvedTimetable,
      classRepository: classes,
      classRoomRepository: rooms,
      applicationRepository:
          applicationRepository ??
          InMemoryApplicationRepository(
            onApproved: (approved, reviewerUserId) {
              if (!kAttendanceNoticeTypes.contains(approved.type)) {
                return Future.value(null);
              }
              return syncApprovedAttendanceNotice(
                application: approved,
                reviewerUserId: reviewerUserId,
                classRoomRepository: rooms,
                timetableRepository: resolvedTimetable,
                recordsRepository: resolvedRecords,
                periodConfig: resolvedPeriodSettings.config,
                attendanceRules: resolvedAttendanceSettings.rules,
              );
            },
          ),
      academicRecordsRepository: resolvedRecords,
      localFileService: localFileService,
      imagePicker: imagePicker,
      canEditTimetable: canEditTimetable,
      timetableViewer: timetableViewer,
      featureSettings: featureSettings,
      chatSettings: resolvedChatSettings,
      themeColorSettings: resolvedThemeColorSettings,
      attendanceSettings: attendanceSettings,
      timetablePeriodSettings: timetablePeriodSettings,
      gradeSettings: gradeSettings,
      session: session,
      notificationCenter: notificationCenter,
      chatCenter: chatCenter,
      callCenter: callCenter,
      scaffoldMessengerKey: scaffoldMessengerKey,
      // 時間割を追加・更新したとき、そのクラスのメンバーへの通知を作る
      timetableNotifier: TimetableChangeNotifier(
        classRoomRepository: rooms,
        classRepository: classes,
        notifications: notifications,
      ),
      // クラスルームの投稿・編集・コメント・リアクションを、関係する人への通知にする。
      // 特定の学生だけに公開した投稿は、その学生にだけ通知する
      classRoomNotifier: ClassRoomNotifier(
        classRoomRepository: rooms,
        classRepository: classes,
        notifications: notifications,
      ),
    );
  }

  const NexusApp._({
    super.key,
    required this.subjectRepository,
    required this.timetableRepository,
    required this.classRepository,
    required this.classRoomRepository,
    required this.applicationRepository,
    required this.academicRecordsRepository,
    required this.localFileService,
    required this.imagePicker,
    required this.canEditTimetable,
    required this.timetableViewer,
    required this.featureSettings,
    required this.chatSettings,
    required this.themeColorSettings,
    required this.attendanceSettings,
    required this.timetablePeriodSettings,
    required this.gradeSettings,
    required this.session,
    required this.notificationCenter,
    required this.chatCenter,
    required this.callCenter,
    required this.scaffoldMessengerKey,
    required this.timetableNotifier,
    required this.classRoomNotifier,
  });

  final SubjectRepository subjectRepository;
  final TimetableRepository timetableRepository;

  /// クラス・学科の保存先。時間割はここに登録されたクラスにだけ作れる。
  final ClassRepository classRepository;

  /// クラスルーム（掲示板・ファイル）の保存先。クラス機能で登録したクラスにしか使えない。
  final ClassRoomRepository classRoomRepository;

  final ApplicationRepository applicationRepository;
  final AcademicRecordsRepository academicRecordsRepository;

  /// クラスルームのファイルを選んでアップロード・保存する端末側の窓口
  final LocalFileService localFileService;

  /// ユーザー画面でアイコンにする画像を選ぶ端末側の窓口
  final ImagePickerService imagePicker;

  /// 時間割の登録・編集を許可するか。ユーザロール対応までは全員 true。
  final bool canEditTimetable;

  /// 時間割を見る人（学生・教員）。ユーザロール対応までは全クラス対象。
  final TimetableViewer timetableViewer;

  /// 機能の有効／無効。省略するとメモリ上のみ（保存しない）で全機能が有効。
  final FeatureSettings? featureSettings;

  /// 端末内だけで保存するテーマカラー
  final ThemeColorSettings themeColorSettings;

  /// 端末内だけで保存するチャット送信キー設定
  final ChatSettings chatSettings;

  /// 出席設定（換算ルール）。省略するとメモリ上の既定値で動く。管理者の設定画面で変えられる。
  final AttendanceSettings? attendanceSettings;

  /// 時限数と各授業時間。管理者が設定し、時間割と申請承認の判定に使う。
  final TimetablePeriodSettings? timetablePeriodSettings;

  /// 成績設定（評価段階・評価名・基準点）。省略するとメモリ上の既定値（秀・優・良・可・不可）で動く。
  final GradeSettings? gradeSettings;

  /// ログイン状態。渡すとログイン画面から始まる。省略するとログインなしでホームを開く。
  final AuthSession? session;

  /// ログイン中のユーザーの通知（未読バッジ・通知一覧・OSの通知）。省略するとこれらは使わない。
  final NotificationCenter? notificationCenter;

  /// チャット（1対1のテキスト）。省略するとサイドバーの「チャット」は何も起きない。
  final ChatCenter? chatCenter;

  /// チャット通話（1対1・グループ）と WebSocket リアルタイム着信ポップアップの窓口
  final CallCenter? callCenter;

  /// アプリ全体で SnackBar を出すためのキー（別端末ログイン通知など）
  final GlobalKey<ScaffoldMessengerState>? scaffoldMessengerKey;

  /// 時間割を追加・更新したときに、そのクラスのユーザーへの通知を作る。
  final TimetableChangeNotifier timetableNotifier;

  /// クラスルームでの操作を通知にする。
  final ClassRoomNotifier classRoomNotifier;

  @override
  Widget build(BuildContext context) {
    Widget homeFor(String? institutionName) => _DeferredHomeScreen(
      builder: () => home_screen.HomeScreen(
        subjectRepository: subjectRepository,
        timetableRepository: timetableRepository,
        classRepository: classRepository,
        classRoomRepository: classRoomRepository,
        applicationRepository: applicationRepository,
        academicRecordsRepository: academicRecordsRepository,
        localFileService: localFileService,
        imagePicker: imagePicker,
        canEditTimetable: canEditTimetable,
        timetableViewer: timetableViewer,
        featureSettings: featureSettings,
        chatSettings: chatSettings,
        themeColorSettings: themeColorSettings,
        attendanceSettings: attendanceSettings,
        timetablePeriodSettings: timetablePeriodSettings,
        gradeSettings: gradeSettings,
        session: session,
        institutionName: institutionName,
        notificationCenter: notificationCenter,
        chatCenter: chatCenter,
        callCenter: callCenter,
        timetableNotifier: timetableNotifier,
        classRoomNotifier: classRoomNotifier,
      ),
    );

    final auth = session;
    Widget root() => auth == null
        ? homeFor(null)
        : _InstitutionAuthGate(session: auth, homeBuilder: homeFor);
    // 名前の無いルートにする。名前（'/'）があると MaterialApp が起動時に URL を書き換えてしまう
    Route<void> rootRoute() => MaterialPageRoute<void>(builder: (_) => root());

    return AppUrlScope(
      child: ListenableBuilder(
        listenable: themeColorSettings,
        builder: (context, _) => MaterialApp(
          builder: (context, child) {
            // 端末の文字サイズ設定に、アプリの「文字の大きさ」を掛け合わせる
            final media = MediaQuery.of(context);
            final textScale = themeColorSettings.textScale;
            return MediaQuery(
              data: textScale == 1.0
                  ? media
                  : media.copyWith(
                      textScaler: TextScaler.linear(
                        media.textScaler.scale(14) / 14 * textScale,
                      ),
                    ),
              child: Overlay(
                initialEntries: [
                  OverlayEntry(
                    builder: (context) => LiveNotificationToasts(
                      center: notificationCenter,
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            );
          },
          scaffoldMessengerKey: scaffoldMessengerKey,
          title: 'NEXUS',
          locale: const Locale('ja', 'JP'),
          supportedLocales: const [Locale('ja', 'JP')],
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          debugShowCheckedModeBanner: false,
          theme: _buildTheme(
            themeColorSettings.color,
            brightness: Brightness.light,
          ),
          darkTheme: _buildTheme(
            themeColorSettings.color,
            brightness: Brightness.dark,
          ),
          themeMode: themeColorSettings.isDarkMode
              ? ThemeMode.dark
              : ThemeMode.light,
          // ブラウザの URL が /timetable などでも、最初のルートは1つだけにする。
          // どの画面を開くかは、ログイン後にホーム画面が URL を見て決める
          onGenerateRoute: (_) => rootRoute(),
          onGenerateInitialRoutes: (_) => [rootRoute()],
        ),
      ),
    );
  }
}

class _LoadingLetters extends StatefulWidget {
  const _LoadingLetters();

  @override
  State<_LoadingLetters> createState() => _LoadingLettersState();
}

class _LoadingLettersState extends State<_LoadingLetters>
    with SingleTickerProviderStateMixin {
  static const _label = 'LOADING';

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.titleMedium?.copyWith(
      color: Theme.of(context).colorScheme.primary,
      fontWeight: FontWeight.w600,
    );

    return Semantics(
      label: _label,
      child: ExcludeSemantics(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final cycle = _controller.value * _label.length;
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(_label.length, (index) {
                final phase = (cycle - index) % _label.length;
                final lift = phase < 1 ? math.sin(phase * math.pi) * 7 : 0.0;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Transform.translate(
                    offset: Offset(0, -lift),
                    child: Text(_label[index], style: style),
                  ),
                );
              }),
            );
          },
        ),
      ),
    );
  }
}

bool _homeLibraryLoaded = false;
Future<void>? _homeLibraryFuture;

/// ログインの前に教育機関を選び、その選択をログアウト後もこの起動中は保つ。
class _InstitutionAuthGate extends StatefulWidget {
  const _InstitutionAuthGate({
    required this.session,
    required this.homeBuilder,
  });

  final AuthSession session;
  final Widget Function(String? institutionName) homeBuilder;

  @override
  State<_InstitutionAuthGate> createState() => _InstitutionAuthGateState();
}

class _InstitutionAuthGateState extends State<_InstitutionAuthGate> {
  String? _institutionName;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.session,
    builder: (context, _) {
      final auth = widget.session;
      if (!auth.ready) {
        if (auth.initError != null) {
          return Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('サーバーに接続できませんでした'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => unawaited(
                        auth.initialize().catchError((
                          Object e,
                          StackTrace stack,
                        ) {
                          debugPrint('[起動初期化] セッション再初期化に失敗: $e\n$stack');
                        }),
                      ),
                      child: const Text('再試行'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return const Scaffold(body: Center(child: _LoadingLetters()));
      }
      final institution = _institutionName;
      if (institution == null) {
        return InstitutionCodeScreen(
          onAccepted: (name) => setState(() => _institutionName = name),
        );
      }
      if (auth.currentUser != null) return widget.homeBuilder(institution);
      return LoginScreen(
        session: auth,
        institutionName: institution,
        onChangeInstitution: () => setState(() => _institutionName = null),
      );
    },
  );
}

Future<void> _ensureHomeLibraryLoaded() {
  if (_homeLibraryLoaded) return Future<void>.value();
  return _homeLibraryFuture ??= home_screen.loadLibrary().then(
    (_) {
      _homeLibraryLoaded = true;
    },
    onError: (Object error, StackTrace stack) {
      _homeLibraryFuture = null;
      Error.throwWithStackTrace(error, stack);
    },
  );
}

/// ログイン画面の表示まで `HomeScreen` および重い機能群（PDF・チャット等）を
/// 初期バンドルから切り離すための遅延ロードラッパー。
class _DeferredHomeScreen extends StatefulWidget {
  const _DeferredHomeScreen({required this.builder});

  final Widget Function() builder;

  @override
  State<_DeferredHomeScreen> createState() => _DeferredHomeScreenState();
}

class _DeferredHomeScreenState extends State<_DeferredHomeScreen> {
  late Future<void> _loadFuture;

  @override
  void initState() {
    super.initState();
    _loadFuture = _ensureHomeLibraryLoaded();
  }

  void _retry() {
    setState(() {
      _loadFuture = _ensureHomeLibraryLoaded();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_homeLibraryLoaded) {
      return widget.builder();
    }
    return FutureBuilder<void>(
      future: _loadFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.done &&
            !snapshot.hasError) {
          return widget.builder();
        }
        if (snapshot.hasError) {
          return Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('画面の読み込みに失敗しました'),
                  const SizedBox(height: 12),
                  FilledButton(onPressed: _retry, child: const Text('再読み込み')),
                ],
              ),
            ),
          );
        }
        return const Scaffold(body: Center(child: CircularProgressIndicator()));
      },
    );
  }
}
