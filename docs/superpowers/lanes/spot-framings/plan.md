# Spot Framings Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A spot such as the choir can hold named framings, each a preset per
camera. A service's framing cues fire whichever framing the operator picked for
the service, and fail loudly when none is picked.

**Architecture:**
- Framings are an optional list on `Position`, and a new `StepType.framing`
  reuses `positionId` and `cameraIp`.
- The day's pick lives in `LineupStore` next to the cast, under its own key
  prefix, with the same lease.
- The backup writes `schemaVersion` 2 only when framing content exists. A pull
  refuses to auto-apply a head at a lower schema than the local content needs.

**Tech Stack:** Flutter 3.47 / Dart 3, `shared_preferences`, `flutter_test`.

**Spec:** `docs/superpowers/lanes/spot-framings/spec.md`. Read it first; this
plan argues from it.

## Global Constraints

- **Shapes:** the persisted shapes are exactly those in spec §Persisted
  shapes.
- **Indexing:** preset indices are 0-based in storage and 0–99. Dropdowns show
  them 1-based.
- **Copy:** every string comes verbatim from spec §Behaviour and copy:
  - `Today's framing`
  - `— pick —`
  - `No framing picked for "<Spot>" for this service`
  - `<Spot> · <Framing> has no preset for <Camera>`
  - `Missing framing spot`
  - `<Spot> framing not picked`
  - `Framing (not set)`
  - `<Spot> (<Framing>) → <Camera>: <response>`
  - `Spot`, `No spots have framings`
  - `Every framing needs a name`
  - `Add framings if this spot is shot differently week to week (e.g. choir
    size).`
  - `Add framing`
- **Staging:** always stage files by name. Never `git add -A` or `git add .`:
  the worktree has machine-generated changes to `pubspec.lock` and the plugin
  registrants that are not ours.
- **Flutter path** (Windows): `export
  PATH="/c/Users/haas1/programming/flutter-sdk/flutter/bin:$PATH"`.
- **Push and merge are John's.** Commit locally only.
- **Commit trailer:** `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`

---

### Task 1: Framings on Position, and the backup schema

**Test-policy class:** 1, trust contract. Lost configuration on save, import or
sync.

**Files:**
- Modify: `lib/models/position.dart` (whole file)
- Modify: `lib/services/config_bundle.dart:28` (`currentSchemaVersion`),
  `:95-97` (version check), `:63-64` (`toJson`)
- Test: `test/backup/config_bundle_schema_test.dart`, `test/stores_test.dart`

**Interfaces:**
- **Produces:**
  - `class Framing {String id; String name; Map<String,int> presets; toJson(); Framing.fromJson()}`
  - `Position.framings` (`List<Framing>`)
  - `Position.framingById(String? id) → Framing?`
  - `generateFramingId() → String`
  - `ConfigBundle.writtenSchemaVersion → int` (Task 4 extends it)
  - `ConfigBundle.currentSchemaVersion == 2`

- [ ] **Step 1: Replace `lib/models/position.dart`**

```dart
/// One way of shooting a spot: a preset per camera. The operator picks one
/// per service on the Service tab, and every framing cue for the spot fires
/// it. A camera missing from [presets] has no shot in this framing.
class Framing {
  final String id;
  final String name;
  // cameraIp → preset index (0-based, 0–99)
  final Map<String, int> presets;

  Framing({required this.id, required this.name, Map<String, int>? presets})
      : presets = presets ?? {};

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'presets': Map<String, dynamic>.from(presets),
      };

  /// Strict: a framing that cannot be fired as written is refused here, so a
  /// bad backup is malformed rather than a dropdown that throws on Sunday.
  factory Framing.fromJson(Map<String, dynamic> json) {
    final raw = json['presets'];
    if (raw is! Map<String, dynamic>) {
      throw const FormatException('framing "presets" must be an object');
    }
    return Framing(
      id: json['id'] as String,
      name: json['name'] as String,
      presets: raw.map((ip, preset) {
        if (preset is! int || preset < 0 || preset > 99) {
          throw FormatException('framing preset for $ip must be 0-99');
        }
        return MapEntry(ip, preset);
      }),
    );
  }
}

String generateFramingId() => DateTime.now().microsecondsSinceEpoch.toString();

class Position {
  final String id;
  final String name;
  // Empty for an ordinary spot. Order is display order and nothing else.
  final List<Framing> framings;

  Position({required this.id, required this.name, List<Framing>? framings})
      : framings = framings ?? [];

  Framing? framingById(String? framingId) =>
      framings.where((f) => f.id == framingId).firstOrNull;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        // Omitted when empty, so a spot without framings is stored byte for
        // byte as before framings existed.
        if (framings.isNotEmpty)
          'framings': framings.map((f) => f.toJson()).toList(),
      };

  factory Position.fromJson(Map<String, dynamic> json) {
    final framings = (json['framings'] as List<dynamic>? ?? const [])
        .map((f) => Framing.fromJson(f as Map<String, dynamic>))
        .toList();
    final ids = <String>{};
    for (final f in framings) {
      if (!ids.add(f.id)) {
        throw FormatException('duplicate framing id "${f.id}"');
      }
    }
    return Position(
      id: json['id'] as String,
      name: json['name'] as String,
      framings: framings,
    );
  }
}

String generatePositionId() => DateTime.now().microsecondsSinceEpoch.toString();
```

- [ ] **Step 2: The bundle writes the lowest schema its content needs and
  reads 1 or 2**

In `lib/services/config_bundle.dart`:

```dart
  static const int currentSchemaVersion = 2;

  /// The schema this content is written at: 2 only when it holds something
  /// schema 1 cannot carry. Content from before framings is written exactly
  /// as it always was, so its hash (and every machine's clean/dirty state)
  /// is unchanged until a framing exists.
  int get writtenSchemaVersion =>
      positions.any((p) => p.framings.isNotEmpty) ? 2 : 1;
```

In `toJson`, replace `'schemaVersion': currentSchemaVersion,` with
`'schemaVersion': writtenSchemaVersion,`.

In `fromJsonValidated`, replace

```dart
    if (version != currentSchemaVersion) {
      bad('schemaVersion $version is not a schema this app has ever written');
    }
```

with

```dart
    if (version < 1) {
      bad('schemaVersion $version is not a schema this app has ever written');
    }
```

In `fromStores` (`config_bundle.dart:230`), add a comment above
`schemaVersion: currentSchemaVersion,`:
`// The source of a live bundle is this build; what it is WRITTEN at is
writtenSchemaVersion.`

Bad `framings` content needs no new code in the bundle:
- `Position.fromJson` throws `TypeError` or `FormatException`.
- The existing `guard('positions', ...)` turns that into `malformedRemote`
  (`config_bundle.dart:122-132`).

- [ ] **Step 3: Update the two existing tests that assumed one schema**

In `test/backup/config_bundle_schema_test.dart`:
- Replace the test at `:111-116` with:

```dart
  test('toJson stamps the lowest version its content needs and always emits '
      'both maps', () {
    final json = ConfigBundle.fromJsonValidated(valid()).toJson();
    expect(json['schemaVersion'], 1);
    expect(json.containsKey('presetNames'), isTrue);
    expect(json.containsKey('visibilities'), isTrue);
  });
```

- At `:153`, change the expectation to `expect(bundle.schemaVersion, 1);`.

- [ ] **Step 4: Add the framing tests**

Add `import 'dart:convert';` and
`import 'package:navigation_app/models/position.dart';` at the top of
`test/backup/config_bundle_schema_test.dart`.

Then add, inside `main()`:

