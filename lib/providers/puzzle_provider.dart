import 'package:chess_master/providers/journey_provider.dart';
import 'package:chess_master/providers/achievement_provider.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:chess/chess.dart' as chess;
import 'package:chess_master/models/puzzle_model.dart';
import 'package:chess_master/core/services/database_service.dart';
import 'package:chess_master/core/services/audio_service.dart';
import 'package:chess_master/providers/statistics_provider.dart';
import 'package:chess_master/providers/streak_provider.dart';

/// Parse puzzles in a separate isolate directly from raw UTF-8 bytes so the
/// main/platform thread never allocates a 2.45 MB UTF-16 JSON string.
List<Puzzle> _parsePuzzlesFromBytes(Uint8List bytes) {
  final List<dynamic> jsonList = json.decode(utf8.decode(bytes));
  return jsonList.map((j) => Puzzle.fromJson(j)).toList();
}

/// Provider for puzzle state
final puzzleProvider =
    StateNotifierProvider.autoDispose<PuzzleNotifier, PuzzleGameState>((ref) {
      return PuzzleNotifier(ref);
    });

/// Provider for puzzle statistics
final puzzleStatsProvider = Provider<PuzzleStats>((ref) {
  final stats = ref.watch(statisticsProvider);
  return PuzzleStats(
    currentRating: stats.currentPuzzleRating,
    puzzlesSolved: stats.puzzlesSolved,
    puzzlesAttempted: stats.puzzlesAttempted,
  );
});

/// Puzzle game state
class PuzzleGameState {
  final PuzzleState state;
  final Puzzle? currentPuzzle;
  final chess.Chess? board;
  final int currentMoveIndex;
  final String? selectedSquare;
  final List<String> legalMoves;
  final String? lastMoveFrom;
  final String? lastMoveTo;
  final bool showingHint;
  final String? hintFromSquare; // Full hint: from square
  final String? hintToSquare; // Full hint: to square
  final bool showingSolution; // Show complete solution
  final int hintsUsed;
  final int currentRating;
  final int streak;
  final String? errorMessage;
  final bool isPlayerTurn;
  final List<Puzzle> puzzleQueue;
  final bool isLoading;
  final Set<String> highlightedSquares;
  final bool isRetry;
  final PuzzleFilterMode mode;
  final int? lastRatingDelta;

  const PuzzleGameState({
    this.state = PuzzleState.loading,
    this.currentPuzzle,
    this.board,
    this.currentMoveIndex = 0,
    this.selectedSquare,
    this.legalMoves = const [],
    this.lastMoveFrom,
    this.lastMoveTo,
    this.showingHint = false,
    this.hintFromSquare,
    this.hintToSquare,
    this.showingSolution = false,
    this.hintsUsed = 0,
    this.currentRating = 1200,
    this.streak = 0,
    this.errorMessage,
    this.isPlayerTurn = false,
    this.puzzleQueue = const [],
    this.isLoading = false,
    this.highlightedSquares = const {},
    this.isRetry = false,
    this.mode = PuzzleFilterMode.adaptive,
    this.lastRatingDelta,
  });

