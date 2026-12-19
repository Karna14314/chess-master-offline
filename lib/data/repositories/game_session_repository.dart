import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite/sqflite.dart';
import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/core/services/database_service.dart';
import 'package:chess_master/models/game_session.dart';

/// Lightweight row projection for Game History lists.
/// Avoids marshaling full `pgn`, `moveHistory` JSON, and `analysisData` blobs
/// over sqflite's StandardMessageCodec when rendering hundreds of games.
class GameSessionSummary {
  final String id;
  final GameMode gameMode;
  final int difficultyElo;
  final PlayerColor playerColor;
  final GameResult? result;
  final String? resultReason;
  final DateTime lastMoveTime;
  final int moveCount;
  final bool isAnalysed;

  const GameSessionSummary({
    required this.id,
    required this.gameMode,
    required this.difficultyElo,
    required this.playerColor,
    required this.result,
    required this.resultReason,
    required this.lastMoveTime,
    required this.moveCount,
    required this.isAnalysed,
  });

  bool get isCompleted => result != null;

  factory GameSessionSummary.fromMap(Map<String, dynamic> map) {
    final diffLevel = map['difficultyLevel'] as int? ?? 5;
    final diff = AppConstants.difficultyLevels.firstWhere(
      (d) => d.level == diffLevel,
      orElse: () => AppConstants.difficultyLevels[4],
    );
    GameResult? parsedResult;
    if (map['result'] != null) {
      final rName = map['result'] as String;
      parsedResult = GameResult.values.cast<GameResult?>().firstWhere(
        (e) => e?.name == rName,
        orElse: () => null,
      );
    }
    final modeIdx = map['gameMode'] as int? ?? 0;
    final colorIdx = map['playerColor'] as int? ?? 0;
    return GameSessionSummary(
      id: map['id'] as String,
      gameMode:
          modeIdx >= 0 && modeIdx < GameMode.values.length
              ? GameMode.values[modeIdx]
              : GameMode.bot,
      difficultyElo: diff.elo,
      playerColor:
          colorIdx >= 0 && colorIdx < PlayerColor.values.length
              ? PlayerColor.values[colorIdx]
              : PlayerColor.white,
      result: parsedResult,
      resultReason: map['resultReason'] as String?,
      lastMoveTime: DateTime.fromMillisecondsSinceEpoch(
        map['lastMoveTimeMs'] as int? ?? 0,
      ),
      moveCount: (map['moveCount'] as num?)?.toInt().clamp(0, 10000) ?? 0,
      isAnalysed: (map['isAnalysed'] as num? ?? 0) == 1,
    );
  }
}

/// Repository for managing GameSession persistence
class GameSessionRepository {
  final DatabaseService _dbService;

  GameSessionRepository(this._dbService);

  Future<Database> get _db => _dbService.database;