```dart
  group('framings', () {
    Map<String, dynamic> choir([Object? framings]) => {
          'id': 'p1',
          'name': 'Choir',
          if (framings != null) 'framings': framings,
        };
    const full = {
      'id': 'f1',
      'name': 'Full choir',
      'presets': {'10.0.1.12': 6, '10.0.1.10': 6},
    };

    test('framings round-trip, written at schema 2', () {
      final json = ConfigBundle.fromJsonValidated(valid({
        'positions': [choir([full])]
      })).toJson();
      expect(json['schemaVersion'], 2);

      final again = ConfigBundle.fromJsonValidated(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
      final f = again.positions.single.framings.single;
      expect(f.id, 'f1');
      expect(f.name, 'Full choir');
      expect(f.presets, {'10.0.1.12': 6, '10.0.1.10': 6});
    });

    test('a spot without framings is written exactly as before, at schema 1',
        () {
      final json = ConfigBundle.fromJsonValidated(valid({
        'positions': [choir()]
      })).toJson();
      expect(json['schemaVersion'], 1);
      expect(jsonEncode(json['positions']), '[{"id":"p1","name":"Choir"}]');
    });

    test('schema 2 is accepted', () {
      expect(
          ConfigBundle.fromJsonValidated(valid({'schemaVersion': 2}))
              .schemaVersion,
          2);
    });

    test('schema 3 is refused as newer, not read as 2', () {
      expect(() => ConfigBundle.fromJsonValidated(valid({'schemaVersion': 3})),
          throwsKind(BackupFailureKind.unsupportedSchema));
    });

    for (final (label, framings) in <(String, Object)>[
      ('framings that are not a list', 'nope'),
      ('a framing that is not an object', ['nope']),
      ('a framing with no id', [
        {'name': 'x', 'presets': <String, dynamic>{}}
      ]),
      ('a framing with no name', [
        {'id': 'f', 'presets': <String, dynamic>{}}
      ]),
      ('a framing with no presets', [
        {'id': 'f', 'name': 'x'}
      ]),
      ('presets that are not an object', [
        {'id': 'f', 'name': 'x', 'presets': 'nope'}
      ]),
      ('a preset that is not an integer', [
        {'id': 'f', 'name': 'x', 'presets': {'10.0.1.12': '6'}}
      ]),
      ('a preset above 99', [
        {'id': 'f', 'name': 'x', 'presets': {'10.0.1.12': 100}}
      ]),
      ('a negative preset', [
        {'id': 'f', 'name': 'x', 'presets': {'10.0.1.12': -1}}
      ]),
      ('two framings with the same id', [full, full]),
    ]) {
      test('$label is malformed', () {
        expect(
            () => ConfigBundle.fromJsonValidated(valid({
                  'positions': [choir(framings)]
                })),
            throwsKind(BackupFailureKind.malformedRemote));
      });
    }

    test('a framed spot serialises to exactly these bytes', () {
      final p = Position(id: 'p1', name: 'Choir', framings: [
        Framing(id: 'f1', name: 'Full choir', presets: {'10.0.1.12': 6}),
      ]);
      expect(
          jsonEncode(p.toJson()),
          '{"id":"p1","name":"Choir","framings":[{"id":"f1",'
          '"name":"Full choir","presets":{"10.0.1.12":6}}]}');
    });

    test('a document without framings is written byte for byte as before', () {
      // What main wrote before this lane, for a spot, a person and a step.
      const before = '{"schemaVersion":1,'
          '"positions":[{"id":"p1","name":"Ambo"}],'
          '"people":[{"id":"a","name":"Alice","positionPresets":{}}],'
          '"services":[{"id":"s1","name":"Mass","participants":[],'
          '"steps":[{"id":"st1","type":"ministry","positionId":"p1",'
          '"cameraIp":"10.0.1.10"}]}],'
          '"heightRanges":[],"presetNames":{},"visibilities":{}}';
      final json = ConfigBundle.fromJsonValidated(
              jsonDecode(before) as Map<String, dynamic>)
          .toJson();
      expect(jsonEncode(json), before);
    });
  });
```

- [ ] **Step 5: A framed spot survives a store save and reload**

In `test/stores_test.dart`, inside `group('PositionStore', ...)`:

```dart
    test('framings survive saveAll then loadAll', () async {
      await PositionStore.saveAll([
        Position(id: 'choir', name: 'Choir', framings: [
          Framing(id: 'f1', name: 'Full choir',
              presets: {'10.0.1.12': 6, '10.0.1.10': 6}),
          Framing(id: 'f2', name: 'Choir + bells',
              presets: {'10.0.1.12': 9}),
        ]),
      ]);

      final choir = (await PositionStore.loadAll()).single;
      expect(choir.framings.map((f) => f.name), ['Full choir', 'Choir + bells']);
      expect(choir.framings.first.presets, {'10.0.1.12': 6, '10.0.1.10': 6});
      expect(choir.framings.last.presets, {'10.0.1.12': 9});
    });
```

- [ ] **Step 6: Run**

Run: `flutter test test/backup/config_bundle_schema_test.dart test/stores_test.dart test/config_bundle_test.dart`
Expected: all PASS.

- [ ] **Step 7: Commit**

```bash
git add lib/models/position.dart lib/services/config_bundle.dart \
  test/backup/config_bundle_schema_test.dart test/stores_test.dart
git commit -m "feat(framings): framings on a spot; backup writes schema 2 only when needed"
```

---

### Task 2: A pull never auto-applies an older schema over newer content

**Test-policy class:** 1, trust contract. Lost configuration through sync.

**Files:**
- Modify: `lib/services/backup/backup_service.dart`:
  - `_pull` rule 6, `:205-215`;
  - `_applyRevision`, `:265-297`.
- Test: `test/backup/backup_service_pull_test.dart`

**Interfaces:**
- **Consumes:** `ConfigBundle.schemaVersion` (the parsed source version), and
  the local bundle map's `'schemaVersion'` (written by
  `ConfigBundle.writtenSchemaVersion` from Task 1).
- **Produces:** `_applyRevision(..., {int? minSchemaVersion})` (private).

- [ ] **Step 1: Implement**

Give `_applyRevision` an optional parameter, and refuse before touching any
store:

```dart
  Future<bool> _applyRevision(
    BackupRevision revision, {
    required String expectedLocalHash,
    required int expectedGeneration,
    required String operation,
    int? minSchemaVersion,
  }) async {
    final raw = await target.fetch(revision);
    final decoded = _decodeRevision(revision, raw, operation: operation);

    // Throws AppFault on anything malformed, before a single store is touched.
    final bundle = ConfigBundle.fromJsonValidated(decoded);
    // A head written at a lower schema than local content needs came from a
    // build that cannot carry that content (an old machine's "keep mine").
    // Applying it would silently drop what it cannot express. Not applied:
    // the caller reports a conflict, where the operator chooses.
    if (minSchemaVersion != null && bundle.schemaVersion < minSchemaVersion) {
      return false;
    }
    return ConfigMutationNotifier.instance.runExclusive(() async {
```

The rest of the method is unchanged. In `_pull` rule 6, pass the local
content's schema:

```dart
    if (head.parentRevisionId == pointer.revisionId &&
        pointer.isCleanAgainst(localHash)) {
      final applied = await _applyRevision(
        head,
        expectedLocalHash: localHash,
        expectedGeneration: localGeneration,
        operation: 'pull',
        minSchemaVersion: (localBundle['schemaVersion'] as num?)?.toInt(),
      );
```

- [ ] **Step 2: Write the test**

Add to `test/backup/backup_service_pull_test.dart`:

