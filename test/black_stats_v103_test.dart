import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/core/models/chess_models.dart';
import 'package:chess_master/core/services/database_service.dart';
import 'package:chess_master/data/repositories/game_session_repository.dart';
import 'package:chess_master/models/game_model.dart';
import 'package:chess_master/models/game_session.dart';
import 'package:chess_master/providers/engine_provider.dart';
import 'package:chess_master/providers/game_session_viewmodel.dart';
import 'package:chess_master/providers/statistics_provider.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'widget_test.dart';

class _TestHttpOverrides extends HttpOverrides {}

class _MemoryGameRepo extends Fake implements GameSessionRepository {
  final Map<String, GameSession> saved = {};

  @override
  Future<void> saveSession(GameSession session) async {
    saved[session.id] = session;
  }

  @override
  Future<GameSession?> getSession(String id) async => saved[id];
}

class _MemoryStatsDb extends MockDatabaseService {
  Map<String, dynamic> statsRow;
  Completer<void>? updateGate;
  int updateCalls = 0;

  _MemoryStatsDb([Map<String, dynamic>? initial])
    : statsRow =
          initial ??
          {
            'id': 1,
            'total_games': 0,
            'wins': 0,
            'losses': 0,
            'draws': 0,
            'puzzles_solved': 0,
            'puzzles_attempted': 0,
            'current_puzzle_rating': 1200,
            'current_game_elo': 400,
            'initial_game_elo': 400,
            'wins_as_white': 0,
            'wins_as_black': 0,
            'total_moves': 0,
            'total_game_time_seconds': 0,
            'last_updated': 0,
          };

  @override
  Future<Map<String, dynamic>?> getStatistics() async {
    return Map<String, dynamic>.from(statsRow);
  }

  @override
  Future<void> updateStatistics(Map<String, dynamic> updates) async {
    if (updateGate != null && !updateGate!.isCompleted) {
      await updateGate!.future;
    }
    updateCalls++;
    statsRow = {...statsRow, ...updates};
  }
}

class _ScriptedEngine extends MockStockfishService {
  final List<String> movesQueue;
  int getBestMoveCalls = 0;

  _ScriptedEngine([List<String>? moves]) : movesQueue = moves ?? [];

  @override
  Future<BestMoveResult> getBestMove({
    required String fen,
    required int depth,
    int? thinkTimeMs,
    String? startingFen,
    List<String>? moves,
  }) async {
    getBestMoveCalls++;
    final move = movesQueue.isNotEmpty ? movesQueue.removeAt(0) : 'e2e4';
    return BestMoveResult(bestMove: move);
  }
}

class _FakeDatabaseExecutor extends Fake implements DatabaseExecutor {
  Map<String, Object?>? stats;
  final List<Map<String, Object?>> savedGames;
  int statsUpdates = 0;
  int savedGameUpdates = 0;

  _FakeDatabaseExecutor({required this.stats, required this.savedGames});

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    if (table == 'statistics') {
      return stats == null ? [] : [Map<String, Object?>.from(stats!)];
    }
    if (table == 'saved_games') {
      if (where == 'id = ?' && whereArgs != null && whereArgs.isNotEmpty) {
        final targetId = whereArgs.first as String;
        return savedGames
            .where((r) => r['id'] == targetId)
            .map((r) => _project(r, columns))
            .toList();
      }
      return savedGames
          .where((r) {
            final isPuzzle = (r['isPuzzle'] as num?)?.toInt() ?? 0;
            final gameMode = (r['gameMode'] as num?)?.toInt() ?? 0;
            final result = r['result'];
            return isPuzzle == 0 &&
                gameMode != 2 &&
                gameMode != 3 &&
                result != null;
          })
          .map((r) => _project(r, columns))
          .toList();
    }
    throw UnimplementedError('Unexpected query table: $table');
  }

  Map<String, Object?> _project(
    Map<String, Object?> row,
    List<String>? columns,
  ) {
    if (columns == null) return Map<String, Object?>.from(row);
    return {for (final c in columns) c: row[c]};
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    if (table == 'statistics') {
      statsUpdates++;
      if (stats != null) {
        stats = {...stats!, ...values};
        return 1;
      }
      return 0;
    }
    if (table == 'saved_games' &&
        where == 'id = ?' &&
        whereArgs != null &&
        whereArgs.isNotEmpty) {
      final targetId = whereArgs.first as String;
      for (int i = 0; i < savedGames.length; i++) {
        if (savedGames[i]['id'] == targetId) {
          savedGameUpdates++;
          savedGames[i] = {...savedGames[i], ...values};
          return 1;
        }
      }
    }
    return 0;
  }
}

