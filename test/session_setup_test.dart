import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/config/default_protocol_configuration.dart';
import 'package:lab_protocol_timer/models/activity_battery.dart';
import 'package:lab_protocol_timer/models/session_manifest.dart';
import 'package:lab_protocol_timer/services/compendium.dart';
import 'package:lab_protocol_timer/services/lab_redcap_service.dart';
import 'package:lab_protocol_timer/services/protocol_library.dart';
import 'package:lab_protocol_timer/setup/setup_format.dart';

const _day0 = 'da_0__visita_inici_arm_1';
const _day8 = 'da_8__visita_final_arm_1';

ActivityBattery _asset(String path) =>
    ActivityBattery.parse(File(path).readAsStringSync());

List<ActivityBattery> _builtIns() =>
    ProtocolLibrary.builtInAssets.map(_asset).toList();

Compendium _compendium() => Compendium.fromCsv(
      File('assets/compendium/compendium_2024.csv').readAsStringSync(),
    );

void main() {
  group('base protocols', () {
    final compendium = _compendium();

    test('the Compendium asset is complete', () {
      expect(compendium.entries, hasLength(1111));
    });

    for (final protocol in _builtIns()) {
      group(protocol.protocolId, () {
        test('every code exists in the 2024 Compendium with its MET', () {
          for (final a in protocol.activities.where((a) => !a.isCalibration)) {
            if (a.compendiumCode == null) continue;
            final entry = compendium.byCode(a.compendiumCode);
            expect(entry, isNotNull, reason: '${a.name}: ${a.compendiumCode}');
            expect(a.met, entry!.met, reason: a.name);
          }
        });

        test('has durations, no calibration boxes and unique sensors', () {
          expect(protocol.title, isNotNull);
          expect(protocol.study, isNotNull);
          expect(protocol.moments, isNotEmpty);
          expect(protocol.activities.every((a) => a.durationSeconds != null),
              isTrue);
          // The calibration is done before the session, from its own
          // screen (2026-11-02): no protocol has calibration activities,
          // and every sensor is downloaded and replaced for free living.
          expect(protocol.activities.any((a) => a.isCalibration), isFalse);
          // Day 0 has the free-living set (sensors used in both); day 8
          // only the laboratory one.
          final day8 = protocol.moments.any((m) => m.startsWith('da_8'));
          expect(protocol.sensors.any((s) => s.inFreeLiving), day8 ? isFalse : isTrue,
              reason: protocol.protocolId);
          final ids = protocol.sensors.map((s) => s.sensorId).toList();
          expect(ids.toSet(), hasLength(ids.length));
          expect(protocol.sensors.any((s) => s.type == 'other'), isFalse);
          for (final s in protocol.sensors) {
            expect(sensorPlacementByKey(s.placement), isNotNull,
                reason: s.sensorId);
          }
        });

        test('survives the JSON round trip', () {
          final again = ActivityBattery.parse(jsonEncode(protocol.toJson()));
          expect(again.toJson(), protocol.toJson());
        });
      });
    }

    test('RUN4HEALTH (base) day 0 follows the lab battery of 2026-11-02', () {
      final r4h = _asset('assets/protocols/run4health_base.json');
      final lab = r4h.activities.where((a) => !a.isCalibration).toList();

      expect(r4h.moments, [_day0]);
      // Activities run one after another; the session waits only where
      // the participant changes machine or place.
      expect(r4h.lapMode, isFalse);
      expect(lab.first.name, 'Tumbado en reposo');
      expect(lab.first.durationSeconds, 300);
      expect(lab.first.restingHr, isTrue);
      expect(lab.map((a) => a.name), contains('Sentado libre'));
      // No sweeping and no bags: one kettlebell in each hand.
      expect(lab.any((a) => a.name.toLowerCase().contains('barrer')), isFalse);
      expect(lab.any((a) => a.name.contains('kettlebell')), isTrue);
      // Sit-to-stand: each attempt and each minute of rest is its own step.
      final sts = lab.where((a) => a.name.startsWith('Sentarse y levantarse'));
      expect(sts, hasLength(4));
      expect(
          lab.where((a) => a.name == 'Pausa sentado').map((a) => a.durationSeconds),
          [60, 60, 60]);
      expect(lab.where((a) => a.redcap?.doneField == 'chairstand_realiza'),
          hasLength(1));
      // Waits: the first treadmill stage, the bike, the first running
      // stage and the recovery.
      // Only the start of each name: speeds and stages can change in the file.
      final waits = r4h.activities.where((a) => a.waitBefore).map((a) => a.name);
      expect(waits, [
        startsWith('Tumbado en reposo'),
        startsWith('Caminar en cinta'),
        startsWith('Bicicleta'),
        startsWith('Correr en cinta'),
        startsWith('Recuperación'),
      ]);
      // Treadmill stages follow on without preparation, so the lap pressed
      // when the treadmill starts is the start of the first stage.
      final belt = lab.where((a) => a.name.contains('en cinta')).toList();
      expect(belt, isNotEmpty);
      expect(belt.every((a) => a.prepSeconds == 0), isTrue);
      // No Cooper or 6-minute walk on day 0: running and Cooper never on
      // the same day.
      expect(lab.any((a) => a.name.contains('Cooper')), isFalse);
      expect(lab.any((a) => a.name.contains('6 minutos')), isFalse);
      expect(r4h.sync.kind, SyncKind.jump);
      expect(r4h.sync.auto, AutoSync.marked);
      for (final a in lab) {
        expect(a.instructions, isNotNull, reason: a.name);
        expect(activityAnimations, contains(a.animation), reason: a.name);
      }
      expect(r4h.sensors.map((s) => s.type), isNot(contains('senswear')));
      // SENS motion on the thigh, with its own patches (2026-11-02).
      final thigh = r4h.sensors.singleWhere((s) => s.placement == 'thigh');
      expect(thigh.type, 'sens');
      expect(thigh.connection, 'offline');
    });

    test('RUN4HEALTH (base) day 8 is short and leaves room for Cooper', () {
      final d8 = _asset('assets/protocols/run4health_day8_base.json');
      final d0 = _asset('assets/protocols/run4health_base.json');
      final lab = d8.activities.where((a) => !a.isCalibration).toList();
      expect(d8.moments, [_day8]);
      expect(d8.lapMode, isFalse);
      expect(d8.sensors.map((s) => s.sensorId), d0.sensors.map((s) => s.sensorId));
      expect(lab.first.restingHr, isTrue);
      expect(lab.any((a) => a.name.contains('en cinta')), isFalse);
      expect(lab.last.name, startsWith('Juego por parejas'));
      expect(d8.activities.any((a) => a.isCalibration), isFalse);
    });

    test('WEARGAP has a day 0 and a day 8 protocol', () {
      final all = _builtIns();
      final day0 = all.firstWhere((p) => p.protocolId == 'weargap_day0_base');
      expect(ProtocolLibrary.forMoment(day0, _day8, all)?.protocolId,
          'weargap_day8_base');
      expect(day0.sensors.where((s) => s.type == 'camera'), hasLength(3));
      expect(day0.sensors.where((s) => s.type == 'ax6'), hasLength(2));
    });
  });

  group('ProtocolLibrary', () {
    final all = _builtIns();
    final r4h = all.firstWhere((p) => p.protocolId == 'run4health_base');
    final w0 = all.firstWhere((p) => p.protocolId == 'weargap_day0_base');
    final w8 = all.firstWhere((p) => p.protocolId == 'weargap_day8_base');

    List<SessionSensor> withSerials(ActivityBattery p) => [
          for (final s in p.sensors) s.copyWith(serial: 'SN-${s.sensorId}'),
        ];

    test('keeps a protocol that applies to the visit', () {
      final r8 = all.firstWhere((p) => p.protocolId == 'run4health_day8_base');
      expect(ProtocolLibrary.forMoment(r4h, _day8, all), same(r8));
      expect(ProtocolLibrary.forMoment(r8, _day0, all), same(r4h));
      expect(ProtocolLibrary.forMoment(w8, _day0, all), same(w0));
    });

    test('the same protocol comes back as it was used', () {
      final used = r4h.copyWith(
        activities: r4h.activities.sublist(0, 3),
        sensors: withSerials(r4h),
      );
      final remembered = RememberedSetup(
        battery: used,
        eventName: _day0,
        savedAt: DateTime(2026, 10, 26, 9),
      );

      final day8 = ProtocolLibrary.applyRemembered(r4h, remembered);
      expect(day8.toJson(), used.toJson());
    });

    test('the WEARGAP closing visit keeps its sensors with day 0 serials', () {
      final remembered = RememberedSetup(
        battery: w0.copyWith(sensors: withSerials(w0)),
        eventName: _day0,
        savedAt: DateTime(2026, 10, 26, 9),
      );

      final day8 = ProtocolLibrary.applyRemembered(w8, remembered);
      expect(day8.protocolId, 'weargap_day8_base');
      expect(day8.sensors.map((s) => s.sensorId),
          w8.sensors.map((s) => s.sensorId));
      expect(
        day8.sensors.firstWhere((s) => s.sensorId == 'ax3_wd').serial,
        'SN-ax3_wd',
      );
    });

    test('remembered setups survive the JSON round trip', () {
      final remembered = RememberedSetup(
        battery: r4h,
        eventName: _day0,
        savedAt: DateTime.utc(2026, 10, 26, 9),
      );
      final again = RememberedSetup.fromJson(
        jsonDecode(jsonEncode(remembered.toJson())) as Map<String, dynamic>,
      );
      expect(again.battery.toJson(), r4h.toJson());
      expect(again.savedAt, remembered.savedAt);
    });
  });

  group('session sensors in the manifest', () {
    final start = DateTime.utc(2026, 10, 27, 8, 30);

    Map<String, dynamic> manifest(ActivityBattery battery) => jsonDecode(
          jsonEncode(buildSessionManifest(
            sessionId: 's',
            sessionStartTime: start,
            sessionEndTime: start.add(const Duration(hours: 1)),
            participants: [
              ParticipantEntry(participantId: '3', redcapEventName: _day0),
            ],
            activities: const [],
            syncWindows: const [],
            generatedFiles: const [],
            protocolConfiguration: defaultProtocolConfiguration,
            battery: battery,
          )),
        ) as Map<String, dynamic>;

    final battery = _asset('test/fixtures/run4health_base_v2.json').copyWith(
      sensors: [
        const SessionSensor(
          sensorId: 'ax3_wnd',
          type: 'ax3',
          placement: 'wrist',
          dominance: 'non_dominant',
          side: 'left',
          serial: '41234',
          samplingRateHz: 100,
          rangeG: 8,
        ),
        const SessionSensor(
          sensorId: 'sens_thigh',
          type: 'sens',
          placement: 'thigh',
          use: SensorUse.both,
          freeLivingSerial: 'S9',
        ),
        const SessionSensor(
          sensorId: 'ax6_home',
          type: 'ax6',
          placement: 'shoe',
          use: SensorUse.freeLiving,
          freeLivingSerial: 'H1',
        ),
        const SessionSensor(
          sensorId: 'polar_h10',
          type: 'polar_h10',
          placement: 'chest',
          serial: 'A1B2C3',
        ),
        const SessionSensor(
            sensorId: 'cam_room', type: 'camera', placement: 'room'),
      ],
    );

    test('offline sensors carry type, placement, serial and settings', () {
      final ax3 =
          manifest(battery)['sensors']['ax3_wnd'] as Map<String, dynamic>;
      expect(ax3, {
        'present': true,
        'timestamp_domain': 'device_clock_local',
        'device_name': 'Axivity AX3',
        'placement': 'wrist',
        'connection': 'offline',
        'device_type': 'ax3',
        'dominance': 'non_dominant',
        'side': 'left',
        'placement_label': 'Muñeca no dominante, izquierda',
        'serial': '41234',
        'sampling_rate_hz': 100.0,
        'range_g': 8.0,
      });
      final sens = manifest(battery)['sensors']['sens_thigh'];
      expect(sens['use'], 'both');
      expect(sens['free_living_serial'], 'S9');
      // A device only for the free-living days is not in the session.
      expect((manifest(battery)['sensors'] as Map).containsKey('ax6_home'), isFalse);
      final home = (manifest(battery)['free_living_devices'] as List).single;
      expect(home['sensor_id'], 'ax6_home');
      expect(home['free_living_serial'], 'H1');
      expect(home['use'], 'free_living');
    });

    test('the H10 keeps its live entry and gains the serial', () {
      final sensors = manifest(battery)['sensors'] as Map<String, dynamic>;
      expect(sensors.keys.where((k) => k.contains('h10')), ['polar_h10']);
      expect(sensors['polar_h10']['connection'], 'live');
      expect(sensors['polar_h10']['timestamp_domain'], 'native_plus_host_utc');
      expect(sensors['polar_h10']['serial'], 'A1B2C3');
    });

    test('cameras go under video, not sensors', () {
      final m = manifest(battery);
      expect((m['sensors'] as Map).containsKey('cam_room'), isFalse);
      expect(m['video']['cameras'], [
        {
          'camera_id': 'cam_room',
          'placement': 'room',
          'device_type': 'camera',
          'placement_label': 'Fija en la sala',
        },
      ]);
    });

    test('protocol files with offline_sensors still load', () {
      final legacy = ActivityBattery.parse(jsonEncode({
        'protocol_id': 'old',
        'activities': [
          {'name': 'A'},
        ],
        'offline_sensors': [
          {
            'sensor_id': 'ax3_wrist_nd',
            'device_name': 'Axivity AX3',
            'placement': 'non-dominant wrist',
            'timestamp_domain': 'device_clock_local',
          },
        ],
      }));
      final ax3 = manifest(legacy)['sensors']['ax3_wrist_nd'] as Map;
      expect(ax3.keys, {
        'present',
        'timestamp_domain',
        'device_name',
        'placement',
        'connection',
      });
      expect(ax3['placement'], 'non-dominant wrist');
    });

    test('rejects repeated sensor IDs and unknown types', () {
      expect(
        () => ActivityBattery.parse(jsonEncode({
          'protocol_id': 'x',
          'activities': [
            {'name': 'A'},
          ],
          'sensors': [
            {'sensor_id': 's', 'type': 'ax3'},
            {'sensor_id': 's', 'type': 'ax6'},
          ],
        })),
        throwsFormatException,
      );
      expect(
        () => SessionSensor.fromJson({'sensor_id': 's', 'type': 'actigraph'}),
        throwsFormatException,
      );
      expect(
        () => SessionSensor.fromJson(
            {'sensor_id': 's', 'type': 'ax3', 'side': 'up'}),
        throwsFormatException,
      );
    });

    test('suggests IDs from type, placement, dominance and side', () {
      expect(SessionSensor.suggestId('ax3', 'wrist', dominance: 'dominant'),
          'ax3_wd');
      expect(
          SessionSensor.suggestId('ax3', 'wrist',
              dominance: 'non_dominant', side: 'right'),
          'ax3_wnd_r');
      expect(SessionSensor.suggestId('ax3', 'wrist'), 'ax3_wrist');
      expect(
          SessionSensor.suggestId('ax6', 'shoe', side: 'left'), 'ax6_shoe_l');
      expect(SessionSensor.suggestId('actigraph_gt3x', 'hip', side: 'right'),
          'gt3x_hip_r');
      expect(
          SessionSensor.suggestId('geneactiv', 'thigh', dominance: 'dominant'),
          'geneactiv_thigh_d');
      expect(SessionSensor.suggestId('polar_h10', 'chest'), 'polar_h10_chest');
      expect(
        SessionSensor.suggestId('camera', 'room',
            taken: ['cam_room', 'cam_room_2']),
        'cam_room_3',
      );
    });

    test(
        'dominance and side are optional everywhere and old placement keys still load',
        () {
      final h10 = SessionSensor.fromJson(
          {'sensor_id': 'h', 'type': 'polar_h10', 'placement': 'chest'});
      expect(
          [h10.dominance, h10.side, h10.placementLabel], [null, null, 'Pecho']);

      final old = SessionSensor.fromJson(
          {'sensor_id': 'a', 'type': 'ax3', 'placement': 'wrist_dominant'});
      expect([old.placement, old.dominance, old.side],
          ['wrist', 'dominant', null]);
      final shoe = SessionSensor.fromJson(
          {'sensor_id': 'b', 'type': 'ax6', 'placement': 'shoe_right'});
      expect([shoe.placement, shoe.side, shoe.placementLabel],
          ['shoe', 'right', 'Calzado, derecha']);
      expect(old.redcapLocationCode, '2');
      expect(shoe.redcapLocationCode, '6');
      expect(
          const SessionSensor(sensorId: 'w', type: 'ax3', placement: 'wrist')
              .redcapLocationCode,
          '10');

      final roundTrip = SessionSensor.fromJson(
        const SessionSensor(
                sensorId: 'g',
                type: 'geneactiv',
                placement: 'ankle',
                dominance: 'dominant',
                side: 'left')
            .toJson(),
      );
      expect([roundTrip.type, roundTrip.dominance, roundTrip.side],
          ['geneactiv', 'dominant', 'left']);
      expect(sensorTypeByKey('actigraph_gt3x').label, 'ActiGraph GT3X');
      expect(sensorTypeByKey('geneactiv').label, 'GENEActiv');
    });
  });

  group('calibration box segments', () {
    final start = DateTime.utc(2026, 10, 27, 8, 30);
    final participants = [
      ParticipantEntry(participantId: '3', redcapEventName: _day0),
    ];

    ActivityLog log(int index,
            {String kind = 'activity', int? labIndex, double? met}) =>
        ActivityLog(
          activityIndex: index,
          activityStartTime: start.add(Duration(minutes: 10 * index)),
          activityEndTime: start.add(Duration(minutes: 10 * index + 5)),
          durationSeconds: 300,
          activityName: kind == 'calibration' ? 'Caja' : 'Actividad $index',
          activityKind: kind,
          labIndex: labIndex,
          met: met,
        );

    final activities = [
      log(1, kind: 'calibration'),
      log(2, labIndex: 1, met: 1.0),
      log(3, labIndex: 2, met: 7.5),
      log(4, kind: 'calibration'),
    ];

    test('fill ws_calib_* and stay out of lab_activity', () {
      final records = LabRedCapService.buildLabActivityRecords(
        participants: participants,
        sessionId: 's',
        protocolId: 'run4health_base',
        activities: activities,
      );

      expect(records, hasLength(3));
      expect(records.first['ws_calibration'], '1');
      expect(
          records.first['ws_calib_start'],
          LabRedCapService.formatRedcapDateTime(
              activities.first.activityStartTime));
      expect(records[1]['la_order'], '1');
      expect(records[1]['la_mets'], '1.0');
      expect(records[2]['la_mets'], '7.5');
    });

    test('do not take an act_N slot in protocol_feasibility', () {
      final record = LabRedCapService.buildFlatProtocolRecords(
        participants: participants,
        sessionStartTime: start,
        sessionEndTime: start.add(const Duration(hours: 1)),
        activities: activities,
        totalProtocolSeconds: 3600,
        totalActivitySeconds: 600,
        totalTransitionSeconds: 3000,
        totalStations: 2,
      ).single;

      expect(
          record['act_1_start_time'],
          LabRedCapService.formatRedcapDateTime(
              activities[1].activityStartTime));
      expect(record.containsKey('act_3_start_time'), isFalse);
    });

    test('kind, MET and position survive the local backup', () {
      for (final a in activities) {
        final again = ActivityLog.fromJson(
          jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>,
        );
        expect(again.toJson(), a.toJson());
        expect(again.isCalibration, a.isCalibration);
      }
    });

    test('battery activities read kind, MET and phase overrides', () {
      final a = BatteryActivity.fromJson({
        'name': 'Caja',
        'kind': 'calibration',
        'duration_seconds': 360,
        'prep_seconds': 120,
        'post_seconds': 0,
        'faces': 6,
      });
      expect(a.isCalibration, isTrue);
      expect(a.prepSeconds, 120);
      expect(a.postSeconds, 0);
      expect(BatteryActivity.fromJson(a.toJson()).toJson(), a.toJson());
      expect(
        () => BatteryActivity.fromJson({'name': 'A', 'kind': 'pause'}),
        throwsFormatException,
      );
      expect(
        () => BatteryActivity.fromJson({'name': 'A', 'met': 0}),
        throwsFormatException,
      );
    });
  });

  group('editor helpers', () {
    test('read durations as seconds or m:ss', () {
      expect(parseSeconds('90'), 90);
      expect(parseSeconds('4:00'), 240);
      expect(parseSeconds('1:00:00'), 3600);
      expect(parseSeconds(''), isNull);
      expect(parseSeconds('4 min'), isNull);
      expect(formatSeconds(240), '4:00');
      expect(formatSeconds(3725), '1:02:05');
    });

    test('make protocol IDs from names', () {
      expect(protocolIdFromName('RUN4HEALTH v2 (piloto)'),
          'custom_run4health_v2_piloto');
      expect(protocolIdFromName('Batería días'), 'custom_bateria_dias');
      expect(protocolIdFromName('  '), 'custom_protocolo');
    });

    test('Compendium search ignores accents, case and word order', () {
      final c = _compendium();
      expect(c.search('BICICLETA estatica 50').map((e) => e.code),
          contains('01214'));
      expect(c.search('escaleras subir').map((e) => e.code), contains('17131'));
      expect(c.byCode('07011')?.met, 1.0);
    });
  });
}