```dart
  test('an older-schema descendant is not auto-applied over local framings',
      () async {
    // The upgraded Mac pushed framings (v2). The un-upgraded iPad resolved a
    // conflict with "keep mine", appending its v1 body as a child of that
    // revision. Applying it here would silently delete the framings.
    final framed = {
      ...doc('base'),
      'schemaVersion': 2,
      'positions': [
        {
          'id': 'base',
          'name': 'base',
          'framings': [
            {'id': 'f1', 'name': 'Full choir', 'presets': {'10.0.1.12': 6}}
          ],
        }
      ],
    };
    final base = await remotePut(framed);
    await BackupPointer.save(
        revisionId: base.id,
        recordedHash: canonicalHash(framed),
        targetIdentity: identity);
    await remotePut(doc('next'), parent: base.id);

    final r = await service(framed).pull();

    expect(r.outcome, PullOutcome.conflict);
    expect(await PositionStore.loadAll(), isEmpty,
        reason: 'the v1 body must not reach the stores');
    expect((await BackupPointer.load()).revisionId, base.id);
  });
```

Also add, proving AC 2 ("stores unchanged") through the real apply path
rather than the parser alone:

```dart
  for (final (label, body) in <(String, Map<String, dynamic>)>[
    (
      'malformed framings',
      {
        ...doc('next'),
        'positions': [
          {'id': 'next', 'name': 'next', 'framings': 'nope'}
        ],
      }
    ),
    ('a newer schema', {...doc('next'), 'schemaVersion': 3}),
  ]) {
    test('a head with $label is refused and applies nothing', () async {
      await PositionStore.saveAll([Position(id: 'keep', name: 'Ambo')]);
      final base = await remotePut(doc('base'));
      await BackupPointer.save(
          revisionId: base.id,
          recordedHash: canonicalHash(doc('base')),
          targetIdentity: identity);
      await remotePut(body, parent: base.id);

      await expectLater(
          service(doc('base')).pull(), throwsA(isA<AppFault>()));
      expect((await PositionStore.loadAll()).single.id, 'keep');
    });
  }
```

The existing test `a linear descendant with clean local is APPLIED to the
stores` (`:150`) stays as the proof that v1 over v1 still applies.

**Accepted cost:**
- An upgraded machine that deletes its last framing writes v1 again.
- Every other upgraded machine then reports that revision as a conflict
  instead of auto-applying it.
- Nothing is lost, because "take theirs" applies it.
- This is recorded in spec decision 5 and goes in the sweep's Limitations.

- [ ] **Step 3: Run**

Run: `flutter test test/backup/backup_service_pull_test.dart test/backup/conflict_resolution_test.dart test/backup/backup_resolution_test.dart`
Expected: all PASS.

- [ ] **Step 4: Commit**

```bash
git add lib/services/backup/backup_service.dart test/backup/backup_service_pull_test.dart
git commit -m "feat(framings): a pull never auto-applies an older schema over newer content"
```

---

### Task 3: The day's framing picks in LineupStore

**Test-policy class:** 1, trust contract. A pick that outlives its service
fires the wrong framing.

**Files:**
- Modify: `lib/services/lineup_store.dart`:
  - key constants near `:25`;
  - `_expireIfDue`, `:79-94`;
  - `load`, `:113-130`;
  - `save`, `:149-164`.
- Test: `test/lineup_store_test.dart`

**Interfaces:**
- **Produces:**
  - `LineupStore.framingKeyPrefix` (`'service_framing_'`)
  - `LineupStore.loadFramings(String serviceId) → Future<Map<String,String>>`
    (positionId → framingId)
  - `LineupStore.saveFramings(String serviceId, Map<String,String?> picks) → Future<void>`

- [ ] **Step 1: Implement**

Add next to `keyPrefix`:

```dart
  /// Prefix for per-service framing picks: `service_framing_<serviceId>`
  /// holds a JSON object of positionId → framingId. Same lease and service
  /// day as the cast: a pick is day-of state, and lapses with the readers.
  static const framingKeyPrefix = 'service_framing_';

  static String _framingKey(String serviceId) => '$framingKeyPrefix$serviceId';
```

In `_expireIfDue`, change the filter to:

```dart
        .where((k) =>
            k.startsWith(keyPrefix) ||
            k.startsWith(framingKeyPrefix) ||
            k == selectedServiceKey)
```

Turn the bodies of `load` and `save` into key-taking helpers, and make the
public methods use them:

```dart
  /// Returns participantId → personId for [serviceId]; empty if none saved.
  static Future<Map<String, String>> load(String serviceId) =>
      _loadMap(_key(serviceId));

  /// Returns positionId → framingId for [serviceId]; empty if none saved.
  static Future<Map<String, String>> loadFramings(String serviceId) =>
      _loadMap(_framingKey(serviceId));

  static Future<Map<String, String>> _loadMap(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final expired = _expireIfDue(prefs);
    if (expired != null) {
      await Future.wait(expired);
      return {};
    }
    final raw = prefs.get(key);
    if (raw == null) return {};
    final map = _decode(raw);
    if (map == null) {
      // Unreadable: open the service with nothing picked rather than
      // throwing on every pick of it, and drop the bad copy.
      await prefs.remove(key);
      return {};
    }
    return map;
  }

  /// Replaces the lineup for [serviceId]. Unassigned (null) roles are
  /// dropped, and an empty lineup removes the key entirely.
  static Future<void> save(
          String serviceId, Map<String, String?> assignments) =>
      _saveMap(_key(serviceId), assignments);

  /// Replaces the framing picks for [serviceId], as [save] does the cast.
  static Future<void> saveFramings(
          String serviceId, Map<String, String?> picks) =>
      _saveMap(_framingKey(serviceId), picks);

  static Future<void> _saveMap(String key, Map<String, String?> values) async {
    final prefs = await SharedPreferences.getInstance();
    final kept = {
      for (final e in values.entries)
        if (e.value != null) e.key: e.value!,
    };
    await Future.wait([
      ...?_expireIfDue(prefs),
      if (kept.isEmpty)
        prefs.remove(key)
      else
        prefs.setString(key, jsonEncode(kept)),
      _extend(prefs),
    ]);
  }
```

- [ ] **Step 2: Write the tests**

Add to `test/lineup_store_test.dart`, inside `main()` (it already sets
`clock` to 2026-10-04 09:00 and resets `LineupStore.now`):

```dart
  group('framing picks', () {
    test('save and load per service, apart from the cast', () async {
      await LineupStore.save('mass', {'reader1': 'alice'});
      await LineupStore.saveFramings('mass', {'choir': 'bells', 'band': null});

      expect(await LineupStore.loadFramings('mass'), {'choir': 'bells'});
      expect(await LineupStore.loadFramings('vespers'), isEmpty);
      expect(await LineupStore.load('mass'), {'reader1': 'alice'});
    });

    test('they lapse with the 20-minute lease, cast and all', () async {
      await LineupStore.save('mass', {'reader1': 'alice'});
      await LineupStore.saveFramings('mass', {'choir': 'bells'});

      clock = clock.add(const Duration(minutes: 21));

      expect(await LineupStore.loadFramings('mass'), isEmpty);
      expect(await LineupStore.load('mass'), isEmpty);
    });

    test('they lapse at 4 AM even inside the lease', () async {
      clock = DateTime(2026, 10, 4, 3, 55);
      await LineupStore.saveFramings('mass', {'choir': 'bells'});

      clock = DateTime(2026, 10, 4, 4, 1);

      expect(await LineupStore.loadFramings('mass'), isEmpty);
    });

    test('an unreadable value loads as nothing and is cleared', () async {
      SharedPreferences.setMockInitialValues({
        LineupStore.leaseKey:
            clock.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
        '${LineupStore.framingKeyPrefix}mass': 'not json',
      });

      expect(await LineupStore.loadFramings('mass'), isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('${LineupStore.framingKeyPrefix}mass'), isFalse);
    });
  });
```

