# ChessMaster Offline — Stability Release v1.0.103 Final Report

**Branch:** `fix/stability-103` (branched from `master` at `9dbdd49`)  
**Version:** `1.0.103+103` (`pubspec.yaml:4`; CI `.github/workflows/flutter_deploy.yml` computes `run_number + 3`, next run on `master` = `103` / `1.0.103`)  
**Draft PR:** https://github.com/Karna14314/chess-master-offline/pull/91 (kept as **draft** — see Section 6)  
**Audit:** [docs/STABILITY_AUDIT.md](STABILITY_AUDIT.md)  
**Raw crash traces (`docs/play-crashes.txt`):** **MISSING** — no stack traces were invented.

---

## 1. Commits on `fix/stability-103`

| Commit | Summary |
|--------|---------|
| `6ee0314` | `docs: add v1.0.102 stability audit (Phase 1)` |
| `2773f76` | `test: add Phase 2 failing reproduction tests for v1.0.102 bugs` |
| `24b404c` | `fix: stabilize engine IPC, memory lifecycle, and UI query storms (Phase 3)` |
| `e326977` | `fix: record Black game stats accurately and add idempotent v14 reconciliation (Phase 4)` |
| `41e5cc2` | `chore: bump version to 1.0.103+103 and clean unused imports (Phase 6)` |
| *(this commit)* | `docs: add v1.0.103 SESSION_FINAL report` |

No commits were made to `master`. Nothing was merged, tagged, or released.

---

## 2. Issue Status Summary

### 2.1 Production Symptoms (28 days, 29 events)

| Type | Symptom | Events | Status | Basis |
|------|---------|--------|--------|-------|
| ANR | `PlatformTaskQueue.dispatch`, no focused window | 8 (3 users) | **Fixed but not reproduced** | Root causes F-01, F-02, F-03 fixed and unit/widget-verified; device/emulator ANR repro **NOT VERIFIED**. |
| ANR | `FlutterViewHandlePlatformMessage` | 1 | **Fixed but not reproduced** | F-01, F-02, F-03 fixed; device/emulator repro **NOT VERIFIED**. |
| ANR | `MessageQueue.removeMessages` | 1 | **Fixed but not reproduced** | F-01, F-02, F-03 fixed; device/emulator repro **NOT VERIFIED**. |
| OOM | `DartMessenger` dispatch | 4 | **Fixed but not reproduced** | F-01, F-02, F-03, F-08 fixed; device/emulator OOM repro **NOT VERIFIED**. |
| OOM | `Message.obtain` | 1 | **Fixed but not reproduced** | F-01, F-02, F-03 fixed; device/emulator OOM repro **NOT VERIFIED**. |
| OOM | `StandardMessageCodec.readValueOfType` | 1 | **Fixed but not reproduced** | F-01, F-02 fixed (replaced 3 full-row `SELECT *` queries per move/tap with cached lightweight summaries); device/emulator repro **NOT VERIFIED**. |
| OOM | `AudioplayersPlugin.onAttachedToEngine` | 1 | **Fixed but not reproduced** | Hypothesis H2 rejected as primary leak (`AudioPlayer` is singleton); secondary `movePlayer` source-swap churn (F-13) and heap-pressure sources (F-01, F-02, F-03, F-08) fixed. Device/emulator repro **NOT VERIFIED**. |
| SIGABRT | `libflutter.so` `CallVoidMethod` | 6 | **Fixed but not reproduced** | Likely JNI abort from ART OOM (`docs/play-crashes.txt` missing); F-01, F-02, F-03, F-04, F-07, F-08 addressed. Device/emulator repro **NOT VERIFIED**. |
| SIGABRT | `libflutter.so` `fml::KillProcess` (two issues) | 5 + 1 | **Fixed but not reproduced** | Same as above; native `FakeStream` unbounded queue, non-atomic `closed` race, and overlapping `stockfish_main()` prevented (F-03, F-04). Device/emulator repro **NOT VERIFIED**. |
| Review | Games played as Black are not counted in statistics | — | **Verified fixed** | Fixed F-05, F-06, F-09, and added idempotent DB v14 `reconcileBlackGameStats` migration. Unit-tested across White/Black win, loss, draw, resign, timeout, engine-moves-first, rapid Rematch, custom Black FEN, and migration idempotency. Physical-device upgrade check listed in Section 5. |

