import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navigation_app/models/position.dart';
import 'package:navigation_app/services/backup/app_fault.dart';
import 'package:navigation_app/services/config_bundle.dart';

Map<String, dynamic> valid([Map<String, dynamic> extra = const {}]) => {
      'schemaVersion': 1,
      'positions': <dynamic>[],
      'people': <dynamic>[],
      'services': <dynamic>[],
      'heightRanges': <dynamic>[],
      ...extra,
    };

Matcher throwsKind(BackupFailureKind k) => throwsA(
    predicate((e) => e is AppFault && e.kind == k.name, 'AppFault ${k.name}'));

Future<File> importFile(String content) async {
  final file = await File(
          '${Directory.systemTemp.path}/config_bundle_schema_${DateTime.now().microsecondsSinceEpoch}.json')
      .create();
  addTearDown(() => file.delete());
  await file.writeAsString(content);
  return file;
}

void main() {
  group('version', () {
    test('a valid document parses and reports its version', () {
      expect(ConfigBundle.fromJsonValidated(valid()).schemaVersion, 1);
    });

    test('a missing schemaVersion is malformed', () {
      expect(
          () =>
              ConfigBundle.fromJsonValidated(valid()..remove('schemaVersion')),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a non-integer schemaVersion is malformed', () {
      expect(
          () => ConfigBundle.fromJsonValidated(valid({'schemaVersion': 'one'})),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('schemaVersion 0 is malformed, not an implicit old schema', () {
      expect(() => ConfigBundle.fromJsonValidated(valid({'schemaVersion': 0})),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a negative schemaVersion is malformed', () {
      expect(() => ConfigBundle.fromJsonValidated(valid({'schemaVersion': -1})),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a newer version than this build is refused, not downgraded', () {
      expect(() => ConfigBundle.fromJsonValidated(valid({'schemaVersion': 99})),
          throwsKind(BackupFailureKind.unsupportedSchema));
    });
  });

  group('required fields', () {
    test('{} is malformed, not an empty bundle that wipes four stores', () {
      expect(() => ConfigBundle.fromJsonValidated(<String, dynamic>{}),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    for (final f in ['positions', 'people', 'services', 'heightRanges']) {
      test('missing $f is malformed', () {
        expect(() => ConfigBundle.fromJsonValidated(valid()..remove(f)),
            throwsKind(BackupFailureKind.malformedRemote));
      });

      test('$f of the wrong type is malformed', () {
        expect(() => ConfigBundle.fromJsonValidated(valid({f: 'nope'})),
            throwsKind(BackupFailureKind.malformedRemote));
      });
    }

    test('empty lists are valid — clearing everything is a legitimate edit',
        () {
      expect(ConfigBundle.fromJsonValidated(valid()).positions, isEmpty);
    });
  });

  group('optional fields', () {
    test('absent presetNames means explicitly none', () {
      expect(ConfigBundle.fromJsonValidated(valid()).presetNames, isEmpty);
    });

    test('absent visibilities means explicitly none', () {
      expect(ConfigBundle.fromJsonValidated(valid()).visibilities, isEmpty);
    });

    test('presetNames of the wrong shape is malformed, not silently empty', () {
      expect(
          () => ConfigBundle.fromJsonValidated(valid({'presetNames': 'nope'})),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a malformed list entry is an AppFault, not a raw TypeError', () {
      expect(
          () => ConfigBundle.fromJsonValidated(valid({
                'positions': ['nope']
              })),
          throwsKind(BackupFailureKind.malformedRemote));
    });
  });

  test('toJson stamps the lowest version its content needs and always emits '
      'both maps', () {
    final json = ConfigBundle.fromJsonValidated(valid()).toJson();
    expect(json['schemaVersion'], 1);
    expect(json.containsKey('presetNames'), isTrue);
    expect(json.containsKey('visibilities'), isTrue);
  });

  test('a bundle round-trips through toJson and back', () {
    final original = ConfigBundle.fromJsonValidated(valid());
    final again = ConfigBundle.fromJsonValidated(original.toJson());
    expect(again.schemaVersion, original.schemaVersion);
    expect(again.positions.length, original.positions.length);
  });

  group('manual import', () {
    test('invalid JSON syntax is malformedRemote', () async {
      final file = await importFile('{not JSON');

      await expectLater(ConfigBundle.readFromPath(file.path),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a list top-level value is malformedRemote', () async {
      final file = await importFile('[]');

      await expectLater(ConfigBundle.readFromPath(file.path),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a scalar top-level value is malformedRemote', () async {
      final file = await importFile('1');

      await expectLater(ConfigBundle.readFromPath(file.path),
          throwsKind(BackupFailureKind.malformedRemote));
    });

    test('a valid document parses from its file path', () async {
      final file = await importFile(
          '{"schemaVersion":1,"positions":[],"people":[],"services":[],"heightRanges":[]}');

      final bundle = await ConfigBundle.readFromPath(file.path);

      expect(bundle.schemaVersion, 1);
      expect(bundle.positions, isEmpty);
    });
  });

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
}