- [ ] **Step 3: Run**

Run: `flutter test test/lineup_store_test.dart test/lineup_lease_test.dart test/service_tab_lineup_test.dart`
Expected: all PASS. The pinned-bytes test at `:198` is unchanged: the keys and
JSON of the cast are untouched.

- [ ] **Step 4: Commit**

```bash
git add lib/services/lineup_store.dart test/lineup_store_test.dart
git commit -m "feat(framings): the day's framing picks live and lapse with the cast"
```

---

### Task 4: The framing cue: edit it, pick it, fire it

**Test-policy class:** 1, trust contract (Service tab firing: wrong camera or
preset), plus one Class 2 guard test for the step editor, because a dropdown
assert there is a crash.

The enum value forces all three exhaustive switches (`service_tab.dart:335`,
`:687`, `service_manager_dialog.dart:477`) to change in the same commit. That
is why the tab and the editor are one task.

**Files:**
- Modify: `lib/models/service.dart:1` (enum)
- Modify: `lib/services/config_bundle.dart` (`writtenSchemaVersion`)
- Modify: `lib/widgets/service_tab.dart`:
  - state fields, `:96-101`;
  - clear sites, `:131-135`, `:147-160`, `:186-191`, `:283-293`;
  - `_loadLineup`, `:162-171`;
  - the fire switch, `:335-339`;
  - `build`, `:514-515`;
  - the tile switch, `:687-751`.
- Modify: `lib/widgets/service_manager_dialog.dart`:
  - `_changeStepType`, `:182-184`;
  - `_saveService`, `:194-206`;
  - segments, `:441-454`;
  - `_buildStepFields`, `:476-581`.
- Create: `test/service_tab_framing_test.dart`
- Test: `test/backup/config_bundle_schema_test.dart`,
  `test/config_bundle_test.dart`, `test/manager_dialogs_test.dart`,
  `test/models_test.dart` (rename only)

**Interfaces:**
- **Consumes:**
  - `Position.framings` and `Position.framingById` (Task 1)
  - `LineupStore.loadFramings` and `LineupStore.saveFramings` (Task 3)
- **Produces:**
  - `StepType.framing`
  - the Service tab picker `DropdownButton<String?>` keyed
    `ValueKey('framing-<positionId>')`

- [ ] **Step 1: The enum and the schema clause**

`lib/models/service.dart:1`:

```dart
enum StepType { ministry, macro, shot, block, framing }
```

`ConfigBundle.writtenSchemaVersion` becomes:

```dart
  int get writtenSchemaVersion =>
      positions.any((p) => p.framings.isNotEmpty) ||
              services.any((s) => s.steps.any((st) => st.type == StepType.framing))
          ? 2
          : 1;
```

Add this test to `group('framings', ...)` in
`test/backup/config_bundle_schema_test.dart`:

```dart
    test('a framing step alone is written at schema 2', () {
      final json = ConfigBundle.fromJsonValidated(valid({
        'services': [
          {
            'id': 's1',
            'name': 'Mass',
            'steps': [
              {'id': 'st1', 'type': 'framing', 'positionId': 'p1',
                  'cameraIp': '10.0.1.12'}
            ],
          }
        ]
      })).toJson();
      expect(json['schemaVersion'], 2);
    });
```

- [ ] **Step 2: Service tab state, clearing and loading**

In `lib/widgets/service_tab.dart`, after the `_participantAssignments` field
(`:100`):

```dart
  // positionId → framingId picked for this service; kept in LineupStore with
  // the cast, under the same lease. No entry means no pick: framing cues for
  // that spot fail rather than guess.
  final Map<String, String?> _framingPicks = {};

  /// Clears everything that is day-of state for the selected service.
  void _clearDayOf() {
    _participantAssignments.clear();
    _framingPicks.clear();
  }
```

Replace each of the four clear sites:
- `_onLineupExpired`: `setState(_participantAssignments.clear);` →
  `setState(_clearDayOf);`
- `_selectService`: inside its `setState`, `_participantAssignments.clear();`
  → `_clearDayOf();`
- `_renewLineup`: `if (mounted) setState(_participantAssignments.clear);` →
  `if (mounted) setState(_clearDayOf);`
- `didUpdateWidget`, the service-gone branch: `_participantAssignments.clear();`
  → `_clearDayOf();`

Replace `_loadLineup`:

```dart
  Future<void> _loadLineup(String serviceId) async {
    final saved = await LineupStore.load(serviceId);
    final picks = await LineupStore.loadFramings(serviceId);
    if (!mounted || _selectedServiceId != serviceId) return;
    // Anything the operator picked while this was loading wins.
    setState(() {
      for (final e in saved.entries) {
        _participantAssignments.putIfAbsent(e.key, () => e.value);
      }
      for (final e in picks.entries) {
        _framingPicks.putIfAbsent(e.key, () => e.value);
      }
    });
  }
```

Add after `_assign`:

```dart
  Future<void> _pickFraming(String positionId, String? framingId) async {
    final serviceId = _selectedServiceId;
    if (serviceId == null) return;
    // Renew first, as [_assign] does, so a save on a lapsed lineup cannot
    // give yesterday's cast and picks a fresh lease.
    await _renewLineup();
    if (!mounted || _selectedServiceId != serviceId) return;
    setState(() => _framingPicks[positionId] = framingId);
    await LineupStore.saveFramings(serviceId, Map.of(_framingPicks));
  }

  /// Framed spots (spots with framings) the selected service's cues use, in
  /// the order of [ServiceTab.positions].
  List<Position> get _referencedFramedPositions {
    final ids = _flatSteps
        .where((s) => s.type == StepType.framing && s.positionId != null)
        .map((s) => s.positionId!)
        .toSet();
    return widget.positions
        .where((p) => ids.contains(p.id) && p.framings.isNotEmpty)
        .toList();
  }

  /// The framing picked for [position], or null if none is picked or the
  /// pick names a framing that has since been deleted.
  Framing? _pickedFraming(Position position) =>
      position.framingById(_framingPicks[position.id]);
```

- [ ] **Step 3: Firing**

In `_fireStep`'s switch (`:335-339`), add
`StepType.framing => await _fireFramingStep(s),`. Then add after
`_fireShotStep`:

```dart
  Future<bool> _fireFramingStep(_FlatStep s) async {
    // Renew first, as the ministry path does: a lapsed lineup still on
    // screen must not fire yesterday's pick.
    final serviceId = _selectedServiceId;
    await _renewLineup();
    if (!mounted || _selectedServiceId != serviceId) return false;
    final position = s.positionId == null
        ? null
        : widget.positions.where((p) => p.id == s.positionId).firstOrNull;
    if (position == null || position.framings.isEmpty) {
      _fail('Missing framing spot');
      return false;
    }
    final framing = _pickedFraming(position);
    if (framing == null) {
      _fail('No framing picked for "${position.name}" for this service');
      return false;
    }
    if (s.cameraIp == null) {
      _fail('${position.name} framing cue has no camera set');
      return false;
    }
    final camera = widget.cameras
        .where((c) => c.ipController.text == s.cameraIp)
        .firstOrNull;
    if (camera == null) {
      _fail('Camera not found (${s.cameraIp})');
      return false;
    }
    final preset = framing.presets[camera.ipController.text];
    if (preset == null) {
      _fail('${position.name} · ${framing.name} has no preset for ${camera.name}');
      return false;
    }
    if (!camera.isConnected.value || camera.service == null) {
      _fail('${camera.name} not connected');
      return false;
    }
    try {
      final response = await camera.service!.recallPreset(preset);
      widget.onResponse(
          '${position.name} (${framing.name}) → ${camera.name}: $response');
      return true;
    } catch (e) {
      _fail('Error: $e');
      return false;
    }
  }
```

