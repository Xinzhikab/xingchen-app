# Local media_kit 1.1.11 lifecycle repair

2026-12-18. Copied from the existing local `media_kit-1.1.11` package cache.
Original MIT LICENSE and copyright retained. Version and dependencies unchanged.
Only lib, required web assets and package metadata/docs are included; example,
screenshots and upstream test resources are excluded. Global cache is untouched.
Root path override/offline lock resolution belongs to App07.

## Failure and correction

Fallback release isolate used `mpv_wait_event(-1)` and could not process its own
stop message. A two-second kill and five-second native destroy did not establish
worker termination. Android reported a destroyed mutex inside mpv_wait_event.

- initializer_isolate.dart uses a finite 100ms poll in every build. NONE yields
  to the Dart event queue through the shared runIsolateEventLoop pump.
- onExit is attached at spawn, before any stop request. Stop never completes an
  outstanding event ACK: its pointer remains valid until the consumer's entire
  asynchronous callback finishes. The worker then closes its receiver and exits.
- IsolateEventLoopLifetime joins onExit and all tracked callbacks, closes ports,
  and shares one stop Future. There is no fallback timer, forced kill or leak.
- initializer.dart records the selected backend, so disposal cannot accidentally
  choose another backend. real.dart waits for fallback join before the sole
  mpv_terminate_destroy call; repeated NativePlayer.dispose shares one Future.
- Join runs outside the native player's command lock: an existing async callback
  can finish a queued command. Native disposed checks reject new commands.
- Optional native event-loop implementation and its existing delayed destruction
  contract remain unchanged; this repair targets the observed fallback path.

## Project integration and verification

Room serializes open attempts. Same-room/same-media reselection pauses/detaches
the old instance, independently resolves the new selectionVersion and reopens
the fresh grant on that instance. Failure, revocation or scope change destroys
the retained instance. No grant or URL is reused to bypass authorization.
Per-instance first-frame Future is not reused as a new selection's measurement.

`test/player_event_loop_lifetime_test.dart` drives the production pump using real
Dart isolates and deterministic injected polling: repeated NONE shutdown, stop
during the last async callback, idempotent stop, early exit and callback draining.
These tests require no native player or device. Source lifecycle and precise seek
tests cover fresh version authorization, denied reuse and server-zero restart.

Native Android crash reproduction/absence remains a device acceptance item for
App07; synthetic tests cannot prove decoder or optional native backend behavior.
If a user callback never completes, disposal waits rather than freeing its live
pointer. Public callbacks must finish and must not await disposal of the same
player from inside that player's callback (a self-join).

## Local results

`flutter test --no-pub` on player_event_loop_lifetime_test,
player_source_playback_test, player_precise_seek_test, player_room_ticket_test and
room_player_fixes_test: **38/38 passed**. The first test includes 20 complete
isolate spawn/stop/exit cycles. Independent lifecycle helper/source controller
and their tests: targeted analyze **No issues found**. Targeted analysis including
room.dart and all three changed upstream files: **0 errors**, existing room
10 warnings/12 infos and upstream 7 infos (copyright docs/deprecated elementAt).
No Gradle, installation, network, cache edits or native crash claims.
