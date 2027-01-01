import 'dart:convert';
import 'dart:math' as math;
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Database service for game persistence
class DatabaseService {
  static DatabaseService? _instance;
  Database? _database;

  static DatabaseService get instance {
    _instance ??= DatabaseService._();
    return _instance!;
  }

  DatabaseService._();

  /// Get the database instance
  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDatabase();
    return _database!;
  }

  /// Initialize the database
  Future<Database> _initDatabase() async {
    try {
      final dbPath = await getDatabasesPath();
      final path = join(dbPath, 'chess_master.db');

      return await openDatabase(
        path,
        version: 14,
        onCreate: _onCreate,
        onUpgrade: _onUpgrade,
      );
    } catch (e) {
      debugPrint('Database initialization error: $e');
      rethrow;
    }
  }

  /// Create database tables
  Future<void> _onCreate(DatabaseExecutor db, int version) async {
    // Games table
    await db.execute('''
      CREATE TABLE games (
        id TEXT PRIMARY KEY,
        name TEXT,
        custom_name TEXT,
        pgn TEXT NOT NULL,
        fen_start TEXT,
        fen_current TEXT,
        result TEXT,
        result_reason TEXT,
        player_color TEXT,
        bot_elo INTEGER,
        game_mode TEXT,
        time_control TEXT,
        white_time_remaining INTEGER,
        black_time_remaining INTEGER,
        created_at INTEGER,
        updated_at INTEGER,
        duration_seconds INTEGER,
        move_count INTEGER,
        is_saved INTEGER DEFAULT 0,
        is_completed INTEGER DEFAULT 0,
        opening_name TEXT,
        hints_used INTEGER DEFAULT 0
      )
    ''');

    // Create indexes
    await db.execute(
      'CREATE INDEX idx_games_created ON games(created_at DESC)',
    );
    await db.execute('CREATE INDEX idx_games_saved ON games(is_saved)');
    await db.execute('CREATE INDEX idx_games_completed ON games(is_completed)');

    // Saved games table (GameSession)
    await db.execute('''
      CREATE TABLE saved_games (
        id TEXT PRIMARY KEY,
        gameMode INTEGER,
        botType INTEGER,
        difficultyLevel INTEGER,
        timeControlMinutes INTEGER,
        timeControlIncrement INTEGER,
        whiteTimeRemainingMs INTEGER,
        blackTimeRemainingMs INTEGER,
        playerColor INTEGER,
        whitePlayerName TEXT,
        blackPlayerName TEXT,
        fen TEXT,
        pgn TEXT,
        moveHistory TEXT,
        result TEXT,
        resultReason TEXT,
        startedAtMs INTEGER,
        lastMoveTimeMs INTEGER,
        isPuzzle INTEGER DEFAULT 0,
        puzzleId TEXT,
        analysisData TEXT,
        hintsUsed INTEGER DEFAULT 0,
        startingFen TEXT,
        isFlipped INTEGER DEFAULT 0,
        isRecorded INTEGER DEFAULT 0,
        whiteAccuracy REAL,
        blackAccuracy REAL,
        botId TEXT,
        campaignLevel INTEGER
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_saved_games_last_move ON saved_games(lastMoveTimeMs DESC)',
    );

    // Puzzle History table
    await db.execute('''
      CREATE TABLE puzzle_history (
        id TEXT PRIMARY KEY,
        puzzle_id TEXT NOT NULL,
        is_solved INTEGER DEFAULT 0,
        time_spent_ms INTEGER,
        moves_used INTEGER,
        timestamp INTEGER
      )
    ''');

    // Statistics table (single row)
    await db.execute('''
      CREATE TABLE statistics (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        total_games INTEGER DEFAULT 0,
        wins INTEGER DEFAULT 0,
        losses INTEGER DEFAULT 0,
        draws INTEGER DEFAULT 0,
        puzzles_solved INTEGER DEFAULT 0,
        puzzles_attempted INTEGER DEFAULT 0,
        current_puzzle_rating INTEGER DEFAULT 1200,
        games_by_elo TEXT,
        openings_played TEXT,
        total_moves INTEGER DEFAULT 0,
        total_game_time_seconds INTEGER DEFAULT 0,
        hints_used INTEGER DEFAULT 0,
        last_updated INTEGER,
        current_game_elo INTEGER DEFAULT 400,
        initial_game_elo INTEGER DEFAULT 400,
        consecutive_wins INTEGER DEFAULT 0,
        consecutive_losses INTEGER DEFAULT 0,
        elo_history TEXT,
        highest_puzzle_rating INTEGER DEFAULT 1200,
        strongest_bot_elo_beaten INTEGER DEFAULT 0,
        games_analysed INTEGER DEFAULT 0,
        max_win_streak INTEGER DEFAULT 0,
        best_elo_date INTEGER DEFAULT 0,
        wins_as_white INTEGER DEFAULT 0,
        wins_as_black INTEGER DEFAULT 0,
        max_puzzle_streak INTEGER DEFAULT 0
      )
    ''');

    // Insert default statistics row
    await db.insert('statistics', {
      'id': 1,
      'total_games': 0,
      'wins': 0,
      'losses': 0,
      'draws': 0,
      'last_updated': DateTime.now().millisecondsSinceEpoch,
    });

    // Puzzle progress table
    await db.execute('''
      CREATE TABLE puzzle_progress (
        puzzle_id INTEGER PRIMARY KEY,
        attempts INTEGER DEFAULT 0,
        solved INTEGER DEFAULT 0,
        last_attempted INTEGER
      )
    ''');

    // Analysis cache table (full game analysis)
    await db.execute('''
      CREATE TABLE analysis_cache (
        game_id TEXT PRIMARY KEY,
        fen TEXT NOT NULL,
        moves TEXT NOT NULL,
        analysis_json TEXT NOT NULL,
        engine_depth INTEGER,
        analyzed_at INTEGER
      )
    ''');

    // Position eval cache (per-position evaluations)
    await db.execute('''
      CREATE TABLE IF NOT EXISTS eval_cache (
        fen TEXT NOT NULL,
        depth INTEGER NOT NULL,
        multipv INTEGER NOT NULL,
        evaluation REAL NOT NULL,
        engine_lines TEXT NOT NULL,
        is_mate INTEGER DEFAULT 0,
        mate_in INTEGER,
        created_at INTEGER DEFAULT (strftime('%s', 'now')),
        PRIMARY KEY (fen, depth, multipv)
      )
    ''');
  }

  /// Handle database upgrades
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    debugPrint('Upgrading database from version $oldVersion to $newVersion');

    // Handle migrations between versions using a transaction
    await db.transaction((txn) async {
      for (int version = oldVersion + 1; version <= newVersion; version++) {
        await _migrateToVersion(txn, version);
      }
    });
  }

  /// Migrate database to specific version
  Future<void> _migrateToVersion(DatabaseExecutor db, int version) async {
    switch (version) {
      case 1:
        // Initial version - tables should already be created by onCreate
        // But if we're upgrading from a version without tables, create them
        await _createTablesIfNotExist(db);
        break;
      case 2:
        // Add game_mode column to games table
        await db.execute('ALTER TABLE games ADD COLUMN game_mode TEXT');
        debugPrint('Added game_mode column to games table');
        break;
      case 3:
        // Add custom_name column to games table
        await db.execute('ALTER TABLE games ADD COLUMN custom_name TEXT');
        debugPrint('Added custom_name column to games table');
        break;
      case 4:
        // Create saved_games and puzzle_history tables
        await db.execute('''
          CREATE TABLE saved_games (
            id TEXT PRIMARY KEY,
            gameMode INTEGER,
            botType INTEGER,
            difficultyLevel INTEGER,
            timeControlMinutes INTEGER,
            timeControlIncrement INTEGER,
            whiteTimeRemainingMs INTEGER,
            blackTimeRemainingMs INTEGER,
            playerColor INTEGER,
            whitePlayerName TEXT,
            blackPlayerName TEXT,
            fen TEXT,
            pgn TEXT,
            moveHistory TEXT,
            result TEXT,
            resultReason TEXT,
            startedAtMs INTEGER,
            lastMoveTimeMs INTEGER,
            isPuzzle INTEGER DEFAULT 0,
            puzzleId TEXT,
            analysisData TEXT,
            hintsUsed INTEGER DEFAULT 0,
            startingFen TEXT,
            isFlipped INTEGER DEFAULT 0,
            isRecorded INTEGER DEFAULT 0,
            whiteAccuracy REAL,
            blackAccuracy REAL
          )
        ''');
        await db.execute(
          'CREATE INDEX idx_saved_games_last_move ON saved_games(lastMoveTimeMs DESC)',
        );

        await db.execute('''
          CREATE TABLE puzzle_history (
            id TEXT PRIMARY KEY,
            puzzle_id TEXT NOT NULL,
            is_solved INTEGER DEFAULT 0,
            time_spent_ms INTEGER,
            moves_used INTEGER,
            timestamp INTEGER
          )
        ''');
        debugPrint('Added saved_games and puzzle_history tables');
        break;
      case 5:
        // Add hintsUsed to saved_games
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN hintsUsed INTEGER DEFAULT 0',
        );
        debugPrint('Added hintsUsed column to saved_games table');
        break;
      case 6:
        // Add startingFen to saved_games
        await db.execute('ALTER TABLE saved_games ADD COLUMN startingFen TEXT');
        debugPrint('Added startingFen column to saved_games table');
        break;
      case 7:
        // Add missing columns to statistics table
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN total_moves INTEGER DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN total_game_time_seconds INTEGER DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN hints_used INTEGER DEFAULT 0',
        );
        debugPrint('Added missing columns to statistics table');
        break;
      case 8:
        // Add new columns to saved_games
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN isFlipped INTEGER DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN isRecorded INTEGER DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN whiteAccuracy REAL',
        );
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN blackAccuracy REAL',
        );
        debugPrint('Added new columns to saved_games table');
        break;
      case 9:
        await db.execute('''
          CREATE TABLE IF NOT EXISTS eval_cache (
            fen TEXT NOT NULL,
            depth INTEGER NOT NULL,
            multipv INTEGER NOT NULL,
            evaluation REAL NOT NULL,
            engine_lines TEXT NOT NULL,
            is_mate INTEGER DEFAULT 0,
            mate_in INTEGER,
            created_at INTEGER DEFAULT (strftime('%s', 'now')),
            PRIMARY KEY (fen, depth, multipv)
          )
        ''');
        debugPrint('Added eval_cache table');
        break;
      case 10:
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN current_game_elo INTEGER DEFAULT 1500',
        );
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN consecutive_wins INTEGER DEFAULT 0',
        );
        await db.execute(
          'ALTER TABLE statistics ADD COLUMN consecutive_losses INTEGER DEFAULT 0',
        );
        await db.execute('ALTER TABLE statistics ADD COLUMN elo_history TEXT');
        debugPrint('Added game ELO columns to statistics table');
        break;
      case 11:
        await db.execute('ALTER TABLE saved_games ADD COLUMN botId TEXT');
        await db.execute(
          'ALTER TABLE saved_games ADD COLUMN campaignLevel INTEGER',
        );
        debugPrint('Added botId/campaignLevel to saved_games table');
        break;
      case 12:
        // Persisted-stats repair: these columns were written by the app but
        // never existed in upgraded databases, so every save silently failed
        // and ratings reset every restart. ADD COLUMN is idempotent-guarded
        // because DBs created fresh on v12 already have them.
        for (final column in [
          'highest_puzzle_rating INTEGER DEFAULT 1200',
          'strongest_bot_elo_beaten INTEGER DEFAULT 0',
          'games_analysed INTEGER DEFAULT 0',
          'max_win_streak INTEGER DEFAULT 0',
          'best_elo_date INTEGER DEFAULT 0',
          'wins_as_white INTEGER DEFAULT 0',
          'wins_as_black INTEGER DEFAULT 0',
          'max_puzzle_streak INTEGER DEFAULT 0',
        ]) {
          try {
            await db.execute('ALTER TABLE statistics ADD COLUMN $column');
          } catch (_) {
            // Column already exists — safe to ignore.
          }
        }
        // Normalize never-played ratings to the 400 starting baseline.
        try {
          await db.execute(
            'UPDATE statistics SET current_game_elo = 400 '
            'WHERE total_games = 0 AND '
            '(current_game_elo IS NULL OR current_game_elo IN (0, 1000, 1500))',
          );
        } catch (_) {}
        debugPrint('Repaired statistics columns + 400 baseline');
        break;
      case 13:
        // initial_game_elo was written by the app but never existed as a
        // column, so every statistics save failed silently (no such column)
        // and ratings reset on every restart. Add it idempotently, backfill
        // it, and normalize stale legacy defaults (1500/1000) still sitting
        // on barely-played profiles with no recorded history.
        try {
          await db.execute(
            'ALTER TABLE statistics ADD COLUMN initial_game_elo INTEGER DEFAULT 400',
          );
        } catch (_) {
          // Column already exists — safe to ignore.
        }
        try {
          await db.execute(
            'UPDATE statistics SET initial_game_elo = 400 '
            'WHERE initial_game_elo IS NULL',
          );
        } catch (_) {}
        try {
          await db.execute(
            'UPDATE statistics SET current_game_elo = '
            'COALESCE(initial_game_elo, 400) '
            'WHERE (elo_history IS NULL OR elo_history = \'[]\') '
            'AND total_games < 10 '
            'AND current_game_elo IN (1000, 1500)',
          );
        } catch (_) {}
        debugPrint('Added initial_game_elo + normalized legacy ratings');
        break;
      case 14:
        await reconcileBlackGameStats(db);
        break;
    }
  }

  /// Idempotently reconciles saved completed real games into `statistics`:
  /// 1. Reclassifies previously recorded Black wins that were misattributed to
  ///    `wins_as_white` (v1.0.102 omitted `isPlayerWhite` when recording stats),
  ///    without dropping `wins_as_white` below recorded White wins.
  /// 2. Records any completed `isRecorded = 0` games lost to the rapid-Rematch
  ///    cancellation race and marks them `isRecorded = 1`.
  /// Never deletes rows or decrements total wins/losses/draws/games.
  static Future<void> reconcileBlackGameStats(DatabaseExecutor db) async {
    final statsRows = await db.query('statistics', where: 'id = 1', limit: 1);
    if (statsRows.isEmpty) return;
    final stats = statsRows.first;

    final rows = await db.query(
      'saved_games',
      columns: [
        'id',
        'playerColor',
        'result',
        'isRecorded',
        'startedAtMs',
        'lastMoveTimeMs',
      ],
      where:
          'COALESCE(isPuzzle, 0) = 0 AND COALESCE(gameMode, 0) NOT IN (2, 3) '
          'AND result IS NOT NULL',
    );
    if (rows.isEmpty) return;

    int recordedWhiteWins = 0;
    int recordedBlackWins = 0;
    int unrecordedWinsWhite = 0;
    int unrecordedWinsBlack = 0;
    int unrecordedLosses = 0;
    int unrecordedDraws = 0;
    int unrecordedTimeSeconds = 0;
    final unrecordedIds = <String>[];

    for (final row in rows) {
      final id = row['id'] as String?;
      final result = row['result'] as String?;
      if (id == null || result == null || result == 'ongoing') continue;
      final playerColor = (row['playerColor'] as num?)?.toInt() ?? 0;
      final isBlack = playerColor == 1;
      final isRecorded = ((row['isRecorded'] as num?)?.toInt() ?? 0) == 1;

      if (isRecorded) {
        if (result == 'whiteWins' && !isBlack) {
          recordedWhiteWins++;
        } else if (result == 'blackWins' && isBlack) {
          recordedBlackWins++;
        }
        continue;
      }

      unrecordedIds.add(id);
      if (result == 'draw') {
        unrecordedDraws++;
      } else if ((result == 'whiteWins' && !isBlack) ||
          (result == 'blackWins' && isBlack)) {
        if (isBlack) {
          unrecordedWinsBlack++;
        } else {
          unrecordedWinsWhite++;
        }
      } else if ((result == 'whiteWins' && isBlack) ||
          (result == 'blackWins' && !isBlack)) {
        unrecordedLosses++;
      }

      final startedAtMs = (row['startedAtMs'] as num?)?.toInt();
      final lastMoveTimeMs = (row['lastMoveTimeMs'] as num?)?.toInt();
      if (startedAtMs != null &&
          lastMoveTimeMs != null &&
          lastMoveTimeMs > startedAtMs) {
        unrecordedTimeSeconds += (lastMoveTimeMs - startedAtMs) ~/ 1000;
      }
    }

    int unrecordedMoves = 0;
    if (unrecordedIds.isNotEmpty) {
      for (final id in unrecordedIds) {
        final moveRows = await db.query(
          'saved_games',
          columns: ['moveHistory'],
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        if (moveRows.isEmpty) continue;
        final rawHistory = moveRows.first['moveHistory'] as String?;
        if (rawHistory == null || rawHistory.isEmpty) continue;
        try {
          final decoded = jsonDecode(rawHistory);
          if (decoded is List) {
            unrecordedMoves += decoded.length;
          }
        } catch (_) {
          // Malformed moveHistory JSON — keep row intact, skip move count.
        }
      }
    }

    final currentTotalGames = (stats['total_games'] as num?)?.toInt() ?? 0;
    final currentWins = (stats['wins'] as num?)?.toInt() ?? 0;
    final currentLosses = (stats['losses'] as num?)?.toInt() ?? 0;
    final currentDraws = (stats['draws'] as num?)?.toInt() ?? 0;
    final currentWinsAsWhite = (stats['wins_as_white'] as num?)?.toInt() ?? 0;
    final currentWinsAsBlack = (stats['wins_as_black'] as num?)?.toInt() ?? 0;
    final currentTotalMoves = (stats['total_moves'] as num?)?.toInt() ?? 0;
    final currentTotalTime =
        (stats['total_game_time_seconds'] as num?)?.toInt() ?? 0;

    int newWinsAsWhite = currentWinsAsWhite;
    int newWinsAsBlack = currentWinsAsBlack;

    // 1. Shift previously misattributed recorded Black wins into wins_as_black.
    final unattributedWins = math.max(
      0,
      currentWins - (currentWinsAsWhite + currentWinsAsBlack),
    );
    int blackDeficit = math.max(0, recordedBlackWins - newWinsAsBlack);
    if (blackDeficit > 0 && unattributedWins > 0) {
      final fromUnattributed = math.min(blackDeficit, unattributedWins);
      newWinsAsBlack += fromUnattributed;
      blackDeficit -= fromUnattributed;
    }
    if (blackDeficit > 0) {
      final reclassifiableFromWhite = math.max(
        0,
        newWinsAsWhite - recordedWhiteWins,
      );
      final shift = math.min(blackDeficit, reclassifiableFromWhite);
      newWinsAsWhite -= shift;
      newWinsAsBlack += shift;
    }

    // 2. Add unrecorded completed games.
    final unrecordedTotal =
        unrecordedWinsWhite +
        unrecordedWinsBlack +
        unrecordedLosses +
        unrecordedDraws;
    final colorShiftChanged =
        newWinsAsWhite != currentWinsAsWhite ||
        newWinsAsBlack != currentWinsAsBlack;

    if (colorShiftChanged || unrecordedIds.isNotEmpty) {
      await db.update(
        'statistics',
        {
          'total_games': currentTotalGames + unrecordedTotal,
          'wins': currentWins + unrecordedWinsWhite + unrecordedWinsBlack,
          'losses': currentLosses + unrecordedLosses,
          'draws': currentDraws + unrecordedDraws,
          'wins_as_white': newWinsAsWhite + unrecordedWinsWhite,
          'wins_as_black': newWinsAsBlack + unrecordedWinsBlack,
          'total_moves': currentTotalMoves + unrecordedMoves,
          'total_game_time_seconds': currentTotalTime + unrecordedTimeSeconds,
          'last_updated': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = 1',
      );
    }

    for (final id in unrecordedIds) {
      await db.update(
        'saved_games',
        {'isRecorded': 1},
        where: 'id = ?',
        whereArgs: [id],
      );
    }
    if (colorShiftChanged || unrecordedIds.isNotEmpty) {
      debugPrint(
        'Reconciled Black game stats: '
        'shiftedWhiteToBlack=${currentWinsAsWhite - newWinsAsWhite}, '
        'unrecordedGames=$unrecordedTotal',
      );
    }
  }

  /// Create tables if they don't exist (for migrations from version 0)
  Future<void> _createTablesIfNotExist(DatabaseExecutor db) async {
    // Check if statistics table exists
    final tables = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='statistics'",
    );

    if (tables.isEmpty) {
      debugPrint('Creating missing tables during migration...');
      await _onCreate(db, 1);
    }
  }

  // ==================== GAME OPERATIONS ====================

  /// Save a game
  Future<void> saveGame(Map<String, dynamic> game) async {
    final db = await database;
    await db.insert(
      'games',
      game,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Update a game
  Future<void> updateGame(String id, Map<String, dynamic> updates) async {
    final db = await database;
    await db.update(
      'games',
      {...updates, 'updated_at': DateTime.now().millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Get a game by ID
  Future<Map<String, dynamic>?> getGame(String id) async {
    final db = await database;
    final results = await db.query(
      'games',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return results.isNotEmpty ? results.first : null;
  }

  /// Get all games
  Future<List<Map<String, dynamic>>> getAllGames({
    bool savedOnly = false,
    bool completedOnly = false,
    int? limit,
    int? offset,
  }) async {
    final db = await database;

    String? where;
    List<dynamic>? whereArgs;

    if (savedOnly && completedOnly) {
      where = 'is_saved = 1 AND is_completed = 1';
    } else if (savedOnly) {
      where = 'is_saved = 1';
    } else if (completedOnly) {
      where = 'is_completed = 1';
    }

    return await db.query(
      'games',
      where: where,
      whereArgs: whereArgs,
      orderBy: 'updated_at DESC',
      limit: limit,
      offset: offset,
    );
  }

  /// Get recent games (excluding completed ones for "Continue" section)
  Future<List<Map<String, dynamic>>> getRecentGames({
    int limit = 10,
    bool includeCompleted = true,
  }) async {
    final db = await database;

    String? where;
    if (!includeCompleted) {
      where = 'is_completed = 0';
    }

    return await db.query(
      'games',
      where: where,
      orderBy: 'updated_at DESC',
      limit: limit,
    );
  }

  /// Get the most recent unfinished game
  Future<Map<String, dynamic>?> getLastUnfinishedGame() async {
    final db = await database;
    final results = await db.query(
      'games',
      where: 'is_completed = 0',
      orderBy: 'updated_at DESC',
      limit: 1,
    );
    return results.isNotEmpty ? results.first : null;
  }

  /// Update game custom name
  Future<void> updateGameName(String id, String customName) async {
    final db = await database;
    await db.update(
      'games',
      {
        'custom_name': customName,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// Delete a game
  Future<void> deleteGame(String id) async {
    final db = await database;
    await db.delete('games', where: 'id = ?', whereArgs: [id]);
  }

  /// Delete all games
  Future<void> deleteAllGames() async {
    final db = await database;
    await db.delete('games');
  }

  /// Search games by date range
  Future<List<Map<String, dynamic>>> searchGamesByDate({
    required DateTime start,
    required DateTime end,
  }) async {
    final db = await database;
    return await db.query(
      'games',
      where: 'created_at >= ? AND created_at <= ?',
      whereArgs: [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
      orderBy: 'created_at DESC',
    );
  }

  /// Search games by result
  Future<List<Map<String, dynamic>>> searchGamesByResult(String result) async {
    final db = await database;
    return await db.query(
      'games',
      where: 'result = ?',
      whereArgs: [result],
      orderBy: 'created_at DESC',
    );
  }

  // ==================== ANALYSIS OPERATIONS ====================

  /// Save analysis result
  Future<void> saveAnalysis(
    String gameId,
    String fen,
    String moves,
    String analysisJson,
    int depth,
  ) async {
    final db = await database;
    await db.insert('analysis_cache', {
      'game_id': gameId,
      'fen': fen,
      'moves': moves,
      'analysis_json': analysisJson,
      'engine_depth': depth,
      'analyzed_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Get analysis result
  Future<Map<String, dynamic>?> getAnalysis(String gameId) async {
    final db = await database;
    final results = await db.query(
      'analysis_cache',
      where: 'game_id = ?',
      whereArgs: [gameId],
      limit: 1,
    );
    return results.isNotEmpty ? results.first : null;
  }

  // ==================== STATISTICS OPERATIONS ====================

  /// Get statistics
  Future<Map<String, dynamic>?> getStatistics() async {
    try {
      final db = await database;
      final results = await db.query('statistics', where: 'id = 1');
      return results.isNotEmpty ? results.first : null;
    } catch (e) {
      debugPrint('Error getting statistics: $e');
      // Return default statistics if table doesn't exist
      return {
        'id': 1,
        'total_games': 0,
        'wins': 0,
        'losses': 0,
        'draws': 0,
        'puzzles_solved': 0,
        'puzzles_attempted': 0,
        'current_puzzle_rating': 1200,
        'last_updated': DateTime.now().millisecondsSinceEpoch,
      };
    }
  }

  /// Update statistics
  Future<void> updateStatistics(Map<String, dynamic> updates) async {
    final db = await database;

    // Check if statistics row exists
    final results = await db.query('statistics', where: 'id = 1');
    if (results.isEmpty) {
      await db.insert('statistics', {
        ...updates,
        'id': 1,
        'last_updated': DateTime.now().millisecondsSinceEpoch,
      });
    } else {
      await db.update('statistics', {
        ...updates,
        'last_updated': DateTime.now().millisecondsSinceEpoch,
      }, where: 'id = 1');
    }
  }

  // ==================== PUZZLE PROGRESS ====================

  /// Save puzzle progress
  Future<void> savePuzzleProgress(int puzzleId, bool solved) async {
    final db = await database;
    final existing = await db.query(
      'puzzle_progress',
      where: 'puzzle_id = ?',
      whereArgs: [puzzleId],
    );

    int attempts = 1;
    if (existing.isNotEmpty) {
      attempts = (existing.first['attempts'] as int? ?? 0) + 1;
    }

    await db.insert('puzzle_progress', {
      'puzzle_id': puzzleId,
      'attempts': attempts,
      'solved':
          solved ? 1 : (existing.isNotEmpty ? existing.first['solved'] : 0),
      'last_attempted': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// Get puzzle history
  Future<List<Map<String, dynamic>>> getPuzzleHistory({int limit = 50}) async {
    final db = await database;
    return await db.query(
      'puzzle_progress',
      orderBy: 'last_attempted DESC',
      limit: limit,
    );
  }

  /// Increment game count
  Future<void> incrementGameStats({
    required bool isWin,
    required bool isLoss,
    required bool isDraw,
    required int botElo,
  }) async {
    final stats = await getStatistics();
    if (stats == null) return;

    final updates = <String, dynamic>{
      'total_games': (stats['total_games'] as int) + 1,
    };

    if (isWin) {
      updates['wins'] = (stats['wins'] as int) + 1;
    } else if (isLoss) {
      updates['losses'] = (stats['losses'] as int) + 1;
    } else if (isDraw) {
      updates['draws'] = (stats['draws'] as int) + 1;
    }

    await updateStatistics(updates);
  }

  // ==================== EVAL CACHE OPERATIONS ====================

  static const int _maxEvalCacheRows = 3000;
  static const int _evalCachePruneInterval = 50;
  int _evalCacheWritesSincePrune = 0;

  /// Cache a position evaluation result
  Future<void> cacheEvaluation({
    required String fen,
    required int depth,
    required int multiPv,
    required double evaluation,
    required String engineLines,
    bool isMate = false,
    int? mateIn,
  }) async {
    try {
      final db = await database;
      await db.insert('eval_cache', {
        'fen': fen,
        'depth': depth,
        'multipv': multiPv,
        'evaluation': evaluation,
        'engine_lines': engineLines,
        'is_mate': isMate ? 1 : 0,
        'mate_in': mateIn,
        'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

      _evalCacheWritesSincePrune++;
      if (_evalCacheWritesSincePrune >= _evalCachePruneInterval) {
        _evalCacheWritesSincePrune = 0;
        await db.rawDelete(
          '''
          DELETE FROM eval_cache
          WHERE rowid NOT IN (
            SELECT rowid FROM eval_cache
            ORDER BY created_at DESC, rowid DESC
            LIMIT ?
          )
          ''',
          [_maxEvalCacheRows],
        );
      }
    } catch (e) {
      debugPrint('Error caching eval: $e');
    }
  }

  /// Get cached evaluation for a position.
  /// Returns null if no cached result meets the requirements.
  Future<Map<String, dynamic>?> getCachedEvaluation({
    required String fen,
    required int requiredDepth,
    required int requiredMultiPv,
  }) async {
    try {
      final db = await database;
      final results = await db.query(
        'eval_cache',
        where: 'fen = ? AND depth >= ? AND multipv >= ?',
        whereArgs: [fen, requiredDepth, requiredMultiPv],
        orderBy: 'depth DESC',
        limit: 1,
      );
      return results.isNotEmpty ? results.first : null;
    } catch (e) {
      debugPrint('Error getting cached eval: $e');
      return null;
    }
  }

  /// Clear all cached evaluations
  Future<void> clearEvaluationCache() async {
    try {
      final db = await database;
      await db.delete('eval_cache');
    } catch (e) {
      debugPrint('Error clearing eval cache: $e');
    }
  }

  /// Close database
  Future<void> close() async {
    final db = await database;
    await db.close();
    _database = null;
  }
}

/// Provider for database service
final databaseServiceProvider = Provider<DatabaseService>((ref) {
  return DatabaseService.instance;
});