- [ ] **Step 4: The `Today's framing` panel and the cue tile**

In `build`, directly after the cast panel line (`:514-515`):

```dart
        if (service != null && _referencedFramedPositions.isNotEmpty)
          _buildFramingPanel(),
```

Add after `_buildParticipantAssignmentPanel`:

```dart
  Widget _buildFramingPanel() {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Today's framing",
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 8),
          for (final p in _referencedFramedPositions)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 90,
                    child: Text(p.name, style: const TextStyle(fontSize: 13)),
                  ),
                  Expanded(
                    child: InputDecorator(
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String?>(
                          key: ValueKey('framing-${p.id}'),
                          // A pick naming a deleted framing shows as no
                          // pick; a value with no matching item would throw.
                          value: _pickedFraming(p)?.id,
                          isDense: true,
                          isExpanded: true,
                          hint: const Text('— pick —',
                              style:
                                  TextStyle(color: Colors.grey, fontSize: 13)),
                          items: [
                            const DropdownMenuItem<String?>(
                              value: null,
                              child: Text('— pick —',
                                  style: TextStyle(color: Colors.grey)),
                            ),
                            for (final f in p.framings)
                              DropdownMenuItem<String?>(
                                value: f.id,
                                child: Text(f.name),
                              ),
                          ],
                          onChanged: (id) => _pickFraming(p.id, id),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
```

In `_buildStepTile`'s switch, after `case StepType.block:`:

```dart
      case StepType.framing:
        typeIcon = Icons.crop;
        final position = s.positionId == null
            ? null
            : widget.positions
                .where((p) => p.id == s.positionId)
                .firstOrNull;
        final camera = s.cameraIp == null
            ? null
            : widget.cameras
                .where((c) => c.ipController.text == s.cameraIp)
                .firstOrNull;
        if (position == null || camera == null || position.framings.isEmpty) {
          title += 'Framing (not set)';
          hasWarning = true;
        } else {
          title += '${position.name}  ·  ${camera.name}';
          final framing = _pickedFraming(position);
          if (framing == null) {
            subtitle = '${position.name} framing not picked';
            hasWarning = true;
          } else {
            subtitle = framing.name;
          }
        }
```

- [ ] **Step 5: The step editor**

In `lib/widgets/service_manager_dialog.dart`:

Replace `_changeStepType`:

```dart
  void _changeStepType(int index, StepType newType) {
    setState(() {
      final s = _editingSteps[index];
      if (s.type == newType) return;
      // A framing cue names a framed spot and no role. Carrying a Person
      // step's spot or role across that boundary leaves a dropdown holding a
      // value it does not list. Other switches keep their fields, as before.
      if (s.type == StepType.framing || newType == StepType.framing) {
        s.positionId = null;
        s.participantId = null;
      }
      s.type = newType;
    });
  }
```

In `_saveService`, replace the `participantId:` and `positionId:` lines:

```dart
              participantId:
                  s.type == StepType.ministry ? s.participantId : null,
              positionId: s.type == StepType.ministry ||
                      s.type == StepType.framing
                  ? s.positionId
                  : null,
```

Add a segment after `Block`:

```dart
                      ButtonSegment(
                          value: StepType.framing,
                          label: Text('Framing')),
```

In `_buildStepFields`, add a case before `case StepType.block:`:

```dart
      case StepType.framing:
        final framed =
            widget.positions.where((p) => p.framings.isNotEmpty).toList();
        return Row(
          children: [
            Expanded(
              child: _dropdown<String?>(
                hint: framed.isEmpty ? 'No spots have framings' : 'Spot',
                value: framed.any((p) => p.id == s.positionId)
                    ? s.positionId
                    : null,
                items: framed
                    .map((p) => DropdownMenuItem<String?>(
                          value: p.id,
                          child: Text(p.name),
                        ))
                    .toList(),
                onChanged: (v) => setState(() => s.positionId = v),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _dropdown<String?>(
                hint: 'Camera',
                value: widget.cameras
                        .any((c) => c.ipController.text == s.cameraIp)
                    ? s.cameraIp
                    : null,
                items: widget.cameras
                    .map((c) => DropdownMenuItem<String?>(
                          value: c.ipController.text,
                          child: Text(c.name),
                        ))
                    .toList(),
                onChanged: (v) => setState(() => s.cameraIp = v),
              ),
            ),
          ],
        );
```

- [ ] **Step 6: The Service tab tests**

Create `test/service_tab_framing_test.dart`:

