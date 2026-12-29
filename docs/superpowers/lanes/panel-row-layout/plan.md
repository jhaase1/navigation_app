# Per-operator panel row layout — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use subagent-driven-development (recommended) or executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let each operator carry an authored row arrangement per device, so
the Roland macro buttons on the Panel tab sit in fixed, meaningful rows.

**Architecture:** `OperatorProfile` gains a `rows` map that rides inside the
existing `operators` JSON (no new store, no schema bump), with eager
validation. A pure function `arrangeRows` turns (authored rows, visible
indices) into display rows; `OperatorPanel` draws those rows when present and
today's flow otherwise. Manage Operators is untouched; `copyWith` carries
`rows` through its save.

**Tech Stack:** Flutter 3.47 / Dart, `flutter_test`, SharedPreferences mock,
Windows desktop build against `tools/mock_server`.

**Spec:** `docs/superpowers/lanes/panel-row-layout/spec.md` — executors read
both.

## Global Constraints

- Work only in the worktree `c:\Users\haas1\programming\navigation_app\.worktrees\panel-rows`, branch `lane/panel-row-layout`.
- Guarded staging: `git add <exact paths>` only — **never `git add -A` / `git add .`**. Before every commit run `git diff --cached --stat` and confirm only the task's files are staged. The generated plugin registrants (`linux/`, `macos/`, `windows/flutter/generated_*`) and `pubspec.lock` show as modified from builds: **never stage them**.
- Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- **No push, no merge, no PR.** Daniel's call only.
- Persisted field name `rows`, type `Map<String, List<List<int>>>`, constructor default `const {}`; `toJson` omits it when empty; `fromJson` reads absent/`null` as `{}`; `schemaVersion` stays `1`.
- No copy strings added or changed. No change to `_save` in `operator_manager_dialog.dart`.
- Exact arrays (AC7): Basic (`default`) `[[1,6,11,16],[2,3,4],[21,22]]`; Advanced `[[1,7,8,9],[6,12,13,14],[11,17,18,19],[16,2,3,4],[21,22]]`.
- Daniel's config holds people's names and heights: the config files stay in `C:\Users\haas1\Downloads`, **never committed, never uploaded**.
- `integration_test/` on Windows: run each file alone (`LEARNED.md:93-94`).

## File map

| File | Change | Responsibility |
|---|---|---|
| `lib/models/operator_profile.dart` | modify | `rows` field, copyWith, toJson, eager fromJson |
| `lib/utils/panel_rows.dart` | create | pure `arrangeRows` (display rule, spec steps 1–4) |
| `lib/widgets/operator_panel.dart` | modify `:290-314` | draw `arrangeRows` result, else today's flow |
| `test/operator_store_test.dart` | add tests | AC1 model + store round-trip |
| `test/config_bundle_test.dart` | add tests | AC1 bundle round-trip, AC2 malformed |
| `test/operator_manager_dialog_test.dart` | add 1 test | AC3 |
| `test/panel_rows_test.dart` | create | AC4 |
| `tools/panel_layout/check_layout_file_test.dart` | create | AC7 check script |
| `docs/superpowers/lanes/panel-row-layout/receipts/` | create | AC5/AC6/AC7 receipts (screenshots, check output) |

`lib/services/config_bundle.dart` is **not** modified: its `operators` guard
(`:158-162`) already turns any `fromJson` throw into an `AppFault`.

---

### Task 0: Preflight (before any test run)

**Why:** `SingleInstance` holds an exclusive lock on
`<systemTemp>/navigation_app.lock` (`lib/services/backup/single_instance.dart:19-21`).
While **any** copy of the app runs, `test/backup/startup_test.dart`'s
`SingleInstance` tests fail (`Expected: true / Actual: <false>`, 4 failures) —
not a regression. And a running exe in this worktree's `build\` blocks
`flutter run` from overwriting it.

- [ ] **Step 1: Find running copies**

```powershell
Get-Process navigation_app -ErrorAction SilentlyContinue | Select-Object Id, Path
```

A process whose `Path` is under
`C:\Users\haas1\programming\navigation_app\.worktrees\panel-rows\build\` is the
lane's own spike build: tell Daniel it is closing (he may be using it), then
`Stop-Process -Id <Id> -Confirm:$false`. **Any other copy: ask Daniel before
stopping it.** Re-run the command; expected: no output.

- [ ] **Step 2: Check the mock rig**

```bash
curl -s http://127.0.0.1:8080/state | head -c 300
```

Expected: JSON. If the connection is refused, start it in the background from
the worktree: `python tools/mock_server/run.py`. A freshly started rig's
cameras hold presets 0–9 only; before pressing camera buttons in Task 5, store
10–99 on each camera:

```bash
for ip in 127.0.0.2 127.0.0.3 127.0.0.4; do
  for n in $(seq 10 99); do
    curl -s "http://$ip/cgi-bin/aw_ptz?cmd=%23M$n&res=1" >/dev/null
  done
