# Spot framings — pick this week's framing once, every cue follows

Tier 3 — a new persisted shape (framings on a position, a new step type) and a
backup schema bump. Lane `lane/spot-framings`, branched from `main` at
`99ac4ef`.

## Purpose

Some spots are framed differently from week to week, though nothing there
moves. The choir stands in the same place at every Mass, but the operator picks
a preset to suit that week's choir: a small group, the full choir, or bells set
up in front of the Mary statue. John, who runs the 9 AM, does this today by
hand. The order-of-Mass services put a choir shot in about eight blocks
(Gloria, Psalm, Holy Holy, Mystery of Faith, Offertory, Communion, Recessional,
Concluding Rites). A fixed preset in each block means editing all eight when
the choir changes.

A **framing** is a named set of presets for a spot, one per camera. For
example, "Full choir" is Camera 3's preset 7 and Camera 1's preset 7, as the
operator numbers them (1-based). In storage those are `6` (0-based, like every
stored preset index). A **framing cue** names a spot and a camera. On the
Service tab the operator picks the spot's framing for the service, once, and
every framing cue fires that framing's preset for its camera.

## Decision

1. **Framings live on `Position`** as an optional list. A spot with framings
   is a framed spot; one without works exactly as today.
2. **New step type `framing`**, reusing `ServiceStep.positionId` and
   `ServiceStep.cameraIp`. It has no new fields.
3. **The pick is day-of state in `LineupStore`, with exactly the cast's
   lifetime:**
   - It uses its own key prefix.
   - It has the same lease and service-day rules.
   - It renews and lapses together with the cast.
4. **No pick, no shot.** A framing cue whose spot has no pick for this service
   fails loudly, as a cue for an unassigned reader does. Nothing is guessed.
5. **The backup schema rises to 2 only for content that needs it.**
   - `toJson` writes `schemaVersion: 2` when any position has framings or any
     service has a framing step, and `1` otherwise.
   - The app reads 1 or 2.
   - A pull never auto-applies a head written at a lower schema than the local
     content needs; it goes to the conflict surface instead.
   - **Accepted cost** (plan review): when an upgraded machine deletes its
     last framing, it writes v1. The other upgraded machines then see that
     revision as a conflict rather than applying it. Nothing is lost, because
     "take theirs" applies it.
6. **No downgrades.** A machine that has run this build is not to be run on an
   older build. That's an operating rule, stated in the PR description; no code
   enforces it.

### Rejected

- **Framings as fake people** (a "Choir: small" person with per-position
  preset overrides). It needs no code, but it puts non-people in every role
  dropdown and the People list, with a meaningless height. John rejected it
  as a hack (2026-12-21).
- **A separate store and bundle key for framings.** That means one more store,
  one more required bundle field, and one more import/rollback path, for data
  that is only ever about one spot.
- **Reusing `ministry` with no participant.** That makes "no one assigned"
  ambiguous with "framing cue" in every consumer of `ministry`
  (`service_tab.dart:363-376`, `service_recorder.dart:136-142`).
- **Fall back to the first framing when nothing is picked** (round 1's
  decision 4).
  - Both reviewers showed a silent wrong shot. When the lease lapses (screen
    locked for more than 20 minutes before Mass, `lineup_lease.dart:37-39`
    stops renewals), the pick is deleted. The cue then fires the default
    successfully while the readers' cues fail red, so the operator fixes the
    readers and the bells go out of frame.
  - A cue fired before the stored picks finish loading hits the same path.
  - Failing loudly matches how the cast already works. It costs one more
    pick in the same pre-Mass routine.
- **Day-scoped picks with no lease** (offered by both reviewers). A pick would
  then outlive a lapsed cast.
  - The operator fixes the red reader cues, and the choir keeps a pick from
    earlier in the day without anything failing.
  - With one lifetime for all day-of state, the pick and the cast always lapse
    together, and so always fail together.
  - Where the cast carries over, so does the pick. If the app stays on screen
    from the 9 AM to the 11 AM, the lease keeps renewing
    (`lineup_lease.dart:45-46`) and both are kept, visibly. That is today's
    behaviour for the cast, and it goes in the PR's operating notes.
