import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:chess_master/core/constants/app_constants.dart';
import 'package:chess_master/core/services/diagnostics_service.dart';
import 'package:chess_master/core/services/stockfish_service.dart';
import 'package:chess_master/data/repositories/game_session_repository.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const startPos = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

  group('StockfishService stop/setoption v1.0.101 fixes', () {
    late StockfishService service;
    late ReceivePort commandPort;
    late List<String> sentCommands;
    late StreamSubscription<dynamic> portSub;

    setUp(() {
      service = StockfishService.instance;
      service.resetTestState();
      commandPort = ReceivePort();
      sentCommands = <String>[];
      portSub = commandPort.listen((msg) {
        if (msg is Map && msg['type'] == 'stdin') {
          sentCommands.add(msg['command'] as String);
        }
      });
    });

    tearDown(() async {
      await portSub.cancel();
      commandPort.close();
      try {
        await service.dispose();
      } catch (_) {}
      service.resetTestState();
    });

    test(
      'setSkillLevel waits for bestmove when stopPending is active',
      () async {
        service.setReadyForTesting(
          immediateReadyOk: true,
          commandPort: commandPort.sendPort,
        );
        service.searchTimeoutForTesting = const Duration(seconds: 5);

        final searchFuture = service.getBestMove(
          fen: startPos,
          depth: 5,
          thinkTimeMs: 500,
        );
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (!sentCommands.any((c) => c.startsWith('go ')) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(sentCommands.any((c) => c.startsWith('go ')), isTrue);

        service.disableImmediateReadyOkForTesting();
        service.stopAnalysis();
        final skillFuture = service.setSkillLevel(1800);

        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          sentCommands.any((c) => c.contains('UCI_Elo value 1800')),
          isFalse,
          reason: 'setSkillLevel must wait until bestmove arrives',
        );

        service.emitEngineLineForTesting('bestmove e2e4');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        service.emitEngineLineForTesting('readyok');

        await searchFuture.timeout(const Duration(seconds: 5));
        await skillFuture.timeout(const Duration(seconds: 5));

        final flushDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (!sentCommands.any((c) => c.contains('UCI_Elo value 1800')) &&
            DateTime.now().isBefore(flushDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final stopIdx = sentCommands.indexOf('stop');
        final eloIdx = sentCommands.indexWhere(
          (c) => c.contains('UCI_Elo value 1800'),
        );
        expect(stopIdx, greaterThanOrEqualTo(0));
        expect(eloIdx, greaterThan(stopIdx));
      },
    );

    test(
      'setMaxStrength waits for bestmove when stopPending is active',
      () async {
        service.setReadyForTesting(
          immediateReadyOk: true,
          commandPort: commandPort.sendPort,
        );
        service.searchTimeoutForTesting = const Duration(seconds: 5);

        final searchFuture = service.getBestMove(
          fen: startPos,
          depth: 5,
          thinkTimeMs: 500,
        );
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (!sentCommands.any((c) => c.startsWith('go ')) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        expect(sentCommands.any((c) => c.startsWith('go ')), isTrue);

        service.disableImmediateReadyOkForTesting();
        service.stopAnalysis();
        final maxFuture = service.setMaxStrength();

        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(
          sentCommands.any((c) => c.contains('UCI_LimitStrength value false')),
          isFalse,
          reason: 'setMaxStrength must wait until bestmove arrives',
        );

        service.emitEngineLineForTesting('bestmove e2e4');
        await Future<void>.delayed(const Duration(milliseconds: 30));
        service.emitEngineLineForTesting('readyok');

        await searchFuture.timeout(const Duration(seconds: 5));
        await maxFuture.timeout(const Duration(seconds: 5));

        final flushDeadline = DateTime.now().add(const Duration(seconds: 2));
        while (!sentCommands.any(
              (c) => c.contains('UCI_LimitStrength value false'),
            ) &&
            DateTime.now().isBefore(flushDeadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final stopIdx = sentCommands.indexOf('stop');
        final maxIdx = sentCommands.indexWhere(
          (c) => c.contains('UCI_LimitStrength value false'),
        );
        expect(stopIdx, greaterThanOrEqualTo(0));
        expect(maxIdx, greaterThan(stopIdx));
      },
    );

    test(
      'stopAnalysis during position/isready before go is sent does not emit spurious stop',
      () async {
        service.setReadyForTesting(
          immediateReadyOk: false,
          commandPort: commandPort.sendPort,
        );
        service.searchTimeoutForTesting = const Duration(seconds: 5);

        final searchFuture = service.getBestMove(
          fen: startPos,
          depth: 5,
          thinkTimeMs: 500,
        );
        final deadline = DateTime.now().add(const Duration(seconds: 2));
        while (!sentCommands.any((c) => c.startsWith('position ')) &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        // Cancel BEFORE readyok/go is sent.
        service.stopAnalysis();
        service.emitEngineLineForTesting('readyok');

        final result = await searchFuture.timeout(const Duration(seconds: 5));
        expect(result.wasCancelled, isTrue);
        expect(sentCommands.where((c) => c == 'stop'), isEmpty);
        expect(sentCommands.where((c) => c.startsWith('go ')), isEmpty);
        expect(service.isUsingFallback, isFalse);
      },
    );

    test('isValidFen rejects illegal FEN where opponent king is in check', () {
      // White queen on a8 attacks Black king on e8 while White is to move.
      expect(
        service.isValidFenForTesting('Q3k3/8/8/8/8/8/8/4K2q w - - 0 1'),
        isFalse,
      );
      // Legal position with both queens off the king lines.
      expect(
        service.isValidFenForTesting('Q7/4k3/8/8/8/8/7q/4K3 w - - 0 1'),
        isTrue,
      );
    });
  });

  group('GameSessionSummary', () {
    test('parses summary map accurately including nulls and bounds', () {
      final summary = GameSessionSummary.fromMap({
        'id': 'g1',
        'gameMode': GameMode.localMultiplayer.index,
        'difficultyLevel': 5,
        'playerColor': PlayerColor.black.index,
        'result': GameResult.blackWins.name,
        'resultReason': 'Checkmate',
        'lastMoveTimeMs': 1700000000000,
        'isAnalysed': 1,
        'moveCount': 42,
      });

      expect(summary.id, 'g1');
      expect(summary.gameMode, GameMode.localMultiplayer);
      expect(summary.playerColor, PlayerColor.black);
      expect(summary.result, GameResult.blackWins);
      expect(summary.isCompleted, isTrue);
      expect(summary.isAnalysed, isTrue);
      expect(summary.moveCount, 42);

      final fallback = GameSessionSummary.fromMap({
        'id': 'g2',
        'gameMode': 99,
        'playerColor': -1,
        'result': null,
        'lastMoveTimeMs': null,
        'isAnalysed': 0,
        'moveCount': -5,
      });
      expect(fallback.gameMode, GameMode.bot);
      expect(fallback.playerColor, PlayerColor.white);
      expect(fallback.isCompleted, isFalse);
      expect(fallback.isAnalysed, isFalse);
      expect(fallback.moveCount, 0);
    });
  });

  group('LocalDiagnosticsService truncation', () {
    test('truncates oversized log safely on UTF-8 boundary', () async {
      final tempDir = await Directory.systemTemp.createTemp('chess_diag_test');
      try {
        final file = File('${tempDir.path}/chess_diagnostics.log');
        // Write > 512KB containing multi-byte UTF-8 characters (emojis).
        final chunk = 'Event 🧩♟️ line with utf8 content\n';
        final sb = StringBuffer();
        while (sb.length < 600 * 1024) {
          sb.write(chunk);
        }
        await file.writeAsString(sb.toString());

        // Actually exercise LocalDiagnosticsService truncation with UTF-8 emojis.
        final svc = LocalDiagnosticsService.instance;
        svc.resetForTesting();
        svc.setLogFileForTesting(file);
        await svc.logInfo('after trim check');
        final content = await svc.readLogs();
        expect(content, startsWith('[LOG TRUNCATED FOR SIZE]\n'));
        expect(content, contains('after trim check'));
        expect(await file.length(), lessThan(400 * 1024));
        svc.resetForTesting();
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });
}