done
```

Do not start a second rig if one answers.

---

### Task 1: `rows` on `OperatorProfile`, validated eagerly

**Test-policy class:** 1 trust contract (AC1, AC2) — a lost or silently
corrupted layout is "a configuration that took an hour to enter". The `items`
half closes an existing hole (lazy `.cast<int>()`), so that part is a **bug
fix: failing repro test first** (Step 0), then the code.

- [ ] **Step 0: Failing repro for the `items` hole** — in
  `test/config_bundle_test.dart` add imports `import 'dart:convert';` and
  `import 'package:navigation_app/services/backup/app_fault.dart';`, add the
  `_bundleWithOperator` helper from Step 3 above `void main()`, and this test
  at the end of `main()`:

```dart
  test('rejects an operator whose items hold a non-integer (repro)', () {
    expect(
      () => ConfigBundle.parse(_bundleWithOperator({
        'id': 'x',
        'name': 'X',
        'items': {
          'k': ['oops'],
        },
      })),
      throwsA(isA<AppFault>()),
    );
  });
```

Run: `flutter test test/config_bundle_test.dart --plain-name "(repro)"`
Expected: **FAIL** — `Expected: throws <Instance of 'AppFault'>`, `Actual: <Closure ...>` / "returned normally". That is the lazy cast letting
`"oops"` through. Then delete this test (the `rejects: items element a
string` case in Step 3 replaces it) and implement Step 1.

**Files:**
- Modify: `lib/models/operator_profile.dart` (whole class body, lines 1–41)
- Test: `test/operator_store_test.dart` (append to both groups), `test/config_bundle_test.dart` (new group)

**Interfaces:**
- Produces: `OperatorProfile.rows` (`Map<String, List<List<int>>>`);
  `OperatorProfile({required String id, required String name, Map<String, List<int>> items = const {}, Map<String, List<List<int>>> rows = const {}})`;
  `copyWith({String? name, Map<String, List<int>>? items, Map<String, List<List<int>>>? rows})`.
  `fromJson` throws `FormatException` or `TypeError` on malformed `items`/`rows`.

- [ ] **Step 1: Implement** — replace the class in `lib/models/operator_profile.dart` (keep `generateOperatorId` below it unchanged):

```dart
class OperatorProfile {
  static const defaultId = 'default';

  final String id;
  final String name;

  /// Maps device storageKey → ordered list of item indices visible to this operator.
  /// A device with no entry here is unrestricted and shows all of its items —
  /// this applies to every operator, including the Default operator, until a
  /// selection is explicitly saved for that device via Manage Operators.
  final Map<String, List<int>> items;

  /// Maps device storageKey → ordered rows of item indices: how this
  /// operator's Panel lays the device's buttons out. A device with no entry
  /// uses the automatic flow. Authored in the config file; Manage Operators
  /// carries it through unchanged. See `arrangeRows` for how it is drawn.
  final Map<String, List<List<int>>> rows;

  const OperatorProfile({
    required this.id,
    required this.name,
    this.items = const {},
    this.rows = const {},
  });

  bool get isDefault => id == defaultId;

  OperatorProfile copyWith({
    String? name,
    Map<String, List<int>>? items,
    Map<String, List<List<int>>>? rows,
  }) =>
      OperatorProfile(
        id: id,
        name: name ?? this.name,
        items: items ?? this.items,
        rows: rows ?? this.rows,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'items': items.map((k, v) => MapEntry(k, v)),
        // Omitted when empty so a profile without a layout serializes exactly
        // as it did before this field existed.
        if (rows.isNotEmpty) 'rows': rows.map((k, v) => MapEntry(k, v)),
      };

  /// Validates eagerly: a malformed `items` or `rows` throws here, where
  /// `ConfigBundle.fromJsonValidated` turns it into an `AppFault`, instead of
  /// on first read in the middle of a service.
  factory OperatorProfile.fromJson(Map<String, dynamic> j) => OperatorProfile(
        id: j['id'] as String,
        name: j['name'] as String,
        items: (j['items'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, _intList(v, 'items.$k'))),
        rows: (j['rows'] as Map<String, dynamic>? ?? {})
            .map((k, v) => MapEntry(k, _rowList(v, 'rows.$k'))),
      );

  static List<int> _intList(Object? v, String where) {
    if (v is! List) throw FormatException('"$where" is not a list');
    return [
      for (final e in v)
        e is int ? e : throw FormatException('"$where" holds $e, not an integer'),
    ];
  }

  static List<List<int>> _rowList(Object? v, String where) {
    if (v is! List) throw FormatException('"$where" is not a list');
    return [for (var r = 0; r < v.length; r++) _intList(v[r], '$where[$r]')];
  }

  static const defaultProfile = OperatorProfile(
    id: defaultId,
    name: 'Default',
  );
}
```

Note: `jsonDecode` turns `1.0` into a `double`, so `e is int` rejects it —
that is the AC2 "double" case.

- [ ] **Step 2: Write the AC1 model + store tests** — add
  `import 'dart:convert';` to `test/operator_store_test.dart`, then append inside `group('OperatorProfile — serialisation', ...)` in `test/operator_store_test.dart`:

```dart
    test('rows round-trip through toJson/fromJson as golden JSON', () {
      const op = OperatorProfile(
        id: 'default',
        name: 'Basic',
        items: {'roland_10.0.1.20': [1, 2, 3, 4, 6, 11, 16, 21, 22]},
        rows: {
          'roland_10.0.1.20': [
            [1, 6, 11, 16],
            [2, 3, 4],
            [21, 22],
          ],
        },
      );
      final json = op.toJson();
      expect(json, {
        'id': 'default',
        'name': 'Basic',
        'items': {'roland_10.0.1.20': [1, 2, 3, 4, 6, 11, 16, 21, 22]},
        'rows': {
          'roland_10.0.1.20': [
            [1, 6, 11, 16],
            [2, 3, 4],
            [21, 22],
          ],
        },
      });
      expect(OperatorProfile.fromJson(json).rows, op.rows);
    });

    test('a profile without rows serializes byte-identically to before', () {
      // These bytes feed the backup content hash: a change here would make
      // every existing backup look modified.
      const op = OperatorProfile(id: 'abc', name: 'Sound', items: {'k': [1]});
      expect(jsonEncode(op.toJson()),
          '{"id":"abc","name":"Sound","items":{"k":[1]}}');
    });

    test('copyWith carries rows when not overridden', () {
      const op = OperatorProfile(id: 'abc', name: 'A', rows: {
        'k': [
          [1, 2],
        ],
      });
      expect(op.copyWith(name: 'B', items: {'k': [1]}).rows, op.rows);
    });
