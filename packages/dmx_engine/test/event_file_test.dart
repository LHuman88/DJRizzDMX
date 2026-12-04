import 'dart:convert';
import 'dart:io';

import 'package:dmx_engine/dmx_engine.dart';
import 'package:test/test.dart';

ShowEvent sampleEvent() => ShowEvent(
      name: 'Smith Wedding – Oak Barn',
      notes: 'Load in 3 pm',
      createdAt: DateTime.utc(2026, 12, 4, 12),
      fixtures: [
        EventFixture(demoRig.fixtures[0],
            placement: const FixturePlacement(
              position: Vec3(-1.5, 0, 2.4),
              orientation: FixtureOrientation.hung(10),
              panRangeDeg: 630,
            )),
        for (final f in demoRig.fixtures.skip(1)) EventFixture(f),
      ],
      output: const OutputSettings(
          protocol: OutputProtocol.artNet, host: '10.0.0.20'),
      venue: Venue.room(name: 'Oak Barn', width: 14, depth: 20, height: 6),
      scenes: [
        Scene(id: 's1', name: 'Purple wash', fadeSeconds: 2, looks: {
          'par-1': const FixtureLook(intensity: 1, color: Rgb(0.5, 0, 1)),
          'focus-1': const FixtureLook(
            intensity: 0.8,
            pan: 0.25,
            tilt: 0.7,
            aimTarget: Vec3(0, 10, 0),
            channels: {'Static Gobo Wheel': 40, 'Zoom': 120},
            fine: {'Zoom': 7},
          ),
        }),
      ],
      groups: const [
        FixtureGroup(
            id: 'movers',
            name: 'Movers',
            fixtureIds: ['focus-1', 'spot-1', 'beam-1']),
      ],
      effects: const [
        EffectPreset(
          id: 'e1',
          name: 'Slow circle',
          groupId: 'movers',
          spec: EffectSpec(
              attribute: EffectAttribute.position,
              cycleBeats: 16,
              spreadDeg: 120),
        ),
      ],
    );

