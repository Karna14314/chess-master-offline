// App-wide constants for ChessMaster Offline

import 'dart:math';

class AppConstants {
  AppConstants._();

  // App Info
  static const String appName = 'ChessMaster Offline';
  static const String appVersion = '1.0.0';

  // Engine Memory Settings (kept identical to avoid transposition-table reallocations)
  static const int livePlayHashMb = 16;
  static const int analysisHashMb = 16;

  // Difficulty Levels
  //
  // UCI_Elo values map to Stockfish's UCI_LimitStrength range (1320–3190).
  // Each level is at least 80 ELO apart so Stockfish plays distinctly differently.
  //
  // Stockfish UCI_Elo key facts:
  //   - Minimum: 1320 (plays weakly, blunders frequently)
  //   - Maximum: 3190 (full strength within limits)
  //   - Values below 1320 are treated as 1320 (no differentiation at very low end)
  //
  // Depth controls "go depth N". Think time controls minimum search time.
  static const List<DifficultyLevel> difficultyLevels = [
    DifficultyLevel(
      level: 1,
      elo: 1320,
      depth: 1,
      thinkTimeMs: 300,
      name: 'Beginner',
    ),
    DifficultyLevel(
      level: 2,
      elo: 1400,
      depth: 3,
      thinkTimeMs: 500,
      name: 'Novice',
    ),
    DifficultyLevel(
      level: 3,
      elo: 1500,
      depth: 5,
      thinkTimeMs: 700,
      name: 'Casual',
    ),
    DifficultyLevel(
      level: 4,
      elo: 1600,
      depth: 8,
      thinkTimeMs: 1000,
      name: 'Intermediate',
    ),
    DifficultyLevel(
      level: 5,
      elo: 1700,
      depth: 10,
      thinkTimeMs: 1200,
      name: 'Club Player',
    ),
    DifficultyLevel(
      level: 6,
      elo: 1850,
      depth: 12,
      thinkTimeMs: 1500,
      name: 'Advanced',
    ),
    DifficultyLevel(
      level: 7,
      elo: 2000,
      depth: 14,
      thinkTimeMs: 1800,
      name: 'Expert',
    ),
    DifficultyLevel(
      level: 8,
      elo: 2200,
      depth: 18,
      thinkTimeMs: 2000,
      name: 'Master',
    ),
    DifficultyLevel(
      level: 9,
      elo: 2500,
      depth: 20,
      thinkTimeMs: 2200,
      name: 'Grandmaster',
    ),
    DifficultyLevel(
      level: 10,
      elo: 2800,
      depth: 22,
      thinkTimeMs: 2500,
      name: 'Maximum',
    ),
  ];

  // Timer Presets
  static const List<TimeControl> timeControls = [
    TimeControl(name: 'No Timer', minutes: 0, increment: 0),
    TimeControl(name: '1+0 Bullet', minutes: 1, increment: 0),
    TimeControl(name: '2+1 Bullet', minutes: 2, increment: 1),
    TimeControl(name: '3+0 Blitz', minutes: 3, increment: 0),
    TimeControl(name: '3+2 Blitz', minutes: 3, increment: 2),
    TimeControl(name: '5+0 Blitz', minutes: 5, increment: 0),
    TimeControl(name: '5+3 Blitz', minutes: 5, increment: 3),
    TimeControl(name: '10+0 Rapid', minutes: 10, increment: 0),
    TimeControl(name: '15+10 Rapid', minutes: 15, increment: 10),
    TimeControl(name: '30+0 Classical', minutes: 30, increment: 0),
    TimeControl(name: '30+20 Classical', minutes: 30, increment: 20),
  ];

  // Game Constants
  static const int maxHintsPerGame = 3;
  static const int maxUndosPerGame = -1; // -1 = unlimited

  // Animation Durations
  static const Duration moveAnimationFast = Duration(milliseconds: 100);
  static const Duration moveAnimationMedium = Duration(milliseconds: 200);
  static const Duration moveAnimationSlow = Duration(milliseconds: 400);

  // Board
  static const double boardPadding = 8.0;
  static const double pieceScale = 0.85;

  // Analysis — depth 12 for live play (responsive), depth 10 for batch
  // (fast enough for <10s full-game analysis with carry-forward).
  static const int analysisDepth = 12;
  static const int topEngineLinesCount = 3;

