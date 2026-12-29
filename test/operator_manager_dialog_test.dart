import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navigation_app/models/operator_profile.dart';
import 'package:navigation_app/services/operator_store.dart';
import 'package:navigation_app/services/preset_name_store.dart';
import 'package:navigation_app/widgets/operator_manager_dialog.dart';

Future<void> _openEditor(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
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
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Add Operator'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('a named macro chip shows "name (number)"', (tester) async {
    await PresetNameStore.save('roland_', 2, 'Opening Wide');
    await _openEditor(tester);

    await tester.ensureVisible(find.text('Opening Wide (M2)'));
    expect(find.text('Opening Wide (M2)'), findsOneWidget);
    expect(find.text('Opening Wide'), findsNothing);
  });

  testWidgets('an unnamed macro chip still shows its abbreviated number',
      (tester) async {
    await _openEditor(tester);

    await tester.ensureVisible(find.text('M2'));
    expect(find.text('M2'), findsOneWidget);
  });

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
}
