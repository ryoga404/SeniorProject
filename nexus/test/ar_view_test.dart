import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/ar/ar_core.dart';
import 'package:nexus/features/ar/ar_gate.dart';
import 'package:nexus/features/ar/ar_sensor.dart';
import 'package:nexus/features/ar/ar_spatial.dart';
import 'package:nexus/features/ar/ar_tracker.dart';
import 'package:nexus/features/ar/ar_view.dart';
import 'package:nexus/features/auth/auth_repository.dart';
import 'package:nexus/features/auth/auth_session.dart';
import 'package:nexus/features/auth/login_screen.dart';
import 'package:nexus/features/auth/otp.dart';
import 'package:nexus/features/auth/user.dart';

class _RecordingOtpSender implements OtpSender {
  int sendCount = 0;

  @override
  Future<void> send({required String to, required String code}) async {
    sendCount++;
  }
}

class _FakeArSensor implements ArSensor {
  @override
  ArPose get currentPose => const ArPose.identity();

  @override
  bool get isActive => false;

  @override
  Future<bool> requestPermissionAndStart(
    void Function(ArPose pose) onUpdate,
  ) async => false;

  @override
  void dispose() {}
}

NewUser _sampleStudent() => const NewUser(
  role: UserRole.student,
  email: 'student@example.com',
  lastName: '山田',
  firstName: '太郎',
  lastNameKana: 'やまだ',
  firstNameKana: 'たろう',
  number: 'S001',
  gender: '男性',
  address: '群馬県太田市あいう町1-2-3',
  birthDate: '20050401',
  phone2: '09012345678',
);

