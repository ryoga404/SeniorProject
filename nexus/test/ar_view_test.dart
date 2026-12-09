import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexus/features/ar/ar_camera_view.dart';
import 'package:nexus/features/ar/ar_core.dart';
import 'package:nexus/features/ar/ar_gate.dart';
import 'package:nexus/features/ar/ar_gate_env.dart';
import 'package:nexus/features/ar/ar_homography.dart';
import 'package:nexus/features/ar/ar_mr_engine.dart';
import 'package:nexus/features/ar/ar_mr_session.dart';
import 'package:nexus/features/ar/ar_sensor.dart';
import 'package:nexus/features/ar/ar_spatial.dart';
import 'package:nexus/features/ar/ar_tracker.dart';
import 'package:nexus/features/ar/ar_view.dart';
import 'package:nexus/features/ar/ar_xr_session.dart';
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

class _FakeXrSession implements ArXrSession {
  _FakeXrSession({this.supported = false});

  final bool supported;

  @override
  bool get hasNativeXrApi => supported;

  @override
  bool get isRunning => false;

  @override
  bool get renders3dScene => false;

  @override
  void bindCore(ArCore core) {}

  @override
  void setShowBoardFrame(bool show) {}

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<bool> start(
    void Function(ArXrFrameData frame) onFrame, {
    VoidCallback? onEnded,
  }) async => false;

  @override
  Future<bool> lockAtCurrentHit() async => false;

  @override
  void unlockAnchor() {}

  @override
  Future<void> end() async {}

  @override
  void dispose() {}
}

class _FakeMrSession implements ArMrSession {
  _FakeMrSession({this.startResult = true});

  final bool startResult;
  int startCount = 0;
  bool _running = false;
  VoidCallback? _onEnded;

  @override
  bool get hasNativeXrApi => true;

  @override
  bool get isRunning => _running;

  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> start({
    required ArCore core,
    VoidCallback? onEnded,
  }) async {
    startCount++;
    _onEnded = onEnded;
    _running = startResult;
    return startResult;
  }

  @override
  Future<void> end() async {
    _running = false;
    _onEnded?.call();
  }