### 2.2 Detailed Audit Findings (F-01 through F-22 + Verification Finds)

| ID | Status | Changes & Notes |
|----|--------|-----------------|
| F-01 | **Verified fixed** | `lib/screens/home/home_screen.dart` — converted to cache summary `Future`s (`getRealGamesHistorySummaries(limit: 1, statusFilter: ...)`), refreshed via `ref.listen` only on `(id, isCompleted)` change; full session loaded only on tap. Verified by `test/stability_v103_repro_test.dart`. |
| F-02 | **Verified fixed** | `lib/screens/analysis/analysis_menu_screen.dart` — same cached summary pattern (`limit: 5`), full session loaded on tap. Verified by `test/stability_v103_repro_test.dart`. Also fixed a 59px header `RenderFlex` overflow by wrapping `_SectionHeader` in `Expanded`. |
| F-03 | **Fixed but not reproduced** | `packages/stockfish_chess_engine/src/fixes/stream_fix.{h,cpp}` (`std::atomic<bool> closed`, `notify_all()`, bounded queue with `MAX_OUTPUT_QUEUE_SIZE = 2048` and protected UCI tokens), `packages/stockfish_chess_engine/lib/stockfish_chess_engine.dart` (skip empty lines, yield every 16 reads), and `lib/core/services/stockfish_service.dart` (`StdoutInfoThrottler` coalescing `info depth` bursts per MultiPV slot every 60ms, dropping `currmove`/nodes chatter, flushing before control lines). Throttler unit-tested in `test/stdout_throttler_v103_test.dart`; C++ compiles with NDK `28.2.13676358`. Real-device load stress test **NOT VERIFIED**. |
| F-04 | **Fixed but not reproduced** | `packages/stockfish_chess_engine/src/stockfish_chess_engine.cpp` — added `std::atomic<bool> g_stockfish_running` + RAII `RunningGuard` so overlapping `stockfish_main()` calls return `2` instead of corrupting process-global streams/buffers. Compiles cleanly with NDK `28.2.13676358`; device runtime **NOT VERIFIED**. |
| F-05 | **Verified fixed** | `lib/providers/game_session_viewmodel.dart` — passes `isPlayerWhite: isWhite` to `statsNotifier.recordGameResult(...)`. Also added idempotent DB v14 `DatabaseService.reconcileBlackGameStats` (`lib/core/services/database_service.dart`) to reclassify previously misattributed Black wins without losing White wins or deleting rows. Verified in `test/stability_v103_repro_test.dart` and `test/black_stats_v103_test.dart`. |
| F-06 | **Verified fixed** | `lib/providers/game_session_viewmodel.dart` — captures completed `GameSession` snapshot synchronously, deduplicates with `_recordingSessionIds`, completes stats recording and persists `isRecorded: true` even across rapid Rematch (updating `state` only when `mounted && _ownsSession`), and logs errors via `debugPrint` + `LocalDiagnosticsService.instance.logError` instead of silent `.catchError((_) {})`. Verified in `test/stability_v103_repro_test.dart`. |
| F-07 | **Fixed but not reproduced** | `lib/core/services/stockfish_service.dart` — tracks and closes `_engineDeathPort` and `_engineExitPort` on error, exit, and `_killEngineIfRunning()`; cancels `stdoutSub` and resets `throttler` on `init` and `dispose`. Device stress test **NOT VERIFIED**. |
| F-08 | **Fixed but not reproduced** | `lib/core/services/stockfish_lifecycle_observer.dart` — overrides `didHaveMemoryPressure()` to clear `PuzzleNotifier` cache, `PaintingBinding.instance.imageCache` (+ live images), and `svg.cache`; guards `PaintingBinding.instance` against uninitialized bindings in headless tests. Device `onTrimMemory` **NOT VERIFIED**. |
| F-09 | **Verified fixed** | `lib/providers/game_session_viewmodel.dart` — `startNewGame` triggers initial bot move for Black only when `!session.isPlayerTurn`. Verified in `test/stability_v103_repro_test.dart`. |
| F-10 | **Fixed but not reproduced** | `lib/screens/home/home_screen.dart` — `_launchQuickBotGame` awaits `startNewGame(...)` before pushing `GameScreen`. Device UI flow **NOT VERIFIED**. |
| F-11 | **Verified fixed** | `lib/providers/analysis_provider.dart` — guards cancellation, book-move tick, and periodic progress tick `state` reads/writes with `_isDisposed || token != _analysisToken`. Verified in `test/stability_v103_repro_test.dart`. |
| F-12 | **Fixed but not reproduced** | `lib/providers/analysis_provider.dart` — `_getSoftCachedEvaluation` now reads `(cached['is_mate'] as num?)?.toInt() == 1` instead of non-existent bool key `cached['isMate']`. |
| F-13 | **Fixed but not reproduced** | `lib/core/services/audio_service.dart` — dedicated lazy `_gameStartPlayer` and `_lowTimePlayer` (preloaded in `initialize()`, disposed in `dispose()`) avoid `movePlayer` source-swapping churn. Device audio playback **NOT VERIFIED**. |
| F-14 | **Fixed but not reproduced** | `lib/providers/game_session_viewmodel.dart` — captures `prevElo` before calling `recordGameElo(...)` so rating milestone notifications can trigger accurately. |
| F-15 | **Not fixed** | `lib/core/services/diagnostics_service.dart:74-77` — `PlatformDispatcher.instance.onError` still returns `true`. Deferred intentionally because changing global crash propagation should be confirmed once `docs/play-crashes.txt` is inspected. |
| F-16 | **Fixed but not reproduced** | `lib/core/services/daily_puzzle_notification_service.dart` + `lib/main.dart` — exposed `getNotificationAppLaunchDetails()` and reused `DailyPuzzleNotificationService.instance` instead of allocating a third `FlutterLocalNotificationsPlugin()` at startup. |
| F-17 | **Fixed but not reproduced** | `lib/screens/game/widgets/chess_board.dart` — added `&& mounted` guard inside `_moveController.addStatusListener`. |
| F-18 | **Verified fixed** | `lib/models/game_session.dart` — bounds-checked `fen.trim().split(' ')` in `isWhiteTurn`, bounds-checked enum indices in `fromMap`, and wrapped `jsonDecode(analysisData)` in `try/catch`. Verified in `test/stability_v103_repro_test.dart`. |
| F-19 | **Verified fixed** | `lib/providers/game_session_viewmodel.dart` — fixed `($terminal.reason)` → `(${terminal.reason})`. |
| F-20 | **Not fixed** | `lib/screens/game/game_screen.dart:141-145` — captured `gameState` in timeout listener; low-risk note left untouched to avoid unnecessary UI churn. |
| F-21 | **Not fixed** | Three `MainActivity.kt` files exist under `android/app/src/main/kotlin/`; dead leftovers left untouched as out-of-scope cleanup. |
| F-22 | **Not fixed** | `android:largeHeap="true"` remains in `android/app/src/main/AndroidManifest.xml:10` (pre-existing from v1.0.101). Not relied on as a fix; kept to avoid regressing low-RAM devices without real-device memory measurements. |
| Extra | **Verified fixed** | `lib/providers/game_session_viewmodel.dart:95-99` — added `mounted &&` in `_ownsSession` after `black_stats_v103_test.dart` caught a `StateError` when a bot search resolved after `GameSessionViewModel` disposed. |
| Extra | **Verified fixed** | `lib/providers/statistics_provider.dart:10-40` — wired `databaseServiceProvider` into `StatisticsNotifier` (so tests can inject in-memory DBs), guarded `loadStatistics` state update with `mounted`, and logged DB load/save errors instead of ignoring them silently. |

