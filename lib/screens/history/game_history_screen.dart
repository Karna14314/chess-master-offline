import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:chess_master/core/theme/app_theme.dart';
import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/providers/game_session_viewmodel.dart';
import 'package:chess_master/providers/engine_provider.dart';
import 'package:chess_master/screens/game/game_screen.dart';
import 'package:chess_master/screens/analysis/analysis_screen.dart';
import 'package:chess/chess.dart' as chess;
import 'package:chess_master/models/game_model.dart';
import 'package:chess_master/data/repositories/game_session_repository.dart';

final gameHistoryProvider = FutureProvider<List<GameSessionSummary>>((
  ref,
) async {
  final repo = ref.read(gameSessionRepositoryProvider);
  return await repo.getRealGamesHistorySummaries(limit: 30, offset: 0);
});

/// Game history screen showing saved games
class GameHistoryScreen extends ConsumerStatefulWidget {
  const GameHistoryScreen({super.key});

  @override
  ConsumerState<GameHistoryScreen> createState() => _GameHistoryScreenState();
}

class _GameHistoryScreenState extends ConsumerState<GameHistoryScreen> {
  static const int _pageSize = 30;

  String _filterGameMode = 'all'; // 'all', 'bot', 'local'
  String _filterResult = 'all'; // 'all', 'win', 'loss', 'draw'
  String _filterStatus = 'all'; // 'all', 'completed', 'unfinished', 'analysed'

