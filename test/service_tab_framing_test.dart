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
        Framing(
            id: 'full', name: 'Full choir', presets: {_cam3Ip: 6, _cam1Ip: 0}),
        if (withBells)
          Framing(id: 'bells', name: 'Choir + bells', presets: {_cam3Ip: 7}),
      ],
    );

final _band = Position(id: 'band', name: 'Band', framings: [
  Framing(id: 'trio', name: 'Trio', presets: {_cam3Ip: 2}),
]);

ServiceStep _cue(String id, String spot, String ip) =>
    ServiceStep(id: id, type: StepType.framing, positionId: spot, cameraIp: ip);

final _gloria = Service(
    id: 'gloria', name: 'Gloria', steps: [_cue('g1', 'choir', _cam3Ip)]);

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

  testWidgets(
      'one pick drives every cue for its spot, blocks included, '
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

  testWidgets(
      'a lapsed pick shows — pick — and its cue fails, never the '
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

  testWidgets(
      'deleting the picked framing, then the spot, never fires a '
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
