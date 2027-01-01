# ChessMaster Offline — Stability Audit (v1.0.102 → v1.0.103)

**Branch:** `fix/stability-103` (branched from `master` at `9dbdd49`)  
**Date:** 2027-01-01  
**Scope:** Bug fixes and stability remediation only. No new features, redesigns, or unrelated refactors.

---

## 1. Version & Docs Reconciliation

- **`docs/play-crashes.txt`:** **MISSING.** This file does not exist anywhere in the repository. No stack traces have been invented; all analysis below is grounded strictly in the Play Console symptom summary provided in the task and direct inspection of the source code and vendored engine/plugins.
- **Code vs. release 1.0.102:**
  - `master` HEAD (`9dbdd49`, *"CI: bump Flutter to 3.50.0 and NDK to 28.2.13676358 to match Gradle 9.3.1"*) **does match production release 1.0.102** (versionCode `102`, versionName `1.0.102`). GitHub Actions run `50511001481` ("Deploy to Google Play (Internal Track)") built `9dbdd49` with:
    - `Computed versionCode: 102 (Run: 99 + Offset: 3)`
    - `Computed versionName: 1.0.102`
  - **Version discrepancies across repo files:**
    - `pubspec.yaml:4` lists `version: 1.0.101+101` (CI overrides this via `--build-number` and `--build-name` in `.github/workflows/flutter_deploy.yml`).
    - `lib/core/constants/app_constants.dart:10` hardcodes `appVersion = '1.0.0'`.
    - `docs/CHANGELOG.md` and `docs/PLAY_STORE_WHATS_NEW.md` stop at **1.0.95**.
    - `docs/SESSION_FINAL.md` describes **1.0.92** and inaccurately states Stockfish is NOT vendored C++ (it **is** vendored in `packages/stockfish_chess_engine/` as of commit `15f0f25`).
    - `docs/stability-report.md` lists `imageCache.maximumSizeBytes = 30 MB`, whereas `lib/main.dart:29-30` sets `16 MB` / `60` items.
    - `android/app/src/main/AndroidManifest.xml:10` already contains `android:largeHeap="true"` (added in `15f0f25`). We will not add or rely on `largeHeap` as a fix.

---

## 2. Production Evidence Summary (28 days, 29 events)

| Type | Symptom | Events |
|------|---------|--------|
| ANR | `PlatformTaskQueue.dispatch`, no focused window | 8 (3 users) |
| ANR | `FlutterViewHandlePlatformMessage` | 1 |
| ANR | `MessageQueue.removeMessages` | 1 |
| OOM | `DartMessenger` dispatch | 4 |
| OOM | `Message.obtain` | 1 |
| OOM | `StandardMessageCodec.readValueOfType` | 1 |
| OOM | `AudioplayersPlugin.onAttachedToEngine` | 1 |
| SIGABRT | `libflutter.so` `CallVoidMethod` | 6 |
| SIGABRT | `libflutter.so` `fml::KillProcess` (two issues) | 5 + 1 |
| User review | Games played as Black are not counted in statistics | — |

---

## 3. Hypothesis Verdicts

### H1: Memory leak or platform-channel flooding causes the OOMs, and the SIGABRTs are the same failure via JNI
- **Verdict:** **CONFIRMED** (platform-channel flooding & memory pressure confirmed; JNI SIGABRT link is **likely** without raw `play-crashes.txt` tombstones).
- **Evidence:**
  1. `lib/screens/home/home_screen.dart:147-152` — `_buildHeroCard` watches `gameSessionProvider` and passes a fresh `repository.getUnfinishedGames(limit: 1)` `Future` directly into `FutureBuilder` inside `build()`. `HomeScreen` stays mounted inside `MainScreen`'s `IndexedStack` (`lib/screens/main_screen.dart:41`), so **every move, square selection, hint, flip, or timer save during active gameplay** fires `SELECT * FROM saved_games` (including `pgn`, `moveHistory` JSON, and `analysisData` blobs) across sqflite's `StandardMessageCodec` platform channel.
  2. `lib/screens/home/home_screen.dart:663-664` — `_buildReviewLastGameShortcut` similarly calls `repository.getCompletedRealGames(limit: 1)` (`SELECT * FROM saved_games`) directly inside `build()` on every `HomeScreen` rebuild.
  3. `lib/screens/analysis/analysis_menu_screen.dart:22,124-127` — watches `gameSessionProvider` and calls `repository.getRealGamesHistory(limit: 5)` (`SELECT * FROM saved_games` for 5 full rows with blobs) inside `build()` on every move/selection while mounted inside `MainScreen` → `LearnScreen`'s `IndexedStack` (`lib/screens/learn/learn_screen.dart:86-93`).
  4. Together these fire **3 full-row `SELECT *` queries over `StandardMessageCodec` / `DartMessenger` on every single board tap/move**, matching `DartMessenger dispatch` (4), `StandardMessageCodec.readValueOfType` (1), `Message.obtain` (1), `PlatformTaskQueue.dispatch` (8), and `FlutterViewHandlePlatformMessage` (1).
  5. Without `docs/play-crashes.txt`, the exact JNI abort chain cannot be directly confirmed, but in Flutter Android when ART throws `OutOfMemoryError` back across JNI `CallVoidMethod`, `libflutter.so` aborts via `fml::KillProcess` (`SIGABRT`).