  List<GameSessionSummary> _games = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  Object? _error;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    final gen = ++_loadGeneration;
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final repo = ref.read(gameSessionRepositoryProvider);
      final page = await repo.getRealGamesHistorySummaries(
        limit: _pageSize,
        offset: 0,
        gameModeFilter: _filterGameMode,
        statusFilter: _filterStatus,
        resultFilter: _filterResult,
      );
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _games = page;
        _hasMore = page.length == _pageSize;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _error = e;
        _isLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore || _isLoading) return;
    final gen = _loadGeneration;
    setState(() => _isLoadingMore = true);
    try {
      final repo = ref.read(gameSessionRepositoryProvider);
      final page = await repo.getRealGamesHistorySummaries(
        limit: _pageSize,
        offset: _games.length,
        gameModeFilter: _filterGameMode,
        statusFilter: _filterStatus,
        resultFilter: _filterResult,
      );
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _games = [..._games, ...page];
        _hasMore = page.length == _pageSize;
        _isLoadingMore = false;
      });
    } catch (_) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() => _isLoadingMore = false);
    }
  }

  void _showFilterSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceColor(context),
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Container(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Filter Games',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 16),

                  // Game Mode Filter
                  Text(
                    'Game Mode',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      _FilterChip(
                        label: 'All',
                        selected: _filterGameMode == 'all',
                        onSelected:
                            (_) => setSheetState(() => _filterGameMode = 'all'),
                      ),
                      _FilterChip(
                        label: 'Bot',
                        selected: _filterGameMode == 'bot',
                        onSelected:
                            (_) => setSheetState(() => _filterGameMode = 'bot'),
                      ),
                      _FilterChip(
                        label: 'Local Multiplayer',
                        selected: _filterGameMode == 'local',
                        onSelected:
                            (_) =>
                                setSheetState(() => _filterGameMode = 'local'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Status Filter
                  Text(
                    'Status',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      _FilterChip(
                        label: 'All',
                        selected: _filterStatus == 'all',
                        onSelected:
                            (_) => setSheetState(() => _filterStatus = 'all'),
                      ),
                      _FilterChip(
                        label: 'Completed',
                        selected: _filterStatus == 'completed',
                        onSelected:
                            (_) =>
                                setSheetState(
                                  () => _filterStatus = 'completed',
                                ),
                      ),
                      _FilterChip(
                        label: 'Unfinished',
                        selected: _filterStatus == 'unfinished',
                        onSelected:
                            (_) =>
                                setSheetState(
                                  () => _filterStatus = 'unfinished',
                                ),
                      ),
                      _FilterChip(
                        label: 'Analysed',
                        selected: _filterStatus == 'analysed',
                        onSelected:
                            (_) =>
                                setSheetState(() => _filterStatus = 'analysed'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Result Filter
                  Text(
                    'Result',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      _FilterChip(
                        label: 'All',
                        selected: _filterResult == 'all',
                        onSelected:
                            (_) => setSheetState(() => _filterResult = 'all'),
                      ),
                      _FilterChip(
                        label: 'Win',
                        selected: _filterResult == 'win',
                        onSelected:
                            (_) => setSheetState(() => _filterResult = 'win'),
                      ),
                      _FilterChip(
                        label: 'Loss',
                        selected: _filterResult == 'loss',
                        onSelected:
                            (_) => setSheetState(() => _filterResult = 'loss'),
                      ),
                      _FilterChip(
                        label: 'Draw',
                        selected: _filterResult == 'draw',
                        onSelected:
                            (_) => setSheetState(() => _filterResult = 'draw'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),

                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(context);
                        _loadInitial();
                      },
                      child: const Text('Apply Filters'),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget body;
    if (_isLoading) {
      body = const Center(child: CircularProgressIndicator());
    } else if (_error != null) {
      body = Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text('Error loading games: $_error'),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: _loadInitial,
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    } else if (_games.isEmpty) {
      body = _buildEmptyState(context);
    } else {
      body = _buildGameList(context, _games);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Game History'),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_list),
            onPressed: _showFilterSheet,
            tooltip: 'Filter',
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _loadInitial,
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: body,
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.history,
            size: 64,
            color: AppTheme.textSecondaryFor(context).withValues(alpha: 0.5),
          ),
          const SizedBox(height: 16),
          Text(
            'No games found',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
              color: AppTheme.textSecondaryFor(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Try changing your filters',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: AppTheme.textHintFor(context),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGameList(BuildContext context, List<GameSessionSummary> games) {
    // Group games by date
    final groupedGames = <String, List<GameSessionSummary>>{};
    final dateFormat = DateFormat('MMM d, yyyy');

    for (final game in games) {
      final date = game.lastMoveTime;
      final dateKey = dateFormat.format(date);
      groupedGames.putIfAbsent(dateKey, () => []).add(game);
    }

    final itemCount = groupedGames.length + (_hasMore ? 1 : 0);

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: itemCount,
      itemBuilder: (context, index) {
        if (index == groupedGames.length) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Center(
              child:
                  _isLoadingMore
                      ? const CircularProgressIndicator()
                      : OutlinedButton(
                        onPressed: _loadMore,
                        child: const Text('Load more games'),
                      ),
            ),
          );
        }
        final dateKey = groupedGames.keys.elementAt(index);
        final dateGames = groupedGames[dateKey]!;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (index > 0) const SizedBox(height: 16),
            _buildDateHeader(context, dateKey),
            const SizedBox(height: 8),
            ...dateGames.map(
              (game) => _GameCard(
                game: game,
                onTap: () => _loadGame(context, ref, game),
                onDelete: () => _deleteGame(context, ref, game),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDateHeader(BuildContext context, String date) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: AppTheme.primaryColor,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              date,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: AppTheme.textSecondaryFor(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadGame(
    BuildContext context,
    WidgetRef ref,
    GameSessionSummary summary,
  ) async {
    final repo = ref.read(gameSessionRepositoryProvider);
    final game = await repo.getSession(summary.id);
    if (game == null) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Game could not be loaded.')),
        );
      }
      return;
    }

    final isCompleted = game.isCompleted;

    if (isCompleted) {
      // Prefer using the stored move history if available
      List<ChessMove> moves;
      if (game.moveHistory.isNotEmpty) {
        moves = game.moveHistory;
      } else {
        final pgn = game.pgn;
        if (pgn.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('No game data available to analyze.'),
              ),
            );
          }
          return;
        }

        final parsedMoves = await compute(_parsePgnToMoves, pgn);
        if (parsedMoves == null || parsedMoves.isEmpty) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Failed to parse the game moves.')),
            );
          }
          return;
        }
        moves = parsedMoves;
      }

      if (context.mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder:
                (context) => AnalysisScreen(
                  moves: moves,
                  startingFen: game.startingFen,
                  gameId: game.id,
                ),
          ),
        );
        // Refresh so a freshly analysed game shows under the Analysed filter.
        await _loadInitial();
      }
      return;
    }

    if (!context.mounted) return;
    // Resume game
    final confirm = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Resume Game?'),
            content: const Text('Do you want to continue this game?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Resume'),
              ),
            ],
          ),
    );

    if (confirm != true) return;

    // Immediately restore session synchronously so GameScreen has data right away
    ref.read(gameSessionProvider.notifier).resumeSession(game);

    // Warm up engine in the background asynchronously without blocking navigation
    ref.read(engineProvider.notifier).initialize();

    if (context.mounted) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const GameScreen()),
      );
    }
  }

  Future<void> _deleteGame(
    BuildContext context,
    WidgetRef ref,
    GameSessionSummary game,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Delete Game?'),
            content: const Text('This action cannot be undone.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
    );

    if (confirm != true) return;

    await ref.read(gameSessionRepositoryProvider).deleteSession(game.id);
    if (!mounted) return;
    setState(() {
      _games = _games.where((g) => g.id != game.id).toList();
    });

    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Game deleted')));
    }
  }

  static String _algebraic(int i) {
    final f = i & 15;
    final r = i >> 4;
    return '${String.fromCharCode(97 + f)}${8 - r}';
  }

  static List<ChessMove>? _parsePgnToMoves(String pgn) {
    try {
      final tempBoard = chess.Chess();
      if (!tempBoard.load_pgn(pgn)) return null;

      final history = tempBoard.getHistory();
      if (history.isEmpty) return null;

      final moves = <ChessMove>[];
      final replayBoard = chess.Chess();

      for (var h in history) {
        final san = h.toString();
        final success = replayBoard.move(san);
        if (!success) return null;

        final state = replayBoard.history.last;
        final move = state.move;

        moves.add(
          ChessMove(
            from: _algebraic(move.from),
            to: _algebraic(move.to),
            san: san,
            promotion: move.promotion?.toString(),
            capturedPiece: move.captured?.toString(),
            isCapture: move.captured != null,
            isCheck: replayBoard.in_check,
            isCheckmate: replayBoard.in_checkmate,
            isCastle: san.contains('O-O'),
            fen: replayBoard.fen,
          ),
        );
      }
      return moves;
    } catch (e) {
      return null;
    }
  }

}

