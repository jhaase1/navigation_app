# Spike — per-operator Roland rows (throwaway, reverted)

Date: 2026-12-28. Branch `lane/panel-row-layout` off `main` at `8ec12cc`.

**Question.** Can the Panel render an operator-specific list of rows,
centered, with uniform button size, and still fire the right macro?

**Probe.** `spike.diff`: a hard-coded `{operatorName: rows}` map for the
Roland device inside `OperatorPanel`; rows filtered by the existing
allow-list + hidden set, empty rows dropped, `cols` = longest row, button
width = `(maxWidth - (cols-1)*spacing) / cols`, height unchanged (`maxRows`
= 5), each row `MainAxisAlignment.center`. Every other device keeps the
`_optimalCols` flow. Reverted before any build work.

**Run.** `flutter run -d windows --dart-define=MOCK_RIG=true` against
`python tools/mock_server/run.py`, config = Daniel's prod export with
addresses rewritten to the rig (`nav_config_20261227_RIG-PRACTICE-ONLY.json`).

**Receipts.**
- `advanced-rows.png` — Advanced: 4 rows of 4 by big source, Welcome/End
  centered below.
- `basic-rows.png` — Basic: `Cam 1 · Cam 2 · Cam 3 · PC` / `PC + pip
  Cam 1..3` / `Welcome · End`, centered.
- Button presses through the driver, read back from the rig inspector
  (`/state`): Cam 2 → `lastMacro=6`; PC + pip Cam 2 → `lastMacro=3`;
  End → `lastMacro=22`; `nackCount=0` throughout.

**Verdict.** Premise holds. Rendering rows is a contained change in
`OperatorPanel`'s grid; execution is untouched because each button still
calls `_executeItem(index)`.

**Observed, out of scope.** The spike build launched Offline ("No devices
connected" banner) and needed Connect All, while the earlier `main` build
on the same machine came up Live. Not investigated here.