- **Always writing schema 2.**
  - Every upgraded machine's local hash would stop matching its recorded v1
    hash. Dirty is `recordedHash != localHash` (`backup_controller.dart:766`),
    and the recorded hash is the remote document's (`backup_service.dart:291`).
  - The backup pill would stay amber with nothing to push.
  - Every v1 push from a machine that isn't upgraded yet would land as a
    conflict instead of applying, because rule 6 needs `isCleanAgainst`
    (`backup_service.dart:208`).
  - Writing the lowest schema keeps pre-feature content byte for byte as
    today, so nothing changes until a framing exists.
- **Normalising recorded hashes and re-stamping pointers** (reviewer B's fix
  for the same problem). It works, but it touches the pull, restore and
  startup paths. The lowest-schema rule gives the same result with a change to
  `toJson` alone.
- **Keeping schema 1 for everything.** A build without this lane pulling a
  revision with framings would drop them on re-save and push the downgraded
  snapshot back. `unsupportedSchema` exists for exactly this.
- **Rejecting v1 on import.** The Mac mini pushed a v1 revision to Drive on
  2026-11-12 (`LEARNED.md`, Drive section), and v1 stays the normal format for
  content without framings.
- **Making an unknown step type fail instead of reading as `ministry`**
  (reviewer B, NIT). The schema guard keeps framing steps away from old builds
  in bundles, and decision 6 covers local stores. Changing a parser fallback
  that every service load goes through is outside this lane.

## Persisted shapes

`Position` (store key `positions`, bundle field `positions`):

```json
{"id": "p1", "name": "Choir",
 "framings": [
   {"id": "f1", "name": "Full choir",   "presets": {"10.0.1.12": 6, "10.0.1.10": 6}},
   {"id": "f2", "name": "Choir + bells", "presets": {"10.0.1.12": 9}}
 ]}
```

- **Serialisation**
  - `framings` is omitted when empty, so a position with none serialises byte
    for byte as today. An absent field, or `null`, reads as `[]`.
  - `presets` is required on every framing. It maps a camera IP to a 0-based
    preset index from 0 to 99, the same convention as `Person.positionPresets`.
  - A camera missing from `presets` means "this framing has no shot on that
    camera".
  - The order of the list is the order shown, and nothing else.
- **Validation:** `ConfigBundle.fromJsonValidated` refuses each of these as
  `malformedRemote`, and nothing is written:
  - `framings` present but not a list;
  - an entry that is not an object;
  - an entry missing a string `id`, a string `name` or an object `presets`;
  - a preset value that is not an integer from 0 to 99;
  - two framings with the same `id` in one position.

`ServiceStep` (store key `services`):

```json
{"id": "s7", "type": "framing", "positionId": "p1", "cameraIp": "10.0.1.12"}
```

- The step editor saves `participantId` only on `ministry` steps.
- It saves `positionId` only on `ministry` and `framing` steps.

Lineup (SharedPreferences, outside the bundle and outside
`RestoreJournal.dataPrefixes`, as today):
- `service_framing_<serviceId>` holds a JSON object `{positionId: framingId}`.
- `_expireIfDue` deletes these keys along with `service_lineup_` keys.
- An unreadable value is dropped on load and the service opens with no picks.
  That mirrors `LineupStore.load`, `lineup_store.dart:124-131`.

Bundle envelope:
- **Written:** `2` when any position has framings or any service has a
  framing step, else `1`.
- **Accepted:** `{1, 2}`.
- **Refused:** greater than 2 is `unsupportedSchema` (the existing message).
  Less than 1, or not an integer, is `malformedRemote`.
- **Pull guard:** before rule 6's auto-apply (`backup_service.dart:205-215`),
  a head whose `schemaVersion` is lower than the version the local content
  would be written at goes to the conflict surface, not applied. The operator
  sees the usual conflict choice.

## Behaviour and copy

**Settings → Manage Positions → Edit Position** gains a **Framings** section
under the name field:
- **Rows:** each framing has a name field, one preset dropdown per configured
  camera (the existing camera preset dropdown, with a "—" entry for no shot)
  and a delete button.
- **Adding:** an **Add framing** button sits under the rows.
- **Empty list:** hint text `Add framings if this spot is shot differently week
  to week (e.g. choir size).`