```dart
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navigation_app/models/panasonic_camera_config.dart';
import 'package:navigation_app/models/position.dart';
import 'package:navigation_app/models/service.dart';
import 'package:navigation_app/services/lineup_store.dart';
import 'package:navigation_app/services/mock/mock_panasonic_service.dart';
import 'package:navigation_app/widgets/service_tab.dart';

class _RecordingCamera extends MockPanasonicService {
  final recalls = <int>[];

  @override
  Future<String> recallPreset(int preset) async {
    recalls.add(preset);
    return 'ok';
  }
}

const _cam3Ip = '10.0.1.12';
const _cam1Ip = '10.0.1.10';

Position _choir({bool withBells = true}) => Position(
      id: 'choir',
      name: 'Choir',
      framings: [
        Framing(id: 'full', name: 'Full choir',
            presets: {_cam3Ip: 6, _cam1Ip: 0}),
        if (withBells)
          Framing(id: 'bells', name: 'Choir + bells', presets: {_cam3Ip: 7}),
      ],
    );

final _band = Position(id: 'band', name: 'Band', framings: [
  Framing(id: 'trio', name: 'Trio', presets: {_cam3Ip: 2}),
]);

ServiceStep _cue(String id, String spot, String ip) => ServiceStep(
    id: id, type: StepType.framing, positionId: spot, cameraIp: ip);

final _gloria =
    Service(id: 'gloria', name: 'Gloria', steps: [_cue('g1', 'choir', _cam3Ip)]);

/// Cues 1-3 are direct; cue 4 comes from the Gloria block.
final _mass = Service(id: 'mass', name: 'Mass', steps: [
  _cue('m1', 'choir', _cam3Ip),
  _cue('m2', 'choir', _cam1Ip),
  _cue('m3', 'band', _cam3Ip),
  const ServiceStep(id: 'm4', type: StepType.block, subServiceId: 'gloria'),
]);

void main() {
  late _RecordingCamera cam3;
  late _RecordingCamera cam1;
  late List<PanasonicCameraConfig> cameras;
  late List<String> failed;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    cam3 = _RecordingCamera();
    cam1 = _RecordingCamera();
    cameras = [
      PanasonicCameraConfig(name: 'Cam 3', ipAddress: _cam3Ip, service: cam3)
        ..isConnected.value = true,
      PanasonicCameraConfig(name: 'Cam 1', ipAddress: _cam1Ip, service: cam1)
        ..isConnected.value = true,
    ];
    failed = [];
  });
  tearDown(() {
    for (final c in cameras) {
      c.dispose();
    }
    LineupStore.now = DateTime.now;
  });

  Widget tab({List<Position>? positions, Key? key}) => MaterialApp(
        home: Scaffold(
          body: ServiceTab(
            key: key,
            cameras: cameras,
            people: const [],
            positions: positions ?? [_choir(), _band],
            services: [_mass, _gloria],
            heightRanges: const [],
            rolandService: null,
            rolandConnected: null,
            onResponse: (_) {},
            onFailure: failed.add,
          ),
        ),
      );

  Future<void> open(WidgetTester tester, String service) async {
    await tester.tap(find.byType(DropdownButton<String?>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(service).last);
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String spotId, String framing) async {
    await tester.tap(find.byKey(ValueKey('framing-$spotId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(framing).last);
    await tester.pumpAndSettle();
  }

  Future<void> fire(WidgetTester tester, int cue) async {
    await tester.tap(find.textContaining('$cue. '));
    await tester.pumpAndSettle();
  }

  Finder pickerShows(String spotId, String text) => find.descendant(
      of: find.byKey(ValueKey('framing-$spotId')), matching: find.text(text));

  testWidgets('nothing picked fails loudly; a pick fires its preset',
      (tester) async {
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');

    await fire(tester, 1);
    expect(cam3.recalls, isEmpty);
    expect(failed, ['No framing picked for "Choir" for this service']);

    await pick(tester, 'choir', 'Choir + bells');
    await fire(tester, 1);
    expect(cam3.recalls, [7]);
  });

  testWidgets('one pick drives every cue for its spot, blocks included, '
      'and no other spot', (tester) async {
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');
    await pick(tester, 'choir', 'Full choir');

    await fire(tester, 1);
    await fire(tester, 2);
    await fire(tester, 4);
    await fire(tester, 3);
    expect(cam3.recalls, [6, 6]);
    expect(cam1.recalls, [0]);
    expect(failed, ['No framing picked for "Band" for this service']);

    await pick(tester, 'choir', 'Choir + bells');
    await fire(tester, 4);
    expect(cam3.recalls, [6, 6, 7]);
  });

  testWidgets("a framing with no shot on the cue's camera sends nothing",
      (tester) async {
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');
    await pick(tester, 'choir', 'Choir + bells');

    await fire(tester, 2);

    expect(cam1.recalls, isEmpty);
    expect(cam3.recalls, isEmpty);
    expect(failed, ['Choir · Choir + bells has no preset for Cam 1']);
  });

  testWidgets('the pick survives leaving the service and a rebuild',
      (tester) async {
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');
    await pick(tester, 'choir', 'Choir + bells');

    await open(tester, 'Gloria');
    await open(tester, 'Mass');
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(tab(key: UniqueKey()));
    await tester.pumpAndSettle();

    expect(pickerShows('choir', 'Choir + bells'), findsOneWidget);
    await fire(tester, 1);
    expect(cam3.recalls, [7]);
  });

  testWidgets('a lapsed pick shows — pick — and its cue fails, never the '
      'first framing', (tester) async {
    var clock = DateTime(2026, 12, 27, 8, 15);
    LineupStore.now = () => clock;
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');
    await pick(tester, 'choir', 'Choir + bells');

    // The Mac sat locked until Mass.
    clock = DateTime(2026, 12, 27, 9, 0);
    await fire(tester, 1);

    expect(cam3.recalls, isEmpty);
    expect(failed, ['No framing picked for "Choir" for this service']);
    expect(pickerShows('choir', '— pick —'), findsOneWidget);
  });

  testWidgets('deleting the picked framing, then the spot, never fires a '
      'stale preset', (tester) async {
    await tester.pumpWidget(tab());
    await open(tester, 'Mass');
    await pick(tester, 'choir', 'Choir + bells');

    await tester.pumpWidget(tab(positions: [_choir(withBells: false), _band]));
    await tester.pumpAndSettle();
    expect(pickerShows('choir', '— pick —'), findsOneWidget);
    await fire(tester, 1);

    await tester.pumpWidget(tab(positions: [_band]));
    await tester.pumpAndSettle();
    expect(find.textContaining('Framing (not set)'), findsWidgets);
    await fire(tester, 1);

    expect(cam3.recalls, isEmpty);
    expect(failed, [
      'No framing picked for "Choir" for this service',
      'Missing framing spot',
    ]);
  });
}
```

- [ ] **Step 7: The step editor guard test**

Add to `test/manager_dialogs_test.dart`, in `group('ServiceManagerDialog —
editor', ...)`. It uses that file's existing `_open` helper and the
`ServiceStore` / `Position` imports; add
`import 'package:navigation_app/models/position.dart';` if it is missing.

```dart
    testWidgets('switching a Person step to Framing does not throw',
        (tester) async {
      // The Person step sits at a spot with no framings; the Framing spot
      // dropdown lists only framed spots, so carrying the position over would
      // hold a value with no matching item.
      await ServiceStore.saveAll([
        Service(id: 's1', name: 'Mass', steps: const [
          ServiceStep(id: 'st1', type: StepType.ministry, positionId: 'ambo'),
        ]),
      ]);
      await _open(
          tester,
          (_) => ServiceManagerDialog(
                positions: [
                  Position(id: 'ambo', name: 'Ambo'),
                  Position(id: 'choir', name: 'Choir', framings: [
                    Framing(id: 'f1', name: 'Full choir', presets: {}),
                  ]),
                ],
                cameras: const [],
                onSaved: () {},
              ));
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Framing'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Spot'), findsWidgets);

      // Pins the type-change and save-by-type rules, which the dropdown
      // guard alone would let slip.
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final step = (await ServiceStore.loadAll()).single.steps.single;
      expect(step.type, StepType.framing);
      expect(step.positionId, isNull);
      expect(step.participantId, isNull);
    });
```

- [ ] **Step 8: Framings through the stores, and a stale test name**

Add `import 'dart:convert';` to `test/config_bundle_test.dart`. Then add, in
the group holding `toJson/fromJson/applyTransactionally/fromStores full
round-trip` (`:280`):

```dart
    test('framings and framing steps survive export, import and reload',
        () async {
      final choir = Position(id: 'choir', name: 'Choir', framings: [
        Framing(id: 'f1', name: 'Full choir', presets: {'10.0.1.12': 6}),
        Framing(id: 'f2', name: 'Choir + bells', presets: {'10.0.1.12': 9}),
      ]);
      final original = ConfigBundle(
        schemaVersion: ConfigBundle.currentSchemaVersion,
        positions: [choir],
        people: const [],
        services: [
          Service(id: 's1', name: 'Mass', steps: const [
            ServiceStep(
                id: 'st1',
                type: StepType.framing,
                positionId: 'choir',
                cameraIp: '10.0.1.12'),
          ]),
        ],
      );

      await ConfigBundle.fromJsonValidated(original.toJson())
          .applyTransactionally();
      final reloaded = await ConfigBundle.fromStores();

      expect(jsonEncode(reloaded.positions.single.toJson()),
          jsonEncode(choir.toJson()));
      expect(reloaded.services.single.steps.single.type, StepType.framing);
      expect(reloaded.toJson()['schemaVersion'], 2);
    });
```

In `test/models_test.dart:168`, rename `'all four StepType values are
deserializable'` to `'every StepType value is deserializable'`.

- [ ] **Step 9: Run**

Run:
```
flutter analyze
flutter test test/service_tab_framing_test.dart test/manager_dialogs_test.dart \
  test/backup/config_bundle_schema_test.dart test/config_bundle_test.dart \
  test/models_test.dart test/service_tab_test.dart \
  test/service_tab_lineup_test.dart test/service_tab_cue_state_test.dart
```
Expected: `No issues found!`, and all PASS.

- [ ] **Step 10: Commit**

```bash
git add lib/models/service.dart lib/services/config_bundle.dart \
  lib/widgets/service_tab.dart lib/widgets/service_manager_dialog.dart \
  test/service_tab_framing_test.dart test/manager_dialogs_test.dart \
  test/backup/config_bundle_schema_test.dart test/config_bundle_test.dart \
  test/models_test.dart
git commit -m "feat(framings): framing cues: pick per service, fail loudly when unpicked"
```

---

### Task 5: Edit Position, the framings editor