  PuzzleGameState copyWith({
    PuzzleState? state,
    Puzzle? currentPuzzle,
    chess.Chess? board,
    int? currentMoveIndex,
    String? selectedSquare,
    List<String>? legalMoves,
    String? lastMoveFrom,
    String? lastMoveTo,
    bool? showingHint,
    String? hintFromSquare,
    String? hintToSquare,
    bool? showingSolution,
    int? hintsUsed,
    int? currentRating,
    int? streak,
    String? errorMessage,
    bool? isPlayerTurn,
    List<Puzzle>? puzzleQueue,
    bool? isLoading,
    Set<String>? highlightedSquares,
    bool? isRetry,
    PuzzleFilterMode? mode,
    int? lastRatingDelta,
    bool clearRatingDelta = false,
    bool clearSelection = false,
    bool clearError = false,
    bool clearHint = false,
  }) {
    return PuzzleGameState(
      state: state ?? this.state,
      currentPuzzle: currentPuzzle ?? this.currentPuzzle,
      board: board ?? this.board,
      currentMoveIndex: currentMoveIndex ?? this.currentMoveIndex,
      selectedSquare:
          clearSelection ? null : (selectedSquare ?? this.selectedSquare),
      legalMoves: clearSelection ? [] : (legalMoves ?? this.legalMoves),
      lastMoveFrom: lastMoveFrom ?? this.lastMoveFrom,
      lastMoveTo: lastMoveTo ?? this.lastMoveTo,
      showingHint: clearHint ? false : (showingHint ?? this.showingHint),
      hintFromSquare:
          clearHint ? null : (hintFromSquare ?? this.hintFromSquare),
      hintToSquare: clearHint ? null : (hintToSquare ?? this.hintToSquare),
      showingSolution: showingSolution ?? this.showingSolution,
      hintsUsed: hintsUsed ?? this.hintsUsed,
      currentRating: currentRating ?? this.currentRating,
      streak: streak ?? this.streak,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isPlayerTurn: isPlayerTurn ?? this.isPlayerTurn,
      puzzleQueue: puzzleQueue ?? this.puzzleQueue,
      isLoading: isLoading ?? this.isLoading,
      highlightedSquares: highlightedSquares ?? this.highlightedSquares,
      isRetry: isRetry ?? this.isRetry,
      mode: mode ?? this.mode,
      lastRatingDelta:
          clearRatingDelta ? null : (lastRatingDelta ?? this.lastRatingDelta),
    );
  }

  /// Current FEN position
  String get fen => board?.fen ?? '';

  /// Is white's turn
  bool get isWhiteTurn => board?.turn == chess.Color.WHITE;

  /// Get piece at square
  String? getPieceAt(String square) {
    if (board == null) return null;
    final piece = board!.get(square);
    if (piece == null) return null;

    final colorPrefix = piece.color == chess.Color.WHITE ? 'w' : 'b';
    final pieceChar = piece.type.name.toUpperCase();
    return '$colorPrefix$pieceChar';
  }

  /// Accuracy percentage
  double get accuracy {
    if (hintsUsed == 0) return 100.0;
    return max(0, 100 - (hintsUsed * 25)).toDouble();
  }
}

/// Puzzle statistics
class PuzzleStats {
  final int currentRating;
  final int puzzlesSolved;
  final int puzzlesAttempted;

  const PuzzleStats({
    required this.currentRating,
    required this.puzzlesSolved,
    required this.puzzlesAttempted,
  });

  double get successRate {
    if (puzzlesAttempted == 0) return 0;
    return (puzzlesSolved / puzzlesAttempted) * 100;
  }
}

/// Puzzle mode enum
enum PuzzleFilterMode {
  adaptive, // Based on current rating
  random, // Random puzzles
  eloRange, // Specific ELO range
  theme, // By theme
  daily, // Daily puzzle
  journey, // Structured 1000 level journey
}

/// Puzzle notifier managing puzzle logic
class PuzzleNotifier extends StateNotifier<PuzzleGameState> {
  final Ref _ref;
  static List<Puzzle>? _cachedPuzzles;

  /// Evict the static puzzle cache when the app is backgrounded
  /// to minimize Dalvik/ART steady-state heap pressure.
  static void evictCache() {
    _cachedPuzzles = null;
  }

  List<Puzzle> _allPuzzles = _cachedPuzzles ?? [];
  final Random _random = Random();
  final Set<int> _recentlySolvedIds = {}; // Track recently solved puzzles
  static const int _maxRecentPuzzles = 50; // Keep last 50 puzzles in memory
  Timer? _solutionTimer;
  Timer? _errorTimer;

  // Puzzle mode configuration
  PuzzleFilterMode _mode = PuzzleFilterMode.adaptive;
  int _minRating = 400;
  int _maxRating = 2500;
  String _themeFilter = 'all';

  PuzzleNotifier(this._ref) : super(const PuzzleGameState());

  void setModeConfig({
    PuzzleFilterMode mode = PuzzleFilterMode.adaptive,
    int? minRating,
    int? maxRating,
    String? theme,
  }) {
    _mode = mode;
    _minRating = minRating ?? 400;
    _maxRating = maxRating ?? 2500;
    _themeFilter = theme ?? 'all';
    state = state.copyWith(currentPuzzle: null, mode: mode);
    startNewPuzzle();
  }