### H2: AudioPlayer instances are repeatedly created and not disposed
- **Verdict:** **REJECTED** as stated (with a **secondary** churn bug found).
- **Evidence:**
  - `rg "AudioPlayer" lib/` shows `AudioPlayer(...)` is instantiated **only** in `lib/core/services/audio_service.dart:47`, lazily creating **4 singleton instances** (`movePlayer`, `capturePlayer`, `checkPlayer`, `gameEndPlayer`).
  - `AudioplayersPlugin.onAttachedToEngine` (`audioplayers_android-5.2.1`, `AudioplayersPlugin.kt:32-41`) only constructs `SoundPoolManager`, two `MethodChannel`s, and one `EventChannel`. An OOM inside `onAttachedToEngine` indicates heap exhaustion from other causes (or memory pressure during startup/re-creation), not repeated `AudioPlayer` instantiation.
  - **Secondary issue found:** `lib/core/services/audio_service.dart:174-186` reuses `movePlayer` for `game_start.mp3` and `low_time.mp3` (while `playMove()` uses `move.mp3`), and `_playSound()` calls `player.play(AssetSource(...))` unconditionally. In `audioplayers_android-5.2.1`, `SoundPoolPlayer.kt:97-139` calls `release()` + spawns a `Dispatchers.IO` coroutine to reload the sound whenever the source is reset, creating avoidable platform-channel and SoundPool churn. Also `AudioService.dispose()` (`audio_service.dart:209`) is never invoked on app shutdown/detach.

### H3: Stockfish output is unthrottled, engines/subscriptions outlive a game, or multiple engines run
- **Verdict:** **CONFIRMED.**
- **Evidence:**
  1. **Unthrottled stdout flooding (native → Dart isolate → UI isolate):**
     - `packages/stockfish_chess_engine/src/fixes/stream_fix.h:20-27,52` — `fakeout` is an **unbounded** `std::queue<std::string>`. If Stockfish emits `info` lines faster than Dart consumes them, native C++ heap grows without bound.
     - `packages/stockfish_chess_engine/lib/stockfish_chess_engine.dart:220-244` — `_isolateStdout` loops without yielding when lines are queued and forwards every single line via `stdoutPort.send(line)`.
     - `lib/core/services/stockfish_service.dart:2300-2302` — `_stockfishIsolateEntryPoint` wraps every single line in a new `Map<String, dynamic>{'type': 'stdout', 'line': line}` and sends it to the UI isolate with zero throttling.
     - `lib/core/services/stockfish_service.dart:1560-1670` — only the `onUpdate` callback is throttled (250ms / depth >= 8); every `info depth` line still triggers `_outputController.add(line)`, `trim()`, 5 regex matches, `split(' ')`, `EngineLine` allocation, and `linesByDepth` mutation on the UI isolate.
  2. **Multiple overlapping native engines / orphaned child isolates on unclean shutdown:**
     - `packages/stockfish_chess_engine/lib/stockfish_chess_engine.dart:85,140-168,288-308` — `Stockfish._()` spawns 3 detached isolates (`_isolateMain`, `_isolateStdout`, `_isolateStderr`). `Stockfish.dispose()` writes `quit` and immediately calls `_cleanUp(0)` (`_instance = null`) without awaiting `stockfish_main()` exit.
     - `lib/core/services/stockfish_service.dart:2220-2256` — if `_disposeStockfishSafely` times out after 2s (e.g., busy search), `_killEngineIfRunning()` kills `_stockfishIsolateEntryPoint`, which **does NOT kill** `_isolateMain` / `_isolateStdout` / `_isolateStderr`. After `_uncleanEngineRestartCooldown` (10s), a new `Stockfish()` can start while the previous `stockfish_main()` is still running on process-global `fakein`/`fakeout`/`fakeerr` and static `buffer`/`errBuffer` (`packages/stockfish_chess_engine/src/stockfish_chess_engine.cpp:14-15`).
  3. **Data race in `FakeStream`:**
     - `packages/stockfish_chess_engine/src/fixes/stream_fix.h:22,30` — `closed` is a plain `bool` read outside `mutex_guard` in `operator<<`, `operator>>`, and `is_closed()`.
  4. **Leaked `ReceivePort` / uncancelled subscriptions:**
     - `lib/core/services/stockfish_service.dart:2139-2155` — `deathPort` is only closed when an isolate error occurs; on normal kill/restart, `deathPort` is leaked.
     - `lib/core/services/stockfish_service.dart:2300` — `engine.stdout.listen(...)` subscription is never cancelled in `dispose`.