---

## 3. Verification Commands & Results

| Command | Result | Notes |
|---------|--------|-------|
| `flutter pub get` | **PASS** (exit 0) | Dependencies resolved cleanly; `pubspec.lock` unchanged. |
| `flutter analyze --no-pub` | **0 errors, 0 warnings** (196 info lints; CLI exit 1 on info lints in Flutter 3.50.0) | Baseline was 0 errors, 0 warnings, 195 info lints (+1 `deprecated_member_use` for `package:flutter/material.dart` in `test/stability_v103_repro_test.dart:16`). |
| `flutter test -r expanded` (baseline `master` `9dbdd49`) | **510 passed, 8 failed** | Pre-existing failures on `master`. |
| `flutter test -r expanded` (post-fix `fix/stability-103`) | **530 passed, 8 failed** | **+20 new tests passing, 0 regressions.** All 7 repro tests in `test/stability_v103_repro_test.dart`, all 4 tests in `test/stdout_throttler_v103_test.dart`, and all 9 tests in `test/black_stats_v103_test.dart` passed. |
| `sdkmanager "ndk;28.2.13676358" "cmake;3.22.1"` | **PASS** (exit 0) | Installed into `/opt/android-sdk` for native Stockfish compilation. |
| `flutter build apk --debug` | **PASS** (exit 0, 559.5s) | Built `build/app/outputs/flutter-apk/app-debug.apk` (96 MB). Compiled `stream_fix.h`, `stream_fix.cpp`, and `stockfish_chess_engine.cpp` cleanly with NDK `28.2.13676358`. |
| `flutter build appbundle --release` | **FAILED at signing only** (exit 1, 233.5s) | AOT Dart compilation, font tree-shaking, and native release builds completed cleanly; failed at `:app:validateSigningRelease` because `android/upload-keystore.jks` and `android/key.properties` are not present in this VM (CI decodes them from GitHub Secrets). Signed release AAB is **NOT VERIFIED** locally. |
| Low-RAM emulator stress test (20+ games, screen switching, background/resume, release build) | **NOT VERIFIED** | This VM has no `/dev/kvm`, no Android emulator binary, and no system images installed. |

