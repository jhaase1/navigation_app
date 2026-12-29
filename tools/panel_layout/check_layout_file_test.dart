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