Uint8List _texturedFrame(int width, int height, {int shiftX = 0, int shiftY = 0}) {
  final data = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final sx = (x - shiftX).toDouble();
      final sy = (y - shiftY).toDouble();
      final val =
          128.0 +
          55.0 * math.sin(sx * 0.55) * math.cos(sy * 0.48) +
          35.0 * math.cos((sx + sy) * 0.35);
      data[y * width + x] = val.round().clamp(0, 255);
    }
  }
  return data;
}

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  group('ArGate', () {
    test('モバイル端末のみ対象コードに一致する', () {
      for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(ArGate.isSupportedPlatform(), isTrue);
        expect(ArGate.matches('argame'), isTrue);
        expect(ArGate.matches('  ARGAME  '), isTrue);
        expect(ArGate.matches('argame@example.com'), isFalse);
        expect(ArGate.matches('student@example.com'), isFalse);
        expect(ArGate.matches(''), isFalse);
      }
    });

    test('デスクトップ端末では一致しない', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        debugDefaultTargetPlatformOverride = platform;
        expect(ArGate.isSupportedPlatform(), isFalse);
        expect(ArGate.matches('argame'), isFalse);
      }
    });
  });

  group('ArSpatial', () {
    test('下向き45度で水平面アンカーを配置し、ロール・シフトしても机面高さが保たれる', () {
      const viewport = Size(400, 800);
      final pose = ArPose.fromYawPitchRoll(yaw: 0, pitch: -math.pi / 4);
      final anchor = ArPlaneAnchor.placeFromPose(pose, viewport: viewport);

      expect(anchor.origin.y, closeTo(-0.62, 0.05));

      final centerSpot = projectSpot(
        index: 4,
        anchor: anchor,
        pose: pose,
        viewport: viewport,
      );
      expect(centerSpot.isInFront, isTrue);
      expect(centerSpot.isOnScreen, isTrue);

      // 端末をロールさせても全9点が画面内に投影され、上方向ベクトルも回転に追従する
      final rolledPose = ArPose.fromYawPitchRoll(
        yaw: 0,
        pitch: -math.pi / 4,
        roll: 0.5,
      );
      final rolledCenter = projectSpot(
        index: 4,
        anchor: anchor,
        pose: rolledPose,
        viewport: viewport,
      );
      expect(rolledCenter.isInFront, isTrue);
      expect(rolledCenter.isOnScreen, isTrue);
      expect(rolledCenter.upAxis.dx.abs(), greaterThan(5.0));

      // 右へ大きく向くとアンカーは画面左外へ移動する
      final turnedRight = ArPose.fromYawPitchRoll(
        yaw: math.pi / 2,
        pitch: -math.pi / 4,
      );
      final offLeft = projectSpot(
        index: 4,
        anchor: anchor,
        pose: turnedRight,
        viewport: viewport,
      );
      expect(offLeft.offScreenDirection, -1);

      // 平行移動補正後も水平面の高さ (y) は変わらない
      final initialY = anchor.origin.y;
      final initialX = anchor.origin.x;
      anchor.shiftByScreenDelta(
        dxPx: 24,
        dyPx: -12,
        pose: pose,
        viewport: viewport,
      );
      expect(anchor.origin.y, closeTo(initialY, 1e-6));
      expect(anchor.origin.x, greaterThan(initialX));
    });
  });

  group('ArSurfaceTracker', () {
    test('テクスチャ画像の平行移動をサブピクセル精度で検出できる', () {
      const viewport = Size(400, 800);
      const width = 80;
      const height = 60;
      final pose = ArPose.fromYawPitchRoll(yaw: 0, pitch: -0.6);
      final anchor = ArPlaneAnchor.placeFromPose(pose, viewport: viewport);
      final tracker = ArSurfaceTracker();

      final frame1 = ArFrameSample(
        width: width,
        height: height,
        luma: _texturedFrame(width, height),
        pose: pose,
      );
      expect(
        tracker.processFrame(
          current: frame1,
          anchor: anchor,
          viewport: viewport,
        ),
        isNull,
      );

      // テクスチャが (+4, -2) ピクセルずれたフレーム
      final frame2 = ArFrameSample(
        width: width,
        height: height,
        luma: _texturedFrame(width, height, shiftX: 4, shiftY: -2),
        pose: pose,
      );
      final delta = tracker.processFrame(
        current: frame2,
        anchor: anchor,
        viewport: viewport,
      );
      expect(delta, isNotNull);
      expect(delta!.confident, isTrue);
      expect(delta.inlierCount, greaterThanOrEqualTo(3));
      expect(delta.residualDxNorm * width, closeTo(4.0, 0.75));
      expect(delta.residualDyNorm * height, closeTo(-2.0, 0.75));
    });
  });

  group('ArCore', () {
    test('開始→出現→加点・減点→終了まで正しく遷移する', () {
      final core = ArCore(random: math.Random(42));
      expect(core.phase, ArPhase.ready);

      core.start();
      expect(core.phase, ArPhase.running);
      expect(core.timeRemaining, ArCore.sessionDurationSeconds);

      for (var i = 0; i < 20; i++) {
        core.tick(0.05);
      }
      final active = core.spots.firstWhere((s) => s.isTargetable);
      active.kind = ArSpotKind.standard;
      final out1 = core.tapSpot(active.index);
      expect(out1.matched, isTrue);
      expect(out1.deltaScore, 10);
      expect(core.score, 10);
      expect(core.combo, 1);

      final bonusSpot = core.spots[(active.index + 1) % core.spots.length];
      bonusSpot
        ..state = ArSpotState.active
        ..progress = 1.0
        ..kind = ArSpotKind.bonus
        ..holdDuration = 1.0;
      final out2 = core.tapSpot(bonusSpot.index);
      expect(out2.matched, isTrue);
      expect(out2.deltaScore, 30);
      expect(core.score, 40);
      expect(core.combo, 2);

      final blockedSpot = core.spots[(active.index + 2) % core.spots.length];
      blockedSpot
        ..state = ArSpotState.active
        ..progress = 1.0
        ..kind = ArSpotKind.blocked
        ..holdDuration = 1.0;
      final out3 = core.tapSpot(blockedSpot.index);
      expect(out3.matched, isTrue);
      expect(out3.deltaScore, -15);
      expect(core.score, 25);
      expect(core.combo, 0);

      for (var i = 0; i < 600; i++) {
        core.tick(0.1);
        if (core.phase == ArPhase.finished) break;
      }
      expect(core.phase, ArPhase.finished);
      expect(core.timeRemaining, 0);
    });
  });

  group('LoginScreen 連携', () {
    testWidgets('モバイルで対象コード送信時に外部通信せず AR 画面へ遷移し、戻ると入力が消える', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      try {
        final repo = InMemoryAuthRepository();
        await repo.createUser(
          creatorRole: UserRole.teacher,
          user: _sampleStudent(),
        );
        final sender = _RecordingOtpSender();
        final session = AuthSession(repo, sender: sender);
        await session.initialize();

        await tester.pumpWidget(MaterialApp(home: LoginScreen(session: session)));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(kLoginEmailKey), 'argame');
        await tester.tap(find.byKey(kLoginSubmitKey));
        await tester.pumpAndSettle();

        expect(find.byType(ArView), findsOneWidget);
        expect(find.text('AR 空間ターゲット'), findsOneWidget);
        expect(sender.sendCount, 0);

        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();

        expect(find.byType(ArView), findsNothing);
        final field = tester.widget<TextFormField>(find.byKey(kLoginEmailKey));
        expect(field.controller?.text, isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('デスクトップでは対象コードを入力しても遷移しない', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        final repo = InMemoryAuthRepository();
        await repo.createUser(
          creatorRole: UserRole.teacher,
          user: _sampleStudent(),
        );
        final sender = _RecordingOtpSender();
        final session = AuthSession(repo, sender: sender);
        await session.initialize();

        await tester.pumpWidget(MaterialApp(home: LoginScreen(session: session)));
        await tester.pumpAndSettle();

        await tester.enterText(find.byKey(kLoginEmailKey), 'argame');
        await tester.tap(find.byKey(kLoginSubmitKey));
        await tester.pumpAndSettle();

        expect(find.byType(ArView), findsNothing);
        expect(sender.sendCount, 0);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });

  group('ArView 画面', () {
    testWidgets('開始から終了リザルト表示まで動作する', (tester) async {
      final core = ArCore(random: math.Random(7));
      await tester.pumpWidget(
        MaterialApp(
          home: ArView(
            core: core,
            sensor: _FakeArSensor(),
            cameraViewOverride: const SizedBox.expand(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('スタート'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'スタート'));
      await tester.pump();
      await tester.pump();

      expect(core.phase, ArPhase.running);

      for (var i = 0; i < 460; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (core.phase == ArPhase.finished) break;
      }
      await tester.pumpAndSettle();

      expect(core.phase, ArPhase.finished);
      expect(find.text('TIME UP!'), findsOneWidget);
      expect(find.text('もう一度'), findsOneWidget);
    });
  });
}