### H4: Notifications or background plugins create extra FlutterEngines
- **Verdict:** **REJECTED** (with a minor duplicate-init defect noted).
- **Evidence:**
  - `pubspec.yaml` contains no `workmanager`, `firebase_messaging`, `background_fetch`, or `android_alarm_manager`.
  - `android/app/src/main/AndroidManifest.xml:40-49` only registers `ScheduledNotificationBootReceiver` and `ScheduledNotificationReceiver` from `flutter_local_notifications`. Neither spawns a `FlutterEngine`.
  - In `flutter_local_notifications-18.0.1`, only `ActionBroadcastReceiver.java:86` creates a `new FlutterEngine(context)`, and only when a notification defines an action button with `showsUserInterface = false`. No code in `lib/` defines notification action buttons or `onDidReceiveBackgroundNotificationResponse`.
  - **Minor defect found:** `lib/main.dart:65-79` initializes `NotificationService` (`lib/core/services/notification_service.dart`), then initializes `DailyPuzzleNotificationService` (`lib/core/services/daily_puzzle_notification_service.dart`) — overwriting the first `onDidReceiveNotificationResponse` handler on the shared Android plugin channel — and then constructs a third `FlutterLocalNotificationsPlugin()` to call `getNotificationAppLaunchDetails()`.

### H5: Heavy main-thread work at startup or in platform handlers causes ANRs
- **Verdict:** **CONFIRMED** (primarily during gameplay/screen switching rather than cold start; startup was already partially deferred in `15f0f25`).
- **Evidence:**
  - `home_screen.dart:151-152,663-664` and `analysis_menu_screen.dart:124-127` run 3 full-row SQLite reads in `build()` on every `gameSessionProvider` change (see H1), saturating platform channel and UI isolate with JSON/blob deserialization.
  - `lib/core/services/stockfish_service.dart:2300-2302,1560-1670` floods the UI isolate with unthrottled stdout `info` lines and regex parsing during analysis/bot play.
  - `lib/core/services/daily_puzzle_notification_service.dart:31` calls `tz.initializeTimeZones()` on the main isolate (only when scheduling reminders, not at cold start — still notable).
  - `lib/core/services/diagnostics_service.dart:136` writes logs with `flush: true` (fsync per log entry) inside an async queue; bursts of errors contend on I/O.
  - Note: `LessonService`, `OpeningService`, and `PuzzleNotifier` already offload asset UTF-8 + JSON parsing to `compute(...)` isolates (from `15f0f25`).

### H6: Undisposed controllers/timers, unbounded caches, or large assets loaded fully into memory
- **Verdict:** **PARTIALLY CONFIRMED.**
- **Evidence:**
  - **Controllers & timers:** All `TextEditingController`, `ScrollController`, `TabController`, `PageController`, `AnimationController`, and `Timer.periodic` instances across `lib/` have matching `.dispose()` / `.cancel()` calls. Minor gaps:
    - `lib/providers/puzzle_provider.dart:839` — untracked `Future.delayed(3s)` (guards `mounted`, minor).
    - `lib/core/services/stockfish_service.dart:2139-2155` — `deathPort` `ReceivePort` leaked on clean kill/restart.
  - **Caches & memory pressure:**
    - `lib/core/services/stockfish_lifecycle_observer.dart` does **not** override `didHaveMemoryPressure()`, and never clears `PaintingBinding.instance.imageCache`, `LessonService` (`1.5 MB` JSON parsed into 1,171 chapters), or `OpeningService` (`232 KB` JSON) on memory pressure / background.
    - `PuzzleNotifier._cachedPuzzles` (`2.3 MB` JSON parsed into memory) is evicted on `paused`/`hidden`/`detached` (`stockfish_lifecycle_observer.dart:42,55`), though **not** on `didHaveMemoryPressure`.
    - `packages/stockfish_chess_engine/src/fixes/stream_fix.h:52` — `fakeout` and `fakeerr` `std::queue<std::string>` are **unbounded**.
    - `lib/providers/statistics_provider.dart:167-173` — `eloHistory` grows unboundedly and is re-encoded to JSON in SQLite on every game.
    - `assets/icon/app_icon.png` (2.1 MB) and `app_icon_foreground.png` (2.1 MB) are **not** bundled under `flutter.assets` in `pubspec.yaml`.