- **Saving:**
  - It rejects a framing with an empty name: `Every framing needs a name`.
  - It keeps preset entries for camera IPs not currently configured, without
    showing them, so changing the camera list never drops data.
- **Cameras:** `PositionManagerDialog` receives the camera list, as
  `HeightRangeManagerDialog` already does (`settings_dialog.dart:182`).

**Settings → Manage Services** step editor:
- **Type menu:** it gains **Framing**.
- **Fields:** a spot dropdown (framed spots only; hint `Spot`) and a camera
  dropdown (hint `Camera`).
- **Spot value:** the dropdown holds `positionId` only if it names a framed
  spot, and otherwise `null`. That is the guard the participant dropdown uses
  (`service_manager_dialog.dart:483-485`).
- **No framed spots:** the spot list is empty and the hint reads `No spots
  have framings`.
- **Changing a step's type** to or from Framing clears `positionId` and
  `participantId`. Every other change keeps its fields, as today.

**Service tab:**
- **Panel:** when the selected service references a framed spot (blocks
  flattened, as for the cast), a panel titled `Today's framing` appears under
  `Today's cast`.
  - It has one row per referenced framed spot: the spot name, then a dropdown
    with `— pick —` as its unpicked entry and hint, followed by the spot's
    framings.
  - A stored pick naming a framing that no longer exists shows as unpicked.
- **Picking:**
  - It renews the lineup first, exactly as `_assign` does
    (`service_tab.dart:172-183`).
  - It then saves and updates every framing cue's subtitle.
  - `_onLineupExpired`, `_selectService`, `_renewLineup`'s lapse branch and
    `didUpdateWidget`'s service-gone branch clear the framing picks along with
    `_participantAssignments`.
- **Framing cue tile:**
  - title `N. <Spot>  ·  <Camera>`, icon `Icons.crop`;
  - subtitle `<Framing>` when picked, or `<Spot> framing not picked` with the
    warning icon;
  - title `N. Framing (not set)`, with the warning icon, when the spot or
    camera is missing or the spot has no framings.
- **Firing a framing cue:**
  - It renews the lineup first, as the ministry path does.
  - It then recalls `framing.presets[cameraIp]` on that camera.
  - On success the response line is `<Spot> (<Framing>) → <Camera>:
    <response>`.
  - Failures go to `onFailure`, so the cue turns red:
    - spot or framings missing → `Missing framing spot`;
    - nothing picked, or the pick names a deleted framing → `No framing picked
      for "<Spot>" for this service`;
    - no camera on the cue → `<Spot> framing cue has no camera set`;
    - camera not configured → `Camera not found (<ip>)` (existing);
    - no preset for this camera → `<Spot> · <Framing> has no preset for
      <Camera>`;
    - camera not connected → `<Camera> not connected` (existing).

## Scope fences

Out of this lane:
- **Positions tab.** Framed spots are not fired from it, and recording does
  not capture framing steps.
- **The order-of-Mass export** (`tools/order_of_mass`). It is a follow-up that
  consumes this.
- **PR #45 (preview on the cued camera).** It is open and touches
  `service_tab.dart`. Whichever merges second makes a framing cue preview its
  camera like a shot cue does.
- **Bells as their own optional shot.** A cue that exists only in some weeks
  is a different feature.
- Reordering framings, and per-framing colours or icons.

## Acceptance criteria

1. **Saving and backup**
   - A framed spot's framings (names, order, presets) survive an app restart
     (store save and reload).
   - They survive a backup export and import.
   - Content with framings round-trips at schema 2.
   - Content without framings serialises byte for byte as before this lane,
     with `schemaVersion: 1`.
2. **Refusals:** a bundle with `schemaVersion: 3` is refused as
   `unsupportedSchema`. Each malformed `framings` case is refused as
   `malformedRemote`. In both cases the stores are unchanged afterwards.
3. **Firing:** a framing cue recalls exactly the picked framing's preset for
   the cue's camera. With nothing picked, it fails red and no camera receives
   a command.
4. **One pick, every cue:**
   - Changing a spot's pick changes what every framing cue for that spot fires,
     including cues that come from blocks.
   - Cues for another framed spot don't change.