  /// Save or update a game session
  Future<void> saveSession(GameSession session) async {
    final db = await _db;
    await db.insert(
      'saved_games',
      session.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Get a specific game session by ID
  Future<GameSession?> getSession(String id) async {
    final db = await _db;
    final results = await db.query(
      'saved_games',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );

    if (results.isNotEmpty) {
      return GameSession.fromMap(results.first);
    }
    return null;
  }

  /// Get all game sessions
  Future<List<GameSession>> getAllSessions({int? limit, int? offset}) async {
    final db = await _db;
    final results = await db.query(
      'saved_games',
      orderBy: 'lastMoveTimeMs DESC',
      limit: limit,
      offset: offset,
    );

    return results.map((map) => GameSession.fromMap(map)).toList();
  }

  /// Get unfinished real games (for Continue game screen)
  Future<List<GameSession>> getUnfinishedGames({int? limit}) async {
    final db = await _db;
    final results = await db.query(
      'saved_games',
      where: 'result IS NULL AND isPuzzle = 0 AND gameMode NOT IN (2, 3)',
      orderBy: 'lastMoveTimeMs DESC',
      limit: limit,
    );

    return results.map((map) => GameSession.fromMap(map)).toList();
  }

  /// Get completed real games (for Review last game shortcut)
  Future<List<GameSession>> getCompletedRealGames({int? limit}) async {
    final db = await _db;
    final results = await db.query(
      'saved_games',
      where: 'result IS NOT NULL AND isPuzzle = 0 AND gameMode NOT IN (2, 3)',
      orderBy: 'lastMoveTimeMs DESC',
      limit: limit,
    );

    return results.map((map) => GameSession.fromMap(map)).toList();
  }

  /// Get real games history (finished and unfinished)
  Future<List<GameSession>> getRealGamesHistory({int? limit}) async {
    final db = await _db;
    // Exclude puzzles (isPuzzle = 1) and game modes 2 (analysis) and 3 (puzzle)
    // GameMode enum: 0=bot, 1=localMultiplayer, 2=analysis, 3=puzzle
    final results = await db.query(
      'saved_games',
      where: 'isPuzzle = 0 AND gameMode NOT IN (2, 3)',
      orderBy: 'lastMoveTimeMs DESC',
      limit: limit,
    );

    return results.map((map) => GameSession.fromMap(map)).toList();
  }

  /// Get paginated, lightweight summaries for real games history without
  /// transferring large `pgn`, `moveHistory`, or `analysisData` blobs across
  /// the platform channel (prevents StandardMessageCodec OOM / GC ANRs).
  Future<List<GameSessionSummary>> getRealGamesHistorySummaries({
    int limit = 30,
    int offset = 0,
    String gameModeFilter = 'all',
    String statusFilter = 'all',
    String resultFilter = 'all',
  }) async {
    final db = await _db;
    final conditions = <String>['isPuzzle = 0', 'gameMode NOT IN (2, 3)'];
    final args = <Object?>[];

    if (gameModeFilter == 'local') {
      conditions.add('gameMode = ?');
      args.add(GameMode.localMultiplayer.index);
    } else if (gameModeFilter == 'bot') {
      conditions.add('gameMode != ?');
      args.add(GameMode.localMultiplayer.index);
    }

    if (statusFilter == 'completed') {
      conditions.add('result IS NOT NULL');
    } else if (statusFilter == 'unfinished') {
      conditions.add('result IS NULL');
    } else if (statusFilter == 'analysed') {
      conditions.add("analysisData IS NOT NULL AND analysisData != ''");
    }

    if (resultFilter == 'draw') {
      conditions.add('result = ?');
      args.add(GameResult.draw.name);
    } else if (resultFilter == 'win') {
      conditions.add(
        '((playerColor = ? AND result = ?) OR (playerColor = ? AND result = ?))',
      );
      args.addAll([
        PlayerColor.white.index,
        GameResult.whiteWins.name,
        PlayerColor.black.index,
        GameResult.blackWins.name,
      ]);
    } else if (resultFilter == 'loss') {
      conditions.add(
        '((playerColor = ? AND result = ?) OR (playerColor = ? AND result = ?))',
      );
      args.addAll([
        PlayerColor.white.index,
        GameResult.blackWins.name,
        PlayerColor.black.index,
        GameResult.whiteWins.name,
      ]);
    }

    final sql = '''
      SELECT id, gameMode, difficultyLevel, playerColor, result, resultReason,
             lastMoveTimeMs,
             CASE
               WHEN analysisData IS NOT NULL AND analysisData != '' THEN 1
               ELSE 0
             END AS isAnalysed,
             CASE
               WHEN moveHistory IS NOT NULL AND length(moveHistory) > 2
               THEN (length(moveHistory) - length(replace(moveHistory, '"san":', ''))) / 6
               ELSE 0
             END AS moveCount
      FROM saved_games
      WHERE ${conditions.join(' AND ')}
      ORDER BY lastMoveTimeMs DESC
      LIMIT ? OFFSET ?
    ''';
    args.addAll([limit, offset]);

    final results = await db.rawQuery(sql, args);
    return results.map(GameSessionSummary.fromMap).toList();
  }

  /// Delete a game session
  Future<void> deleteSession(String id) async {
    final db = await _db;
    await db.delete('saved_games', where: 'id = ?', whereArgs: [id]);
  }

  /// Clear all sessions
  Future<void> clearAll() async {
    final db = await _db;
    await db.delete('saved_games');
  }
}

/// Provider for the GameSessionRepository
final gameSessionRepositoryProvider = Provider<GameSessionRepository>((ref) {
  return GameSessionRepository(ref.watch(databaseServiceProvider));
});
