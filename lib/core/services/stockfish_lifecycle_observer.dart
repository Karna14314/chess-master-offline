import 'package:flutter/painting.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:chess_master/providers/analysis_provider.dart';
import 'package:chess_master/providers/puzzle_provider.dart';
import 'stockfish_service.dart';

/// Observes app lifecycle to safely pause/resume Stockfish engine
/// Prevents crashes when app goes to background during engine search
class StockfishLifecycleObserver with WidgetsBindingObserver {
  static StockfishLifecycleObserver? _instance;

  /// Ensures the observer is registered with WidgetsBinding.
  /// Safe to call multiple times - only registers once.
  static void ensureRegistered() {
    if (_instance == null) {
      _instance = StockfishLifecycleObserver();
      WidgetsBinding.instance.addObserver(_instance!);
    }
  }

  /// Unregisters the observer. Call this on app shutdown if needed.
  static void ensureUnregistered() {
    if (_instance != null) {
      WidgetsBinding.instance.removeObserver(_instance!);
      _instance = null;
    }
  }

  void _evictUiCaches({bool clearLiveImages = false, bool clearSvg = false}) {
    PuzzleNotifier.evictCache();
    try {
      final cache = PaintingBinding.instance.imageCache;
      cache.clear();
      if (clearLiveImages) {
        cache.clearLiveImages();
      }
    } on FlutterError {
      // No Flutter binding initialized (e.g., headless Dart unit tests).
    }
    if (clearSvg) {
      svg.cache.clear();
    }
  }

  @override
  void didHaveMemoryPressure() {
    debugPrint(
      '[LIFECYCLE_BREADCRUMB] Memory pressure warning -> Evicting caches',
    );
    _evictUiCaches(clearLiveImages: true, clearSvg: true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final service = StockfishService.instance;

    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        // App going to background or hidden
        // Stop engine search immediately to prevent native crashes / battery drain / broadcast ANRs
        debugPrint(
          '[LIFECYCLE_BREADCRUMB] App state changed to $state -> Stopping active engine search & evicting caches',
        );
        AnalysisNotifier.cancelRunningAnalysis();
        service.stopAnalysis();
        _evictUiCaches();
        break;
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.resumed:
        debugPrint('[LIFECYCLE_BREADCRUMB] App state resumed');
        break;
      case AppLifecycleState.detached:
        debugPrint(
          '[LIFECYCLE_BREADCRUMB] App state detached -> Stopping active engine search & evicting caches',
        );
        AnalysisNotifier.cancelRunningAnalysis();
        service.stopAnalysis();
        _evictUiCaches(clearSvg: true);
        break;
    }
  }
}