  @override
  void dispose() {
    _running = false;
  }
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

/// 連続座標上で鮮明な非周期テクスチャ（机の模様＋小物）を評価する。
double _evalSyntheticDesk(double x, double y) {
  final wave =
      42.0 * math.sin(x * 0.14 + y * 0.08) * math.cos(y * 0.13) +
      30.0 * math.sin(x * 0.27 - y * 0.21) +
      24.0 * math.cos(x * 0.06 + y * 0.31);
  // 鋭い格子コーナー（チェッカー＋ハッシュ変調）を混ぜて 4 象限に強い特徴点を作る
  final gx = (x / 14.0).floor();
  final gy = (y / 14.0).floor();
  final hash = ((gx * 73856093) ^ (gy * 19349663)) & 0xff;
  final block = ((hash % 80) - 40).toDouble();
  return (122.0 + wave + block).clamp(0.0, 255.0);
}

/// 既知のホモグラフィ [refToLive] で基準机テクスチャをワーピングしたフレームを生成する。
Uint8List _renderWarpedDesk({
  required int width,
  required int height,
  required ArHomography refToLive,
  int brightnessOffset = 0,
  double contrastScale = 1.0,
  int noiseAmplitude = 0,
  int noiseSeed = 1,
}) {
  final inv = refToLive.inverse()!;
  final out = Uint8List(width * height);
  final rng = noiseAmplitude > 0 ? math.Random(noiseSeed) : null;
  for (var y = 0; y < height; y++) {
    final row = y * width;
    for (var x = 0; x < width; x++) {
      final refPt = inv.project(Offset(x.toDouble(), y.toDouble()));
      if (refPt == null) {
        out[row + x] = 0;
      } else {
        final base = _evalSyntheticDesk(refPt.dx, refPt.dy);
        final noise = rng == null
            ? 0.0
            : (rng.nextDouble() * 2.0 - 1.0) * noiseAmplitude;
        final v = 128.0 + (base - 128.0) * contrastScale + brightnessOffset + noise;
        out[row + x] = v.round().clamp(0, 255);
      }
    }
  }
  return out;
}

/// 中心 (cx, cy) 周りの回転＋スケール＋平行移動＋透視傾きホモグラフィを構築する。
ArHomography _makeTestHomography({
  required double cx,
  required double cy,
  double tx = 0,
  double ty = 0,
  double angleRad = 0,
  double scale = 1.0,
  double p1 = 0,
  double p2 = 0,
}) {
  final c = math.cos(angleRad) * scale;
  final s = math.sin(angleRad) * scale;
  final tToCenter = ArHomography.fromList([1, 0, -cx, 0, 1, -cy, 0, 0, 1]);
  final core = ArHomography.fromList([c, -s, tx, s, c, ty, p1, p2, 1]);
  final tBack = ArHomography.fromList([1, 0, cx, 0, 1, cy, 0, 0, 1]);
  return tBack.multiply(core).multiply(tToCenter);
}

Float32List _perspectiveMat4({
  required double fovYRad,
  required double aspect,
  double near = 0.05,
  double far = 20.0,
}) {
  final f = 1.0 / math.tan(fovYRad * 0.5);
  final nf = 1.0 / (near - far);
  return Float32List.fromList([
    f / aspect, 0, 0, 0, //
    0, f, 0, 0, //
    0, 0, (far + near) * nf, -1, //
    0, 0, (2 * far * near) * nf, 0, //
  ]);
}

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    debugXrHeadsetOverride = null;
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
        debugXrHeadsetOverride = false;
        expect(ArGate.isSupportedPlatform(), isFalse);
        expect(ArGate.matches('argame'), isFalse);
      }
    });

    test('PICO 4 Browser（Linux UA 扱い）の XR ヘッドセットは許可し通常 PC UA は拒否する', () {
      const pico4Ua =
          'Mozilla/5.0 (X11; Linux x86_64; PICO 4 OS5.9.2 like Quest) '
          'AppleWebKit/537.36 (KHTML, like Gecko) PicoBrowser/2.1.0 '
          'Chrome/120.0.0.0 Mobile VR Safari/537.36 OculusBrowser/7.0';
      const desktopLinuxUa =
          'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
          '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';
      const macChromeUa =
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
          'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

      expect(isXrHeadsetUserAgent(pico4Ua), isTrue);
      expect(isXrHeadsetUserAgent(desktopLinuxUa), isFalse);
      expect(isXrHeadsetUserAgent(macChromeUa), isFalse);

      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      debugXrHeadsetOverride = true;
      expect(ArGate.isSupportedPlatform(), isTrue);
      expect(ArGate.matches('argame'), isTrue);
    });
  });

  group('ArHomography', () {
    test('外れ値25%混入の透視変換点群から RANSAC+IRLS で 0.5px 未満の誤差で復元する', () {
      const size = Size(160, 240);
      final gt = _makeTestHomography(
        cx: 80,
        cy: 120,
        tx: 11.5,
        ty: -8.2,
        angleRad: 0.14,
        scale: 1.06,
        p1: 0.00022,
        p2: -0.00018,
      );

      final rng = math.Random(99);
      final src = <Offset>[];
      final dst = <Offset>[];
      for (var i = 0; i < 40; i++) {
        final p = Offset(20 + rng.nextDouble() * 120, 24 + rng.nextDouble() * 192);
        src.add(p);
        if (i < 10) {
          // 25% の外れ値
          dst.add(Offset(rng.nextDouble() * 160, rng.nextDouble() * 240));
        } else {
          final q = gt.project(p)!;
          dst.add(q + Offset((rng.nextDouble() - 0.5) * 0.4, (rng.nextDouble() - 0.5) * 0.4));
        }
      }

      final est = estimateHomographyRansac(
        src: src,
        dst: dst,
        frameSize: size,
        thresholdPx: 1.6,
        minInliers: 20,
      );
      expect(est, isNotNull);
      expect(est!.inliers.length, greaterThanOrEqualTo(28));

      var maxErr = 0.0;
      for (final probe in const [
        Offset(40, 60),
        Offset(120, 60),
        Offset(80, 120),
        Offset(40, 180),
        Offset(120, 180),
      ]) {
        final err = (est.homography.project(probe)! - gt.project(probe)!).distance;
        if (err > maxErr) maxErr = err;
      }
      expect(maxErr, lessThan(0.5));
    });

    test('純回転ホモグラフィは 3D 姿勢投影と一致し、反転行列は棄却される', () {
      const size = Size(160, 240);
      final p1 = ArPose.fromYawPitchRoll(yaw: 0, pitch: -0.5);
      final p2 = ArPose.fromYawPitchRoll(yaw: 0.18, pitch: -0.42, roll: 0.08);
      final hRot = rotationHomographyFromPoses(
        fromPose: p1,
        toPose: p2,
        frameSize: size,
      );

      const worldPt = ArVec3(0.25, -0.8, -1.5);
      final s1 = projectWorldPoint(worldPt, p1, size)!;
      final s2 = projectWorldPoint(worldPt, p2, size)!;
      final s2FromH = hRot.project(s1)!;
      expect((s2FromH - s2).distance, lessThan(0.05));

      // 左右反転行列は物理的に不正として弾かれる
      final flipped = ArHomography.fromList([-1, 0, 160, 0, 1, 0, 0, 0, 1]);
      expect(flipped.isPhysicallyValid(size), isFalse);
    });

    test('外れ値30%混入でも 4-DOF 相似変換 RANSAC が 0.5px 未満で復元する', () {
      const size = Size(108, 162);
      final gt = _makeTestHomography(
        cx: 54,
        cy: 81,
        tx: 9.5,
        ty: -6.8,
        angleRad: 0.16,
        scale: 1.08,
      );

      final rng = math.Random(101);
      final src = <Offset>[];
      final dst = <Offset>[];
      for (var i = 0; i < 30; i++) {
        final p = Offset(14 + rng.nextDouble() * 80, 18 + rng.nextDouble() * 126);
        src.add(p);
        if (i < 9) {
          dst.add(Offset(rng.nextDouble() * 108, rng.nextDouble() * 162));
        } else {
          final q = gt.project(p)!;
          dst.add(
            q +
                Offset(
                  (rng.nextDouble() - 0.5) * 0.35,
                  (rng.nextDouble() - 0.5) * 0.35,
                ),
          );
        }
      }

      final est = estimateSimilarityRansac(
        src: src,
        dst: dst,
        frameSize: size,
        thresholdPx: 1.8,
        minInliers: 6,
      );
      expect(est, isNotNull);
      expect(est!.inliers.length, greaterThanOrEqualTo(20));

      var maxErr = 0.0;
      for (final probe in const [
        Offset(28, 40),
        Offset(80, 40),
        Offset(54, 81),
        Offset(28, 122),
        Offset(80, 122),
      ]) {
        final err = (est.homography.project(probe)! - gt.project(probe)!).distance;
        if (err > maxErr) maxErr = err;
      }
      expect(maxErr, lessThan(0.5));
    });
  });

  group('ArSpatial (WebXR 4×4 投影)', () {
    test('ARCore の 4×4 行列から 3×3 スポットと上向き法線を正確に投影する', () {
      const viewport = Size(400, 800);
      final proj = _perspectiveMat4(
        fovYRad: math.pi / 3,
        aspect: viewport.width / viewport.height,
      );
      // カメラは原点で -Z 方向を向く恒等ビュー
      final view = Float32List.fromList([
        1, 0, 0, 0, //
        0, 1, 0, 0, //
        0, 0, 1, 0, //
        0, 0, 0, 1, //
      ]);
      // 机面アンカーがカメラ前方 1.2m・下 0.3m にある
      final anchor = Float32List.fromList([
        1, 0, 0, 0, //
        0, 1, 0, 0, //
        0, 0, 1, 0, //
        0, -0.3, -1.2, 1, //
      ]);

      final center = projectSpotWithXrMatrices(
        index: 4,
        viewMatrix: view,
        projectionMatrix: proj,
        anchorMatrix: anchor,
        viewport: viewport,
      );
      expect(center.isInFront, isTrue);
      expect(center.isOnScreen, isTrue);
      expect(center.screenPos.dx, closeTo(200, 0.5));
      expect(center.screenPos.dy, greaterThan(400));
      // 机面から鉛直上向き（画面上は負の Y 方向）
      expect(center.upAxis.dy, lessThan(-15));

      final corners = projectXrBoardCorners(
        viewMatrix: view,
        projectionMatrix: proj,
        anchorMatrix: anchor,
        viewport: viewport,
      );
      expect(corners, isNotNull);
      expect(corners!.length, 4);
    });

    test('VIO ホモグラフィから構築したスマホ 3D 行列は盤面中心が 1px 未満で一致し正規直交基底を保つ', () {
      const sampleSize = Size(108, 162);
      const viewport = Size(390, 844);
      final h = _makeTestHomography(
        cx: 54,
        cy: 81,
        tx: 6.5,
        ty: -4.2,
        angleRad: 0.12,
        scale: 1.08,
      );
      final pose = ArPose.fromYawPitchRoll(yaw: 0.1, pitch: -0.72, roll: 0.04);

      for (final testPose in <ArPose?>[null, pose]) {
        final mats = buildMobile3dMatricesFromHomography(
          homography: h,
          sampleSize: sampleSize,
          viewport: viewport,
          pose: testPose,
        );
        expect(mats, isNotNull);

        // 盤面行列の回転成分が右手系の正規直交基底であること
        final b = mats!.boardMatrix;
        final xAxis = ArVec3(b[0], b[1], b[2]);
        final yAxis = ArVec3(b[4], b[5], b[6]);
        final zAxis = ArVec3(b[8], b[9], b[10]);
        expect(xAxis.length, closeTo(1.0, 1e-4));
        expect(yAxis.length, closeTo(1.0, 1e-4));
        expect(zAxis.length, closeTo(1.0, 1e-4));
        expect(xAxis.dot(yAxis).abs(), lessThan(1e-4));
        expect(yAxis.dot(zAxis).abs(), lessThan(1e-4));
        expect(zAxis.dot(xAxis).abs(), lessThan(1e-4));
        expect(xAxis.cross(yAxis).dot(zAxis), closeTo(1.0, 1e-4));
        // 机法線は画面上向きかつカメラ手前側を向くこと
        expect(yAxis.y, greaterThan(0.15));
        expect(yAxis.z, greaterThan(0.30));

        // 中央スポット（index 4）の 3D 投影位置がホモグラフィ投影と 1px 未満で一致すること
        final from2d = projectSpotWithHomography(
          index: 4,
          homography: h,
          sampleSize: sampleSize,
          viewport: viewport,
          pose: testPose,
        );
        final from3d = projectSpotWithXrMatrices(
          index: 4,
          viewMatrix: mats.viewMatrix,
          projectionMatrix: mats.projectionMatrix,
          anchorMatrix: mats.boardMatrix,
          viewport: viewport,
        );
        expect(from3d.isInFront, isTrue);
        expect((from3d.screenPos - from2d.screenPos).distance, lessThan(1.0));

        // 全 9 スポットが前方に正しく投影されること
        for (var i = 0; i < 9; i++) {
          final p = projectSpotWithXrMatrices(
            index: i,
            viewMatrix: mats.viewMatrix,
            projectionMatrix: mats.projectionMatrix,
            anchorMatrix: mats.boardMatrix,
            viewport: viewport,
          );
          expect(p.isInFront, isTrue);
          expect(p.isOnScreen, isTrue);
        }
      }
    });
  });

  group('ArSurfaceTracker (iPhone最適化 VIO 4段階トラッカー)', () {
    test('108×162 低コントラスト机で高速スキャン→ゼロドリフト→タップ揺れ耐性→再検出が動作する', () {
      const w = 108;
      const h = 162;
      const sampleSize = Size(108, 162);
      final tracker = ArSurfaceTracker();
      final basePose = ArPose.fromYawPitchRoll(yaw: 0, pitch: -0.6);
      final baseLuma = _renderWarpedDesk(
        width: w,
        height: h,
        refToLive: ArHomography.identity(),
        contrastScale: 0.7,
        noiseAmplitude: 3,
        noiseSeed: 7,
      );

      // Stage 1: 3 フレーム以内で事前スキャン完了・R0 ロック
      late ArScanStatus scanStatus;
      for (var i = 0; i < 3; i++) {
        scanStatus = tracker.processScanFrame(
          ArFrameSample(width: w, height: h, luma: baseLuma, pose: basePose),
        );
        if (scanStatus.isComplete) break;
      }
      expect(scanStatus.isComplete, isTrue);
      expect(tracker.state, ArTrackingState.locked);
      expect(scanStatus.featureCount, greaterThanOrEqualTo(14));

      // Stage 2 + 3: 移動・回転・明度変化を経由して元視点へ戻る（ゼロドリフト検証）
      final motionSteps = <ArHomography>[
        for (var k = 1; k <= 5; k++)
          _makeTestHomography(
            cx: 54,
            cy: 81,
            tx: k * 1.8,
            ty: -k * 1.3,
            angleRad: k * 0.025,
            scale: 1.0 + k * 0.012,
          ),
        for (var k = 4; k >= 0; k--)
          _makeTestHomography(
            cx: 54,
            cy: 81,
            tx: k * 1.8,
            ty: -k * 1.3,
            angleRad: k * 0.025,
            scale: 1.0 + k * 0.012,
          ),
      ];

      var fakeMs = 1000;
      late ArTrackUpdate lastUpdate;
      for (var i = 0; i < motionSteps.length; i++) {
        fakeMs += 33;
        final gt = motionSteps[i];
        final frame = ArFrameSample(
          width: w,
          height: h,
          luma: _renderWarpedDesk(
            width: w,
            height: h,
            refToLive: gt,
            brightnessOffset: (i % 3) * 10,
            contrastScale: 0.7,
            noiseAmplitude: 3,
            noiseSeed: 20 + i,
          ),
          pose: basePose,
        );
        lastUpdate = tracker.processTrackFrame(frame, nowMs: fakeMs);
        expect(lastUpdate.state, ArTrackingState.locked);
      }

      // 元視点（Identity）へ戻ったときの 9 点誤差が 1.0px 未満
      final finalH = lastUpdate.homography!;
      for (var i = 0; i < 9; i++) {
        final row = (i ~/ 3) - 1;
        final col = (i % 3) - 1;
        final pt = Offset(54 + col * 18.0, 86 + row * 13.0);
        final err = (finalH.project(pt)! - pt).distance;
        expect(err, lessThan(1.0));
      }

      // タップ振動による 2 フレーム連続の瞬間ブレでは即座に lost にならず追従継続する
      final black = Uint8List(w * h);
      for (var i = 0; i < 2; i++) {
        fakeMs += 33;
        final joltUpdate = tracker.processTrackFrame(
          ArFrameSample(width: w, height: h, luma: black, pose: basePose),
          nowMs: fakeMs,
        );
        expect(joltUpdate.state, ArTrackingState.locked);
      }
      fakeMs += 33;
      final afterJolt = tracker.processTrackFrame(
        ArFrameSample(width: w, height: h, luma: baseLuma, pose: basePose),
        nowMs: fakeMs,
      );
      expect(afterJolt.state, ArTrackingState.locked);

      // IMU 事前予測ありの急回転でもロストせず追従
      fakeMs += 33;
      final fastPose = basePose.rotatedAroundWorldUp(0.11);
      final fastH = rotationHomographyFromPoses(
        fromPose: basePose,
        toPose: fastPose,
        frameSize: sampleSize,
      );
      final fastUpdate = tracker.processTrackFrame(
        ArFrameSample(
          width: w,
          height: h,
          luma: _renderWarpedDesk(
            width: w,
            height: h,
            refToLive: fastH,
            contrastScale: 0.7,
            noiseAmplitude: 2,
            noiseSeed: 77,
          ),
          pose: fastPose,
        ),
        nowMs: fakeMs,
      );
      expect(fastUpdate.state, ArTrackingState.locked);
      final fastErr =
          (fastUpdate.homography!.project(const Offset(54, 81))! -
                  fastH.project(const Offset(54, 81))!)
              .distance;
      expect(fastErr, lessThan(1.8));

      // Stage 4: 6 フレーム連続の遮蔽で lost になり、再び机フレームを映すと L1 rBRIEF で復帰
      ArTrackUpdate? lostUpdate;
      for (var i = 0; i < 6; i++) {
        fakeMs += 33;
        lostUpdate = tracker.processTrackFrame(
          ArFrameSample(width: w, height: h, luma: black, pose: basePose),
          nowMs: fakeMs,
        );
      }
      expect(lostUpdate!.state, ArTrackingState.lost);
      expect(tracker.state, ArTrackingState.lost);

      fakeMs += 150;
      final relocGt = _makeTestHomography(
        cx: 54,
        cy: 81,
        tx: -5.0,
        ty: 4.0,
        angleRad: -0.05,
      );
      final relocUpdate = tracker.processTrackFrame(
        ArFrameSample(
          width: w,
          height: h,
          luma: _renderWarpedDesk(
            width: w,
            height: h,
            refToLive: relocGt,
            contrastScale: 0.7,
          ),
          pose: basePose,
        ),
        nowMs: fakeMs,
      );
      expect(relocUpdate.state, ArTrackingState.locked);
      expect(relocUpdate.homography, isNotNull);
      final relocErr =
          (relocUpdate.homography!.project(const Offset(54, 81))! -
                  relocGt.project(const Offset(54, 81))!)
              .distance;
      expect(relocErr, lessThan(1.8));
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
        expect(find.text('スキャンを開始'), findsOneWidget);
        expect(find.text('姿勢追従モード'), findsNothing);
        expect(find.text('このまま配置'), findsNothing);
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

  group('ArView 画面（スキャン→開始→ロスト一時停止→復帰→終了）', () {
    testWidgets('視点追従モード無しでスキャン完了後に開始し、ロスト中はタイマー一時停止して復帰後に終了する', (
      tester,
    ) async {
      final core = ArCore(random: math.Random(7));
      ArFrameCallback? frameSink;

      await tester.pumpWidget(
        MaterialApp(
          home: ArView(
            core: core,
            sensor: _FakeArSensor(),
            xrSession: _FakeXrSession(supported: false),
            cameraViewOverride: const SizedBox.expand(),
            onBindFrameSink: (sink) => frameSink = sink,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 視点追従・スキップ配置が存在しないこと
      expect(find.text('姿勢追従モード'), findsNothing);
      expect(find.text('このまま配置'), findsNothing);
      expect(find.text('スキャンを開始'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'スキャンを開始'));
      await tester.pumpAndSettle();
      expect(find.text('机・床をスキャン中'), findsOneWidget);
      expect(find.textContaining('4つの枠'), findsNothing);

      // 特徴のある机フレームを流し込んでスキャン完了させる
      const w = 108;
      const h = 162;
      final deskLuma = _renderWarpedDesk(
        width: w,
        height: h,
        refToLive: ArHomography.identity(),
      );
      for (var i = 0; i < 3; i++) {
        frameSink!(deskLuma, w, h);
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(find.text('スタート'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'スタート'));
      await tester.pump();
      expect(core.phase, ArPhase.running);

      // 少し進めてから 6 フレーム連続の遮蔽フレームでロストさせる
      await tester.pump(const Duration(milliseconds: 500));
      final black = Uint8List(w * h);
      for (var i = 0; i < 6; i++) {
        frameSink!(black, w, h);
        await tester.pump();
      }
      expect(find.text('再検出中…'), findsOneWidget);

      // ロスト中はタイマーが一時停止することを確認
      final pausedTime = core.timeRemaining;
      await tester.pump(const Duration(milliseconds: 1000));
      expect(core.timeRemaining, closeTo(pausedTime, 0.05));

      // 机フレームへ復帰させると自動再開し、45秒経過で終了画面が出る
      frameSink!(deskLuma, w, h);
      await tester.pump();
      expect(find.text('再検出中…'), findsNothing);

      for (var i = 0; i < 480; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (core.phase == ArPhase.finished) break;
      }
      await tester.pumpAndSettle();

      expect(core.phase, ArPhase.finished);
      expect(find.text('TIME UP!'), findsOneWidget);
      expect(find.text('もう一度'), findsOneWidget);
    });
  });

  group('ArMrEngine (PICO 4 ステレオ MR 空間ロジック)', () {
    test('水平化配置行列は常に +Y が鉛直上向きでユーザー方向を向く', () {
      const origin = ArVec3(0.0, 0.75, -1.0);
      const viewer = ArVec3(0.4, 1.55, 0.2);
      final mat = ArMrEngine.buildLevelBoardMatrix(
        origin: origin,
        viewerPos: viewer,
      );

      // +Y 軸は完全に鉛直上向き (0, 1, 0)
      expect(mat[4], closeTo(0.0, 1e-6));
      expect(mat[5], closeTo(1.0, 1e-6));
      expect(mat[6], closeTo(0.0, 1e-6));
      // +Z 軸は水平かつユーザー側（+X, +Z 方向）を向く
      expect(mat[9], closeTo(0.0, 1e-6));
      expect(mat[8], greaterThan(0.0));
      expect(mat[10], greaterThan(0.0));

      // world <-> local 変換が可逆であること
      const probe = ArVec3(0.14, 0.08, -0.14);
      final worldPt = ArMrEngine.boardToWorldPoint(mat, probe);
      final back = ArMrEngine.worldToBoardPoint(mat, worldPt);
      expect((back - probe).length, lessThan(1e-5));
    });

    test('配置→3Dスタート→物理ハンマー接触（二重判定防止）→レーザー撃破→再配置→終了が動作する', () {
      final core = ArCore(random: math.Random(12));
      final engine = ArMrEngine(core: core);
      const viewerPos = ArVec3(0.0, 1.5, 0.0);
      const viewerFwd = ArVec3(0.0, 0.0, -1.0);

      // 1. 実空間 Hit-Test で机位置 (0, 0.8, -0.9) に配置プレビュー→トリガーでロック
      final hitMat = Float32List.fromList([
        1, 0, 0, 0, //
        0, 1, 0, 0, //
        0, 0, 1, 0, //
        0.0, 0.8, -0.9, 1, //
      ]);
      final controllerIdle = const ArMrControllerPose(
        handIndex: 1,
        rayOrigin: ArVec3(0.2, 1.1, -0.2),
        rayDir: ArVec3(0.0, -0.2, -0.98),
      );
      engine.updateFrame(
        dtSeconds: 1 / 72,
        viewerPos: viewerPos,
        viewerForward: viewerFwd,
        controllers: [controllerIdle],
        hitPoseMatrix: hitMat,
      );
      expect(engine.stage, ArMrStage.placing);
      expect(engine.hasSurfaceHit, isTrue);

      final lockRes = engine.handleSelect(1);
      expect(lockRes.result, ArMrSelectResult.lockedBoard);
      expect(lockRes.haptic, isNotNull);
      expect(engine.stage, ArMrStage.ready);

      // 2. 3D パネル中央の「スタート」ボタンをレーザーで狙ってトリガー押下
      final boardMat = engine.boardMatrix!;
      final startBtnLocal = ArVec3(
        0.01,
        ArMrEngine.panelCenterLocal.y - ArMrEngine.panelHeight * 0.28 * math.cos(ArMrEngine.panelTiltRad),
        ArMrEngine.panelCenterLocal.z + ArMrEngine.panelHeight * 0.28 * math.sin(ArMrEngine.panelTiltRad),
      );
      final startBtnWorld = ArMrEngine.boardToWorldPoint(boardMat, startBtnLocal);
      const handOrigin = ArVec3(0.0, 1.1, -0.1);
      final aimStart = ArMrControllerPose(
        handIndex: 1,
        rayOrigin: handOrigin,
        rayDir: (startBtnWorld - handOrigin).normalized(),
      );
      final hoverStart = engine.updateFrame(
        dtSeconds: 1 / 72,
        viewerPos: viewerPos,
        viewerForward: viewerFwd,
        controllers: [aimStart],
      );
      expect(hoverStart.hoveredAction, ArMrPanelAction.start);

      final startRes = engine.handleSelect(1);
      expect(startRes.result, ArMrSelectResult.started);
      expect(engine.stage, ArMrStage.running);

      // 3. スポット 4（中央）をアクティブにして物理ハンマー先端で叩く
      final spot4 = core.spots[4]
        ..kind = ArSpotKind.standard
        ..state = ArSpotState.active
        ..progress = 1.0
        ..holdDuration = 2.0;
      final spot4TopWorld = ArMrEngine.boardToWorldPoint(
        boardMat,
        const ArVec3(0.0, 0.06, 0.0),
      );
      // malletTipPos = gripPos + gripForward * 0.14 が spot4TopWorld に一致するよう配置
      final malletHitController = ArMrControllerPose(
        handIndex: 1,
        rayOrigin: handOrigin,
        rayDir: const ArVec3(0, 0, -1),
        gripPos: spot4TopWorld - const ArVec3(0, 0, -ArMrEngine.malletTipOffsetMeters),
        gripForward: const ArVec3(0, 0, -1),
      );
      final hitOut = engine.updateFrame(
        dtSeconds: 1 / 72,
        viewerPos: viewerPos,
        viewerForward: viewerFwd,
        controllers: [malletHitController],
      );
      expect(spot4.state, ArSpotState.hit);
      expect(core.score, 10);
      expect(hitOut.haptics, hasLength(1));

      // 同じ位置に留まり続けても二重ヒットしないこと
      spot4
        ..state = ArSpotState.active
        ..progress = 1.0;
      final lingerOut = engine.updateFrame(
        dtSeconds: 1 / 72,
        viewerPos: viewerPos,
        viewerForward: viewerFwd,
        controllers: [malletHitController],
      );
      expect(lingerOut.haptics, isEmpty);
      expect(core.score, 10);

      // 4. レーザー＋トリガーでボーナススポット 0 を撃破
      final spot0 = core.spots[0]
        ..kind = ArSpotKind.bonus
        ..state = ArSpotState.active
        ..progress = 1.0
        ..holdDuration = 2.0;
      final spot0Center = ArMrEngine.spotLocalCenter(0) + const ArVec3(0, 0.06, 0);
      final spot0World = ArMrEngine.boardToWorldPoint(boardMat, spot0Center);
      final laserAim = ArMrControllerPose(
        handIndex: 0,
        rayOrigin: handOrigin,
        rayDir: (spot0World - handOrigin).normalized(),
      );
      final laserHover = engine.updateFrame(
        dtSeconds: 1 / 72,
        viewerPos: viewerPos,
        viewerForward: viewerFwd,
        controllers: [laserAim],
      );
      expect(laserHover.hoveredSpotIndex, 0);

      final laserSelect = engine.handleSelect(0);
      expect(laserSelect.result, ArMrSelectResult.hitSpot);
      expect(spot0.state, ArSpotState.hit);
      expect(core.score, 40);
      expect(laserSelect.haptic!.intensity, greaterThan(0.9));

      // 5. グリップ（squeeze）で再配置へ戻れること
      final sqPulse = engine.handleSqueeze(1);
      expect(sqPulse, isNotNull);
      expect(engine.stage, ArMrStage.placing);
    });

    testWidgets('XR ヘッドセット環境では ArView がステレオ MR 起動UIを表示しカメラ起動しない', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      debugXrHeadsetOverride = true;
      try {
        final fakeMr = _FakeMrSession(startResult: true);
        await tester.pumpWidget(
          MaterialApp(
            home: ArView(
              core: ArCore(random: math.Random(5)),
              sensor: _FakeArSensor(),
              xrSession: _FakeXrSession(supported: false),
              mrSession: fakeMr,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ArCameraView), findsNothing);
        expect(find.text('MR を開始'), findsOneWidget);
        expect(find.text('姿勢追従モード'), findsNothing);

        await tester.tap(find.widgetWithText(FilledButton, 'MR を開始'));
        await tester.pumpAndSettle();
        expect(fakeMr.startCount, 1);
        expect(find.text('MR を終了'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
        debugXrHeadsetOverride = null;
      }
    });
  });
}