  /// Search depth for the full-game batch pass.
  ///
  /// Measured on-device over a 24-ply game (real engine, one search per ply
  /// after carry-forward):
  ///   d15/MPV3  131.8s   (previous default, too slow)
  ///   d12/MPV1   17.3s
  ///   d10/MPV1   <10s     (current target)
  ///
  /// Depth 10 keeps full-game analysis under ~10s with soft-cache,
  /// carry-forward and depth-8 probe early cutoffs. Live single-position
  /// analysis still uses [analysisDepth] (12) for responsiveness.
  static const int batchAnalysisDepth = 10;

  /// MultiPV for the full-game batch pass.
  ///
  /// Kept at 1 for speed: one search per position. "Great" detection that
  /// needs MultiPV 2 runs only as a targeted refinement for competitive
  /// positions (CPL < 50 after the depth-8 probe), not for every ply.
  static const int batchAnalysisMultiPv = 1;

  /// Number of opening plies to skip analysis for (theory moves are assumed good).
  static const int skipOpeningPlies = 8;
}

/// Represents a difficulty level configuration
class DifficultyLevel {
  final int level;
  final int elo;
  final int depth;
  final int thinkTimeMs;
  final String name;

  const DifficultyLevel({
    required this.level,
    required this.elo,
    required this.depth,
    required this.thinkTimeMs,
    required this.name,
  });

  /// Safe search depth for the fallback (SimpleBot) engine.
  /// The fallback uses pure-Dart minimax and cannot search deep without ANR.
  /// Scales with difficulty while staying within performance limits.
  int get fallbackDepth {
    if (depth <= 1) return 1;
    if (depth <= 2) return 2;
    return 3;
  }
}

/// Represents a time control setting
class TimeControl {
  final String name;
  final int minutes;
  final int increment;

  const TimeControl({
    required this.name,
    required this.minutes,
    required this.increment,
  });

  bool get hasTimer => minutes > 0;

  String get displayString {
    if (!hasTimer) return 'No Timer';
    if (increment == 0) return '${minutes}min';
    return '$minutes+$increment';
  }

  Duration get initialDuration => Duration(minutes: minutes);
  Duration get totalTime => initialDuration;
  Duration get incrementDuration => Duration(seconds: increment);
}

/// Player color options
enum PlayerColor {
  white,
  black,
  random;

  String get displayName {
    switch (this) {
      case PlayerColor.white:
        return 'White';
      case PlayerColor.black:
        return 'Black';
      case PlayerColor.random:
        return 'Random';
    }
  }
}

/// Game mode type
enum GameMode {
  bot, // Play against AI
  localMultiplayer, // 2 players on same device
  analysis, // Analysis mode
  puzzle, // Puzzle solving mode
}

/// Bot type for AI opponents
enum BotType {
  simple, // Lightweight bot using minimax
  stockfish; // Full Stockfish engine

  String get displayName {
    switch (this) {
      case BotType.simple:
        return 'Simple Bot';
      case BotType.stockfish:
        return 'Stockfish Engine';
    }
  }

  String get description {
    switch (this) {
      case BotType.simple:
        return 'Fast, lightweight AI';
      case BotType.stockfish:
        return 'Maximum strength';
    }
  }
}

/// Handicap odds mode for bot matches
enum HandicapMode {
  none,
  pawnOdds,
  knightOdds,
  rookOdds,
  queenOdds;

  String get displayName {
    switch (this) {
      case HandicapMode.none:
        return 'Standard';
      case HandicapMode.pawnOdds:
        return 'Pawn Odds (-f7)';
      case HandicapMode.knightOdds:
        return 'Knight Odds (-b8)';
      case HandicapMode.rookOdds:
        return 'Rook Odds (-a8)';
      case HandicapMode.queenOdds:
        return 'Queen Odds (-d8)';
    }
  }

  /// Starting FEN when playing against a handicapped bot
  String? getStartingFen({bool botIsBlack = true}) {
    if (this == HandicapMode.none) return null;
    if (botIsBlack) {
      switch (this) {
        case HandicapMode.pawnOdds:
          return 'rnbqkbnr/pppp1ppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
        case HandicapMode.knightOdds:
          return 'r1bqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
        case HandicapMode.rookOdds:
          return '1nbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQk - 0 1';
        case HandicapMode.queenOdds:
          return 'rnb1kbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
        case HandicapMode.none:
          return null;
      }
    } else {
      switch (this) {
        case HandicapMode.pawnOdds:
          return 'rnbqkbnr/pppppppp/8/8/8/8/PPPP1PPP/RNBQKBNR w KQkq - 0 1';
        case HandicapMode.knightOdds:
          return 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/R1BQKBNR w KQkq - 0 1';
        case HandicapMode.rookOdds:
          return 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/1NBQKBNR w Kkq - 0 1';
        case HandicapMode.queenOdds:
          return 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNB1KBNR w KQkq - 0 1';
        case HandicapMode.none:
          return null;
      }
    }
  }
}

