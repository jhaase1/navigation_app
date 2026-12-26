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

A **framing** is a named set of presets for a spot, one per camera ("Full
choir": Camera 3 preset 7, Camera 1 preset 7). A **framing cue** names a spot
and a camera. On the Service tab the operator picks the spot's framing for the
day, once, and every framing cue in the service fires that framing's preset
for its camera.

## Decision

1. **Framings live on `Position`** as an optional list. A spot with framings
   is a framed spot; one without works exactly as today.
2. **New step type `framing`**, reusing `ServiceStep.positionId` and
   `ServiceStep.cameraIp`. It has no new fields.
3. **The pick is day-of state in `LineupStore`**, under its own key prefix.
   It has the same lease and service-day rules as the cast, and lapses with
   it.
4. **When nothing is picked, the spot's first framing is used.** The picker
   always shows the framing in force, so the operator sees what will fire
   before any cue goes out. The order in Settings sets the default.
5. **The backup schema goes from 1 to 2.** The app writes 2 and reads 1 or 2;
   a v1 document is a v2 document with no framings.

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
  (`service_tab.dart:363-376`, `service_recorder.dart:138`).
- **Fail until the operator picks.** Readers fail loudly when unassigned
  because no person is a safe guess. A framed spot has a usual framing, and
  failing every choir cue of a Mass because no one opened the picker is worse
  than firing the usual framing that is shown on screen.
- **Keeping schema 1.** A build without this lane pulling a revision with
  framings would drop them on re-save and push the downgraded snapshot back
  (`unsupportedSchema` exists for exactly this:
  `docs/superpowers/specs/2026-08-21-drive-backup-and-status-surface-design.md`,
  §No legacy compatibility).
- **Rejecting v1 on import** (the "one schema" rule). The Mac mini pushed a v1
  revision to Drive on 2026-11-12 (`LEARNED.md`, Drive section). An updated
  build would refuse its own backup as `malformedRemote` on first pull.
  Today's workflow reproduces this, so it passes the zero-user gate.

## Persisted shapes

`Position` (store key `positions`, bundle field `positions`):

```json
{"id": "p1", "name": "Choir",
 "framings": [
   {"id": "f1", "name": "Full choir",   "presets": {"10.0.1.12": 6, "10.0.1.10": 6}},
   {"id": "f2", "name": "Choir + bells", "presets": {"10.0.1.12": 9}}
 ]}
```

- `framings` is omitted when empty, so a position with none serialises byte
  for byte as today.
- An absent field means `[]`.
- `presets` maps a camera IP to a 0-based preset index, the same convention
  as `Person.positionPresets` and `HeightRange.positionPresets`.
- A camera missing from `presets` means "this framing has no shot on that
  camera".
- Framing ids come from `generatePositionId()`'s scheme (microsecond
  timestamp) and are unique within the position.
- **Validation** (`ConfigBundle.fromJsonValidated`) adds these
  `malformedRemote` cases:
  - `framings` present but not a list;
  - an entry that is not an object, or lacks a string `id` or `name`;
  - `presets` that is not an object of integers.

`ServiceStep` (store key `services`):

```json
{"id": "s7", "type": "framing", "positionId": "p1", "cameraIp": "10.0.1.12"}
```

Lineup (SharedPreferences, outside the bundle, as today):
`service_framing_<serviceId>` holds a JSON object `{positionId: framingId}`.
`LineupStore._expireIfDue` deletes keys with this prefix along with
`service_lineup_` keys.

Bundle envelope: `currentSchemaVersion = 2`. The accepted versions are
`{1, 2}`. Greater than 2 → `unsupportedSchema` (existing message). Less than 1
or non-integer → `malformedRemote`.

## Behaviour and copy

**Settings → Manage Positions → Edit Position** gains a **Framings** section
under the name field:
- Each framing row has a name field, one preset dropdown per configured camera
  (the existing camera preset dropdown, with a "—" entry for no shot), a
  move-up button and a delete button.
- An **Add framing** button sits under the rows.
- Hint text when the list is empty: `Add framings if this spot is shot
  differently week to week (e.g. choir size).`
- The first framing is labelled `(default)`.
- Save rejects a framing with an empty name: `Every framing needs a name`.
- `PositionManagerDialog` receives the camera list, as `HeightRangeManagerDialog`
  already does (`settings_dialog.dart:183`).

**Settings → Manage Services** step editor:
- The type menu gains **Framing**.
- Its fields are a spot dropdown (framed spots only; hint `Spot`) and a camera
  dropdown (hint `Camera`).
- If no spot has framings, the spot dropdown is empty, with hint
  `No spots have framings`.

