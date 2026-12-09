import 'dart:math' as math;

/// 進行フェーズ。
enum ArPhase { ready, running, finished }

/// 出現対象の種類。
enum ArSpotKind { standard, bonus, blocked }

/// 各スポットの状態。
enum ArSpotState { idle, rising, active, hit, falling }

/// 平面アンカー上の各スポット状態。
class ArSpot {
  ArSpot({
    required this.index,
    this.state = ArSpotState.idle,
    this.kind = ArSpotKind.standard,
    this.progress = 0,
    this.stateElapsed = 0,
    this.holdDuration = 1.0,
  });

  final int index;
  ArSpotState state;
  ArSpotKind kind;
  double progress;
  double stateElapsed;
  double holdDuration;

  bool get isTargetable =>
      (state == ArSpotState.rising || state == ArSpotState.active) &&
      progress >= 0.2;
}

/// ヒット時のフローティング表示。
class ArSpotEffect {
  ArSpotEffect({
    required this.spotIndex,
    required this.label,
    required this.isPositive,
    required this.isBonus,
    this.elapsed = 0,
  });

  final int spotIndex;
  final String label;
  final bool isPositive;
  final bool isBonus;
  double elapsed;

  static const double durationSeconds = 0.65;

  double get opacity => (1.0 - (elapsed / durationSeconds)).clamp(0.0, 1.0);
}

/// タップ判定結果。
class ArTapOutcome {
  const ArTapOutcome({
    required this.matched,
    required this.deltaScore,
    required this.kind,
    required this.combo,
  });

  final bool matched;
  final int deltaScore;
  final ArSpotKind? kind;
  final int combo;
}

/// AR 空間ロジック本体（メモリ内完結・外部通信なし）。
class ArCore {
  ArCore({math.Random? random}) : _random = random ?? math.Random() {
    _initSpots();
  }

  static const int spotCount = 9;
  static const double sessionDurationSeconds = 45.0;
  static const double _riseDuration = 0.18;
  static const double _hitDuration = 0.28;
  static const double _fallDuration = 0.16;

  final math.Random _random;

  ArPhase phase = ArPhase.ready;
  int score = 0;
  int combo = 0;
  int maxCombo = 0;
  int hits = 0;
  int misses = 0;
  int blockedHits = 0;
  double timeRemaining = sessionDurationSeconds;
  double _spawnCooldown = 0.35;

  final List<ArSpot> spots = [];
  final List<ArSpotEffect> effects = [];

  double get accuracy {
    final total = hits + misses;
    return total == 0 ? 0.0 : hits / total;
  }

  String get rank {
    if (score >= 450) return 'S';
    if (score >= 280) return 'A';
    if (score >= 140) return 'B';
    return 'C';
  }

  void _initSpots() {
    spots
      ..clear()
      ..addAll([for (var i = 0; i < spotCount; i++) ArSpot(index: i)]);
  }

  void _resetCounters() {
    score = 0;
    combo = 0;
    maxCombo = 0;
    hits = 0;
    misses = 0;
    blockedHits = 0;
    timeRemaining = sessionDurationSeconds;
    _spawnCooldown = 0.35;
    effects.clear();
    for (final spot in spots) {
      spot.state = ArSpotState.idle;
      spot.kind = ArSpotKind.standard;
      spot.progress = 0;
      spot.stateElapsed = 0;
    }
  }

  void start() {
    _resetCounters();
    phase = ArPhase.running;
  }

  void resetToReady() {
    _resetCounters();
    phase = ArPhase.ready;
  }