5. **No preset:** a framing with no preset for the cue's camera fails the cue,
   shown red, with the copy above, and sends nothing to any camera.
6. **Lifetime of a pick:**
   - It survives switching to another service and back.
   - It survives the tab being rebuilt.
   - It lapses exactly when the cast does: the lease lapsing, or a new
     service day starting.
   - After a lapse the picker shows `— pick —` and the cue fails as in AC 3.
7. **Deletions:** deleting the picked framing, or the whole spot, never
   crashes the Service tab or the step editor and never fires a preset. The
   cue fails or shows `Framing (not set)`.
8. **Pull guard:** on a machine holding framings, a pull whose head is a v1
   revision descending from the local pointer does not auto-apply. It is
   reported as a conflict.
9. **Sweep:**
   - `flutter analyze` is clean.
   - The full `flutter test` and `integration_test/` pass.
   - The Edit Position dialog, step editor and Service tab are screenshotted
     against the mock rig and looked at.

## Tests (per `docs/learned/verification.md`)

Class 1 tests are for wrong camera or preset, or lost configuration.

- **`test/backup/config_bundle_schema_test.dart`**
  - **New tests:**
    - framings round trip at v2;
    - content without framings writes v1, identical to the pre-lane JSON;
    - v1 is accepted and v3 refused;
    - each malformed `framings` case is refused, with stores unchanged.
  - **Existing tests to update**, because v1 no longer parses as
    `currentSchemaVersion`:
    - `:118-121`, the round trip, keeps passing as long as the parsed version
      is kept;
    - `:147-153`, "a valid document parses", gets the expectation `1`.
- **`test/backup/` pull tests:** AC 8, a v1 head over local framings is a
  conflict and is not applied.
- **`test/service_tab_framing_test.dart`** (new), all through the widget, with
  a mock camera service recording `recallPreset` calls:
  - AC 3, picked and unpicked;
  - AC 4, including a cue from a block and a second spot;
  - AC 5;
  - AC 6: the pick persists across a switch to another service and back, and
    after a forced lease lapse the picker shows `— pick —` and firing fails;
  - AC 7, a deleted framing and a deleted spot.
- **`test/lineup_store_test.dart`**
  - picks save and load;
  - picks lapse with the lease and the day;
  - an unreadable `service_framing_` value is dropped, not thrown.
- **`test/stores_test.dart`:** a position with framings survives a store
  save and reload (AC 1).

The editors get screenshots, not unit tests, except the step editor
dropdown-value guard. A debug assert there is a crash, so it gets one widget
test: switch a ministry step at a non-framed spot to Framing, and nothing
throws.

## Evidence

The spike was a throwaway on this branch, run 2026-12-26 against the mock rig
on Windows. Its receipts are in `spike/`:
- `spike.diff` is the code.
- `seed.json` holds the positions and service it ran on:
  - "Full choir" is `127.0.0.4 → 6`, `127.0.0.2 → 0`;
  - "Choir + bells" is `127.0.0.4 → 7`, `127.0.0.2 → 4`.
- `04_service.png`: a service with two framing cues shows a `Choir` picker.
  The spike defaulted it to the first framing, which this revision drops.
- `rig_ptz_log.txt`, firing both cues:
  - on "Full choir": `Cam 3 Choir -> preset 6`, `Cam 1 House -> preset 0`;
  - after picking "Choir + bells" (`06_picker.png`): `Cam 3 -> preset 7`,
    `Cam 1 -> preset 4`;
  - these are exactly `seed.json`'s values.
- `07_bells_fired.png`: both cue subtitles followed the pick.

These come from code, not the spike:
- `config_bundle.dart:86-97`: a version greater than the current one is
  `unsupportedSchema`, and a different one is malformed.
- `config_bundle.dart:64`: `toJson` writes `currentSchemaVersion`.
- `ServiceStep.fromJson` maps an unknown type to `ministry`.
- The baseline before the lane: `flutter test` gave 968 passing.

## Reviews

John chose Claude reviewers for this lane, in place of the runbook's
cross-family rule, on 2026-12-26 (no Codex, Grok, Kimi or Gemini CLI on this
machine).

## Revision log