ProviderContainer _makeContainer({
  required _MemoryGameRepo repo,
  required _MemoryStatsDb db,
  required _ScriptedEngine engine,
}) {
  return ProviderContainer(
    overrides: [
      gameSessionRepositoryProvider.overrideWithValue(repo),
      databaseServiceProvider.overrideWithValue(db),
      stockfishServiceProvider.overrideWithValue(engine),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = _TestHttpOverrides();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('vibration'),
          (call) async => null,
        );
  });

  group('White & Black statistics matrix', () {
    // Fool's mate FEN where Black plays Qh4# to win.
    const blackMateFen =
        'rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2';
    // White mate-in-1 FEN: Qh5# (after f6/g5).
    const whiteMateFen =
        'rnbqkbnr/ppppp2p/5p2/6p1/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 0 3';
    // Stalemate-in-1: White plays Kf6->g6 (stalemate).
    const stalemateFen = '7k/5Q2/5K2/8/8/8/8/8 w - - 0 1';

    test('Black win (checkmate) counts in winsAsBlack and DB', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine();
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);
      final session = GameSession.create(
        gameMode: GameMode.bot,
        playerColor: PlayerColor.black,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        startingFen: blackMateFen,
      );
      vm.setSession(session);
      expect(await vm.makeMove('d8', 'h4'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(vm.state?.result, GameResult.blackWins);
      expect(stats.state.totalGames, 1);
      expect(stats.state.wins, 1);
      expect(stats.state.winsAsBlack, 1);
      expect(stats.state.winsAsWhite, 0);
      expect(db.statsRow['wins_as_black'], 1);
      expect(db.statsRow['wins_as_white'], 0);
      expect(repo.saved[session.id]?.isRecorded, isTrue);
    });

    test('White win (checkmate) counts in winsAsWhite and DB', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine();
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);
      final session = GameSession.create(
        gameMode: GameMode.bot,
        playerColor: PlayerColor.white,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        startingFen: whiteMateFen,
      );
      vm.setSession(session);
      expect(await vm.makeMove('d1', 'h5'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(vm.state?.result, GameResult.whiteWins);
      expect(stats.state.totalGames, 1);
      expect(stats.state.wins, 1);
      expect(stats.state.winsAsWhite, 1);
      expect(stats.state.winsAsBlack, 0);
      expect(repo.saved[session.id]?.isRecorded, isTrue);
    });

    test('Black loss when engine (White) mates counts as loss', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine(['d1h5']);
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);
      await vm.startNewGame(
        playerColor: PlayerColor.black,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        gameMode: GameMode.bot,
        startingFen: whiteMateFen,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(engine.getBestMoveCalls, 1);
      expect(vm.state?.result, GameResult.whiteWins);
      expect(stats.state.totalGames, 1);
      expect(stats.state.losses, 1);
      expect(stats.state.wins, 0);
      expect(repo.saved[vm.state!.id]?.isRecorded, isTrue);
    });

    test('White loss when engine (Black) mates counts as loss', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine(['d8h4']);
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);
      final session = GameSession.create(
        gameMode: GameMode.bot,
        playerColor: PlayerColor.white,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        startingFen:
            'rnbqkbnr/pppp1ppp/8/4p3/6P1/8/PPPPPP1P/RNBQKBNR w KQkq - 0 2',
      );
      vm.setSession(session);
      // White plays f3 allowing Qh4#.
      expect(await vm.makeMove('f2', 'f3'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(vm.state?.result, GameResult.blackWins);
      expect(stats.state.totalGames, 1);
      expect(stats.state.losses, 1);
      expect(stats.state.wins, 0);
      expect(repo.saved[session.id]?.isRecorded, isTrue);
    });

    test('Draws (stalemate and agreed draw) count for White and Black', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine();
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);

      // White stalemate (Kf6->g6 traps Black king on h8 with no check).
      final s1 = GameSession.create(
        gameMode: GameMode.bot,
        playerColor: PlayerColor.white,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        startingFen: stalemateFen,
      );
      vm.setSession(s1);
      expect(await vm.makeMove('f6', 'g6'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // Black agreed draw
      final s2 = GameSession.create(
        gameMode: GameMode.bot,
        playerColor: PlayerColor.black,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
      );
      vm.setSession(s2);
      await vm.handleDraw();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(stats.state.totalGames, 2);
      expect(stats.state.draws, 2);
      expect(stats.state.wins, 0);
      expect(stats.state.losses, 0);
    });

    test('Resign counts as loss for both White and Black', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine();
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);

      vm.setSession(
        GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.white,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
        ),
      );
      await vm.resign();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(vm.state?.result, GameResult.blackWins);

      vm.setSession(
        GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
        ),
      );
      await vm.resign();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(vm.state?.result, GameResult.whiteWins);

      expect(stats.state.totalGames, 2);
      expect(stats.state.losses, 2);
    });

    test('Timeout counts properly for White and Black wins and losses', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine();
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final stats = container.read(statisticsProvider.notifier);
      final vm = container.read(gameSessionProvider.notifier);

      // Black player, White flags -> Black wins.
      vm.setSession(
        GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
        ),
      );
      await vm.handleTimeout(true);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // Black player, Black flags -> Black loses.
      vm.setSession(
        GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
        ),
      );
      await vm.handleTimeout(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      // White player, Black flags -> White wins.
      vm.setSession(
        GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.white,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
        ),
      );
      await vm.handleTimeout(false);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(stats.state.totalGames, 3);
      expect(stats.state.wins, 2);
      expect(stats.state.winsAsBlack, 1);
      expect(stats.state.winsAsWhite, 1);
      expect(stats.state.losses, 1);
    });

    test('Engine moving first as Black initializes and keeps playing', () async {
      final repo = _MemoryGameRepo();
      final db = _MemoryStatsDb();
      final engine = _ScriptedEngine(['e2e4']);
      final container = _makeContainer(repo: repo, db: db, engine: engine);
      addTearDown(container.dispose);

      final vm = container.read(gameSessionProvider.notifier);
      await vm.startNewGame(
        playerColor: PlayerColor.black,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        gameMode: GameMode.bot,
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));

      expect(engine.getBestMoveCalls, 1);
      expect(vm.state?.moveHistory.length, 1);
      expect(vm.state?.moveHistory.first.san, 'e4');
      expect(vm.state?.isPlayerTurn, isTrue);
    });
  });

  group('DatabaseService.reconcileBlackGameStats', () {
    test('reclassifies misattributed Black wins, records unrecorded games, ignores puzzles/analysis, and is idempotent', () async {
      final executor = _FakeDatabaseExecutor(
        stats: {
          'id': 1,
          'total_games': 5,
          'wins': 5,
          'losses': 0,
          'draws': 0,
          'wins_as_white': 5,
          'wins_as_black': 0,
          'total_moves': 100,
          'total_game_time_seconds': 600,
          'last_updated': 0,
        },
        savedGames: [
          // Recorded White win (must remain White)
          {
            'id': 'w1',
            'playerColor': 0,
            'result': 'whiteWins',
            'isRecorded': 1,
            'isPuzzle': 0,
            'gameMode': 0,
          },
          {
            'id': 'w2',
            'playerColor': 0,
            'result': 'whiteWins',
            'isRecorded': 1,
            'isPuzzle': 0,
            'gameMode': 0,
          },
          // Recorded Black wins misattributed to wins_as_white under v1.0.102
          {
            'id': 'b1',
            'playerColor': 1,
            'result': 'blackWins',
            'isRecorded': 1,
            'isPuzzle': 0,
            'gameMode': 0,
          },
          {
            'id': 'b2',
            'playerColor': 1,
            'result': 'blackWins',
            'isRecorded': 1,
            'isPuzzle': 0,
            'gameMode': 0,
          },
          // Unrecorded Black win lost to rapid Rematch race
          {
            'id': 'b3',
            'playerColor': 1,
            'result': 'blackWins',
            'isRecorded': 0,
            'isPuzzle': 0,
            'gameMode': 0,
            'startedAtMs': 1000,
            'lastMoveTimeMs': 31000,
            'moveHistory': jsonEncode([{}, {}, {}, {}]),
          },
          // Unrecorded Black loss
          {
            'id': 'b4',
            'playerColor': 1,
            'result': 'whiteWins',
            'isRecorded': 0,
            'isPuzzle': 0,
            'gameMode': 0,
            'startedAtMs': 1000,
            'lastMoveTimeMs': 11000,
            'moveHistory': jsonEncode([{}, {}]),
          },
          // Ignored puzzle and analysis entries
          {
            'id': 'p1',
            'playerColor': 1,
            'result': 'blackWins',
            'isRecorded': 0,
            'isPuzzle': 1,
            'gameMode': 3,
          },
          {
            'id': 'a1',
            'playerColor': 1,
            'result': 'blackWins',
            'isRecorded': 0,
            'isPuzzle': 0,
            'gameMode': 2,
          },
        ],
      );

      await DatabaseService.reconcileBlackGameStats(executor);

      // 1 deleted White win remains preserved in wins_as_white (5 - 2 shifted = 3).
      expect(executor.stats!['wins_as_white'], 3);
      expect(executor.stats!['wins_as_black'], 3); // 2 shifted + 1 unrecorded
      expect(executor.stats!['wins'], 6); // 5 + 1 unrecorded
      expect(executor.stats!['losses'], 1);
      expect(executor.stats!['total_games'], 7); // 5 + 2 unrecorded
      expect(executor.stats!['total_moves'], 106); // 100 + 4 + 2
      expect(executor.stats!['total_game_time_seconds'], 640); // 600 + 30 + 10
      expect(executor.savedGames.length, 8); // Zero rows deleted.
      expect(executor.savedGames.firstWhere((r) => r['id'] == 'b3')['isRecorded'], 1);
      expect(executor.savedGames.firstWhere((r) => r['id'] == 'b4')['isRecorded'], 1);
      expect(executor.savedGames.firstWhere((r) => r['id'] == 'p1')['isRecorded'], 0);
      expect(executor.savedGames.firstWhere((r) => r['id'] == 'a1')['isRecorded'], 0);

      // Second run must be a complete no-op.
      final updatesAfterFirst = executor.statsUpdates;
      final gameUpdatesAfterFirst = executor.savedGameUpdates;
      await DatabaseService.reconcileBlackGameStats(executor);
      expect(executor.statsUpdates, updatesAfterFirst);
      expect(executor.savedGameUpdates, gameUpdatesAfterFirst);
    });
  });
}
