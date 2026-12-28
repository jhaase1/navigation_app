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
exists the panel draws those rows; when none exists the panel behaves as
today.

## Decisions (Daniel, 2026-12-28)

- **Per operator, not global.** Advanced: one row per big source (single
  first, then its pips), then Welcome/End. Basic: big sources / pips /
  Welcome+End.
- **Arrangements are authored in the config file**, not in the app. Manage
  Operators keeps its tick-box editor unchanged; a newly ticked macro shows
  at the end of the last row, an unticked one disappears and its row closes
  up.
- **Rows are centered.**
- **Reviewer exception:** two cold same-family (Claude) reviewers instead of
  cross-family; see `progress.md`.

## Persisted shape

`OperatorProfile` gains `rows: Map<String, List<List<int>>>` — device storage
key → ordered rows → ordered item indices (same index convention as `items`:
1-based Roland macro, 0-based camera preset). Constructor default
`const {}`, so every existing `const OperatorProfile(...)` and `_addNew`
(`lib/widgets/operator_manager_dialog.dart:87-92`) build a profile without
rows.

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

- `toJson` **omits `rows` when empty**, so every operator without an
  arrangement serializes byte-identically to today.
- `fromJson` reads `rows` absent or `null` as `{}`. It validates **eagerly**:
  `rows` must be a map whose values are lists of lists of `int`, and `items`
  must be a map whose values are lists of `int`. Anything else throws, which
  `ConfigBundle.fromJsonValidated`'s `operators` guard
  (`lib/services/config_bundle.dart:158-162`) turns into an `AppFault`. The
  `items` half closes an existing hole: today `.cast<int>()`
  (`lib/models/operator_profile.dart:34`) is lazy, so `"items": {"k":
  ["oops"]}` parses and only throws `_TypeError` on first read (probe in the
  revision log).
- `copyWith` carries `rows` unless overridden.
- `schemaVersion` stays `1`: the field is additive and today's
  `OperatorProfile.fromJson` reads only `id`, `name`, `items`
  (`lib/models/operator_profile.dart:30-36`).

No new SharedPreferences key: `rows` rides inside the existing `operators`
string, so `RestoreJournal` (`lib/services/backup/restore_journal.dart:27`),
the backup content hash and `BundleDiff` ("Operator panels: N changed",
`lib/services/backup/bundle_diff.dart:48`) pick it up with no change.

### Ship gate — mixed builds on one Drive backup

An older build that applies a Drive revision containing `rows` drops them on
parse, records the revision's hash (`lib/services/backup/backup_service.dart:291`),
is never clean again (`lib/services/backup/backup_pointer.dart:29-30`), and
its next local edit pushes a `rows`-less child that a newer build accepts as a
linear descendant (`backup_service.dart:204-220`) — the layout vanishes on
every machine. **Before the layout file is imported on prod, every machine
that backs up to the same Drive folder runs a build with this lane.** This is
a deployment instruction to Daniel, not code.

## Behavior

**Panel (`OperatorPanel`).** Visible indices are computed exactly as today
(allow-list, then global hidden set). If the operator has a `rows` entry for
the selected device's storage key, a pure function turns (authored rows,
visible indices) into display rows:

1. Each authored row keeps only visible indices, in row order. An index that
   appears in more than one row is kept at its first occurrence only.
2. Empty rows are dropped. If none remain, the arrangement is treated as
   absent and today's flow is used for all visible indices.
3. `cols` = length of the longest remaining row.
4. Visible indices in no row ("leftovers"), ascending, fill the last row up to
   `cols`, then continue in new rows of `cols`. Leftovers never widen the
   grid.

Rendering: button width = `(maxWidth − (cols − 1) × spacing) / cols`; height
unchanged (`maxRows = 5`, `operator_panel.dart:292,302-304`); every row
centered; more than 5 rows scroll in the existing `SingleChildScrollView`.

Without a `rows` entry for the device: today's `_optimalCols` flow, unchanged.

Consequences, stated so nobody is surprised:
- Unticking a macro hides it (step 1); re-ticking it puts it back **in its
  authored spot**, not at the end.
- Manage Operators' `_save` is not changed: it rebuilds through `copyWith` on
  the edited profile (`operator_manager_dialog.dart:125`), which carries `rows`
  untouched. Pressing "None" then "Save" leaves `rows` intact; the panel shows
  the empty-operator message as today, and re-ticking restores the layout.
- `rows` is keyed by storage key (`roland_<ip>`, `lib/models/roland_device.dart:27`),
  like preset names and visibility. After a switcher IP change the layout
  stops applying — exactly as names and visibility already do — and the old
  key's `rows` sit unused.

**Copy strings.** None added or changed.

## Scope fences

- No in-app layout editor (no drag, no row add/remove UI).
- No camera arrangements are authored; cameras keep the automatic flow. The
  panel rule is device-agnostic, so a camera `rows` entry would work, but none
  ships.
- No change to the Service tab, the Positions tab, `items` semantics, the
  global visibility layer, the Default-operator rules, or `_save`.
- No migration: nothing on disk has `rows` today.

## Acceptance criteria

1. **Round-trip (Class 1).** An operator with `rows` survives
   `OperatorProfile` toJson→fromJson (golden JSON), `OperatorStore`
   saveAll→loadAll, and `ConfigBundle` export→parse→apply→fromStores
   unchanged; an operator without `rows` serializes exactly as before.
2. **Malformed rejected (Class 1).** `ConfigBundle.parse` throws `AppFault`
   for: `rows` not a map; a `rows` value not a list; a row not a list; a row
   element that is a string, a double, or `null`; an `items` element that is a
   string. `"rows": null` parses as no arrangement.
