import 'package:chess_master/core/services/stockfish_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StdoutInfoThrottler', () {
    test('drops currmove/nodes chatter without pv or score', () {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      final throttler = StdoutInfoThrottler(
        minInterval: const Duration(milliseconds: 60),
        clock: () => now,
      );

      expect(
        throttler.accept('info depth 12 currmove e2e4 currmovenumber 1'),
        isEmpty,
      );
      expect(throttler.accept('info depth 12 nodes 50000 nps 100000'), isEmpty);
      expect(throttler.accept('   '), isEmpty);
    });

    test('coalesces MultiPV bursts and keeps at most the 2 deepest depths', () {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      final throttler = StdoutInfoThrottler(
        minInterval: const Duration(milliseconds: 60),
        clock: () => now,
      );

      // First scored line flushes immediately.
      final first = throttler.accept(
        'info depth 1 multipv 1 score cp 10 pv e2e4',
      );
      expect(first, ['info depth 1 multipv 1 score cp 10 pv e2e4']);

      // Burst inside the 60ms window across depths 2, 3, 4 and MultiPV 1..3.
      now = DateTime.fromMillisecondsSinceEpoch(1010);
      expect(
        throttler.accept('info depth 2 multipv 1 score cp 20 pv e2e4 e7e5'),
        isEmpty,
      );
      expect(
        throttler.accept('info depth 2 multipv 2 score cp 15 pv d2d4 d7d5'),
        isEmpty,
      );
      now = DateTime.fromMillisecondsSinceEpoch(1020);
      expect(
        throttler.accept('info depth 3 multipv 1 score cp 25 pv e2e4 c7c5'),
        isEmpty,
      );
      expect(
        throttler.accept('info depth 3 multipv 2 score cp 18 pv d2d4 g8f6'),
        isEmpty,
      );
      expect(
        throttler.accept('info depth 3 multipv 3 score cp 12 pv g1f3 d7d5'),
        isEmpty,
      );
      now = DateTime.fromMillisecondsSinceEpoch(1030);
      // Overwrites depth 3 multipv 1 with newer score/pv.
      expect(
        throttler.accept('info depth 3 multipv 1 score cp 30 pv e2e4 e7e6'),
        isEmpty,
      );
      // Depth 4 evicts depth 2 so only the 2 deepest iterations remain.
      expect(
        throttler.accept('info depth 4 multipv 1 score cp 35 pv e2e4 e7e5 g1f3'),
        isEmpty,
      );

      // After interval expires, depth 3 (latest per multipv) and depth 4 flush in order.
      now = DateTime.fromMillisecondsSinceEpoch(1070);
      final flushed = throttler.accept(
        'info depth 4 multipv 2 score cp 22 pv d2d4 d7d5 c2c4',
      );
      expect(flushed, [
        'info depth 3 multipv 1 score cp 30 pv e2e4 e7e6',
        'info depth 3 multipv 2 score cp 18 pv d2d4 g8f6',
        'info depth 3 multipv 3 score cp 12 pv g1f3 d7d5',
        'info depth 4 multipv 1 score cp 35 pv e2e4 e7e5 g1f3',
        'info depth 4 multipv 2 score cp 22 pv d2d4 d7d5 c2c4',
      ]);
    });

    test('flushes buffered info lines before control lines like bestmove and readyok', () {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      final throttler = StdoutInfoThrottler(
        minInterval: const Duration(milliseconds: 60),
        clock: () => now,
      );

      // Prime _lastFlush.
      expect(
        throttler.accept('info depth 5 multipv 1 score cp 10 pv e2e4'),
        hasLength(1),
      );

      now = DateTime.fromMillisecondsSinceEpoch(1010);
      expect(
        throttler.accept('info depth 6 multipv 1 score mate 3 pv e2e4 e7e5'),
        isEmpty,
      );
      expect(
        throttler.accept('bestmove e2e4 ponder e7e5'),
        [
          'info depth 6 multipv 1 score mate 3 pv e2e4 e7e5',
          'bestmove e2e4 ponder e7e5',
        ],
      );

      now = DateTime.fromMillisecondsSinceEpoch(1020);
      expect(
        throttler.accept('info depth 7 multipv 1 score cp 40 pv d2d4'),
        isEmpty,
      );
      expect(
        throttler.accept('readyok'),
        [
          'info depth 7 multipv 1 score cp 40 pv d2d4',
          'readyok',
        ],
      );
    });

    test('reset clears buffered lines and interval timer', () {
      var now = DateTime.fromMillisecondsSinceEpoch(1000);
      final throttler = StdoutInfoThrottler(
        minInterval: const Duration(milliseconds: 60),
        clock: () => now,
      );

      throttler.accept('info depth 5 score cp 10 pv e2e4');
      now = DateTime.fromMillisecondsSinceEpoch(1010);
      expect(throttler.accept('info depth 6 score cp 20 pv d2d4'), isEmpty);

      throttler.reset();
      // Immediately after reset, a new scored line flushes right away without old depth 6.
      expect(
        throttler.accept('info depth 1 score cp 5 pv g1f3'),
        ['info depth 1 score cp 5 pv g1f3'],
      );
    });
  });
}