  void tick(double dtSeconds) {
    if (phase != ArPhase.running || dtSeconds <= 0) return;
    final dt = dtSeconds.clamp(0.0, 0.1);

    for (final effect in effects) {
      effect.elapsed += dt;
    }
    effects.removeWhere((e) => e.elapsed >= ArSpotEffect.durationSeconds);

    timeRemaining -= dt;
    if (timeRemaining <= 0) {
      timeRemaining = 0;
      phase = ArPhase.finished;
      return;
    }

    for (final spot in spots) {
      switch (spot.state) {
        case ArSpotState.idle:
          break;
        case ArSpotState.rising:
          spot.progress += dt / _riseDuration;
          if (spot.progress >= 1.0) {
            spot.progress = 1.0;
            spot.state = ArSpotState.active;
            spot.stateElapsed = 0;
          }
        case ArSpotState.active:
          spot.stateElapsed += dt;
          if (spot.stateElapsed >= spot.holdDuration) {
            spot.state = ArSpotState.falling;
            spot.stateElapsed = 0;
            if (spot.kind != ArSpotKind.blocked) {
              misses++;
              combo = 0;
            }
          }
        case ArSpotState.hit:
          spot.stateElapsed += dt;
          if (spot.stateElapsed >= _hitDuration) {
            spot.state = ArSpotState.idle;
            spot.progress = 0;
            spot.stateElapsed = 0;
          }
        case ArSpotState.falling:
          spot.progress -= dt / _fallDuration;
          if (spot.progress <= 0) {
            spot.progress = 0;
            spot.state = ArSpotState.idle;
            spot.stateElapsed = 0;
          }
      }
    }

    final difficulty = (1.0 - (timeRemaining / sessionDurationSeconds)).clamp(
      0.0,
      1.0,
    );
    _spawnCooldown -= dt;
    if (_spawnCooldown <= 0) {
      _trySpawn(difficulty);
      final interval = 0.95 - 0.53 * difficulty;
      _spawnCooldown = interval * (0.85 + _random.nextDouble() * 0.3);
    }
  }

  void _trySpawn(double difficulty) {
    final activeCount = spots.where((s) => s.state != ArSpotState.idle).length;
    final maxActive = 2 + (difficulty * 2).round();
    if (activeCount >= maxActive) return;

    final idle = [
      for (final spot in spots)
        if (spot.state == ArSpotState.idle) spot,
    ];
    if (idle.isEmpty) return;

    final target = idle[_random.nextInt(idle.length)];
    final roll = _random.nextDouble();
    final ArSpotKind kind;
    final double holdDuration;
    if (roll < 0.16) {
      kind = ArSpotKind.bonus;
      holdDuration = 0.90 - 0.40 * difficulty;
    } else if (roll < 0.32) {
      kind = ArSpotKind.blocked;
      holdDuration = 1.20 - 0.45 * difficulty;
    } else {
      kind = ArSpotKind.standard;
      holdDuration = 1.35 - 0.63 * difficulty;
    }

    target.kind = kind;
    target.state = ArSpotState.rising;
    target.progress = 0.01;
    target.stateElapsed = 0;
    target.holdDuration = holdDuration;
  }

  ArTapOutcome tapSpot(int spotIndex) {
    if (phase != ArPhase.running ||
        spotIndex < 0 ||
        spotIndex >= spots.length) {
      return ArTapOutcome(
        matched: false,
        deltaScore: 0,
        kind: null,
        combo: combo,
      );
    }
    final spot = spots[spotIndex];
    if (!spot.isTargetable) {
      return ArTapOutcome(
        matched: false,
        deltaScore: 0,
        kind: null,
        combo: combo,
      );
    }

    spot.state = ArSpotState.hit;
    spot.stateElapsed = 0;

    if (spot.kind == ArSpotKind.blocked) {
      combo = 0;
      blockedHits++;
      const delta = -15;
      score = math.max(0, score + delta);
      effects.add(
        ArSpotEffect(
          spotIndex: spotIndex,
          label: '$delta',
          isPositive: false,
          isBonus: false,
        ),
      );
      return ArTapOutcome(
        matched: true,
        deltaScore: delta,
        kind: spot.kind,
        combo: combo,
      );
    }

    combo++;
    hits++;
    maxCombo = math.max(maxCombo, combo);
    final base = spot.kind == ArSpotKind.bonus ? 30 : 10;
    final bonus = combo >= 3 ? math.min(combo - 1, 5) * 2 : 0;
    final delta = base + bonus;
    score += delta;

    final label = combo >= 3 ? '+$delta  x$combo' : '+$delta';
    effects.add(
      ArSpotEffect(
        spotIndex: spotIndex,
        label: label,
        isPositive: true,
        isBonus: spot.kind == ArSpotKind.bonus,
      ),
    );
    return ArTapOutcome(
      matched: true,
      deltaScore: delta,
      kind: spot.kind,
      combo: combo,
    );
  }
}