3. **Editor keeps the layout (Class 2, one test).** On the **Default**
   operator with `rows`: open Manage Operators, edit it, untick one macro,
   tick another, Save. The saved profile's `rows` equal the authored rows,
   unchanged.
4. **Display rows (Class 1).** Button placement is Class 3 by
   `docs/learned/verification.md`, but this function decides whether an
   allow-listed button appears at all — a silent drop would not be noticed
   before Sunday — so its rules are tested at Class 1 as a pure function:
   hidden index removed and row closes up; duplicate kept once; empty row
   dropped; all rows empty ⇒ no arrangement; leftovers fill the last row to
   `cols` then wrap; leftovers never change `cols`.
5. **Looks right (Class 3, screenshots against the mock rig, looked at).**
   Taken after **importing the AC7 rig file** (not hard-coded rows):
   Advanced shows 4 rows of 4 by big source with Welcome/End centered below;
   Basic shows `Cam 1 · Cam 2 · Cam 3 · PC` / `PC + pip Cam 1–3` /
   `Welcome · End`, centered; a camera tab still flows as before; Advanced in
   a narrow window (≈800 px wide) is still readable.
6. **Fires the labeled macro (Class 3 manual receipt, with AC5).** Pressing at
   least three buttons in the imported layout fires their macros (inspector
   `lastMacro`).
7. **Deliverable.** Two files: `nav_config_20261227_operators-and-pip-names.json`
   (Daniel's Dec 20 prod export with the Basic/Advanced operators, pip names
   and 21/22 visibility already applied) with `rows` added, and its mock-rig
   twin. Before prod import, re-check against a fresh prod export (plan Task 6). A check script confirms for each: `ConfigBundle.parse`
   accepts it; every `rows` key equals `roland_<rolandIp>` from the same file;
   every row index is in `items` for that key. Exact arrays:
   - Basic (`default`): `[[1,6,11,16],[2,3,4],[21,22]]`
   - Advanced: `[[1,7,8,9],[6,12,13,14],[11,17,18,19],[16,2,3,4],[21,22]]`
     (rows = Cam 1, Cam 2, Cam 3, PC big; then Welcome/End)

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
- **`_save` rewrites `rows` on tick/untick** (this spec's first draft).
  Duplicates what display steps 1 and 4 already do, and has undefined cases;
  see revision log.

## Evidence

Spike, `spike/README.md`: hard-coded rows in `OperatorPanel` on the Windows
build against `tools/mock_server`, Daniel's config. `spike/advanced-rows.png`,
`spike/basic-rows.png`; presses read back from the inspector — Cam 2 →
`lastMacro=6`, PC + pip Cam 2 → `3`, End → `22`, `nackCount=0`. Reverted.
The spike did not exercise the storage-key lookup, leftovers or dedupe; AC4
and AC5 cover those.

## Revision log

Reviewers R1, R2: cold Claude subagents, 2026-12-28. R1 `BLOCKERS: 0`, R2 `BLOCKERS: 1`.

- R2 BLOCKER — `_save` "append to last row" undefined on empty rows (reachable via None→Save→tick). **Fixed by removing the `_save` rule**; display step 2 defines the empty case. Receipt: `_save` rebuilds via `copyWith` on `_editing` (`operator_manager_dialog.dart:125`), so rows ride through untouched; None/All buttons at `:292-300`.
- R1 MAJOR — `_save` rule redundant with display steps. **Accepted**, same change.
- R2 MAJOR — "newly ticked" undefined; IP-change behavior unstated. **Moot for `_save`** (rule removed); IP-change consequence stated under Behavior. Receipt: null `items[key]` ticks all 100 in the editor (`operator_manager_dialog.dart:70-72`); storage key is `roland_${_ip()}` (`roland_device.dart:27`).
- R1 MINOR + R2 MAJOR — leftovers on the last row widen the grid. **Fixed**: `cols` from authored rows only; leftovers fill to `cols` then wrap (step 4). Receipt: today's clamp `maxCols = 5` at `operator_panel.dart:291,298`.
- R1 MAJOR + R2 MINOR — lazy `.cast<int>()` lets malformed data past validation. **Verified and fixed** for `rows` and `items`. Receipt: probe (temporary test, deleted) — `ConfigBundle.parse` of an operators entry with `"items":{"roland_x":["oops"]}` → `parse OK`, first read → `_TypeError`; same doc with `[1, 2]` → OK/OK. A first probe omitted `heightRanges` and was rejected for that, not for items — discarded.
- R2 MAJOR — a hand-authored layout that silently does nothing passes the ACs. **Fixed**: AC7 key and subset checks; exact arrays written into AC7.
- R2 MAJOR + R1 MINOR — an older build on the same Drive backup silently strips `rows`. **Verified by reading** `backup_service.dart:291`, `:204-220`, `backup_pointer.dart:29-30`; **ship gate added**.
- R1 MINOR — spike never tested the storage-key lookup. **Fixed**: AC5 screenshots come from the imported file.
- R1 MINOR — AC classes. **Fixed**: AC4 justified; AC6 classed Class 3.
- R1 MINOR — constructor default. **Fixed**: `const {}` stated.
- R2 MINOR — AC3 on a generic operator. **Fixed**: AC3 runs on Default.
- R2 MINOR — narrow window / >5 rows. **Partly**: AC5 adds a narrow-window screenshot; >5 rows scroll as today. No minimum width added; the screenshot decides whether one is needed.
- Plan review (R1, R2, 2026-12-28) — AC7 named the raw Dec 20 export as the source; the arrays only fit the edited Dec 27 file, and a stale snapshot would replace newer prod data on import. **Fixed**: source named; fresh-export check added to the plan's hand-off.
