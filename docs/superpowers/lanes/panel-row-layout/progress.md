# Lane: per-operator panel row layout — progress

Branch `lane/panel-row-layout` (worktree `.worktrees/panel-rows`), off `main`
at `8ec12cc`. Not pushed.

| Step | State | Receipt |
|---|---|---|
| 1 Open | done | worktree + branch, 2026-12-28 |
| 2 Spike | done, reverted | `spike/README.md`; committed `0529339` |
| 3 Spec | done | `spec.md`; committed `0529339` |
| 4 Spec review | done | R1 `BLOCKERS: 0`, R2 `BLOCKERS: 1`; exception below |
| 5 Fold | done | `spec.md` revision log, 12 lines |
| 6 Plan | done | `plan.md` |
| 7 Plan review | done | R1 `BLOCKERS: 0`, R2 `BLOCKERS: 0`; folded, `plan.md` revision log |
| 8 Execute | done | Opus (Daniel), inline. `e0d30e7` model+validation (repro failed first: `returned <Instance of 'ConfigBundle'>`), `108c3a2` editor test (mutation-checked: dropping `rows` in `copyWith` → `Actual: {}`), `16dfad9` `arrangeRows`, `ff7114a` check script, `06787bd` panel + `receipts/` |
| 9 Sweep | done | 2026-12-29, no app copy running: `flutter analyze` → No issues found; `flutter test` → +992 All tests passed; `integration_test/app_test.dart -d windows` → +5 passed; `integration_test/ipad_layout_test.dart -d windows` → +56 passed (each alone) |

## Exceptions (Daniel's word)

- **Reviewer family, 2026-12-28.** No cross-family reviewer CLI (codex,
  grok, kimi, gemini/agy) is installed on this Windows machine
  (`Get-Command` → missing for all). Daniel chose "Claude reviewer instead"
  over pushing the branch for Mac-side review, installing Codex here, or
  skipping review. Two independent cold Claude subagents review the spec;
  same-family, so a weaker check than the runbook's standard.

## Decisions (Daniel's word)

- **Ship gate stays manual, 2026-12-29.** Plan reviewer R2 offered writing
  `schemaVersion: 2` when a bundle carries `rows`, so an older build refuses
  it loudly. Daniel: "just do manual". Every computer and iPad on the prod
  Drive folder is updated before the layout file is imported.
- **Execution model: Opus, 2026-12-29.**

## Receipts

- AC1–AC4: `test/operator_store_test.dart`, `test/config_bundle_test.dart`
  (group "operator rows"), `test/operator_manager_dialog_test.dart`,
  `test/panel_rows_test.dart`.
- AC5: `receipts/basic.png`, `advanced.png`, `camera-flow.png`,
  `advanced-narrow.png` (800 px) — each looked at against plan Task 5 Step 5.
  The rig file was imported through the app (driven, `receipts/presses.txt`).
- AC6: `receipts/presses.txt` — Cam 2 → 6, Cam 3 + pip PC → 19, End → 22,
  `nackCount` 0 throughout.
- AC7: `receipts/check-output.txt` — both files pass with labelled rows; two
  negative runs fail for the right reason. Files (private, not committed):
  `C:\Users\haas1\Downloads\nav_config_20261228_panel-rows.json`,
  `..._panel-rows_RIG-PRACTICE-ONLY.json`.

## Limitations

- **The prod file is built from the Dec 20 export.** Import replaces
  everything; anything changed on prod since Dec 20 would be overwritten.
  Before prod import, Daniel exports prod and the file is re-checked or
  rebuilt (plan Task 6, hand-off item 2). Not done yet: needs that export.
- **Ship gate is a person's job, not code** (Daniel's decision above).
- **Same-family review only** (exception above).
- **Not tested on real hardware or an actual iPad** — mock rig and the iPad
  layout integration test only. The spike and this build fired the right
  macros on the mock switcher; the real V-160HD was not touched.
- `advanced.png` shows a hover tooltip over one button (mouse position at
  capture); cosmetic, not a defect.
- The build opened Offline and needed Connect All, as noted in
  `spike/README.md`; pre-existing, not investigated in this lane.