### H7: Stats assume White, filter out Black, or don't save games where the engine moves first or mates
- **Verdict:** **CONFIRMED.**
- **Evidence:**
  1. **PRIMARY BUG — `winsAsBlack` is ALWAYS 0; every Black win is credited to `winsAsWhite`:**
     - `lib/providers/game_session_viewmodel.dart:587-595` calls `statsNotifier.recordGameResult(...)` **without passing `isPlayerWhite: isWhite`**.
     - `lib/providers/statistics_provider.dart:51,82-89` defaults `isPlayerWhite` via `(isPlayerWhite ?? true)`, so `isWin && (isPlayerWhite ?? true)` is always true and `isWin && !(isPlayerWhite ?? true)` is always false.
     - `lib/screens/stats/statistics_screen.dart:605-609` displays `Wins as White` (inflated with Black wins) and `Wins as Black` (always `0`).
  2. **RACE CONDITION — Early exit / Rematch drops or partially records stats (White & Black):**
     - `lib/providers/game_session_viewmodel.dart:204,312,390,409,423` fire `unawaited(_recordStatisticsIfNeeded(...).catchError((_) {}))` and silently swallow all errors.
     - Inside `_recordStatisticsIfNeeded` (`game_session_viewmodel.dart:596,605,638,652,660`), after async `await`s on `recordGameResult` / `recordGameElo` / `botProgress`, it checks `_ownsSession(generation, currentSession)`. If the player taps **Rematch** or starts a new game immediately after checkmate/resign/timeout (which increments `_sessionGeneration`), recording aborts midway — leaving `isRecorded = false` in `saved_games` and/or skipping ELO/bot stats!
  3. **Custom FEN / Black-to-move bug:**
     - `lib/providers/game_session_viewmodel.dart:86` checks `if (gameMode == GameMode.bot && session.playerColor == PlayerColor.black)` and blindly triggers `_makeBotMove(generation)` without checking `!session.isPlayerTurn`. If a custom `startingFen` has Black to move, the engine moves for the Black human player.
  4. **Existing saved Black games in SQLite:**
     - Previously completed Black wins stored in `saved_games` (`playerColor = 1`, `result = 'blackWins'`, `isPuzzle = 0`, `gameMode NOT IN (2, 3)`) were miscounted into `wins_as_white` (or left with `isRecorded = 0` if hit by the race above). Reconciliation must backfill/recompute `wins_as_white`/`wins_as_black` safely (and record any unrecorded completed real games) with **zero data loss** and zero double-counting.

---

## 4. Detailed Findings Table (Including Unlisted Bugs Found)

