# spot-framings — progress

- 2026-12-26 Lane opened off main 99ac4ef. Tier 3 (new persisted shape + schema bump).
  Developer Mode turned on by John; baseline `flutter test`: 968 pass.
- 2026-12-26 Spike against the mock rig (Windows): premise holds, receipts in `spike/`.
  Spike code reverted (`git checkout -- lib/...`); the PC's app settings were backed up
  and restored byte for byte.
- 2026-12-26 Spec committed. Reviews: Claude reviewers, by John's choice (see spec §Reviews).
- 2026-12-26 Review round 1 (two Claude reviewers): 2 BLOCKERs (same finding), folded; spec revised. Decision 4 reversed: an unpicked framing fails red, no default.
- 2026-12-26 Plan written (6 tasks); sent to two Claude plan reviewers.
- 2026-12-26 Plan review round 1 (two Claude reviewers): 0 BLOCKERs; 2 MAJOR (same finding) + minors folded into plan and spec.
- 2026-12-26 Executed inline in one session (John's choice), one commit per task:
  - Task 1, f6142d1: framings on a spot; backup writes schema 2 only when needed.
  - Task 2, 33d3dcc: the pull guard.
  - Task 3, 2c2cb59: framing picks in LineupStore.
  - Task 4, ce85840: the framing cue (editor, picker, firing).
  - Task 5, 324d2e5: the framings editor in Edit Position.

  Four trust tests were run against a deliberately broken build, and each went
  red for the right reason:
  - pull guard removed → the older-schema test fails;
  - renew-before-fire removed → the lapsed-pick test fails;
  - type-change clearing removed → the editor guard test fails;
  - `...f.unseen` removed → the unseen-camera test fails.

  The code was restored each time, verified by grep.

## Sweep (2026-12-26, Windows)

- `flutter analyze`: **No issues found!**
- `flutter test`: **All tests passed!**, 1002 tests (baseline 968, +34).
- `integration_test/ipad_layout_test.dart -d windows`: **All tests passed!** (56).
- `integration_test/app_test.dart -d windows`:
  - **Without the rig:** the first run failed while *loading* (`[E]` with no
    message); an immediate rerun passed, 3 passed and 2 skipped (live group,
    no rig).
  - **With the rig up:** "firing a macro reaches the switcher" passes. "A
    camera preset recall reaches that camera" **fails, "did not complete"**,
    with no exception. Run twice here, failed twice.
  - **Not caused by this lane:** the same test on untouched `main` (99ac4ef,
    in a throwaway worktree, since removed) fails the same way, "did not
    complete".
- **Screenshots** against the mock rig (`MOCK_RIG=true` build), all looked at.
  None shows clipping, overflow stripes or an unreadable segment.

  Every capture used one setup: the PC's app settings backed up, Choir (two
  framings) and a 3-step Mass seeded into `flutter.positions` and
  `flutter.services` as the spike did, then driven with
  `drive_windows_app.ps1`.
  - `01_edit_position.png`: Edit Position on Choir.
    - Stored presets show 1-based (stored 6 → "7"). A camera with no shot
      shows "—".
    - A real edit was made through the dropdown: Full choir, Camera 2 → "3".
      It was then saved through the dialog's Save. The settings file then
      held `"127.0.0.3":2` with every other preset unchanged.
  - `02_step_editor.png`: the Mass editor. Two Framing steps (Choir / Camera 3,
    Choir / Camera 1) and a Macro. All five segments fit.
  - `03_service_unpicked.png`: `Today's framing`: Choir `— pick —`. Both cues
    read `Choir framing not picked` with a warning.
  - `03b_unpicked_fired.png`: cue 1 fired with nothing picked. Red, with the
    snackbar `No framing picked for "Choir" for this service`. The rig's
    `/state` showed no camera with a `lastPreset` afterwards.
  - `04_service_picked_fired.png` + `04_rig_state.json`: "Choir + bells"
    picked and cue 1 fired. Green, and the rig shows Cam 3 `lastPreset: 7`
    (0-based; the screen's preset 8).
  - App and rig stopped by task id. The settings file was restored and
    `cmp`-identical to the backup.

## Limitations

- **AC 9, "`integration_test/` pass": not fully met.** `app_test.dart`'s live
  camera-recall test fails, "did not complete". It fails identically on
  untouched `main`, so it is not this lane's, but the criterion as written is
  not met. A separate fix belongs outside this lane.
- **Screenshot 01 deviates from the plan's script.** The plan said Add
  Position from scratch. The spot was seeded instead, then edited and saved
  through the dialog; the result was checked in the settings file. Creating
  a framing from empty (Add framing → type a name) is covered by the code
  path and by no screenshot.
- Everything else in AC 1–8 is covered by tests that ran green; see the plan's
  spec-coverage table.

## Operating notes for the PR description

- **No downgrades** (spec decision 6). A machine that has had framings is never
  run on an older build.
- **Deleting the last framing** makes the other upgraded machines report the
  next sync as a conflict. Choose "take theirs". Nothing is lost.
- **A pick lives exactly as long as the cast.** If the app stays on screen from
  the 9 AM to the 11 AM, both the cast and the framing picks carry over,
  visibly. Re-check them before the next Mass.
- **PR #45 (preview on the cued camera):** whichever of the two merges second
  makes framing cues preview their camera like shot cues.