/// Game result types
enum GameResult {
  whiteWins('1-0', 'White wins'),
  blackWins('0-1', 'Black wins'),
  draw('1/2-1/2', 'Draw'),
  ongoing('*', 'Ongoing');

  final String pgn;
  final String displayName;

  const GameResult(this.pgn, this.displayName);
}

// ──────────────────────────────────────────────
// Evaluation & Accuracy Constants (Phase 8)
// ──────────────────────────────────────────────

/// Centipawn loss thresholds for move classification.
/// All values are in centipawns (100 cp = 1 pawn).
/// These follow standard chess platform conventions.
class EvalConstants {
  EvalConstants._();

  /// Blunder threshold: ≥200cp (2.0 pawns) — losing a full piece or more.
  static const double thresholdBlunderCp = 200;

  /// Mistake threshold: ≥100cp (1.0 pawn) — losing a pawn or clear positional advantage.
  static const double thresholdMistakeCp = 100;

  /// Inaccuracy threshold: ≥50cp (0.5 pawns) — suboptimal but not critical.
  static const double thresholdInaccuracyCp = 50;

  /// Good threshold: ≥20cp — slightly suboptimal.
  static const double thresholdGoodCp = 20;

  /// Excellent threshold: ≥5cp — very small loss, nearly best.
  static const double thresholdExcellentCp = 5;

  /// Positive improvement threshold: ≤ -50cp means the move improved the position
  /// significantly (opponent blundered or brilliant find).
  static const double thresholdBrilliantCp = -50;

  /// Mate score absolute minimum: scores above this are forced mate values.
  static const double mateThreshold = 1000;

  /// Accuracy formula: 100 × exp(-0.003 × CPL).
  /// Attenuation factor controls how quickly accuracy drops with CPL.
  static const double accuracyAttenuationFactor = 0.003;

  /// Maximum possible accuracy.
  static const double maxAccuracy = 100.0;

  /// Minimum possible accuracy.
  static const double minAccuracy = 0.0;

  /// Default accuracy when no evaluation data is available.
  static const double defaultAccuracy = 85.0;

  /// Convert pawns to centipawns.
  static double toCentipawns(double evalPawns) => evalPawns * 100;

  /// Compute accuracy from centipawn loss.
  /// CPL ≥ 0: 100 × exp(-0.003 × CPL)
  /// CPL < 0 (improvement): 100
  static double accuracyFromCpl(double cpl) {
    if (cpl <= 0) return maxAccuracy;
    return (maxAccuracy * exp(-accuracyAttenuationFactor * cpl)).clamp(
      minAccuracy,
      maxAccuracy,
    );
  }

  /// Compute centipawn loss from evalBefore and evalAfter for a given side.
  /// Returns positive value = bad for the side.
  static double computeCpl({
    required double evalBefore,
    required double evalAfter,
    required bool isWhiteMove,
  }) {
    final lossPawns =
        isWhiteMove ? evalBefore - evalAfter : evalAfter - evalBefore;
    return toCentipawns(lossPawns);
  }

  /// Classify a centipawn loss value into a MoveClassification.
  static MoveClassification classifyCpl(double cpl) {
    if (cpl <= thresholdExcellentCp) return MoveClassification.best;
    if (cpl <= thresholdGoodCp) return MoveClassification.excellent;
    if (cpl <= thresholdInaccuracyCp) return MoveClassification.good;
    if (cpl <= thresholdMistakeCp) return MoveClassification.inaccuracy;
    if (cpl <= thresholdBlunderCp) return MoveClassification.mistake;
    return MoveClassification.blunder;
  }

  // ──────────────────────────────────────────────
  // Lichess Win% Accuracy Model (Phase 2)
  // ──────────────────────────────────────────────

  /// Multiplier for the logistic win% curve.
  /// Calibrated against 2300+ Lichess rapid games.
  static const double _winPercentMultiplier = -0.00368208;