### 3.1 Pre-Existing Test Failures (Unchanged from `master`, Not Weakened/Skipped)

1. `test/analysis_calibration_test.dart` — `Winning simplification (+8.00 to +5.50) is NOT classified as Blunder`
2. `test/analysis_calibration_test.dart` — `Losing position drop (-8.00 to -11.00) is NOT classified as Blunder`
3. `test/midgame_controls_test.dart` — `Primary control bar renders 4 action buttons (Undo, Hint, Flip, Resign)`
4. `test/midgame_controls_test.dart` — `Tapping Resign Game button opens confirmation dialog`
5. `test/home_screen_redesign_test.dart` — `Renders Bot Arena, 12-Level Campaign, Quick Play, Lessons and History in light theme`
6. `test/home_screen_redesign_test.dart` — `Tapping Daily Puzzle in Quick Play navigates to DailyPuzzleScreen`
7. `test/widget_test.dart` — `App launches and displays bottom navigation bar` (`pumpAndSettle timed out`)
8. `test/puzzle_continuation_and_rating_test.dart` — `Statistics 400 Elo Baseline Tests K-factor decays with games played (24 / 20 / 16)` (expects 24, code returns 40)

---

## 4. Before / After Memory (`dumpsys meminfo`)

- **Before (`1.0.102`):** **NOT VERIFIED** — no Android device/emulator or `/dev/kvm` available in this VM.
- **After (`1.0.103`):** **NOT VERIFIED** — same reason.
- **Static/structural reductions verified in code & tests:**
  - Eliminated 3 full-row `SELECT * FROM saved_games` queries (including `pgn`, `moveHistory`, `analysisData` blobs) fired on every board tap/move/timer save while `HomeScreen` and `AnalysisMenuScreen` sit in `IndexedStack`s.
  - Bounded native C++ `FakeStream` queues (`fakeout` / `fakeerr`) at `2048` entries (hard cap `4096`, preserving protected UCI control tokens).
  - Coalesced Stockfish `info depth` IPC bursts to 60ms / max 2 deepest iterations per MultiPV slot and dropped `currmove`/nodes chatter.
  - Added `didHaveMemoryPressure()` cache eviction for `PuzzleNotifier`, `imageCache` (+ live images), and `svg.cache`.
  - Eliminated leaked `_engineDeathPort` / `_engineExitPort` `ReceivePort`s and uncancelled `stdoutSub` stream subscriptions.