```

and append inside `group('OperatorStore — operators', ...)`:

```dart
    test('saveAll then loadAll keeps rows', () async {
      const rows = {
        'roland_10.0.1.20': [
          [1, 7, 8, 9],
          [21, 22],
        ],
      };
      await OperatorStore.saveAll([
        OperatorProfile.defaultProfile,
        const OperatorProfile(id: 'adv', name: 'Advanced', rows: rows),
      ]);
      final loaded = await OperatorStore.loadAll();
      expect(loaded.firstWhere((o) => o.id == 'adv').rows, rows);
    });
```

- [ ] **Step 3: Write the AC1 bundle round-trip and AC2 malformed tests** — in `test/config_bundle_test.dart` add `import 'package:navigation_app/models/operator_profile.dart';` (`dart:convert`, `app_fault.dart` and this helper were added in Step 0; keep the helper, it sits above `void main()`):

```dart
String _bundleWithOperator(Map<String, dynamic> op) => jsonEncode({
      'schemaVersion': ConfigBundle.currentSchemaVersion,
      'positions': [],
      'people': [],
      'services': [],
      'heightRanges': [],
      'operators': [op],
    });
```

and inside `main()` a new group:

```dart
  group('ConfigBundle — operator rows', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('rows survive export → parse → apply → fromStores', () async {
      const rows = {
        'roland_10.0.1.20': [
          [1, 7, 8, 9],
          [6, 12, 13, 14],
          [21, 22],
        ],
      };
      const bundle = ConfigBundle(
        schemaVersion: ConfigBundle.currentSchemaVersion,
        positions: [],
        people: [],
        services: [],
        operators: [
          OperatorProfile(id: 'default', name: 'Basic'),
          OperatorProfile(
            id: 'adv',
            name: 'Advanced',
            items: {'roland_10.0.1.20': [1, 6, 7, 8, 9, 12, 13, 14, 21, 22]},
            rows: rows,
          ),
        ],
      );
      final parsed = ConfigBundle.parse(jsonEncode(bundle.toJson()));
      await parsed.applyTransactionally();
      final reloaded = await ConfigBundle.fromStores();
      final adv = reloaded.operators!.firstWhere((o) => o.id == 'adv');
      expect(adv.rows, rows);
      expect(adv.items['roland_10.0.1.20'], [1, 6, 7, 8, 9, 12, 13, 14, 21, 22]);
    });

    test('a well-formed operator parses (control for the cases below)', () {
      final b = ConfigBundle.parse(_bundleWithOperator({
        'id': 'x',
        'name': 'X',
        'items': {'k': [1, 2]},
        'rows': {
          'k': [
            [1],
            [2],
          ],
        },
      }));
      expect(b.operators!.single.rows['k'], [
        [1],
        [2],
      ]);
    });

    test('"rows": null parses as no arrangement', () {
      final b = ConfigBundle.parse(
          _bundleWithOperator({'id': 'x', 'name': 'X', 'rows': null}));
      expect(b.operators!.single.rows, isEmpty);
    });

    final malformed = <String, Map<String, dynamic>>{
      'rows not a map': {'rows': [[1]]},
      'rows value not a list': {'rows': {'k': 1}},
      'row not a list': {'rows': {'k': [1]}},
      'row element a string': {
        'rows': {
          'k': [
            ['1'],
          ],
        },
      },
      'row element a double': {
        'rows': {
          'k': [
            [1.5],
          ],
        },
      },
      'row element null': {
        'rows': {
          'k': [
            [null],
          ],
        },
      },
      'items element a string': {
        'items': {
          'k': ['oops'],
        },
      },
    };
    malformed.forEach((name, fields) {
      test('rejects: $name', () {
        expect(
          () => ConfigBundle.parse(
              _bundleWithOperator({'id': 'x', 'name': 'X', ...fields})),
          throwsA(isA<AppFault>()),
        );
      });
    });
  });
```

- [ ] **Step 4: Run the owning test files**

Run: `flutter test test/operator_store_test.dart test/config_bundle_test.dart --reporter expanded`
Expected: `All tests passed!`, with all 7 `rejects:` cases and the control case
listed in the output.

- [ ] **Step 5: Run the rest of the suite that touches operators**

Precondition: `Get-Process navigation_app -ErrorAction SilentlyContinue`
returns nothing (Task 0) — otherwise `test/backup/startup_test.dart` fails on
the single-instance lock, not on this change.

Run: `flutter test test/operator_panel_test.dart test/operator_manager_dialog_test.dart test/operator_settings_propagation_test.dart test/settings_dialog_test.dart test/multi_device_control_page_test.dart test/backup`
Expected: `All tests passed!` (proves existing `const OperatorProfile(...)` callers and backup hashing still work).

- [ ] **Step 6: Commit**

```bash
git add lib/models/operator_profile.dart test/operator_store_test.dart test/config_bundle_test.dart
git diff --cached --stat
git commit -m "feat(operators): per-device row layout on OperatorProfile, validated eagerly

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Manage Operators keeps the layout