| ID | Severity | Status / Confidence | Location | Issue |
|----|----------|---------------------|----------|-------|
| F-01 | Critical | Confirmed | `lib/screens/home/home_screen.dart:147-152,663-664` | `FutureBuilder` calls `getUnfinishedGames(limit: 1)` and `getCompletedRealGames(limit: 1)` (`SELECT *`) inside `build()`. Since `HomeScreen` lives in `IndexedStack` and watches `gameSessionProvider`, every board tap/move/timer save floods sqflite / `StandardMessageCodec` / `DartMessenger`. |
| F-02 | Critical | Confirmed | `lib/screens/analysis/analysis_menu_screen.dart:22,124-127` | Same anti-pattern inside `LearnScreen`'s `IndexedStack`: watches `gameSessionProvider` and fires `getRealGamesHistory(limit: 5)` (`SELECT *` for 5 full rows with blobs) on every move/tap. |
| F-03 | Critical | Confirmed | `packages/stockfish_chess_engine/src/fixes/stream_fix.h:20-38,52`; `packages/stockfish_chess_engine/lib/stockfish_chess_engine.dart:220-244`; `lib/core/services/stockfish_service.dart:1560-1670,2300-2302` | Unbounded C++ `fakeout`/`fakeerr` queues, non-atomic `closed` race outside mutex, unthrottled stdout IPC from `_isolateStdout` → engine isolate → UI isolate, and full regex parsing/allocation on UI isolate for every `info` line. |
| F-04 | High | Confirmed | `packages/stockfish_chess_engine/lib/stockfish_chess_engine.dart:140-168,288-308`; `lib/core/services/stockfish_service.dart:2220-2256` | Unclean shutdown leaves detached `_isolateMain`/`_isolateStdout`/`_isolateStderr` running; subsequent restart can overlap two C++ Stockfish threads on process-global `fakein`/`fakeout`/`fakeerr` and static `buffer`. |
| F-05 | High | Confirmed | `lib/providers/game_session_viewmodel.dart:587-595`; `lib/providers/statistics_provider.dart:51,82-89` | `recordGameResult` called without `isPlayerWhite: isWhite`, defaulting to `true`. `winsAsBlack` stays `0`; all Black wins are credited to `winsAsWhite`. Already-saved Black games need idempotent repair. |
| F-06 | High | Confirmed | `lib/providers/game_session_viewmodel.dart:204,312,390,409,423,557-667` | Unawaited `_recordStatisticsIfNeeded` aborts midway if user taps Rematch/starts new game (`_ownsSession` becomes false), and `.catchError((_) {})` silently swallows failures. Can drop stats or leave `isRecorded = 0`. |
| F-07 | Medium | Confirmed | `lib/core/services/stockfish_service.dart:2139-2155,2300` | `deathPort` `ReceivePort` leaked when engine isolate exits normally or is killed; `engine.stdout.listen` subscription never cancelled on dispose. |
| F-08 | Medium | Confirmed | `lib/core/services/stockfish_lifecycle_observer.dart:28-58` | Does not override `didHaveMemoryPressure()`, and does not clear `imageCache` / `LessonService` / `OpeningService` / `PuzzleNotifier` caches under Android `onTrimMemory`. |
| F-09 | Medium | Confirmed | `lib/providers/game_session_viewmodel.dart:86` | `startNewGame` triggers `_makeBotMove` whenever `playerColor == black` without checking `!session.isPlayerTurn` (breaks custom FENs with Black to move). |
| F-10 | Medium | Confirmed (unlisted) | `lib/screens/home/home_screen.dart:278-288,373-383` | `startNewGame(...)` is NOT awaited before `Navigator.push(GameScreen)`, racing `GameScreen._checkAndInitializeSession()` (can open stale game or pop immediately). |
| F-11 | Medium | Confirmed (unlisted) | `lib/providers/analysis_provider.dart:561,656,765,839` | On cancellation/dispose during `analyzeFullGame()`, writes `state = state.copyWith(...)` without checking `_isDisposed`, throwing `StateError` after dispose. |
| F-12 | Medium | Confirmed (unlisted) | `lib/providers/analysis_provider.dart:1156` | `_getSoftCachedEvaluation` reads `cached['isMate'] as bool?` instead of SQLite column `is_mate` (INTEGER 0/1); always false, and all branches return cached entry regardless of `evalAbs`. |
| F-13 | Medium | Confirmed (unlisted) | `lib/core/services/audio_service.dart:126-186` | `movePlayer` is shared for `move.mp3`, `game_start.mp3`, and `low_time.mp3`, causing repeated `SoundPoolPlayer.release()` + async `load()` churn. `playMove()` also re-invokes `setSource` unnecessarily. |
| F-14 | Low | Confirmed (unlisted) | `lib/providers/game_session_viewmodel.dart:650-666` | `prevElo` is read *after* `recordGameElo()` already updated state, so `newElo > prevElo` is always false and rating milestone notifications never fire. |
| F-15 | Low | Confirmed (unlisted) | `lib/core/services/diagnostics_service.dart:74-77` | `PlatformDispatcher.instance.onError` returns `true` unconditionally, hiding fatal uncaught Dart errors (including OOM) from Android/Play crash reporting. |
| F-16 | Low | Confirmed (unlisted) | `lib/main.dart:65-79` | Initializes two `NotificationService` singletons back-to-back (second overwrites tap callback) and allocates a third `FlutterLocalNotificationsPlugin` instance. |
| F-17 | Low | Confirmed (unlisted) | `lib/screens/game/widgets/chess_board.dart:121-129` | `_moveController.addStatusListener` calls `setState` without checking `if (!mounted)`. |
| F-18 | Low | Confirmed (unlisted) | `lib/models/game_session.dart:155,329-330,339,359` | `isWhiteTurn` lacks bounds check on `fen.split(' ')[1]`; `fromMap` indexes enums without bounds guard and calls `jsonDecode(analysisData)` without try/catch. |
| F-19 | Low | Confirmed (unlisted) | `lib/providers/game_session_viewmodel.dart:303` | `debugPrint('... ($terminal.reason)')` missing braces `${terminal.reason}`. |
| F-20 | Low | Confirmed (unlisted) | `lib/screens/game/game_screen.dart:141-145` | Timeout listener reads `gameState` captured in `build` rather than current state — safe only when rebuilds stay current; minor note. |
| F-21 | Low | Likely (unlisted) | `android/app/src/main/kotlin/` | Three `MainActivity.kt` files exist under `com.karna.chessmaster`, `com.ncn.chessmaster`, and `com.chessmaster.chess_master` (dead leftovers; only `com.karna.chessmaster` matches `applicationId`). Leaving untouched unless needed (out of scope cleanup). |
| F-22 | Unverified | Unverified | `android/app/src/main/AndroidManifest.xml:10` | `android:largeHeap="true"` is already enabled from v1.0.101. Removing it now without real-device OOM verification could regress low-RAM users; keeping documented as pre-existing and NOT relying on it as a fix. |