**Test-policy class:** 3 presentation (a screenshot in Task 6), plus one
Class 2 test for the dialog-to-store plumbing. That plumbing:
- keeps presets for cameras that aren't configured now, which are hidden by
  design, so no screenshot can show them;
- converts the 1-based presets shown on screen to the 0-based ones stored.

A mistake in either loses configuration.

**Files:**
- Modify: `lib/widgets/position_manager_dialog.dart` (state, `_startEditing`,
  `_save`, `_buildEditor`, constructor, `dispose`)
- Modify: `lib/widgets/settings_dialog.dart:173-178`
- Test: `test/manager_dialogs_test.dart`

**Interfaces:**
- **Consumes:** `Framing`, `generateFramingId()` (Task 1), and
  `CameraPresetDropdown` and `loadSavedPresets`
  (`lib/widgets/camera_preset_dropdown.dart`).
- **Produces:** `PositionManagerDialog({required onSaved, List<PanasonicCameraConfig> cameras = const []})`

- [ ] **Step 1: Implement**

Constructor and imports:

```dart
import 'package:flutter/material.dart';
import '../models/panasonic_camera_config.dart';
import '../models/position.dart';
import '../services/position_store.dart';
import '../services/preset_name_store.dart';
import 'camera_preset_dropdown.dart';

class PositionManagerDialog extends StatefulWidget {
  final VoidCallback onSaved;
  final List<PanasonicCameraConfig> cameras;

  const PositionManagerDialog(
      {super.key, required this.onSaved, this.cameras = const []});
```

Working state, added to `_PositionManagerDialogState`:

```dart
  final List<_WorkingFraming> _framings = [];
  // Every framing-name controller this dialog creates, disposed with it.
  // Disposing one while its TextField may still be mounted is a framework
  // error, and the dialog is short-lived, so none is disposed earlier.
  final List<TextEditingController> _controllers = [];
  Map<String, Map<int, String>> _presetNamesByCamera = {};
  Map<String, Set<int>> _savedPresetsByCamera = {};
  String? _error;

  Iterable<String> get _cameraIps =>
      widget.cameras.map((c) => c.ipController.text);

  TextEditingController _controller(String text) {
    final c = TextEditingController(text: text);
    _controllers.add(c);
    return c;
  }
```

`initState` adds `_loadPresetNames(); _loadSavedPresets();`, with:

```dart
  Future<void> _loadSavedPresets() async {
    final result = await loadSavedPresets(widget.cameras);
    if (mounted) setState(() => _savedPresetsByCamera = result);
  }

  Future<void> _loadPresetNames() async {
    final result = <String, Map<int, String>>{};
    for (final ip in _cameraIps) {
      result[ip] = await PresetNameStore.loadAll(ip);
    }
    if (mounted) setState(() => _presetNamesByCamera = result);
  }
```

`dispose` becomes:

```dart
  @override
  void dispose() {
    _nameCtrl.dispose();
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }
```

`_startEditing` becomes:

```dart
  void _startEditing(Position position) {
    _nameCtrl.text = position.name;
    final shown = _cameraIps.toSet();
    setState(() {
      _error = null;
      _framings
        ..clear()
        ..addAll([
          for (final f in position.framings)
            _WorkingFraming(
              id: f.id,
              name: _controller(f.name),
              // 1-based, as the dropdown shows them.
              shown: {
                for (final ip in shown)
                  ip: f.presets[ip] == null ? null : f.presets[ip]! + 1,
              },
              // Cameras not configured right now: never shown, never dropped.
              unseen: {
                for (final e in f.presets.entries)
                  if (!shown.contains(e.key)) e.key: e.value,
              },
            ),
        ]);
      _editingPosition = position;
    });
  }
```

`_save` becomes:

```dart
  void _save() {
    if (_framings.any((f) => f.name.text.trim().isEmpty)) {
      setState(() => _error = 'Every framing needs a name');
      return;
    }
    final name = _nameCtrl.text.trim();
    final updated = Position(
      id: _editingPosition!.id,
      name: name.isEmpty ? 'New Position' : name,
      framings: [
        for (final f in _framings)
          Framing(
            id: f.id,
            name: f.name.text.trim(),
            presets: {
              ...f.unseen,
              for (final e in f.shown.entries)
                if (e.value != null) e.key: e.value! - 1,
            },
          ),
      ],
    );

    final newPositions = [..._positions];
    final idx = newPositions.indexWhere((p) => p.id == updated.id);
    if (idx >= 0) {
      newPositions[idx] = updated;
    } else {
      newPositions.add(updated);
    }

    PositionStore.saveAll(newPositions).then((_) => widget.onSaved());
    setState(() {
      _positions = newPositions;
      _framings.clear();
      _editingPosition = null;
    });
  }
```

The Cancel button's `onPressed` becomes
`() => setState(() { _framings.clear(); _editingPosition = null; })`. The
dialog's `SizedBox(width: 380, ...)` becomes
`width: _editingPosition == null ? 380 : 520`.

`_buildEditor` becomes:

```dart
  Widget _buildEditor() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _nameCtrl,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Position Name',
              hintText: 'e.g. Lectern, Pulpit, Altar',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Framings', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          if (_framings.isEmpty)
            const Text(
              'Add framings if this spot is shot differently week to week '
              '(e.g. choir size).',
              style: TextStyle(color: Colors.grey),
            ),
          for (final f in _framings)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: f.name,
                            decoration: const InputDecoration(
                              labelText: 'Framing name',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete, color: Colors.red),
                          onPressed: () => setState(() => _framings.remove(f)),
                        ),
                      ],
                    ),
                    for (final camera in widget.cameras)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(
                          children: [
                            SizedBox(width: 110, child: Text(camera.name)),
                            Expanded(
                              child: CameraPresetDropdown(
                                value: f.shown[camera.ipController.text],
                                presetNames: _presetNamesByCamera[
                                        camera.ipController.text] ??
                                    const {},
                                savedPresets: _savedPresetsByCamera[
                                    camera.ipController.text],
                                onChanged: (v) => setState(() =>
                                    f.shown[camera.ipController.text] = v),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => setState(() => _framings.add(_WorkingFraming(
                  id: generateFramingId(),
                  name: _controller(''),
                  shown: {for (final ip in _cameraIps) ip: null},
                  unseen: {},
                ))),
            icon: const Icon(Icons.add),
            label: const Text('Add framing'),
          ),
          if (_error != null)
            Text(_error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    );
  }
```

At the bottom of the file:

```dart
class _WorkingFraming {
  final String id;
  final TextEditingController name;
  // cameraIp → 1-based preset (null for no shot), for configured cameras.
  final Map<String, int?> shown;
  // cameraIp → 0-based preset, for cameras not configured now. Kept as is.
  final Map<String, int> unseen;

  _WorkingFraming({
    required this.id,
    required this.name,
    required this.shown,
    required this.unseen,
  });
}
```

`lib/widgets/settings_dialog.dart`, in `_openPositionManager`:

```dart
      builder: (_) => PositionManagerDialog(
        cameras: panasonicCameras,
        onSaved: onPositionsChanged,
      ),
```

- [ ] **Step 2: The plumbing test**

Add to `test/manager_dialogs_test.dart`, in the `PositionManagerDialog` groups.
The file already imports `PanasonicCameraConfig`, `Position` and
`PositionStore`.