**Test-policy class:** 2 wiring (AC3) — one thin test. No production code
change: it proves `_save`'s `copyWith` (`operator_manager_dialog.dart:125`)
carries `rows`. A full `pumpWidget` mount is needed because the claim is about
the dialog's save path.

**Files:**
- Test: `test/operator_manager_dialog_test.dart` (one new `testWidgets`)

**Interfaces:**
- Consumes: `OperatorProfile.rows`, `OperatorStore.saveAll/loadAll`.

- [ ] **Step 1: Write the test** — add imports `import 'package:navigation_app/models/operator_profile.dart';` and `import 'package:navigation_app/services/operator_store.dart';`, then add inside `main()`:

```dart
  testWidgets(
      'editing the Default operator and saving keeps its row layout',
      (tester) async {
    const rows = {
      'roland_': [
        [1, 2],
        [3],
      ],
    };
    await OperatorStore.saveAll([
      const OperatorProfile(
        id: OperatorProfile.defaultId,
        name: 'Basic',
        items: {'roland_': [1, 2, 3]},
        rows: rows,
      ),
    ]);

    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => showDialog(
              context: context,
              builder: (_) => OperatorManagerDialog(
                rolandStorageKey: 'roland_',
                cameras: const [],
                onSaved: () {},
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('M2'));
    await tester.tap(find.text('M2')); // untick
    await tester.ensureVisible(find.text('M5'));
    await tester.tap(find.text('M5')); // tick
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final saved = (await OperatorStore.loadAll()).single;
    expect(saved.items['roland_'], [1, 3, 5]); // the save really happened
    expect(saved.rows, rows);
  });
```

- [ ] **Step 2: Run it**

Run: `flutter test test/operator_manager_dialog_test.dart`
Expected: `All tests passed!` (3 tests). If `find.byIcon(Icons.edit)` finds
more than one, the store held more than one operator — the test saved only one,
so investigate rather than loosen the finder.

- [ ] **Step 3: Commit**

```bash
git add test/operator_manager_dialog_test.dart
git diff --cached --stat
git commit -m "test(operators): Manage Operators save keeps the row layout

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: `arrangeRows` — the display rule

**Test-policy class:** 1 trust contract (AC4), justified in the spec: this
function decides whether an allow-listed button appears at all. Pure Dart
test, no widget mount.

**Files:**
- Create: `lib/utils/panel_rows.dart`
- Test: `test/panel_rows_test.dart`

**Interfaces:**
- Produces: `List<List<int>>? arrangeRows(List<List<int>>? authored, List<int> visible)` — `null` means "no usable arrangement, use the automatic flow".

- [ ] **Step 1: Implement** `lib/utils/panel_rows.dart`:

```dart
/// Turns an operator's authored rows for one device and the device's visible
/// indices (already allow-listed and hidden-filtered) into the rows the panel
/// draws.
///
/// 1. Each authored row keeps only visible indices, in row order; an index in
///    more than one row is kept at its first occurrence only.
/// 2. Empty rows are dropped. If none remain, returns `null`: the caller uses
///    the automatic flow for every visible index.
/// 3. The grid is as wide as the longest remaining row.
/// 4. Visible indices in no row, ascending, fill the last row up to that
///    width, then continue in new rows of that width. They never widen it.
List<List<int>>? arrangeRows(List<List<int>>? authored, List<int> visible) {
  if (authored == null) return null;
  final visibleSet = visible.toSet();
  final placed = <int>{};
  final rows = <List<int>>[];
  for (final row in authored) {
    final kept = [
      for (final i in row)
        if (visibleSet.contains(i) && placed.add(i)) i,
    ];
    if (kept.isNotEmpty) rows.add(kept);
  }
  if (rows.isEmpty) return null;

  final cols = rows.fold<int>(0, (m, r) => r.length > m ? r.length : m);
  final leftovers = visible.where((i) => !placed.contains(i)).toList()..sort();
  for (final i in leftovers) {
    if (rows.last.length >= cols) rows.add(<int>[]);
    rows.last.add(i);
  }
  return rows;
}
```

- [ ] **Step 2: Write the behavioral tests** `test/panel_rows_test.dart`:

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:navigation_app/utils/panel_rows.dart';

void main() {
  const basic = [
    [1, 6, 11, 16],
    [2, 3, 4],
    [21, 22],
  ];
  const basicVisible = [1, 2, 3, 4, 6, 11, 16, 21, 22];

  test('no authored rows means no arrangement', () {
    expect(arrangeRows(null, basicVisible), isNull);
  });

  test('all visible: rows drawn exactly as authored', () {
    expect(arrangeRows(basic, basicVisible), basic);
  });

  test('a hidden index is removed and its row closes up', () {
    expect(arrangeRows(basic, [1, 2, 4, 6, 11, 16, 21, 22]), [
      [1, 6, 11, 16],
      [2, 4],
      [21, 22],
    ]);
  });

  test('an index in two rows is kept at its first occurrence only', () {
    expect(
        arrangeRows([
          [1, 2],
          [2, 3],
        ], [1, 2, 3]),
        [
          [1, 2],
          [3],
        ]);
  });

  test('a row with nothing visible is dropped', () {
    expect(arrangeRows(basic, [1, 6, 11, 16, 21, 22]), [
      [1, 6, 11, 16],
      [21, 22],
    ]);
  });

  test('every row empty means no arrangement', () {
    expect(arrangeRows(basic, [5, 10]), isNull);
  });

  test('leftovers fill the last row to the grid width, then wrap', () {
    // width 4 (row 1); last row [21, 22] takes 5 and 7, then 9 wraps.
    expect(arrangeRows(basic, [...basicVisible, 9, 7, 5]), [
      [1, 6, 11, 16],
      [2, 3, 4],
      [21, 22, 5, 7],
      [9],
    ]);
  });

  test('leftovers never widen the grid', () {
    final rows = arrangeRows([
      [1, 2],
    ], [1, 2, 3, 4, 5])!;
    expect(rows, [
      [1, 2],
      [3, 4],
      [5],
    ]);
    expect(rows.every((r) => r.length <= 2), isTrue);
  });

  test('every visible index appears exactly once', () {
    final visible = [1, 2, 3, 4, 6, 7, 8, 9, 11, 30];
    final rows = arrangeRows(basic, visible)!;
    final flat = rows.expand((r) => r).toList();
    expect(flat.toSet(), visible.toSet());
    expect(flat.length, visible.length);
  });
}
```