/// Filter Chip widget
class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final ValueChanged<bool> onSelected;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
      backgroundColor: AppTheme.cardColor(context),
      selectedColor: AppTheme.primaryColor.withValues(alpha: 0.2),
      checkmarkColor: AppTheme.primaryColor,
      labelStyle: TextStyle(
        color:
            selected ? AppTheme.primaryColor : AppTheme.textPrimaryFor(context),
      ),
    );
  }
}

/// Game card widget
class _GameCard extends StatelessWidget {
  final GameSessionSummary game;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _GameCard({
    required this.game,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isCompleted = game.isCompleted;
    final isSaved = true; // game sessions are implicitly saved
    final customName = null; // Removed custom name for now

    final dateTime = game.lastMoveTime;
    final timeFormat = DateFormat('HH:mm');

    // Determine opponent display
    final opponentText =
        game.gameMode == GameMode.localMultiplayer
            ? 'Friend'
            : 'Bot (${game.difficultyElo})';
    final displayName = customName ?? 'Game vs $opponentText';

    // Determine result display
    IconData resultIcon;
    Color resultColor;
    String resultText;

    if (!isCompleted) {
      resultIcon = Icons.pause_circle_outline;
      resultColor = Colors.orange;
      resultText = 'In Progress';
    } else if (game.result == GameResult.whiteWins) {
      if (game.playerColor == PlayerColor.white) {
        resultIcon = Icons.emoji_events;
        resultColor = Colors.green;
        resultText = 'Victory';
      } else {
        resultIcon = Icons.sentiment_dissatisfied;
        resultColor = Colors.red;
        resultText = 'Defeat';
      }
    } else if (game.result == GameResult.blackWins) {
      if (game.playerColor == PlayerColor.black) {
        resultIcon = Icons.emoji_events;
        resultColor = Colors.green;
        resultText = 'Victory';
      } else {
        resultIcon = Icons.sentiment_dissatisfied;
        resultColor = Colors.red;
        resultText = 'Defeat';
      }
    } else {
      resultIcon = Icons.handshake;
      resultColor = Colors.blue;
      resultText = 'Draw';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: AppTheme.cardColor(context),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              // Result icon
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: resultColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(resultIcon, color: resultColor),
              ),
              const SizedBox(width: 12),
              // Game info
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (isSaved)
                          Padding(
                            padding: const EdgeInsets.only(left: 6),
                            child: Icon(
                              Icons.bookmark,
                              size: 16,
                              color: AppTheme.accentColor,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: resultColor.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            resultText,
                            style: TextStyle(
                              fontSize: 11,
                              color: resultColor,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (game.resultReason != null) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              game.resultReason!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${game.moveCount} moves • ${game.playerColor == PlayerColor.white ? '♔' : '♚'} as ${game.playerColor.name.capitalize()} • ${timeFormat.format(dateTime)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppTheme.textHintFor(context),
                      ),
                    ),
                  ],
                ),
              ),
              // Actions
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert),
                onSelected: (value) {
                  if (value == 'delete') {
                    onDelete();
                  }
                },
                itemBuilder:
                    (context) => [
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete, color: Colors.red),
                            SizedBox(width: 8),
                            Text('Delete'),
                          ],
                        ),
                      ),
                    ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension StringCapitalize on String {
  String capitalize() {
    if (isEmpty) return this;
    return '${this[0].toUpperCase()}${substring(1)}';
  }
}