```dart
    testWidgets('editing a spot keeps presets for cameras not configured now',
        (tester) async {
      // 10.0.9.9 is a camera this machine does not list (a MOCK_RIG build, a
      // replaced camera). Its preset is never shown and must never be lost;
      // 10.0.1.12 round-trips through the 1-based dropdown.
      await PositionStore.saveAll([
        Position(id: 'choir', name: 'Choir', framings: [
          Framing(id: 'f1', name: 'Full choir',
              presets: {'10.0.1.12': 6, '10.0.9.9': 4}),
        ]),
      ]);
      final cam = PanasonicCameraConfig(name: 'Cam 3', ipAddress: '10.0.1.12');
      addTearDown(cam.dispose);
      await _open(
          tester,
          (_) => PositionManagerDialog(cameras: [cam], onSaved: () {}));
      await tester.tap(find.byIcon(Icons.edit));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      expect((await PositionStore.loadAll()).single.framings.single.presets,
          {'10.0.1.12': 6, '10.0.9.9': 4});
    });
```

- [ ] **Step 3: Run**

Run: `flutter analyze && flutter test test/manager_dialogs_test.dart test/settings_dialog_test.dart`
Expected: `No issues found!`, and all PASS. Existing `PositionManagerDialog`
tests still compile, because `cameras` is optional.

- [ ] **Step 4: Commit**

```bash
git add lib/widgets/position_manager_dialog.dart lib/widgets/settings_dialog.dart \
  test/manager_dialogs_test.dart
git commit -m "feat(framings): edit a spot's framings in Manage Positions"
```

---

### Task 6: Sweep

**Test-policy class:** 4, ops. Verification only, plus receipts.

**Files:**
- Create: `docs/superpowers/lanes/spot-framings/screenshots/*.png`
- Modify: `docs/superpowers/lanes/spot-framings/progress.md`

- [ ] **Step 1: Static analysis and the full suites**

Run:
```
flutter analyze
flutter test
for f in integration_test/*_test.dart; do flutter test "$f" -d windows || echo "FAILED: $f"; done
```

Expected:
- `No issues found!`
- `All tests passed!`, with the count above the baseline of 968.
- No `FAILED:` lines. On Windows each integration file runs alone; see
  `LEARNED.md`.

- [ ] **Step 2: Screenshots against the mock rig, looked at**

1. Back up
   `%APPDATA%/com.example/Production Control/shared_preferences.json` to the
   scratchpad.
2. Start `python tools/mock_server/run.py` (background).
3. Build with `flutter build windows --debug --dart-define=MOCK_RIG=true` and
   run the exe.
4. With `tools/mock_server/drive_windows_app.ps1`, capture:
   - `01_edit_position.png`: Settings → Manage Positions → Add Position
     "Choir", two framings ("Full choir": Camera 3 preset 7; "Choir + bells":
     Camera 3 preset 8), saved.
   - `02_step_editor.png`: Settings → Manage Services, a service with Framing
     steps for Choir on Camera 3 and on Camera 1.
   - `03_service_unpicked.png`: Connect All, then the Service tab with
     `Today's framing` at `— pick —` and the cue subtitles at `Choir framing
     not picked`.
   - `04_service_picked_fired.png`: pick "Choir + bells", then fire the
     Camera 3 cue (green). Save the rig inspector's `/state` beside it as
     `04_rig_state.json`; Camera 3's `lastPreset` must be `7` (0-based).
5. Look at every screenshot. Any clipping, overflow stripes or unreadable
   segment is fixed before moving on.
6. Stop the app and the rig by their task ids, and restore the backed-up prefs
   file byte for byte (`cmp`).

- [ ] **Step 3: Progress, limitations and commit**

Append to `progress.md`:
- the sweep results, with the counts;
- a `## Limitations` section naming every acceptance criterion not fully met,
  or `None`;
- the PR description's operating notes:
  - **No downgrades** (spec decision 6). A machine that has had framings is
    never run on an older build.
  - **Deleting the last framing** makes the other upgraded machines report
    the next sync as a conflict. Choose "take theirs".
  - **A pick lives exactly as long as the cast.** If the app stays on screen
    from the 9 AM to the 11 AM, both the cast and the framing picks carry
    over, visibly. Re-check them before the next Mass.
  - **PR #45 (preview on the cued camera):** whichever of the two merges
    second makes framing cues preview their camera like shot cues.

```bash
git add docs/superpowers/lanes/spot-framings/screenshots docs/superpowers/lanes/spot-framings/progress.md
git commit -m "lane(spot-framings): sweep receipts"
```

Hand to John. **The push and the merge are his.**

---

## Spec coverage

| Spec item | Task |
|---|---|
| Decision 1 (framings on Position) and the persisted Position shape | 1 |
| Decision 2 (`StepType.framing`) and the step shape | 4 |
| Decision 3 (lineup lifetime) | 3, 4 |
| Decision 4 (no pick, no shot) | 4 |
| Decision 5 (lowest schema) | 1, 4 |
| Decision 5 (pull guard) | 2 |
| Decision 6 (no downgrades) | 6, PR text |
| Validation list | 1 |
| Edit Position | 5 |
| Step editor | 4 |
| Service tab | 4 |
| AC 1 | 1 |
| AC 2 | 1 |
| AC 3–7 | 4 (lineup half of AC 6: 3) |
| AC 8 | 2 |
| AC 9 | 6 |

## Revision log

Plan review round 1, two cold Claude reviewers (A, B), 2026-12-26. Neither
filed a BLOCKER. Each line gives the severity as filed, what was done, and a
receipt.

- **A MAJOR / B MAJOR, the editor's promise to keep unseen cameras' presets
  had no proof.** A screenshot cannot show hidden data, and `LEARNED.md` says a
  MOCK_RIG build ignores saved cameras.
  - Done: Task 5 gains a Class 2 plumbing test (unseen preset kept, and the
    1-based to 0-based round trip).
- **A MINOR 2 / B MINOR 3, the "stores unchanged" test was vacuous.**
  `readFromPath` only parses (`config_bundle.dart:387-410`).
  - Done: replaced in Task 2 by pulls of a malformed head and a v3 head
    through `_applyRevision`, asserting the stores.
- **A MINOR 1 / B MINOR 2, the pull guard false-conflicts when the last
  framing is deleted.**
  - Done: accepted as a cost in spec decision 5, plus PR notes and
    Limitations.
  - B's alternative, keying the guard on revision metadata
    (`drive_backup_target.dart:71`), was rejected: it changes the target
    metadata contract for a rare, lossless case.
- **A MINOR 3 / B MINOR 4, AC 1 wasn't proven through the stores or pinned as
  bytes** (`verification.md` Class 1 asks for goldens).
  - Done: a store round trip of framings and framing steps in Task 4 Step 8,
    plus two goldens in Task 1 (a framed `Position`, and a whole v1 document
    unchanged).
- **A MINOR 4, the editor guard test didn't pin the type-change or save
  rules.** Done: it now saves and asserts the stored step.
- **A MINOR 5, editor AC 7 (deleted spot).** Covered by the value guard
  `framed.any(...)`. The guard test proves the "not listed" path, and a
  deleted spot is the same path (no item). No separate test.
- **B MINOR 5, the 11 AM can inherit the 9 AM's pick while the screen stays
  on.**
  - Confirmed at `lineup_lease.dart:45-46`; the cast behaves the same way.
  - Done: spec §Rejected reworded, and it's in the PR notes. No behaviour
    change.
- **B MINOR 6, the type change wiped fields on every switch.** Done: fields
  are now cleared only across the Framing boundary (Task 4 Step 5). Spec
  updated.
- **NITs**
  - Done:
    - a null-camera copy string;
    - `cam3.recalls` asserted in the AC 5 test;
    - the `models_test.dart:168` rename;
    - a comment on `fromStores`'s version;
    - line references corrected;
    - the PR #45 note added to Task 6.
  - Simpler controller lifecycle (B NIT 10): adopted. Controllers are disposed
    only in `dispose()`.
  - `framings: null` reads as absent: declined, kept. The spec now says absent
    or `null` is `[]`.