- [ ] **Step 3: Run it**

Run: `flutter test test/panel_rows_test.dart`
Expected: `All tests passed!` (9 tests).

- [ ] **Step 4: Commit**

```bash
git add lib/utils/panel_rows.dart test/panel_rows_test.dart
git diff --cached --stat
git commit -m "feat(panel): arrangeRows display rule for authored layouts

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Deliverable files and their check script

**Test-policy class:** 4 ops (`tools/`). The check script is itself the
verification of the files (AC7); no unit test of it.

**Files:**
- Create: `tools/panel_layout/check_layout_file_test.dart` (committed)
- Create (not committed): `C:\Users\haas1\AppData\Local\Temp\claude\s\652092808415\scratchpad\add_rows.py`
- Output (not committed, private data): `C:\Users\haas1\Downloads\nav_config_20261228_panel-rows.json`, `C:\Users\haas1\Downloads\nav_config_20261228_panel-rows_RIG-PRACTICE-ONLY.json`
- Receipt: `docs/superpowers/lanes/panel-row-layout/receipts/check-output.txt`

**Interfaces:**
- Consumes: `ConfigBundle.parse`, `ConfigBundle.rolandIp`, `ConfigBundle.operators`, `OperatorProfile.rows/items`.

- [ ] **Step 1: Write the check script** `tools/panel_layout/check_layout_file_test.dart` (verified: `flutter test` runs files under `tools/` and passes `--dart-define`; plain `dart run` cannot load `ConfigBundle` because it imports Flutter):

```dart
// Checks a config file that carries panel row layouts, before it is imported.
//
//   flutter test tools/panel_layout/check_layout_file_test.dart \
//     --dart-define=LAYOUT_FILE=C:/Users/me/Downloads/nav_config_x.json
//
// Passes only if the app's own import check accepts the file and every layout
// will actually show: keyed to this file's switcher (a layout keyed to another
// address silently does nothing), every button ticked for that operator and
// not hidden for everyone, and no row wider than the panel's 5 columns.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navigation_app/services/config_bundle.dart';

const _maxRowWidth = 5; // OperatorPanel's maxCols

void main() {
  const path = String.fromEnvironment('LAYOUT_FILE');

  test('layout file imports and every layout applies', () {
    expect(path, isNotEmpty, reason: 'pass --dart-define=LAYOUT_FILE=<path>');
    final bundle = ConfigBundle.parse(File(path).readAsStringSync());
    final rolandKey = 'roland_${bundle.rolandIp}';
    final names = bundle.presetNames[rolandKey] ?? const <String, String>{};
    final hidden = {
      for (final e in (bundle.visibilities[rolandKey] ?? const {}).entries)
        if (e.value == 'hidden' || e.value == 'hide') int.parse(e.key),
    };
    final ops = bundle.operators ?? const [];
    expect(ops.where((o) => o.rows.isNotEmpty), isNotEmpty,
        reason: 'no operator in $path has a layout');

    for (final op in ops) {
      for (final entry in op.rows.entries) {
        expect(entry.key, rolandKey,
            reason: '${op.name}: layout key ${entry.key} is not this '
                "file's switcher ($rolandKey)");
        final ticked = op.items[entry.key];
        expect(ticked, isNotNull,
            reason: '${op.name}: has a layout but no ticked list for ${entry.key}');
        for (final row in entry.value) {
          expect(row.length, lessThanOrEqualTo(_maxRowWidth),
              reason: '${op.name}: row $row is wider than $_maxRowWidth');
          for (final i in row) {
            expect(ticked, contains(i),
                reason: '${op.name}: layout button $i is not ticked');
            expect(hidden, isNot(contains(i)),
                reason: '${op.name}: layout button $i is hidden for everyone');
          }
          // ignore: avoid_print
          print('${op.name} | ${row.map((i) => names['$i'] ?? 'M$i').join(' · ')}');
        }
      }
    }
  });
}
```

The printed rows show each button's label, so the receipt itself shows row 1
of Advanced reads `Cam 1 · Cam 1 + pip Cam 2 · …`.

- [ ] **Step 2: Write the one-off generator** in the scratchpad (not committed; it embeds Daniel's addresses):

```python
# add_rows.py <source.json> <prod_out.json> <rig_out.json>
import json, sys