---

## 5. Physical Phone QA Checklist (Release Build, Prefer Low-RAM 2–4 GB Device)

1. **Upgrade & Black stats repair (zero data loss):**
   - Install `1.0.102` (or keep existing user data), play and win at least 1 game as White and 1 game as Black, plus 1 Black loss/draw. Confirm existing `Wins as Black` is `0` and `Wins as White` is inflated.
   - Upgrade in place to `1.0.103+103`.
   - Confirm all saved games remain intact in History, `Wins as Black` now reflects the previously saved Black wins, `Wins as White` decreased only by those shifted Black wins, and total `Games` / `Wins` / `Losses` / `Draws` did not decrease or double-count.
   - Force-stop and relaunch; confirm stats remain stable and unchanged.
2. **New Black & White games:**
   - Play as Black: engine opens cleanly, win (checkmate), lose (engine mates), draw (stalemate/agreed/threefold), resign, and timeout (both player and bot flag). Confirm every result increments the right counter and `Wins as Black`.
   - Play as White: verify win, loss, draw, resign, and timeout update `Wins as White`, `Losses`, and `Draws`.
   - Immediately tap **Rematch** after checkmate/resign — confirm the just-finished game still shows up in stats and history with `isRecorded` persisted.
   - Start a bot game as Black from a Black-to-move custom FEN — verify the bot does NOT move for Black.
3. **20+ consecutive games & screen switching (memory/ANR check):**
   - Play 20+ games back-to-back switching rapidly between Home, Learn, Analysis, Puzzles, History, Statistics, and Game.
   - Run full-game Stockfish analysis on a 60+ move game; press Back mid-analysis and confirm no crash/freeze.
   - Background/resume the app repeatedly during bot thinking and during analysis; verify clean stop/resume and responsive input.
   - Record `adb shell dumpsys meminfo com.karna.chessmaster` after game 1, game 10, game 20, and after deep analysis; verify `TOTAL PSS` plateaus rather than climbing steadily.
4. **Audio & notifications:**
   - Verify move, capture, check, game-start, low-time, and game-end sounds play cleanly without stutter or dropped sounds over many moves.
   - Confirm daily puzzle launch notification still opens `DailyPuzzleScreen` on cold tap.
5. **Quick play launch:**
   - Tap Quick Bot Game on Home rapidly; verify the new game opens cleanly without flashing a previous game or popping back.

---

## 6. PR Readiness & Next Actions

PR #91 (https://github.com/Karna14314/chess-master-offline/pull/91) is **intentionally left as DRAFT** because:
1. 8 pre-existing unit/widget test failures remain on `master` (not skipped or weakened).
2. `docs/play-crashes.txt` is missing, so exact production JNI/OOM tombstones were not inspected.
3. Low-RAM emulator/device 20-game stress test and `dumpsys meminfo` before/after measurements are **NOT VERIFIED** in this VM.
4. Signed release AAB cannot be generated locally without `android/upload-keystore.jks` / `android/key.properties` (CI builds signed AABs on `master`).

**Before marking ready / merging:**
- Supply `docs/play-crashes.txt` if available to double-check native SIGABRT frames and decide on F-15 (`PlatformDispatcher.onError`).
- Run the CI build or build a signed/profile APK to complete the Section 5 phone QA checklist (including `dumpsys meminfo`).
- Confirm you want the 8 pre-existing failing tests addressed separately (outside this stability-only PR).