---

## 5. Planned Fix Order (Phases 2–6)

1. **Phase 2 (Reproduce & baseline):** Run baseline `flutter analyze` and `flutter test`. Check emulator/device availability (this VM has no `/dev/kvm`, emulator binary, or system images; will document as NOT VERIFIED for emulator stress test). Add failing unit/widget regression tests reproducing F-01/F-02 query spam, F-03 stdout flood/throttling, F-05/F-06 Black stats & rematch race, and F-11 disposed `AnalysisNotifier`.
2. **Phase 3 (Root-cause fixes):**
   - Cache DB futures / use lightweight summaries + invalidate on session ID/completion change in `HomeScreen` and `AnalysisMenuScreen` (F-01, F-02).
   - Bound `FakeStream` queue and make `closed` atomic in `stream_fix.h`/`stream_fix.cpp`; yield/throttle `_isolateStdout` and engine isolate `info` lines; cancel stdout subscription & close `deathPort`; prevent overlapping native engines by refusing spawn until previous native loop exited or using a synchronized flag (F-03, F-04, F-07).
   - Override `didHaveMemoryPressure()` in `StockfishLifecycleObserver` to clear `imageCache` and puzzle/lesson/opening caches safely (F-08).
   - Fix `AnalysisNotifier` disposed state writes (F-11) and `is_mate` cache key (F-12); avoid `AudioService` `movePlayer` source-swapping churn by keeping distinct cached sources / lazy player for `game_start`/`low_time` (F-13); fix `HomeScreen` unawaited `startNewGame` (F-10); guard `ChessBoard` `mounted` (F-17); harden `GameSession.isWhiteTurn`/`fromMap` (F-18); fix `diagnostics_service.dart` error reporting flag? (evaluate carefully); fix `prevElo` order (F-14) and debugPrint typo (F-19).
3. **Phase 4 (Black stats & existing-data repair):**
   - Pass `isPlayerWhite: isWhite` in `game_session_viewmodel.dart:587` (F-05).
   - Make `_recordStatisticsIfNeeded` resilient to rapid Rematch / game switch (capture session snapshot, guard double-recording atomically per session ID, log errors instead of swallowing) (F-06).
   - Guard `startNewGame` Black auto-move with `!session.isPlayerTurn` (F-09).
   - Add idempotent, zero-data-loss stats repair/migration for already-saved Black games (`wins_as_black` / `wins_as_white` reconciliation and recording any completed real games with `isRecorded = 0`).
   - Add comprehensive tests covering White and Black for win, loss, draw, resign, timeout, engine-moves-first, engine-mates-player, and pre-existing saved Black games.
4. **Phase 5 (Verify):** Run `flutter pub get`, `flutter analyze`, `flutter test`, `flutter build apk --debug`, `flutter build appbundle --release` (installing NDK if available, reporting signing status honestly). Record exact results and any NOT VERIFIED items (emulator stress test if no KVM/emulator).
5. **Phase 6 (Version & wrap-up):** Bump `pubspec.yaml` to `1.0.103+103` (noting CI dynamic version calculation), write `docs/SESSION_FINAL.md`, commit & push.