src, prod_out, rig_out = sys.argv[1:4]
BASIC = [[1, 6, 11, 16], [2, 3, 4], [21, 22]]
ADVANCED = [[1, 7, 8, 9], [6, 12, 13, 14], [11, 17, 18, 19], [16, 2, 3, 4], [21, 22]]

d = json.load(open(src, encoding="utf-8"))
key = "roland_" + d["rolandIp"]
assert key == "roland_10.0.1.20", key
by_name = {o["name"]: o for o in d["operators"]}
assert set(by_name) == {"Basic", "Advanced"}, set(by_name)
assert by_name["Basic"]["id"] == "default"
for name, rows in (("Basic", BASIC), ("Advanced", ADVANCED)):
    op = by_name[name]
    ticked = set(op["items"][key])
    flat = [i for r in rows for i in r]
    assert set(flat) == ticked, (name, sorted(ticked ^ set(flat)))
    op["rows"] = {key: rows}

text = json.dumps(d, indent=2, ensure_ascii=False)
open(prod_out, "w", encoding="utf-8").write(text)

rig = text.replace('"roland_10.0.1.20"', '"roland_127.0.0.1"')
for old, new in (("10.0.1.20", "127.0.0.1"), ("10.0.1.10", "127.0.0.2"),
                 ("10.0.1.11", "127.0.0.3"), ("10.0.1.12", "127.0.0.4")):
    rig = rig.replace('"%s"' % old, '"%s"' % new)
assert "10.0.1." not in rig, "an address was not rewritten"
open(rig_out, "w", encoding="utf-8").write(rig)
print("wrote", prod_out, "and", rig_out)
```

The `set(flat) == ticked` assert makes each layout cover exactly the operator's
ticked macros — no button left to the leftover rule, none in a layout that
isn't ticked.

- [ ] **Step 3: Generate**

Run (Bash, from the worktree):
```bash
D=/c/Users/haas1/Downloads
python -I "C:/Users/haas1/AppData/Local/Temp/claude/s/652092808415/scratchpad/add_rows.py" \
  "$D/nav_config_20261227_operators-and-pip-names.json" \
  "$D/nav_config_20261228_panel-rows.json" \
  "$D/nav_config_20261228_panel-rows_RIG-PRACTICE-ONLY.json"
```
Expected: `wrote ... and ...`, no `AssertionError`.

- [ ] **Step 4: Run the check on both files and keep the output**

```bash
set -o pipefail
R=docs/superpowers/lanes/panel-row-layout/receipts
mkdir -p "$R"
: > "$R/check-output.txt"
for f in nav_config_20261228_panel-rows.json nav_config_20261228_panel-rows_RIG-PRACTICE-ONLY.json; do
  echo "== $f" | tee -a "$R/check-output.txt"
  flutter test tools/panel_layout/check_layout_file_test.dart \
    --dart-define=LAYOUT_FILE=C:/Users/haas1/Downloads/$f 2>&1 \
    | grep -E ' \| |All tests passed!|Some tests failed|reason|Expected' \
    | tee -a "$R/check-output.txt"
done
grep -c 'All tests passed!' "$R/check-output.txt"
```
Expected: final count `2`. Per file, 8 labelled rows: `Basic | Cam 1 · Cam 2 ·
Cam 3 · PC`, `Basic | PC + pip Cam 1 · PC + pip Cam 2 · PC + pip Cam 3`,
`Basic | Welcome · End`, then Advanced's five rows (`Cam 1 · Cam 1 + pip Cam 2
· Cam 1 + pip Cam 3 · Cam 1 + pip PC`, the same for Cam 2 and Cam 3, `PC · PC +
pip Cam 1 · …`, `Welcome · End`). **Read the receipt** — a count of 2 with the
wrong labels is still a failure. The receipt holds operator names and macro
labels only, no people data.

- [ ] **Step 5: Prove the check can fail, twice**

(a) No layout — Daniel's original export:

```bash
flutter test tools/panel_layout/check_layout_file_test.dart \
  --dart-define=LAYOUT_FILE=C:/Users/haas1/Downloads/nav_config_20261220T135740Z.json 2>&1 \
  | grep -E "no operator|Some tests failed|Failing"
```
Expected: a line containing `no operator in` … `has a layout`.

(b) Layout keyed to the wrong switcher — a scratch copy of the rig file with
`rolandIp` changed (so its `roland_127.0.0.1` layouts no longer match):

```bash
S="C:/Users/haas1/AppData/Local/Temp/claude/s/652092808415/scratchpad"
python -I -c "import json,sys; d=json.load(open(sys.argv[1],encoding='utf-8')); d['rolandIp']='127.0.0.9'; json.dump(d,open(sys.argv[2],'w',encoding='utf-8'))" \
  "C:/Users/haas1/Downloads/nav_config_20261228_panel-rows_RIG-PRACTICE-ONLY.json" "$S/wrong-key.json"
flutter test tools/panel_layout/check_layout_file_test.dart \
  --dart-define=LAYOUT_FILE=$S/wrong-key.json 2>&1 \
  | grep -E "is not this|Some tests failed|Failing"
