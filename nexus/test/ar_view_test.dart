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

Uint8List _texturedFrame(
  int width,
  int height, {
  int shiftX = 0,
  int shiftY = 0,
  int brightnessOffset = 0,
}) {
  final data = Uint8List(width * height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final sx = x - shiftX;
      final sy = y - shiftY;
      // 非周期な多周波＋疑似ノイズパターン（狭い窓内でエイリアシングしない）
      final wave =
          46.0 * math.sin(sx * 0.13 + sy * 0.07) * math.cos(sy * 0.11) +
          34.0 * math.sin(sx * 0.23 - sy * 0.19) +
          28.0 * math.cos(sx * 0.05 + sy * 0.29);
      final cellX = (sx / 7).floor();
      final cellY = (sy / 7).floor();
      final hash = ((cellX * 73856093) ^ (cellY * 19349663)) & 0xff;
      final tile = (hash % 64) - 32.0;
      final val = 120.0 + brightnessOffset + wave + tile;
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
    test('下向き45度で水平面アンカーを配置し、ロール・ヨー回転後も机面高さが保たれる', () {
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

      final yawedPose = pose.rotatedAroundWorldUp(math.pi / 2);
      final offLeft = projectSpot(
        index: 4,
        anchor: anchor,
        pose: yawedPose,
        viewport: viewport,
      );
      expect(offLeft.offScreenDirection, -1);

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
    test('事前スキャンでキーフレーム地図を構築し、照合ズレ修正と明度耐性を検証する', () {
      const viewport = Size(400, 800);
      const width = 96;
      const height = 144;
      final basePose = ArPose.fromYawPitchRoll(yaw: 0, pitch: -0.65);
      final anchor = ArPlaneAnchor.placeFromPose(basePose, viewport: viewport);
      final tracker = ArSurfaceTracker();

      // 少しずつ向きを変えながらスキャンして 3 キーフレームを取得させる
      late ArScanStatus status;
      for (var i = 0; i < 4; i++) {
        final scanPose = basePose.rotatedAroundWorldUp(i * 0.12);
        status = tracker.processScanFrame(
          frame: ArFrameSample(
            width: width,
            height: height,
            luma: _texturedFrame(width, height),
            pose: scanPose,
          ),
          anchor: anchor,
          viewport: viewport,
        );
      }

      expect(tracker.hasMap, isTrue);
      expect(status.isComplete, isTrue);
      expect(status.landmarkCount, greaterThanOrEqualTo(18));
      expect(status.previewFeatureNorms, isNotEmpty);

      // カメラ映像のテクスチャが (+5, -3) px ズレ + 明るさ +30 変化しても ZNCC で正確に追従する
      final shiftedFrame = ArFrameSample(
        width: width,
        height: height,
        luma: _texturedFrame(
          width,
          height,
          shiftX: 5,
          shiftY: -3,
          brightnessOffset: 30,
        ),
        pose: basePose,
      );
      final loc = tracker.localize(
        current: shiftedFrame,
        anchor: anchor,
        viewport: viewport,
      );
      expect(loc, isNotNull);
      expect(loc!.locked, isTrue);
      expect(loc.matchedLandmarks, greaterThanOrEqualTo(4));
      expect(loc.dxPx * (width / viewport.width), closeTo(5.0, 0.8));
      expect(loc.dyPx * (height / viewport.height), closeTo(-3.0, 0.8));

      // 閉ループ実証：一度アンカーが横にズレても、元の映像へ戻れば登録済みランドマークへ引き戻される
      final originalX = anchor.origin.x;
      anchor.shiftByScreenDelta(
        dxPx: loc.dxPx,
        dyPx: loc.dyPx,
        pose: basePose,
        viewport: viewport,
      );
      expect((anchor.origin.x - originalX).abs(), greaterThan(0.01));

      final returnLoc = tracker.localize(
        current: ArFrameSample(
          width: width,
          height: height,
          luma: _texturedFrame(width, height),
          pose: basePose,
        ),
        anchor: anchor,
        viewport: viewport,
      );
      expect(returnLoc, isNotNull);
      expect(returnLoc!.locked, isTrue);
      anchor.shiftByScreenDelta(
        dxPx: returnLoc.dxPx,
        dyPx: returnLoc.dyPx,
        pose: basePose,
        viewport: viewport,
      );
      expect(anchor.origin.x, closeTo(originalX, 0.015));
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
        expect(find.text('机・床をスキャン中'), findsOneWidget);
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
    testWidgets('事前スキャン画面から配置スキップし、開始から終了リザルト表示まで動作する', (tester) async {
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

      expect(find.text('机・床をスキャン中'), findsOneWidget);
      await tester.tap(find.text('このまま配置'));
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