Plan review round 1 (2026-12-26) changed four things here:
- decision 5's accepted cost;
- the day-scope rejection's reasoning;
- the type-change rule;
- the null-camera copy and `framings: null`.

Those findings are logged in `plan.md` §Revision log.

Round 1, two cold Claude reviewers (A, B), 2026-12-26. Each line gives the
severity as filed, what was done, and a receipt.

- **A BLOCKER / B BLOCKER, a lapsed pick silently became the default.**
  - Done: decision 4 reversed to no pick, no shot (fails red), and AC 3 and
    AC 6 rewritten.
  - Considered and rejected: day scope, see §Rejected.
  - Receipts: `lineup_lease.dart:37-39` stops renewing when off screen;
    `lineup_store.dart:84-98` deletes on lapse.
- **B BLOCKER (same finding), cue fired before picks load.** Covered by the
  same change: no stored pick loaded means a red failure, never a default.
- **A MAJOR 1 / B MAJOR 1, the schema bump makes machines dirty and turns
  pulls into conflicts.**
  - Done: decision 5 now writes the lowest schema the content needs; AC 1
    asserts identical pre-lane bytes.
  - Receipts: `config_bundle.dart:64`, `backup_controller.dart:766`,
    `backup_service.dart:208,291`.
  - B's normalised-hash fix rejected as more surface for the same result.
- **B MAJOR 2, a v1 "keep mine" child over a v2 head is auto-applied.**
  - Done: pull guard in decision 5 and §Persisted shapes, AC 8, and a test.
  - Receipts: `backup_service.dart:508-511` appends the local body with
    `parentRevisionId: head.id`; rule 6 at `:205-215` applies a clean linear
    descendant.
- **A MAJOR 2, picking didn't renew first, so a save could revive stale
  roles.**
  - Done: picking renews first, and every clear site also clears the picks.
  - Receipts: `lineup_store.dart:151-160` (save extends), `service_tab.dart:
    172-183` (`_assign` renews first), `:131-135` (`_onLineupExpired` clears
    only assignments).
- **A MAJOR 3 / B MINOR, the step editor dropdown can hold a value with no
  item.**
  - Done: value guard, type change clears fields, save keeps fields by type,
    and a widget test.
  - Receipts: `service_manager_dialog.dart:182-184` (type change keeps every
    field), `:194-200` (save keeps `participantId` and `positionId` on every
    type), `:483-485` (the guard pattern).
- **A MINOR 1 / B MINOR, duplicate ids and out-of-range presets throw in
  dropdowns.**
  - Done: both added to `malformedRemote`; `presets` is now required.
  - Receipt: Flutter's `DropdownButton` asserts exactly one item per value.
    The step editor already defends ranges (`_inRange`,
    `service_manager_dialog.dart:142-155`).
- **B MINOR, Edit Position drops presets for cameras that aren't
  configured.** Done: unseen entries are kept on save. No receipt needed; it
  is the spec's own new behaviour.
- **B MINOR, the tab's copy of the picks isn't cleared on lapse.** Done:
  merged into A MAJOR 2's fix.
- **A MINOR 2 / B MINOR, existing tests break, and the test file was
  misnamed.** Done: the file is renamed in §Tests and the tests to update are
  listed. Receipt: `test/backup/config_bundle_schema_test.dart:118-121,
  147-153`.
- **A MINOR 3, a downgrade drops framings.** Done: decision 6. Receipt:
  `service.dart` `orElse: () => StepType.ministry`.
- **A MINOR 4, AC 6 couldn't be tested, and there was no test for bad lineup
  data.**
  - Done: AC 6 rewritten in terms of the cast's lifetime; a test for an
    unreadable value added.
  - Receipt: `lineup_store.dart:124-131`.
- **B MINOR, the tests didn't cover every acceptance criterion.** Done: §Tests
  now maps a test to each of AC 1–8.
- **A NIT 1 / B NIT, the seed wasn't in the receipts, and 0-based vs 1-based
  was unclear.** Done: `spike/seed.json` added; Purpose states the indexing.
- **A NIT 2, line numbers.** Done: `settings_dialog.dart:182`,
  `service_recorder.dart:136-142`.
- **B NIT, unknown step types read as ministry.** Declined; see §Rejected.
