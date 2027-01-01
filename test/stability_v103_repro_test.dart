import 'dart:async';
import 'dart:io';

import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/core/models/chess_models.dart';
import 'package:chess_master/core/services/database_service.dart';
import 'package:chess_master/data/repositories/game_session_repository.dart';
import 'package:chess_master/models/game_model.dart';
import 'package:chess_master/models/game_session.dart';
import 'package:chess_master/providers/analysis_provider.dart';
import 'package:chess_master/providers/engine_provider.dart';
import 'package:chess_master/providers/game_session_viewmodel.dart';
import 'package:chess_master/providers/statistics_provider.dart';
import 'package:chess_master/screens/analysis/analysis_menu_screen.dart';
import 'package:chess_master/screens/home/home_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart';

class _MockHttpOverrides extends HttpOverrides {}

class _CountingGameSessionRepository extends Fake
    implements GameSessionRepository {
  final Map<String, GameSession> saved = {};
  int getUnfinishedCalls = 0;
  int getCompletedCalls = 0;
  int getHistoryCalls = 0;
  int getHistorySummariesCalls = 0;

  @override
  Future<void> saveSession(GameSession session) async {
    saved[session.id] = session;
  }

  @override
  Future<GameSession?> getSession(String id) async => saved[id];

  @override
  Future<List<GameSession>> getUnfinishedGames({int? limit}) async {
    getUnfinishedCalls++;
    return saved.values
        .where((g) => !g.isCompleted && !g.isPuzzle && g.gameMode.index < 2)
        .take(limit ?? 100)
        .toList();
  }

  @override
  Future<List<GameSession>> getCompletedRealGames({int? limit}) async {
    getCompletedCalls++;
    return saved.values
        .where((g) => g.isCompleted && !g.isPuzzle && g.gameMode.index < 2)
        .take(limit ?? 100)
        .toList();
  }

  @override
  Future<List<GameSession>> getRealGamesHistory({int? limit}) async {
    getHistoryCalls++;
    return saved.values
        .where((g) => !g.isPuzzle && g.gameMode.index < 2)
        .take(limit ?? 100)
        .toList();
  }

  @override
  Future<List<GameSessionSummary>> getRealGamesHistorySummaries({
    int limit = 30,
    int offset = 0,
    String gameModeFilter = 'all',
    String statusFilter = 'all',
    String resultFilter = 'all',
  }) async {
    getHistorySummariesCalls++;
    return [];
  }
}

class _InMemoryStatsDatabase extends MockDatabaseService {
  Map<String, dynamic> statsRow = {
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
    'last_updated': 0,
  };
  Completer<void>? updateGate;

  @override
  Future<Map<String, dynamic>?> getStatistics() async {
    return Map<String, dynamic>.from(statsRow);
  }

  @override
  Future<void> updateStatistics(Map<String, dynamic> updates) async {
    if (updateGate != null && !updateGate!.isCompleted) {
      await updateGate!.future;
    }
    statsRow = {...statsRow, ...updates};
  }
}

class _CountingStockfishService extends MockStockfishService {
  int getBestMoveCalls = 0;
  Completer<AnalysisResult>? analyzeGate;

  @override
  Future<BestMoveResult> getBestMove({
    required String fen,
    required int depth,
    int? thinkTimeMs,
    String? startingFen,
    List<String>? moves,
  }) async {
    getBestMoveCalls++;
    return BestMoveResult(bestMove: 'e2e4');
  }

