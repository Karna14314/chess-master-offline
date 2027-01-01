import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:chess_master/core/theme/app_theme.dart';
import 'package:chess_master/screens/analysis/analysis_screen.dart';
import 'package:chess_master/screens/analysis/pgn_import_screen.dart';
import 'package:chess_master/data/repositories/game_session_repository.dart';
import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/providers/game_session_viewmodel.dart';
import 'package:chess_master/widgets/shared/app_card.dart';
import 'package:chess_master/widgets/shared/app_badge.dart';
import 'package:chess_master/widgets/shared/mini_board.dart';
import 'package:chess_master/screens/history/game_history_screen.dart';

/// Enhanced analysis menu screen matching the new requirements
class AnalysisMenuScreen extends ConsumerStatefulWidget {
  final bool showAppBar;
  const AnalysisMenuScreen({super.key, this.showAppBar = false});

  @override
  ConsumerState<AnalysisMenuScreen> createState() => _AnalysisMenuScreenState();
}

class _AnalysisMenuScreenState extends ConsumerState<AnalysisMenuScreen> {
  Future<List<GameSessionSummary>>? _recentGamesFuture;

  @override
  void initState() {
    super.initState();
    _refreshRecentGames();
  }

  void _refreshRecentGames() {
    _recentGamesFuture = ref
        .read(gameSessionRepositoryProvider)
        .getRealGamesHistorySummaries(limit: 5);
  }

  @override
  Widget build(BuildContext context) {
    final hasActiveGame = ref.watch(
      gameSessionProvider.select((s) => s != null && s.moveHistory.isNotEmpty),
    );

    // Refresh cached recent-games summaries only when a game changes ID or completes,
    // avoiding full-table SQLite/StandardMessageCodec churn on every board tap or move.
    ref.listen<(String?, bool?)>(
      gameSessionProvider.select((s) => (s?.id, s?.isCompleted)),
      (previous, next) {
        if (previous != next && mounted) {
          setState(_refreshRecentGames);
        }
      },
    );

    return Scaffold(
      appBar: widget.showAppBar
          ? AppBar(
              backgroundColor: Theme.of(context).colorScheme.surface,
              elevation: 0,
              title: const Text(
                'Game Analysis',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            )
          : null,
      body: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Analyze your games using Stockfish.',
                    style: TextStyle(
                      fontSize: 16,
                      color: AppTheme.textSecondaryFor(context),
                    ),
                  ),
                  const SizedBox(height: 24),

                  if (hasActiveGame) ...[
                    _SectionHeader(title: 'Current Game'),
                    _AnalysisOptionCard(
                      title: 'Analyze Current Game',
                      subtitle: 'Review your ongoing or recently finished game',
                      icon: Icons.grid_on_outlined,
                      color: AppTheme.primaryColor,
                      onTap: () {
                        final gameSession = ref.read(gameSessionProvider);
                        if (gameSession == null ||
                            gameSession.moveHistory.isEmpty) {
                          return;
                        }
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder:
                                (context) => AnalysisScreen(
                                  moves: gameSession.moveHistory,
                                  startingFen: gameSession.startingFen,
                                  gameId: gameSession.id,
                                ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 24),
                  ],

                  _SectionHeader(title: 'Import'),
                  _AnalysisOptionCard(
                    title: 'Import PGN',
                    subtitle:
                        'Analyze games from any chess platform. Supports .pgn files.',
                    icon: Icons.upload_file_outlined,
                    color: Colors.purpleAccent,
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const PgnImportScreen(),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 32),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Expanded(
                        child: _SectionHeader(title: 'Recent Analyses'),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const GameHistoryScreen(),
                            ),
                          );
                        },
                        child: Text(
                          'View Full History',
                          style: TextStyle(
                            color: AppTheme.primaryColor,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // History list (lightweight summaries cached in state)
          FutureBuilder<List<GameSessionSummary>>(
            future: _recentGamesFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32.0),
                    child: Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.primaryColor,
                      ),
                    ),
                  ),
                );
              }

              final games = snapshot.data ?? [];

              if (games.isEmpty) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 48.0,
                      horizontal: 16.0,
                    ),
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.query_stats_outlined,
                            size: 64,
                            color: AppTheme.textHintFor(
                              context,
                            ).withValues(alpha: 0.5),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No analyzed games yet',
                            style: TextStyle(
                              fontSize: 18,
                              color: AppTheme.textSecondaryFor(context),
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Play a game or import a PGN to get started.',
                            style: TextStyle(
                              fontSize: 14,
                              color: AppTheme.textHintFor(context),
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }

              return SliverList(
                delegate: SliverChildBuilderDelegate((context, index) {
                  final game = games[index];
                  return Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16.0,
                      vertical: 6.0,
                    ),
                    child: _SavedGameSummaryCard(
                      game: game,
                      onTap: () => _openSummaryForAnalysis(context, game),
                    ),
                  );
                }, childCount: games.length),
              );
            },
          ),
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }

  Future<void> _openSummaryForAnalysis(
    BuildContext context,
    GameSessionSummary summary,
  ) async {
    final session = await ref
        .read(gameSessionRepositoryProvider)
        .getSession(summary.id);
    if (!context.mounted) return;
    if (session == null || session.moveHistory.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No moves available for this game.')),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (context) => AnalysisScreen(
              moves: session.moveHistory,
              startingFen: session.startingFen,
              gameId: session.id,
            ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  const _SectionHeader({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.bold,
          color: AppTheme.textPrimaryFor(context),
        ),
      ),
    );
  }
}

