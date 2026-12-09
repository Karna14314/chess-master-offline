import 'dart:async';
import 'dart:isolate';

import 'package:chess_master/core/services/stockfish_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const startPos = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';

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
    'stopAnalysis followed by setAnalysisStrength/setLivePlayStrength waits for bestmove before setoption',
    () async {
      service.setReadyForTesting(
        immediateReadyOk: true,
        commandPort: commandPort.sendPort,
      );
      service.searchTimeoutForTesting = const Duration(seconds: 5);

      // Start a search so _searchInFlight is true and `go` is sent.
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

      // Re-enable real readyok waits so stop handshake waits for bestmove + readyok.
      service.disableImmediateReadyOkForTesting();

      // Simulate AnalysisNotifier.dispose(): fire-and-forget stopAnalysis()
      // followed immediately by a strength/Hash change.
      service.stopAnalysis();
      final strengthFuture = service.setAnalysisStrength(hashMbOverride: 24);

      await Future<void>.delayed(const Duration(milliseconds: 40));

      // setoption must NOT have been sent while the search has not emitted bestmove.
      expect(
        sentCommands.any((c) => c.contains('Hash value 24')),
        isFalse,
        reason: 'setoption Hash must wait until bestmove is received',
      );

      // Engine emits bestmove for the stopped search, then readyok.
      service.emitEngineLineForTesting('bestmove e2e4');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      service.emitEngineLineForTesting('readyok');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // Second readyok for setAnalysisStrength's own handshake.
      service.emitEngineLineForTesting('readyok');

      await searchFuture.timeout(const Duration(seconds: 5));
      await strengthFuture.timeout(const Duration(seconds: 5));

      final bestmoveStopIdx = sentCommands.indexOf('stop');
      final hashIdx = sentCommands.indexWhere(
        (c) => c.contains('Hash value 24'),
      );
      expect(bestmoveStopIdx, greaterThanOrEqualTo(0));
      expect(hashIdx, greaterThan(bestmoveStopIdx));
    },
  );

  test(
    'setAnalysisStrength and setLivePlayStrength skip redundant setoption when config matches',
    () async {
      service.setReadyForTesting(
        immediateReadyOk: true,
        commandPort: commandPort.sendPort,
      );

      await service.setAnalysisStrength();
      await service.setLivePlayStrength();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(
        sentCommands.where((c) => c.startsWith('setoption')),
        isEmpty,
      );
    },
  );

  test(
    'stopAnalysis while idle does not send spurious stop command',
    () async {
      service.setReadyForTesting(
        immediateReadyOk: true,
        commandPort: commandPort.sendPort,
      );

      service.stopAnalysis();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(sentCommands.where((c) => c == 'stop'), isEmpty);
    },
  );
}