  /// Initialize and load puzzles
  Future<void> initialize() async {
    state = state.copyWith(isLoading: true);

    try {
      await _loadPuzzles();
      final stats = await _ref.read(databaseServiceProvider).getStatistics();
      final rating = stats?['current_puzzle_rating'] as int? ?? 1200;

      if (!mounted) return;
      state = state.copyWith(currentRating: rating, isLoading: false);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        errorMessage: 'Failed to load puzzles: $e',
        isLoading: false,
      );
    }
  }

  /// Load puzzles from assets (cached across provider lifecycles)
  Future<void> _loadPuzzles() async {
    if (_cachedPuzzles != null && _cachedPuzzles!.isNotEmpty) {
      _allPuzzles = _cachedPuzzles!;
      return;
    }

    try {
      debugPrint('🧩 Loading puzzles from assets...');
      final ByteData data = await rootBundle.load('assets/puzzles/puzzles.json');
      final Uint8List bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      debugPrint('🧩 Asset bytes loaded, size: ${bytes.length} bytes');

      // Decode UTF-8 and parse JSON in a background isolate to avoid UI/GC stalls
      _cachedPuzzles = await compute(_parsePuzzlesFromBytes, bytes);
      _allPuzzles = _cachedPuzzles ?? [];

      debugPrint('🧩 Successfully loaded ${_allPuzzles.length} puzzles');
    } catch (e) {
      debugPrint('🧩 ERROR loading puzzles: $e');
      _allPuzzles = [];
    }
  }

  /// Manually load puzzles for testing
  @visibleForTesting
  void loadPuzzlesForTesting(List<Puzzle> puzzles) {
    _cachedPuzzles = puzzles;
    _allPuzzles = puzzles;
  }

  /// Start a new puzzle session
  Future<void> startNewPuzzle({int? targetRating}) async {
    _stopSolutionPlayback();

    debugPrint(
      '🧩 Starting new puzzle, _allPuzzles.length = ${_allPuzzles.length}',
    );

    if (_allPuzzles.isEmpty) {
      debugPrint('🧩 Puzzles empty, loading...');
      await _loadPuzzles();
      if (_allPuzzles.isEmpty) {
        debugPrint('🧩 ERROR: No puzzles available after loading');
        if (!mounted) return;
        state = state.copyWith(
          errorMessage: 'No puzzles available',
          state: PuzzleState.loading,
        );
        return;
      }
    }

    if (!mounted) return;
    final rating = targetRating ?? state.currentRating;
    debugPrint('🧩 Target rating: $rating');

    int attempts = 0;
    const maxAttempts = 10;

    while (attempts < maxAttempts) {
      attempts++;

      // Find a puzzle close to current rating
      final puzzle = _selectPuzzleByRating(rating);

      if (puzzle == null) {
        debugPrint('🧩 ERROR: No suitable puzzle found');
        if (!mounted) return;
        state = state.copyWith(
          errorMessage: 'No suitable puzzle found',
          state: PuzzleState.loading,
        );
        return;
      }

      debugPrint('🧩 Selected puzzle ${puzzle.id}, rating ${puzzle.rating}');
      final success = await _loadPuzzle(puzzle);
      if (success) {
        debugPrint('🧩 Puzzle loaded successfully');
        return;
      }

      debugPrint('Skipping invalid puzzle: ${puzzle.id}');
      // If validation failed, try another one
    }

    debugPrint(
      '🧩 ERROR: Failed to find valid puzzle after $maxAttempts attempts',
    );
    if (!mounted) return;
    state = state.copyWith(
      errorMessage: 'Failed to find valid puzzle',
      state: PuzzleState.loading,
    );
  }

  /// Select puzzle based on current mode and filters
  Puzzle? _selectPuzzleByRating(int targetRating) {
    if (_allPuzzles.isEmpty) return null;

    List<Puzzle> candidates;

    switch (_mode) {
      case PuzzleFilterMode.random:
        // Any puzzle from the collection
        candidates = List.from(_allPuzzles);
        break;

      case PuzzleFilterMode.eloRange:
        // Filter by custom ELO range
        candidates =
            _allPuzzles
                .where((p) => p.rating >= _minRating && p.rating <= _maxRating)
                .toList();
        break;

      case PuzzleFilterMode.theme:
        // Filter by theme
        if (_themeFilter == 'all') {
          candidates = List.from(_allPuzzles);
        } else {
          final filterLower = _themeFilter.toLowerCase();
          candidates =
              _allPuzzles
                  .where(
                    (p) =>
                        p.searchableThemes.any((t) => t.contains(filterLower)),
                  )
                  .toList();
        }
        break;

      case PuzzleFilterMode.journey:
        if (_allPuzzles.isEmpty) return null;
        final journeyState = _ref.read(journeyProvider);
        return _ref
            .read(journeyProvider.notifier)
            .getPuzzleForLevel(journeyState.currentLevel, _allPuzzles);

      case PuzzleFilterMode.daily:
        // Daily puzzle based on date
        final now = DateTime.now();
        final seed = now.year * 10000 + now.month * 100 + now.day;
        final dailyRandom = Random(seed);
        if (_allPuzzles.isEmpty) return null;
        return _allPuzzles[dailyRandom.nextInt(_allPuzzles.length)];

      case PuzzleFilterMode.adaptive:
        // Adaptive: within ±200 of current rating
        final minRating = targetRating - 200;
        final maxRating = targetRating + 200;
        candidates =
            _allPuzzles
                .where((p) => p.rating >= minRating && p.rating <= maxRating)
                .toList();
        break;
    }

    if (candidates.isEmpty) {
      // Fall back to any puzzle
      candidates = List.from(_allPuzzles);
    }

    // Filter out recently solved puzzles
    final freshCandidates =
        candidates.where((p) => !_recentlySolvedIds.contains(p.id)).toList();

    // If all puzzles were recently solved, clear history and use all candidates
    if (freshCandidates.isEmpty) {
      _recentlySolvedIds.clear();
      return candidates[_random.nextInt(candidates.length)];
    }

    return freshCandidates[_random.nextInt(freshCandidates.length)];
  }

  /// Load a specific puzzle
  Future<bool> _loadPuzzle(Puzzle puzzle) async {
    try {
      // Validation
      final valid = chess.Chess.validate_fen(puzzle.fen);
      if (valid['valid'] != true) {
        debugPrint(
          'Invalid puzzle FEN: ${puzzle.fen}, Error: ${valid['error']}',
        );
        return false;
      }

      final board = chess.Chess.fromFEN(puzzle.fen);

      // Additional validation: check if position is already checkmate
      if (board.in_checkmate) {
        debugPrint('Skipping puzzle - position is already checkmate');
        return false;
      }

      // The Lichess puzzle FEN represents the position BEFORE the opponent's blunder
      // The first move in puzzle.moves is the opponent's move.
      if (puzzle.moves.isEmpty) return false;

      final setupMoveUci = puzzle.moves.first;
      if (setupMoveUci.length < 4) {
        debugPrint('Invalid setup move: $setupMoveUci');
        return false;
      }

      final from = setupMoveUci.substring(0, 2);
      final to = setupMoveUci.substring(2, 4);
      final promotion =
          setupMoveUci.length > 4 ? setupMoveUci.substring(4, 5) : null;

      final success = board.move({
        'from': from,
        'to': to,
        if (promotion != null) 'promotion': promotion,
      });

      if (!success) {
        debugPrint('Failed to apply initial setup move: $setupMoveUci');
        return false;
      }

      // Determine whose turn it is from the FEN
      // The player should be the one to move in the puzzle position AFTER the setup move
      final isPlayerTurn = true;

      if (!mounted) return false;
      state = state.copyWith(
        currentPuzzle: puzzle,
        board: board,
        currentMoveIndex: 1, // Player starts at index 1!
        selectedSquare: null,
        legalMoves: [],
        lastMoveFrom: from,
        lastMoveTo: to,
        showingHint: false,
        hintsUsed: 0,
        errorMessage: null,
        isPlayerTurn: isPlayerTurn,
        state: PuzzleState.playing,
        clearSelection: true,
        clearError: true,
        clearRatingDelta: true,
        highlightedSquares: {},
        isRetry: false, // Default not retry, will override in retry function
      );

      return true;
    } catch (e) {
      debugPrint('Error loading puzzle: $e');
      return false;
    }
  }

  /// Apply a UCI format move
  bool _applyUciMove(String uci) {
    if (state.board == null) return false;

    final from = uci.substring(0, 2);
    final to = uci.substring(2, 4);
    final promotion = uci.length > 4 ? uci.substring(4, 5) : null;

    try {
      state.board!.move({
        'from': from,
        'to': to,
        if (promotion != null) 'promotion': promotion,
      });

      // Update state with new board position
      state = state.copyWith(
        board: state.board,
        lastMoveFrom: from,
        lastMoveTo: to,
      );

      return true;
    } catch (e) {
      debugPrint('Error applying UCI move $uci: $e');
      return false;
    }
  }

  /// Select a square on the board
  void selectSquare(String square) {
    if (!state.isPlayerTurn || state.state != PuzzleState.playing) return;

    final board = state.board;
    if (board == null) return;

    // If already selected and clicking on a legal move, make the move
    if (state.selectedSquare != null && state.legalMoves.contains(square)) {
      _makePlayerMove(state.selectedSquare!, square);
      return;
    }

    // Check if square has a piece of current turn color
    final piece = board.get(square);
    if (piece != null && piece.color == board.turn) {
      // Get legal moves for this piece
      final moves = board.moves({'square': square, 'verbose': true});
      final legalSquares = moves.map((m) => m['to'] as String).toList();

      state = state.copyWith(selectedSquare: square, legalMoves: legalSquares);
    } else {
      state = state.copyWith(clearSelection: true);
    }
  }

  /// Make a player move
  void _makePlayerMove(String from, String to, {String? promotion}) {
    final puzzle = state.currentPuzzle;
    if (puzzle == null || state.board == null) return;

    // Check if this is the expected move
    final uciMove = '$from$to${promotion ?? ''}';
    final expectedMove = puzzle.getExpectedMove(state.currentMoveIndex);

    debugPrint(
      '🧩 Player move: $uciMove, Expected: $expectedMove, MoveIndex: ${state.currentMoveIndex}',
    );

    if (expectedMove == null) {
      debugPrint(
        '🧩 ERROR: No expected move at index ${state.currentMoveIndex}',
      );
      return;
    }

    // Explicitly reject if move requires promotion but lacks character
    if (promotion == null && needsPromotion(from, to)) {
      AudioService.instance.playCheck();
      debugPrint('🧩 Wrong move! Promotion character required.');
      _onPuzzleCompleted(false);
      state = state.copyWith(
        state: PuzzleState.incorrect,
        errorMessage: 'Not the best move. Try again!',
        clearSelection: true,
      );
      return;
    }

    // Strict validation: exactly match the uci string
    final isCorrect = expectedMove.toLowerCase() == uciMove.toLowerCase();

    if (!isCorrect) {
      // Visually move the piece to destination first so user sees their input
      _applyUciMove(uciMove);

      // Wrong move - play error sound
      AudioService.instance.playCheck(); // Using check sound as error indicator

      debugPrint('🧩 Wrong move! Expected: $expectedMove, Got: $uciMove');

      // Puzzle failed!
      _onPuzzleCompleted(false);

      // Show error state after short delay for piece animation
      _errorTimer?.cancel();
      _errorTimer = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        state = state.copyWith(
          state: PuzzleState.incorrect,
          errorMessage: 'Not the best move. Try again!',
          clearSelection: true,
        );
      });

      return;
    }

    debugPrint('🧩 Correct move!');

    // Correct move - play move sound
    final capturedPiece = state.board!.get(to);
    if (capturedPiece != null) {
      AudioService.instance.playCapture();
    } else {
      AudioService.instance.playMove();
    }

    // Check for promotion
    final expectedPromotion =
        expectedMove.length > 4 ? expectedMove.substring(4) : null;
    final finalMove = '$from$to${expectedPromotion ?? promotion ?? ''}';

    // Apply the correct move
    if (!_applyUciMove(finalMove)) return;

    final newMoveIndex = state.currentMoveIndex + 1;

    // Check if puzzle is completed
    final nextExpectedMove = puzzle.getExpectedMove(newMoveIndex);

    if (nextExpectedMove == null) {
      // Puzzle completed!
      debugPrint('🧩 Puzzle solved! No more moves.');
      _onPuzzleCompleted(true);
      return;
    }

    debugPrint('🧩 Next expected move: $nextExpectedMove');

    state = state.copyWith(
      currentMoveIndex: newMoveIndex,
      isPlayerTurn: false,
      clearSelection: true,
      state: PuzzleState.correct, // Show success feedback
    );

    // Apply opponent's response after a delay
    Future.delayed(const Duration(milliseconds: 500), () {
      if (!mounted) return;
      _applyOpponentMove(nextExpectedMove);
    });
  }

  /// Apply opponent's move in puzzle
  void _applyOpponentMove(String uciMove) {
    debugPrint('🧩 Applying opponent move: $uciMove');

    if (!_applyUciMove(uciMove)) {
      debugPrint('🧩 ERROR: Failed to apply opponent move');
      return;
    }

    final newMoveIndex = state.currentMoveIndex + 1;

    // Check if there are more moves for player
    final nextPlayerMove = state.currentPuzzle?.getExpectedMove(newMoveIndex);

    if (nextPlayerMove == null) {
      // Puzzle completed!
      debugPrint('🧩 Puzzle completed! No more moves.');
      _onPuzzleCompleted(true);
      return;
    }

    debugPrint('🧩 Next player move expected: $nextPlayerMove');
    state = state.copyWith(
      currentMoveIndex: newMoveIndex,
      isPlayerTurn: true,
      state: PuzzleState.playing, // Back to playing state
    );
  }

  /// Handle puzzle completion
  Future<void> _onPuzzleCompleted(bool solved) async {
    final puzzle = state.currentPuzzle;
    if (puzzle == null) return;

    final isJourney = _mode == PuzzleFilterMode.journey || state.mode == PuzzleFilterMode.journey;

    if (state.isRetry) {
      // In Journey mode, successfully solving on retry MUST advance to the next level
      if (solved && isJourney) {
        final jLevel = _ref.read(journeyProvider).currentLevel;
        await _ref
            .read(journeyProvider.notifier)
            .completeCurrentLevel(level: jLevel, puzzleId: puzzle.id);
      }
      state = state.copyWith(
        state: solved ? PuzzleState.completed : PuzzleState.incorrect,
        isPlayerTurn: false,
      );
      return;
    }

    // In Journey mode, complete level BEFORE setting state to completed so UI reads updated progress
    if (solved && isJourney) {
      final jLevel = _ref.read(journeyProvider).currentLevel;
      await _ref
          .read(journeyProvider.notifier)
          .completeCurrentLevel(level: jLevel, puzzleId: puzzle.id);
    }

    // Journey uses its own separate solved-level index; do not pollute the
    // generic recent list or it looks stuck on replay.
    if (!isJourney) {
      _recentlySolvedIds.add(puzzle.id);
      if (_recentlySolvedIds.length > _maxRecentPuzzles) {
        _recentlySolvedIds.remove(_recentlySolvedIds.first);
      }
    }

    // Play completion sound
    AudioService.instance.playGameEnd();

    final puzzleRating = puzzle.rating;
    final newStreak = solved ? state.streak + 1 : 0;

    state = state.copyWith(
      state: solved ? PuzzleState.completed : PuzzleState.incorrect,
      streak: newStreak,
      isPlayerTurn: false,
    );

    // Update database
    final db = _ref.read(databaseServiceProvider);

    if (solved) {
      if (_mode == PuzzleFilterMode.daily) {
        await _ref.read(streakProvider.notifier).markDailyPuzzleSolvedToday();
      } else {
        await _ref.read(streakProvider.notifier).markPuzzleSolvedToday();
      }
    }

    // Save to puzzle progress tracking history
    await db.savePuzzleProgress(puzzle.id, solved);

    if (!mounted) return;
    final totalPlayerMoves = puzzle.solutionLength;
    final correctPlayerMoves =
        solved ? totalPlayerMoves : (state.currentMoveIndex ~/ 2);

    final statsNotifier = _ref.read(statisticsProvider.notifier);
    final prevRating = _ref.read(statisticsProvider).currentPuzzleRating;

    await statsNotifier.recordPuzzleAttempt(
      solved: solved,
      puzzleRating: puzzleRating,
      hintsUsed: state.hintsUsed,
      currentStreak: newStreak,
      totalPlayerMoves: totalPlayerMoves,
      correctPlayerMoves: correctPlayerMoves,
    );

    // Sync rating back from statistics provider
    final updatedStats = _ref.read(statisticsProvider);
    if (!mounted) return;
    final ratingDelta = updatedStats.currentPuzzleRating - prevRating;
    state = state.copyWith(
      currentRating: updatedStats.currentPuzzleRating,
      lastRatingDelta: ratingDelta,
    );

    // Achievement unlocks: puzzle totals + solve streak + peak + journey.
    try {
      final journeySolved = _ref.read(journeyProvider).solvedCount;
      _ref.read(achievementProvider.notifier).checkPuzzleProgress(
        totalSolved: updatedStats.puzzlesSolved,
        currentStreak: newStreak,
        peakRating: updatedStats.highestPuzzleRating,
        journeySolved: journeySolved,
      );
      _ref
          .read(achievementProvider.notifier)
          .checkStreak(_ref.read(streakProvider).streakCount);
    } catch (_) {}
  }

  /// Show hint for current position - shows full move with arrow
  void showHint() {
    if (state.state != PuzzleState.playing || !state.isPlayerTurn) return;

    final puzzle = state.currentPuzzle;
    if (puzzle == null) return;

    final expectedMove = puzzle.getExpectedMove(state.currentMoveIndex);
    if (expectedMove == null) return;

    final fromSquare = expectedMove.substring(0, 2);
    final toSquare = expectedMove.substring(2, 4);

    state = state.copyWith(
      showingHint: true,
      hintFromSquare: fromSquare,
      hintToSquare: toSquare,
      hintsUsed: state.hintsUsed + 1,
    );

    // Hide hint after 3 seconds
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted && state.showingHint) {
        state = state.copyWith(clearHint: true);
      }
    });
  }

  /// Show complete solution for the puzzle
  Future<void> showSolution() async {
    // Solution reveal is strictly disabled in Journey mode
    if (_mode == PuzzleFilterMode.journey ||
        state.mode == PuzzleFilterMode.journey)
      return;
    if (state.currentPuzzle == null) return;

    state = state.copyWith(
      showingSolution: true,
      hintsUsed: state.hintsUsed + 1,
      highlightedSquares: {},
    );

    // Auto-play the solution
    _startSolutionPlayback();
  }

  /// Play through the solution moves using Timer
  void _startSolutionPlayback() {
    _stopSolutionPlayback();

    final puzzle = state.currentPuzzle;
    if (puzzle == null) return;

    // Reset board to starting position of the puzzle
    final board = chess.Chess.fromFEN(puzzle.fen);
    state = state.copyWith(board: board, currentMoveIndex: 0);

    // DO NOT apply setup move - the FEN is already the correct starting position

    int moveIndex = 0;

    _solutionTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      if (!state.showingSolution) {
        timer.cancel();
        return;
      }

      if (moveIndex >= puzzle.moves.length) {
        timer.cancel();
        _onPuzzleCompleted(false);
        return;
      }

      final uciMove = puzzle.moves[moveIndex];
      _applyUciMove(uciMove);

      // Highlight squares
      if (uciMove.length >= 4) {
        final from = uciMove.substring(0, 2);
        final to = uciMove.substring(2, 4);
        state = state.copyWith(highlightedSquares: {from, to});
      }

      moveIndex++;
    });
  }

  void _stopSolutionPlayback() {
    _solutionTimer?.cancel();
    _solutionTimer = null;
  }

  /// Hide solution
  void hideSolution() {
    _stopSolutionPlayback();
    state = state.copyWith(showingSolution: false, highlightedSquares: {});
  }

  /// Get all solution moves for current puzzle
  List<String> getSolutionMoves() {
    final puzzle = state.currentPuzzle;
    if (puzzle == null) return [];

    return puzzle.moves;
  }

  /// Skip current puzzle
  Future<void> skipPuzzle() async {
    // Skipping is strictly disabled in Journey mode — player must solve current level
    if (_mode == PuzzleFilterMode.journey ||
        state.mode == PuzzleFilterMode.journey)
      return;
    _stopSolutionPlayback();
    await _onPuzzleCompleted(false);
    // Load next puzzle after a short delay
    await Future.delayed(const Duration(milliseconds: 500));
    if (!mounted) return;
    await startNewPuzzle();
  }

  /// Retry current puzzle.
  /// If the player made a mistake on move 2, 3, etc. (currentMoveIndex > 1),
  /// continues from the position prior to the mistake rather than restarting from scratch.
  Future<void> retryPuzzle() async {
    if (!mounted) return;
    _errorTimer?.cancel();
    _stopSolutionPlayback();
    final puzzle = state.currentPuzzle;
    if (puzzle == null) return;

    final targetMoveIndex = state.currentMoveIndex;

    // If mistake happened after move 1 (e.g. index 3, 5, etc.), reconstruct up to that move!
    if (targetMoveIndex > 1 && puzzle.moves.isNotEmpty) {
      try {
        final board = chess.Chess.fromFEN(puzzle.fen);
        String? lastFrom;
        String? lastTo;
        bool replaySuccess = true;

        for (int i = 0; i < targetMoveIndex && i < puzzle.moves.length; i++) {
          final uci = puzzle.moves[i];
          final from = uci.substring(0, 2);
          final to = uci.substring(2, 4);
          final promotion = uci.length > 4 ? uci.substring(4, 5) : null;
          final ok = board.move({
            'from': from,
            'to': to,
            if (promotion != null) 'promotion': promotion,
          });
          if (!ok) {
            replaySuccess = false;
            break;
          }
          lastFrom = from;
          lastTo = to;
        }

        if (replaySuccess) {
          state = state.copyWith(
            board: board,
            currentMoveIndex: targetMoveIndex,
            selectedSquare: null,
            legalMoves: [],
            lastMoveFrom: lastFrom,
            lastMoveTo: lastTo,
            showingHint: false,
            errorMessage: null,
            isPlayerTurn: true,
            state: PuzzleState.playing,
            clearSelection: true,
            clearError: true,
            clearHint: true,
            highlightedSquares: {},
            isRetry: true,
          );
          return;
        }
      } catch (e) {
        debugPrint('Continuation retry failed, falling back to full reset: $e');
      }
    }

    final success = await _loadPuzzle(puzzle);
    if (!mounted) return;
    if (success) {
      state = state.copyWith(isRetry: true);
    }
  }

  /// Load puzzle by ID
  Future<void> loadPuzzleById(int id) async {
    if (_allPuzzles.isEmpty) {
      await _loadPuzzles();
    }

    final puzzle = _allPuzzles.cast<Puzzle?>().firstWhere(
      (p) => p?.id == id,
      orElse: () => null,
    );

    if (puzzle != null) {
      await _loadPuzzle(puzzle);
    }
  }

  /// Load next puzzle
  Future<void> nextPuzzle() async {
    await startNewPuzzle();
  }

  /// Try move via drag and drop
  void tryMove(String from, String to, {String? promotion}) {
    if (!state.isPlayerTurn || state.state != PuzzleState.playing) return;
    _makePlayerMove(from, to, promotion: promotion);
  }

  /// Check if a move needs promotion dialog
  bool needsPromotion(String from, String to) {
    if (state.board == null) return false;

    final piece = state.board!.get(from);
    if (piece == null || piece.type != chess.PieceType.PAWN) return false;

    final toRank = int.parse(to[1]);
    final isWhite = piece.color == chess.Color.WHITE;

    return (isWhite && toRank == 8) || (!isWhite && toRank == 1);
  }

  /// Get all legal moves for current position
  List<Map<String, String>> getAllLegalMoves() {
    if (state.board == null) return [];
    final moves = state.board!.moves({'verbose': true});
    return moves
        .map((m) => {'from': m['from'] as String, 'to': m['to'] as String})
        .toList()
        .cast<Map<String, String>>();
  }

  /// Check if square is a legal move target
  bool isLegalMoveSquare(String square) {
    return state.legalMoves.contains(square);
  }

  /// Check if square has a capturable piece
  bool isCapturableSquare(String square) {
    if (state.board == null || !state.legalMoves.contains(square)) return false;
    final piece = state.board!.get(square);
    return piece != null && piece.color != state.board!.turn;
  }

  @override
  void dispose() {
    _errorTimer?.cancel();
    _stopSolutionPlayback();
    super.dispose();
  }
}