class _AnalysisOptionCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _AnalysisOptionCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppTheme.space16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(AppTheme.space12),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: color, size: 28),
          ),
          const SizedBox(width: AppTheme.space16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimaryFor(context),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppTheme.textSecondaryFor(context),
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppTheme.space8),
          Icon(
            Icons.chevron_right_rounded,
            color: AppTheme.textHintFor(context),
            size: 24,
          ),
        ],
      ),
    );
  }
}

class _SavedGameSummaryCard extends StatelessWidget {
  final GameSessionSummary game;
  final VoidCallback onTap;

  const _SavedGameSummaryCard({required this.game, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final dateStr = game.lastMoveTime.toString().split(' ')[0];
    final result = game.result?.displayName ?? 'Ongoing';

    final bool isHuman = game.gameMode == GameMode.localMultiplayer;
    final String opponent =
        game.gameMode == GameMode.bot
            ? 'Bot (${game.difficultyElo})'
            : 'Unknown';

    // Determine badge color and icon for result
    final Color badgeColor;
    final IconData badgeIcon;
    final lower = result.toLowerCase();
    if (lower.contains('win') || lower.contains('won')) {
      badgeColor = AppTheme.emeraldGreen;
      badgeIcon = Icons.check_circle_outline_rounded;
    } else if (lower.contains('loss') || lower.contains('lost')) {
      badgeColor = AppTheme.crimsonRed;
      badgeIcon = Icons.cancel_outlined;
    } else if (lower.contains('draw')) {
      badgeColor = AppTheme.amberGold;
      badgeIcon = Icons.remove_circle_outline_rounded;
    } else {
      badgeColor = AppTheme.royalBlue;
      badgeIcon = Icons.info_outline_rounded;
    }

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.all(AppTheme.space16),
      child: Row(
        children: [
          MiniBoard(
            size: 52,
            isFlipped: game.playerColor == PlayerColor.black,
            borderRadius: AppTheme.radiusSm,
          ),
          const SizedBox(width: AppTheme.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isHuman ? 'Human Game' : 'vs $opponent',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimaryFor(context),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    AppBadge.status(label: result, color: badgeColor, icon: badgeIcon),
                    Text(
                      '• ${game.moveCount} moves',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondaryFor(context),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (game.isAnalysed)
                const Icon(
                  Icons.analytics_outlined,
                  size: 16,
                  color: AppTheme.emeraldGreen,
                ),
              const SizedBox(height: 4),
              Text(
                dateStr,
                style: TextStyle(
                  fontSize: 11,
                  color: AppTheme.textHintFor(context),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