void main() {
  const codec = EventCodec();

  test('round trips every part of an event', () {
    final e = sampleEvent();
    final text = codec.encode(e);
    final back = codec.decode(text);
    expect(back.id, e.id);
    expect(back.name, e.name);
    expect(back.notes, e.notes);
    expect(back.createdAt, e.createdAt);
    expect(back.patch.map((p) => p.toJson()), e.patch.map((p) => p.toJson()));
    expect(back.fixtures[0].placement!.orientation.roll, 180);
    expect(back.fixtures[0].placement!.panRangeDeg, 630);
    expect(back.fixtures[1].placement, isNull);
    expect(back.output.protocol, OutputProtocol.artNet);
    expect(back.output.host, '10.0.0.20');
    expect(back.output.artNetPortAddresses, {1: 0, 2: 1});
    expect(back.venue.name, 'Oak Barn');
    expect(back.venue.roomSize!.depth, 20);
    final s = back.scenes.single;
    expect(s.fadeSeconds, 2);
    expect(s.looks['par-1']!.color, const Rgb(0.5, 0, 1));
    final focus = s.looks['focus-1']!;
    expect(focus.aimTarget, const Vec3(0, 10, 0));
    expect(focus.channels, {'Static Gobo Wheel': 40, 'Zoom': 120});
    expect(focus.fine, {'Zoom': 7});
    expect(back.groups.single.fixtureIds, ['focus-1', 'spot-1', 'beam-1']);
    expect(back.effects.single.groupId, 'movers');
    expect(back.effects.single.spec.spreadDeg, 120);
    // Stable: encoding the decoded event gives the same file.
    expect(codec.encode(back), text);
  });

  test('groups skip members that are not in the patch', () {
    final json = codec.toJson(sampleEvent());
    (json['groups'] as List).first['fixtures'] = ['beam-1', 'gone', 'par-1'];
    expect(codec.fromJson(json).groups.single.fixtureIds, ['beam-1', 'par-1']);
  });

  test('an event without groups has no groups key', () {
    final json = codec.toJson(ShowEvent());
    expect(json.containsKey('groups'), isFalse);
    expect(codec.fromJson(json).groups, isEmpty);
  });

  test('writes a self-describing header', () {
    final json = jsonDecode(codec.encode(sampleEvent())) as Map;
    expect(json['format'], 'djrizzdmx.event');
    expect(json['schemaVersion'], eventSchemaVersion);
    expect(json['savedBy'], {'app': 'DJRizzDMX', 'version': '0.1.0'});
    expect(json['venue']['units'], 'm');
  });

  test('keeps fields it does not understand', () {
    final json = codec.toJson(sampleEvent())
      ..['cuelists'] = [
        {'id': 'c1'}
      ];
    final back = codec.fromJson(json);
    expect(codec.toJson(back)['cuelists'], [
      {'id': 'c1'}
    ]);
  });

  test('refuses files from a newer schema', () {
    final json = codec.toJson(sampleEvent())
      ..['schemaVersion'] = eventSchemaVersion + 1;
    expect(() => codec.fromJson(json), throwsA(isA<EventFileTooNew>()));
  });

  test('refuses things that are not event files', () {
    expect(() => codec.decode('not json'), throwsA(isA<EventFileException>()));
    expect(() => codec.decode('{"format": "something-else"}'),
        throwsA(isA<EventFileException>()));
    final json = codec.toJson(sampleEvent());
    (json['fixtures'] as List)[2] = {'id': 'x'};
    expect(
        () => codec.fromJson(json),
        throwsA(isA<EventFileException>()
            .having((e) => e.path, 'path', 'fixtures[2]')));
  });

  test('runs migrations step by step up to the current schema', () {
    // Pretend this build is schema 3 and the file is schema 1.
    final steps = <int>[];
    final codec3 = EventCodec(currentVersion: 3, migrations: {
      1: (j) {
        steps.add(1);
        return {...j, 'schemaVersion': 2, 'name': '${j['name']} (v2)'};
      },
      2: (j) {
        steps.add(2);
        return {...j, 'schemaVersion': 3};
      },
    });
    final v1 = {...codec.toJson(sampleEvent()), 'schemaVersion': 1};
    final e = codec3.fromJson(v1);
    expect(steps, [1, 2]);
    expect(e.name, endsWith('(v2)'));
    expect(codec3.toJson(e)['schemaVersion'], 3);
  });

  group('EventStore', () {
    late Directory dir;
    late EventStore store;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('djevent');
      store = EventStore(dir);
    });
    tearDown(() => dir.delete(recursive: true));

    test('saves, lists and loads', () async {
      final (saved, file) = await store.save(sampleEvent());
      expect(file.path, endsWith('.djevent'));
      expect(file.uri.pathSegments.last, startsWith('smith-wedding-oak-barn-'));
      final list = await store.list();
      expect(list.single.name, saved.name);
      expect(list.single.fixtureCount, 4);
      expect(list.single.sceneCount, 1);
      final loaded = await store.load(file);
      expect(loaded.id, saved.id);
      expect(loaded.modifiedAt, saved.modifiedAt);
    });

    test('keeps the previous version as a backup and leaves no temp file',
        () async {
      final (first, file) = await store.save(sampleEvent());
      await store.save(first.copyWith(name: 'Renamed'),
          fileName: file.uri.pathSegments.last);
      final bak = File('${file.path}.bak');
      expect((await store.load(bak)).name, first.name);
      expect((await store.load(file)).name, 'Renamed');
      expect(File('${file.path}.tmp').existsSync(), isFalse);
      expect((await store.list()).length, 1);
    });

    test('lists unreadable files with an error', () async {
      await File('${dir.path}/broken.djevent').writeAsString('{');
      final list = await store.list();
      expect(list.single.error, isNotNull);
    });

    test('autosave round trip', () async {
      expect(await store.readAutosave(), isNull);
      await store.writeAutosave(sampleEvent(),
          fileName: 'a.djevent', dirty: true);
      final a = (await store.readAutosave())!;
      expect(a.event.name, sampleEvent().name);
      expect(a.fileName, 'a.djevent');
      expect(a.dirty, isTrue);
      expect(await store.list(), isEmpty);
    });

    test('delete removes the backup too', () async {
      final (e, file) = await store.save(sampleEvent());
      await store.save(e, fileName: file.uri.pathSegments.last);
      await store.delete(file);
      expect(dir.listSync(), isEmpty);
    });
  });
}