  /// Convert centipawn evaluation to Win% using Lichess formula.
  /// Win% = 50 + 50 * (2 / (1 + exp(-0.00368208 * centipawns)) - 1)
  /// Input: centipawns (positive = white advantage)
  /// Output: 0-100 (50 = equal)
  static double centipawnsToWinPercent(double centipawns) {
    return 50.0 +
        50.0 * (2.0 / (1.0 + exp(_winPercentMultiplier * centipawns)) - 1.0);
  }

  /// Compute move accuracy from Win% before/after the move.
  /// Accuracy% = 103.1668 * exp(-0.04354 * winDiff) - 3.1669
  /// winDiff = winPercentBefore - winPercentAfter (positive = lost chances)
  static double accuracyFromWinPercentDiff(double winDiff) {
    if (winDiff <= 0) return 100.0;
    final raw = 103.1668 * exp(-0.04354 * winDiff) - 3.1669;
    return raw.clamp(minAccuracy, maxAccuracy);
  }

  /// Compute game accuracy using volatility-weighted mean + harmonic mean.
  /// This matches the Lichess approach for combining per-move accuracies.
  static double gameAccuracy(
    List<double> moveAccuracies,
    List<double> winPercents,
  ) {
    if (moveAccuracies.isEmpty) return 0.0;
    if (moveAccuracies.length == 1) return moveAccuracies.first;

    final windowSize = (winPercents.length / 10).round().clamp(2, 8);

    final weights = <double>[];
    for (int i = 0; i < winPercents.length - 1; i++) {
      final start = (i - windowSize ~/ 2).clamp(
        0,
        winPercents.length - windowSize,
      );
      final end = start + windowSize;
      final window = winPercents.sublist(start, end);
      final mean = window.reduce((a, b) => a + b) / window.length;
      final variance =
          window.map((w) => (w - mean) * (w - mean)).reduce((a, b) => a + b) /
          window.length;
      final stdDev = sqrt(variance);
      weights.add(stdDev.clamp(0.5, 12.0));
    }

    while (weights.length < moveAccuracies.length) {
      weights.add(weights.isEmpty ? 1.0 : weights.last);
    }

    double weightedSum = 0;
    double weightTotal = 0;
    for (int i = 0; i < moveAccuracies.length; i++) {
      weightedSum += moveAccuracies[i] * weights[i];
      weightTotal += weights[i];
    }
    final weightedMean = weightedSum / weightTotal;

    double harmonicSum = 0;
    for (final acc in moveAccuracies) {
      harmonicSum += 1.0 / acc.clamp(1.0, 100.0);
    }
    final harmonicMean = moveAccuracies.length / harmonicSum;

    return (weightedMean + harmonicMean) / 2.0;
  }

  /// Classify a move based on Win% change (Lichess-compatible).
  static MoveClassification classifyFromWinPercentDiff(
    double winDiff,
    bool isBookMove,
  ) {
    if (isBookMove) return MoveClassification.book;
    if (winDiff <= 2) return MoveClassification.best;
    if (winDiff <= 5) return MoveClassification.excellent;
    if (winDiff <= 10) return MoveClassification.good;
    if (winDiff <= 20) return MoveClassification.inaccuracy;
    if (winDiff <= 40) return MoveClassification.mistake;
    return MoveClassification.blunder;
  }
}

/// Move classification for analysis
enum MoveClassification {
  blunder(color: 0xFFFF0000, symbol: '??', name: 'Blunder'),
  miss(color: 0xFFFF0000, symbol: '?', name: 'Miss'),
  mistake(color: 0xFFFF8C00, symbol: '?', name: 'Mistake'),
  inaccuracy(color: 0xFFFFD700, symbol: '?!', name: 'Inaccuracy'),
  book(color: 0xFFA855F7, symbol: '', name: 'Book'),
  good(color: 0xFF90EE90, symbol: '', name: 'Good'),
  great(color: 0xFF5CACEE, symbol: '!', name: 'Great'),
  excellent(color: 0xFF00FF00, symbol: '!', name: 'Excellent'),
  brilliant(color: 0xFF00BFFF, symbol: '!!', name: 'Brilliant'),
  best(color: 0xFF00FF7F, symbol: '', name: 'Best Move'),
  forced(color: 0xFF808080, symbol: '', name: 'Forced'),
  onlyMove(color: 0xFF00FF7F, symbol: '', name: 'Only Move');

  final int color;
  final String symbol;
  final String name;

  const MoveClassification({
    required this.color,
    required this.symbol,
    required this.name,
  });
}