  @override
  Future<AnalysisResult> analyzePosition({
    required String fen,
    int depth = AppConstants.analysisDepth,
    int multiPv = AppConstants.topEngineLinesCount,
    void Function(AnalysisResult)? onUpdate,
    String? startingFen,
    List<String>? moves,
    bool isBatchAnalysis = false,
    int? nodes,
  }) async {
    if (analyzeGate != null) {
      return analyzeGate!.future;
    }
    return AnalysisResult(evaluation: 0, lines: const [], depth: depth);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    HttpOverrides.global = _MockHttpOverrides();
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('vibration'),
          (call) async => null,
        );
  });

  group('F-01 / F-02: Platform-channel query storm reproduction', () {
    testWidgets(
      'HomeScreen does not re-query SQLite on every gameSessionProvider move/selection update',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        final repo = _CountingGameSessionRepository();
        final db = _InMemoryStatsDatabase();
        final engine = _CountingStockfishService();

        final container = ProviderContainer(
          overrides: [
            gameSessionRepositoryProvider.overrideWithValue(repo),
            databaseServiceProvider.overrideWithValue(db),
            stockfishServiceProvider.overrideWithValue(engine),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: HomeScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final baseSession = GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.white,
        );
        final vm = container.read(gameSessionProvider.notifier);
        vm.setSession(baseSession);
        await tester.pump();

        final initialUnfinished = repo.getUnfinishedCalls;
        final initialCompleted = repo.getCompletedCalls;

        // Simulate 10 in-game selection/move state emissions while HomeScreen sits in IndexedStack.
        for (int i = 0; i < 10; i++) {
          vm.setSession(
            baseSession.copyWith(
              selectedSquare: i.isEven ? 'e2' : 'd2',
              lastMoveTime: DateTime.now().add(Duration(seconds: i)),
            ),
          );
          await tester.pump();
        }

        expect(
          repo.getUnfinishedCalls - initialUnfinished,
          lessThanOrEqualTo(1),
          reason:
              'HomeScreen must not fire getUnfinishedGames() on every board tap/move',
        );
        expect(
          repo.getCompletedCalls - initialCompleted,
          lessThanOrEqualTo(1),
          reason:
              'HomeScreen must not fire getCompletedRealGames() on every board tap/move',
        );
      },
    );

    testWidgets(
      'AnalysisMenuScreen does not re-query SQLite on every gameSessionProvider update',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);

        final repo = _CountingGameSessionRepository();
        final db = _InMemoryStatsDatabase();
        final engine = _CountingStockfishService();

        final container = ProviderContainer(
          overrides: [
            gameSessionRepositoryProvider.overrideWithValue(repo),
            databaseServiceProvider.overrideWithValue(db),
            stockfishServiceProvider.overrideWithValue(engine),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(home: AnalysisMenuScreen()),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        final baseSession = GameSession.create(
          gameMode: GameMode.bot,
          playerColor: PlayerColor.white,
        );
        final vm = container.read(gameSessionProvider.notifier);
        vm.setSession(baseSession);
        await tester.pump();

        final initialHistory = repo.getHistoryCalls;

        for (int i = 0; i < 10; i++) {
          vm.setSession(
            baseSession.copyWith(
              selectedSquare: i.isEven ? 'e2' : 'd2',
              lastMoveTime: DateTime.now().add(Duration(seconds: i)),
            ),
          );
          await tester.pump();
        }

        expect(
          repo.getHistoryCalls - initialHistory,
          lessThanOrEqualTo(1),
          reason:
              'AnalysisMenuScreen must not fire getRealGamesHistory() on every board tap/move',
        );
      },
    );
  });

  group('F-05 / F-06 / F-09: Black stats & custom FEN reproduction', () {
    test('Black win increments winsAsBlack (not winsAsWhite)', () async {
      final repo = _CountingGameSessionRepository();
      final db = _InMemoryStatsDatabase();
      final engine = _CountingStockfishService();

      // Inject our in-memory database into StatisticsNotifier via a fresh container.
      final container = ProviderContainer(
        overrides: [
          gameSessionRepositoryProvider.overrideWithValue(repo),
          databaseServiceProvider.overrideWithValue(db),
          stockfishServiceProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      // Wait for initial async load
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final statsNotifier = container.read(statisticsProvider.notifier);
      // Verify gameSessionViewModel actually forwards isPlayerWhite: false!
      // Fool's mate setup: Black to play Qh4#.
      final vm = container.read(gameSessionProvider.notifier);
      final beforeWhite = statsNotifier.state.winsAsWhite;
      final beforeBlack = statsNotifier.state.winsAsBlack;
      final session = GameSession.create(
        gameMode: GameMode.bot,
        botType: BotType.stockfish,
        playerColor: PlayerColor.black,
        difficulty: AppConstants.difficultyLevels[0],
        timeControl: AppConstants.timeControls[0],
        startingFen:
            'rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2',
      );
      vm.setSession(session);
      final moved = await vm.makeMove('d8', 'h4');
      expect(moved, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(vm.state?.result, GameResult.blackWins);
      expect(statsNotifier.state.winsAsBlack, beforeBlack + 1);
      expect(statsNotifier.state.winsAsWhite, beforeWhite);
    });

    test(
      'startNewGame as Black with Black-to-move custom FEN does not make bot move',
      () async {
        final repo = _CountingGameSessionRepository();
        final db = _InMemoryStatsDatabase();
        final engine = _CountingStockfishService();

        final container = ProviderContainer(
          overrides: [
            gameSessionRepositoryProvider.overrideWithValue(repo),
            databaseServiceProvider.overrideWithValue(db),
            stockfishServiceProvider.overrideWithValue(engine),
          ],
        );
        addTearDown(container.dispose);

        final vm = container.read(gameSessionProvider.notifier);
        await vm.startNewGame(
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
          gameMode: GameMode.bot,
          startingFen:
              'rnbqkbnr/pppp1ppp/8/4p3/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));

        expect(engine.getBestMoveCalls, 0);
        expect(vm.state?.moveHistory, isEmpty);
      },
    );

    test(
      'rapid Rematch after Black win still finishes recording the previous game',
      () async {
        final repo = _CountingGameSessionRepository();
        final db = _InMemoryStatsDatabase();
        db.updateGate = Completer<void>();
        final engine = _CountingStockfishService();

        final container = ProviderContainer(
          overrides: [
            gameSessionRepositoryProvider.overrideWithValue(repo),
            databaseServiceProvider.overrideWithValue(db),
            stockfishServiceProvider.overrideWithValue(engine),
          ],
        );
        addTearDown(container.dispose);

        final vm = container.read(gameSessionProvider.notifier);
        final finishedBlack = GameSession.create(
          gameMode: GameMode.bot,
          botType: BotType.stockfish,
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
          startingFen:
              'rnbqkbnr/pppp1ppp/8/4p3/6P1/5P2/PPPPP2P/RNBQKBNR b KQkq - 0 2',
        );
        vm.setSession(finishedBlack);
        await vm.makeMove('d8', 'h4');

        // Player immediately taps Rematch before statistics DB write completes.
        await vm.startNewGame(
          playerColor: PlayerColor.black,
          difficulty: AppConstants.difficultyLevels[0],
          timeControl: AppConstants.timeControls[0],
          gameMode: GameMode.bot,
        );

        db.updateGate!.complete();
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(repo.saved[finishedBlack.id]?.isRecorded, isTrue);
      },
    );
  });

  group('F-11 / F-18: AnalysisNotifier dispose & GameSession hardening', () {
    test(
      'AnalysisNotifier does not throw when disposed mid-analyzeFullGame',
      () async {
        final engine = _CountingStockfishService();
        engine.analyzeGate = Completer<AnalysisResult>();
        final notifier = AnalysisNotifier(engine);
        await notifier.initialize();
        await notifier.loadGame(
          moves: const [
            ChessMove(
              from: 'e2',
              to: 'e4',
              san: 'e4',
              isCapture: false,
              isCheck: false,
              isCheckmate: false,
              isCastle: false,
              fen: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
            ),
          ],
        );

        final future = notifier.analyzeFullGame();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        notifier.dispose();
        engine.analyzeGate!.complete(
          AnalysisResult(evaluation: 10, lines: const [], depth: 8),
        );

        await expectLater(future, completes);
      },
    );

    test('GameSession.isWhiteTurn and fromMap tolerate malformed fields', () {
      final session = GameSession.fromMap({
        'id': 'bad1',
        'gameMode': 99,
        'botType': -1,
        'playerColor': 5,
        'fen': '',
        'analysisData': '{not-json',
      });
      expect(session.gameMode, GameMode.bot);
      expect(session.botType, BotType.simple);
      expect(session.playerColor, PlayerColor.white);
      expect(() => session.isWhiteTurn, returnsNormally);
      expect(session.analysisData, isNull);
    });
  });
}