rm "$S/wrong-key.json"
```
Expected: a line containing `is not this file's switcher`. Append both outputs
to `receipts/check-output.txt` under `== negative runs`.

- [ ] **Step 6: Commit** (script + receipt only)

```bash
git add tools/panel_layout/check_layout_file_test.dart docs/superpowers/lanes/panel-row-layout/receipts/check-output.txt
git diff --cached --stat
git commit -m "tools(panel-layout): check script for layout config files

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Panel draws the layout

**Test-policy class:** 3 presentation (AC5) + manual press receipt (AC6). No
unit test: the rule is covered by Task 3; this is wiring a pure function into
a layout, checked by looking at it.

**Files:**
- Modify: `lib/widgets/operator_panel.dart` — import, and the grid block at `:293-314`
- Receipts: `docs/superpowers/lanes/panel-row-layout/receipts/*.png`, `receipts/presses.txt`

**Interfaces:**
- Consumes: `arrangeRows` (Task 3), `OperatorProfile.rows` (Task 1), the rig file (Task 4).

- [ ] **Step 1: Implement** — add `import '../utils/panel_rows.dart';` after the existing `import '../services/visibility_store.dart';`. Then replace this block (inside `LayoutBuilder`, after `const maxRows = 5;`):

```dart
                      final cols = _optimalCols(
                        indices.length,
                        constraints.maxWidth,
                        constraints.maxHeight,
                        spacing,
                      ).clamp(1, maxCols);
                      final totalRows = (indices.length / cols).ceil();
```

with:

```dart
                      // An authored layout for this device wins; otherwise
                      // flow the visible indices into the best-fitting grid.
                      final arranged = arrangeRows(
                          widget.operator.rows[device.storageKey], indices);
                      final int cols;
                      final List<List<int>> gridRows;
                      if (arranged != null) {
                        gridRows = arranged;
                        cols = arranged.fold<int>(
                            0, (m, r) => r.length > m ? r.length : m);
                      } else {
                        cols = _optimalCols(
                          indices.length,
                          constraints.maxWidth,
                          constraints.maxHeight,
                          spacing,
                        ).clamp(1, maxCols);
                        gridRows = [
                          for (var s = 0; s < indices.length; s += cols)
                            indices.sublist(
                                s,
                                s + cols < indices.length
                                    ? s + cols
                                    : indices.length),
                        ];
                      }
```

and replace:

```dart
                            children: List.generate(totalRows, (row) {
                              final start = row * cols;
                              final end =
                                  (start + cols).clamp(0, indices.length);
                              final rowItems = indices.sublist(start, end);
```

with:

```dart
                            children: List.generate(gridRows.length, (row) {
                              final rowItems = gridRows[row];
```

Everything else in the block (`bw`, `bh`, centered `Row`, buttons) is unchanged.

- [ ] **Step 2: Analyze and run the existing panel tests** (the no-layout path must be unchanged)

Run: `flutter analyze lib/widgets/operator_panel.dart lib/utils/panel_rows.dart` → `No issues found!`
Run: `flutter test test/operator_panel_test.dart test/multi_device_control_page_test.dart` → `All tests passed!`

- [ ] **Step 3: Launch against the mock rig**

Re-run Task 0 (no `navigation_app` process; rig answers on
<http://127.0.0.1:8080/state>; camera presets 10–99 stored if the rig was
restarted). Then from the worktree:

Run (background): `flutter run -d windows --dart-define=MOCK_RIG=true`
Expected: app window up; inspector `/state` shows clients connected.

- [ ] **Step 4: Import the rig file**

Pre-check first: this machine must not be linked to a Drive backup — MOCK_RIG
does not isolate backups, and an import of loopback addresses would sync to
whatever folder is linked. Open Settings and confirm there is no linked Drive
backup (`shot` and look); `%APPDATA%\com.example\Production Control\shared_preferences.json`
must hold no `backup_target_identity` key (`lib/services/backup/backup_pointer.dart:11`; prefs keys carry a `flutter.` prefix). If it is linked, **stop and ask Daniel**.

Then Settings → Import Configuration →
`C:\Users\haas1\Downloads\nav_config_20261228_panel-rows_RIG-PRACTICE-ONLY.json`.
Drive it with `tools/mock_server/drive_windows_app.ps1` (`click`, `type`,
`key ENTER`); take a `shot` after every action and look at it. If the native
file dialog cannot be driven (it is a separate window from the one the script
focuses), stop and ask Daniel to do the import by hand — record which happened
in `receipts/presses.txt`. Import sets the active operator to Default (Basic).

- [ ] **Step 5: Screenshots, looked at** (`$env:SHOT_DIR` = the `receipts` folder):
  - `basic.png` — Roland tab, Basic: row 1 `Cam 1 · Cam 2 · Cam 3 · PC`; row 2 `PC + pip Cam 1 · PC + pip Cam 2 · PC + pip Cam 3`; row 3 `Welcome · End`; all centered.
  - `advanced.png` — switch operator to Advanced: rows `Cam 1, Cam 1 + pip Cam 2, Cam 1 + pip Cam 3, Cam 1 + pip PC` / same for Cam 2 / Cam 3 / `PC, PC + pip Cam 1, PC + pip Cam 2, PC + pip Cam 3` / `Welcome · End` centered.
  - `camera-flow.png` — a camera tab under Advanced: automatic flow as before.
  - `advanced-narrow.png` — Advanced with `$env:WIN_W=800`: labels readable.
  Each must be opened and checked against the bullet; a mismatch is a failure, not a receipt.

- [ ] **Step 6: Press three buttons, read the inspector** — under Advanced, press `Cam 2` (expect `lastMacro` 6), `Cam 3 + pip PC` (19), `End` (22). After each, `curl -s http://127.0.0.1:8080/state` and record `lastMacro` and `nackCount` in `receipts/presses.txt`. Expected: 6, 19, 22; `nackCount` unchanged.

- [ ] **Step 7: Commit**

```bash
git add lib/widgets/operator_panel.dart docs/superpowers/lanes/panel-row-layout/receipts/basic.png docs/superpowers/lanes/panel-row-layout/receipts/advanced.png docs/superpowers/lanes/panel-row-layout/receipts/camera-flow.png docs/superpowers/lanes/panel-row-layout/receipts/advanced-narrow.png docs/superpowers/lanes/panel-row-layout/receipts/presses.txt
git diff --cached --stat
git commit -m "feat(panel): draw the operator's authored row layout

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

Screenshots show button labels only (macro names), no people data.

---

### Task 6: Sweep (lane step 9)

**Test-policy class:** — (verification).

- [ ] Stop the Task 5 dev app first (by PID, path under this worktree's `build\`); `Get-Process navigation_app -ErrorAction SilentlyContinue` returns nothing. Every test run below needs the single-instance lock free.
- [ ] `flutter analyze` → `No issues found!`
- [ ] `flutter test` → `All tests passed!` (record the count)
- [ ] `flutter test integration_test/app_test.dart -d windows`, then `flutter test integration_test/ipad_layout_test.dart -d windows` — each alone → pass.
- [ ] Update `progress.md` (steps 6–9 with receipts) and add `## Limitations` naming every AC not fully met, or stating there are none.
- [ ] Commit `progress.md` (guarded staging). No push, no merge.
- [ ] Hand to Daniel, in plain words, with two prod instructions:
  1. **Ship gate:** every computer and iPad that backs up to the same Drive folder gets the new build **before** the layout file is imported on prod.
  2. **Fresh export first:** importing replaces *everything* (people, positions, services, names, visibility), and the deliverable is built from the Dec 20 export. Before importing on prod, Daniel exports prod's current config and sends it over. The executor compares it with `nav_config_20261228_panel-rows.json` section by section — counts and ids only, never names — and if anything other than operators, Roland preset names and Roland visibility differs, regenerates the deliverable from the fresh export (re-applying the operators, the pip names, the 21/22 visibility fix and the rows) and re-runs Task 4's check, or stops and asks.

## Spec coverage

| Spec item | Task |
|---|---|
| Persisted shape, default, omit-when-empty, eager validation, copyWith | 1 |
| No new store; journal/hash/diff pick it up | 1 Step 5 (`test/backup` run) |
| Ship gate | 6 (hand-off, item 1) |
| Display rule steps 1–4 | 3 |
| Rendering: width from `cols`, height unchanged, centered, scroll | 5 |
| No layout ⇒ today's flow | 5 Step 2 + `camera-flow.png` |
| `_save` unchanged, rows carried | 2 |
| AC1 / AC2 / AC3 / AC4 | 1 / 1 / 2 / 3 |
| AC5 / AC6 | 5 |
| AC7 | 4 |

## Revision log

Plan reviewers R1, R2: cold Claude subagents, 2026-12-28 (same-family exception, `progress.md`). R1 `BLOCKERS: 0`, R2 `BLOCKERS: 0`. Both: no simpler approach; spec covered end to end.

- R1 MAJOR — any running copy of the app holds the single-instance lock, so `test/backup` and full `flutter test` fail (R1 reproduced `+988 -4`). **Fixed**: Task 0 preflight; precondition on Task 1 Step 5 and Task 6. Receipt: `single_instance.dart:19-21`; spike exe PID 18900 under this worktree's `build\`.
- R1 MAJOR + R2 MINOR — Task 5 named background task ids from the planning session. **Fixed**: process found by path, rig by `curl`; start command and preset-store loop given.
- R2 MAJOR — the prod deliverable is built from the Dec 20 export and import replaces everything. **Fixed**: Task 6 hand-off item 2 (fresh export, compare, regenerate). Spec AC7 source wording corrected.
- R2 "better result" — write `schemaVersion: 2` when rows exist so an older build refuses loudly instead of stripping rows. **Not taken in this plan**: changes the approved spec and the backup contract; put to Daniel.
- R1 MINOR — Task 1 code before tests, but the `items` half is a bug fix. **Fixed**: Step 0 failing repro; edit-and-restore mutation step removed.
- R1 MINOR — "golden" no-rows test compared Maps. **Fixed**: compares `jsonEncode` bytes.
- R1 MINOR + R2 MINOR 3 — check loop swallowed exit codes; negative run grepped the wrong text; wrong-key check never shown failing. **Fixed**: `pipefail`, `grep -c` = 2, two negative runs with reason greps.
- R2 MINOR — a hidden layout button passes the check but never shows; rows wider than 5 not caught. **Fixed**: check asserts not hidden and width ≤ 5, prints labelled rows.
- R2 MINOR — importing on a Drive-linked dev machine would sync loopback addresses. **Fixed**: Task 5 Step 4 pre-check. Receipt (R2): no backup target keys in this machine's prefs today.
- R2 MINOR — iPads. **Fixed**: ship gate says "computer and iPad".