**Service tab:**
- When the selected service references a framed spot (blocks flattened, as
  for the cast), a panel titled `Today's framing` appears under `Today's
  cast`.
- It has one row per referenced framed spot: the spot name, then a dropdown of
  its framings, showing the framing in force.
- Picking a framing saves to the lineup and updates every framing cue's
  subtitle.
- If the picked framing has since been deleted, the default is used and shown.
  The dropdown never holds a value with no item, because that throws.
- Framing cue tile:
  - title `N. <Spot>  ·  <Camera>`, subtitle `<Framing>`, icon `Icons.crop`;
  - when the spot or camera is missing, or the spot has no framings: title
    `N. Framing (not set)`, with the warning icon.
- Firing a framing cue:
  - It renews the lineup first, as the ministry path does.
  - It then recalls `framing.presets[cameraIp]` on that camera.
  - On success the response line is `<Spot> (<Framing>) → <Camera>: <response>`.
  - Failures go to `onFailure`, so the cue turns red:
    - spot or framings missing → `Missing framing spot`;
    - camera not configured → `Camera not found (<ip>)` (existing);
    - no preset for this camera → `<Spot> · <Framing> has no preset for <Camera>`;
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
- Reordering by drag, and per-framing colours or icons.

## Acceptance criteria

1. A framed spot's framings, with their names, order and presets, survive an
   app restart, a backup export and import, and a Drive round trip. A v1
   bundle imports, and its positions have no framings.
2. A bundle with `schemaVersion: 3` is refused as `unsupportedSchema`. A
   malformed `framings` value is refused as `malformedRemote`, and nothing is
   written.
3. Firing a framing cue recalls exactly the picked framing's preset for the
   cue's camera. With nothing picked, it recalls the first framing's preset.
4. Changing the pick changes what every framing cue for that spot fires,
   across blocks, without touching cues for other spots.
5. A framing with no preset for the cue's camera fails the cue, shown red,
   with the copy above, and sends nothing to any camera.
6. The pick survives leaving and reopening the service and an app restart,
   within the lease. It lapses with the cast, after which the default is shown.
7. Deleting the picked framing, or the whole spot, neither crashes the Service
   tab nor fires a stale preset.
8. `flutter analyze` is clean; the full `flutter test` and
   `integration_test/` pass. The Edit Position, step editor and Service tab
   are screenshotted against the mock rig and looked at.

## Tests (per `docs/learned/verification.md`)

Class 1 tests are for wrong camera or preset, or lost configuration:
- **`config_bundle_test.dart`**
  - round trip of framings;
  - a v1 document is accepted;
  - v3 is refused;
  - each malformed `framings` case is refused.
- **`service_tab_framing_test.dart`** (new), all through the widget:
  - the picked framing's preset reaches the camera;
  - the default is used when nothing is picked;
  - a missing preset fails and sends nothing;
  - a deleted pick falls back to the default;
  - one spot's pick doesn't move another spot's cues.
- **`lineup_store_test.dart`**
  - framing picks are saved;
  - they lapse with the lease and the day.

The editors get screenshots, not unit tests.

## Evidence

The spike was a throwaway on this branch, run 2026-12-26 against the mock rig
on Windows. Its receipts are in `spike/`:
- `spike.diff` is the code.
- `04_service.png`: a service with two framing cues (Choir on Camera 3 and on
  Camera 1) shows a `Choir` picker defaulting to "Full choir".
- `rig_ptz_log.txt`, firing both cues:
  - on "Full choir": `Cam 3 Choir -> preset 6`, `Cam 1 House -> preset 0`;
  - after picking "Choir + bells" (`06_picker.png`): `Cam 3 -> preset 7`,
    `Cam 1 -> preset 4`;
  - these match the seeded framings exactly.
- `07_bells_fired.png`: both cue subtitles followed the pick.

These come from code, not the spike:
- `ConfigBundle.fromJsonValidated` already refuses
  `version > currentSchemaVersion` as `unsupportedSchema` and refuses
  `version != current` as malformed (`config_bundle.dart:86-97`). The second
  check is what forces decision 5's `{1, 2}`.
- `ServiceStep.fromJson` maps an unknown type to `ministry`
  (`service.dart`, `orElse`). The schema bump is what keeps an old build from
  ever reading a framing step.
- The baseline before the lane: `flutter test` gave 968 passing.

## Reviews

John chose Claude reviewers for this lane, in place of the runbook's
cross-family rule, on 2026-12-26 (no Codex, Grok, Kimi or Gemini CLI on this
machine).

## Revision log

(one line per review finding: severity as filed, what was done, receipt)
