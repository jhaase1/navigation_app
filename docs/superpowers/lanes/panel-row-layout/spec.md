# Lane: per-operator panel row layout — spec

Date: 2026-12-28. Tier 3 (new persisted shape on `OperatorProfile`, carried by
the `ConfigBundle` import/export contract and Drive backups). Branch
`lane/panel-row-layout` off `main` at `8ec12cc`.

## Purpose

On the Panel tab the Roland macro buttons flow in macro-number order into a
column count `_optimalCols` picks to fill the space
(`lib/widgets/operator_panel.dart:213`). With Daniel's prod config that puts
Basic's 9 buttons 3-across and Advanced's 18 buttons 5-across, so no button
has a stable place and the pip rows wrap arbitrarily. Daniel's verdict:
"completely incoherent."

Each operator gets an optional, saved **row arrangement** per device. When one
exists the panel draws exactly those rows; when none exists the panel behaves
as today.

## Decisions (Daniel, 2026-12-28)

- **Per operator, not global.** Advanced: one row per big source (single
  first, then its pips), then Welcome/End. Basic: big sources / pips /
  Welcome+End.
- **Arrangements are authored in the config file**, not in the app. Manage
  Operators keeps its tick-box editor; ticking appends, unticking removes.
- **Rows are centered.**

## Persisted shape

`OperatorProfile` gains `rows: Map<String, List<List<int>>>` — device storage
key → ordered rows → ordered item indices (same index convention as `items`:
1-based Roland macro, 0-based camera preset).

JSON, inside each entry of the `operators` list (SharedPreferences key
`operators`, and `ConfigBundle.operators`):

```json
{
  "id": "default",
  "name": "Basic",
  "items": {"roland_10.0.1.20": [1, 2, 3, 4, 6, 11, 16, 21, 22]},
  "rows":  {"roland_10.0.1.20": [[1, 6, 11, 16], [2, 3, 4], [21, 22]]}
}
```

- `rows` is **omitted from `toJson` when empty**, so every operator without an
  arrangement serializes byte-identically to today.
- `fromJson`: absent ⇒ `{}`. Present but not a map of lists of lists of ints ⇒
  throws, which `ConfigBundle.fromJsonValidated`'s `operators` guard turns into
  an `AppFault` (a malformed file is rejected, never half-applied).
- `copyWith` carries `rows` unless overridden.
- `schemaVersion` stays `1`: the field is additive and today's
  `OperatorProfile.fromJson` reads only `id`, `name`, `items`
  (`lib/models/operator_profile.dart:30-36`), so an older build ignores it.
  An older build re-exporting would drop it; acceptable under the zero-user
  gate.

No new SharedPreferences key: `rows` rides inside the existing `operators`
string, so `RestoreJournal` (which journals the raw `operators` key,
`lib/services/backup/restore_journal.dart:27`) and the backup content hash
pick it up with no change.

## Behavior

**Panel (`OperatorPanel`).** Visible indices are computed exactly as today
(allow-list, then global hidden set). Then, if the operator has `rows` for the
selected device:

1. Each row keeps only indices that are visible, in row order; a repeated
   index is kept at its first occurrence only.
2. Visible indices that appear in no row are appended, ascending, to the last
   row (so a hand-edit mistake can never hide a button the allow-list shows).
3. Empty rows are dropped.
4. `cols` = length of the longest remaining row. Button width =
   `(maxWidth − (cols − 1) × spacing) / cols`; height unchanged
   (`maxRows = 5`). Every row is centered.

Without `rows` for the device: today's `_optimalCols` flow, unchanged.

**Manage Operators save (`_save`).** For each device key that has `rows`:
unticked indices are removed from their rows; newly ticked indices are
appended, ascending, to the last row; empty rows are dropped. Device keys
without `rows` are untouched. Nothing else about the dialog changes.

**Copy strings.** None added or changed.

## Scope fences

- No in-app layout editor (no drag, no row add/remove UI).
- No camera arrangements are authored; cameras keep the automatic flow. The
  panel rule is device-agnostic, so a camera `rows` entry would work, but
  none ships.
- No change to the Service tab, the Positions tab, `items` semantics, the
  global visibility layer, or the Default-operator rules.
- No migration: nothing on disk has `rows` today.

## Acceptance criteria

1. **Round-trip (Class 1).** An operator with `rows` survives
   `OperatorProfile` toJson→fromJson (golden JSON), `OperatorStore`
   saveAll→loadAll, and `ConfigBundle` export→parse→apply→fromStores, byte-
   for-byte; an operator without `rows` serializes exactly as before.
2. **Malformed rejected (Class 1).** A bundle whose `rows` is not
   `Map<String, List<List<int>>>` fails `ConfigBundle.parse` with an
   `AppFault`.
3. **Editor keeps the layout (Class 2, one test).** In Manage Operators,
   editing an operator that has `rows`, ticking one macro and unticking
   another, then saving: the saved `rows` contain the new macro at the end of
   the last row and no longer contain the removed one; every other row is
   unchanged.
4. **Panel order (Class 1, logic only).** The pure function that turns
   (rows, visible indices) into display rows implements steps 1–3 above:
   hidden index removed, leftover appended, empty row dropped, duplicate kept
   once.
5. **Looks right (Class 3, screenshots against the mock rig, looked at).**
   Advanced shows 4 rows of 4 by big source with Welcome/End centered below;
   Basic shows `Cam 1 · Cam 2 · Cam 3 · PC` / `PC + pip Cam 1–3` /
   `Welcome · End`, centered; a camera tab still flows as before.
6. **Fires the labeled macro.** Pressing a button in a row layout fires its
   macro (inspector `lastMacro`), checked for at least three buttons.
7. **Deliverable.** An import file for prod (Daniel's Dec 20 export, with both
   operators' `rows` added) that `ConfigBundle.parse` accepts, plus its
   mock-rig twin for practice.

## Rejected alternatives

- **One layout per device shared by all operators.** Daniel wants Basic and
  Advanced arranged differently.
- **Row-break sentinel inside `items`** (e.g. `-1`). Overloads the allow-list
  every consumer reads, and `0` is a real camera preset so no small sentinel
  is safe.
- **Replace `items` with `rows`.** Same result for Roland, but rewrites every
  `items` consumer and the import contract for no gain.
- **Mirror the switcher's numbering in a fixed 5-wide grid.** No new state,
  but Daniel's pip rows sit one row off their single camera
  (2–4 are PC-big, 7–9 Cam-1-big), so it stays incoherent.
- **In-app arrangement editor.** Deferred by Daniel; much larger build.

## Evidence

Spike, `spike/README.md`: hard-coded rows in `OperatorPanel` on the Windows
build against `tools/mock_server`, Daniel's config. `spike/advanced-rows.png`,
`spike/basic-rows.png`; presses read back from the inspector — Cam 2 →
`lastMacro=6`, PC + pip Cam 2 → `3`, End → `22`, `nackCount=0`. Reverted.

## Revision log

(empty — reviewer findings land here, one line each with a receipt)
