import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/activity_battery.dart';
import '../models/participant_code.dart';
import '../session/session_store.dart';
import 'lab_redcap_service.dart';

/// Session setup remembered for a participant, so that the closing visit
/// reuses the sensors (and serials) of the first one.
class RememberedSetup {
  final ActivityBattery battery;
  final String eventName;
  final DateTime savedAt;

  const RememberedSetup({
    required this.battery,
    required this.eventName,
    required this.savedAt,
  });

  Map<String, dynamic> toJson() => {
        'battery': battery.toJson(),
        'event_name': eventName,
        'saved_at': savedAt.toUtc().toIso8601String(),
      };

  factory RememberedSetup.fromJson(Map<String, dynamic> json) =>
      RememberedSetup(
        battery: ActivityBattery.fromJson(
          Map<String, dynamic>.from(json['battery'] as Map),
        ),
        eventName: json['event_name'] as String,
        savedAt: DateTime.parse(json['saved_at'] as String),
      );
}

/// Base protocols bundled with the app, protocols saved on this computer and
/// the last setup of each participant.
class ProtocolLibrary {
  static const builtInAssets = [
    // Each visit's own protocol first: forMoment takes the first protocol of
    // the study that names the visit.
    'assets/protocols/run4health_base.json',
    'assets/protocols/run4health_day8_base.json',
    'assets/protocols/run4health_demo.json',
    'assets/protocols/weargap_day0_base.json',
    'assets/protocols/weargap_day8_base.json',
  ];

  static const _customKey = 'custom_protocols';
  static const _rememberedKey = 'remembered_setups';
  static const _lastProtocolKey = 'last_protocol_id';

  static Future<List<ActivityBattery>> loadBuiltIns([AssetBundle? bundle]) async {
    final source = bundle ?? rootBundle;
    return [
      for (final path in builtInAssets)
        ActivityBattery.parse(await source.loadString(path)),
    ];
  }

  /// Protocols saved with "Guardar como protocolo", by `protocol_id`.
  static Future<List<ActivityBattery>> loadCustom() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_customKey);
    if (raw == null) return [];
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final protocols = <ActivityBattery>[];
    for (final value in decoded.values) {
      try {
        protocols.add(
          ActivityBattery.fromJson(Map<String, dynamic>.from(value as Map)),
        );
      } on FormatException {
        // A protocol saved by a newer version: skip it rather than lose all.
      }
    }
    return protocols;
  }

  static Future<void> saveCustom(ActivityBattery battery) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_customKey);
    final all = raw == null
        ? <String, dynamic>{}
        : jsonDecode(raw) as Map<String, dynamic>;
    all[battery.protocolId] = battery.toJson();
    await prefs.setString(_customKey, jsonEncode(all));
  }

  static Future<void> deleteCustom(String protocolId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_customKey);
    if (raw == null) return;
    final all = jsonDecode(raw) as Map<String, dynamic>..remove(protocolId);
    await prefs.setString(_customKey, jsonEncode(all));
  }

  /// Setups of every participant, by participant code.
  ///
  /// A setup kept by a version before 1.5.7 is under the ID as it was typed
  /// then (`8`, `R4H_8`). It is also given under the code that ID stands
  /// for in the study of its protocol (`R4H008`), so the closing visit of a
  /// participant who started with one of those versions still gets their
  /// serials back; of two setups of one code, the last one saved.
  static Future<Map<String, RememberedSetup>> loadRemembered() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_rememberedKey);
    if (raw == null) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final setups = <String, RememberedSetup>{};
    decoded.forEach((id, value) {
      try {
        setups[id] =
            RememberedSetup.fromJson(Map<String, dynamic>.from(value as Map));
      } on Object {
        // Ignore entries that no longer parse.
      }
    });
    final byCode = <String, RememberedSetup>{};
    setups.forEach((id, setup) {
      final code = ParticipantCode.normalize(id, SessionStore.studyCode(setup.battery.study));
      final other = byCode[code];
      if (other == null || setup.savedAt.isAfter(other.savedAt)) byCode[code] = setup;
    });
    return {...setups, ...byCode};
  }

  /// Keeps the setup of each participant: [battery] with that participant's
  /// own sensors (their serials) in place of the layout's, so the closing
  /// visit gets them back.
  static Future<void> remember(
    Iterable<ParticipantEntry> participants,
    ActivityBattery battery,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_rememberedKey);
    final all = raw == null
        ? <String, dynamic>{}
        : jsonDecode(raw) as Map<String, dynamic>;
    final now = DateTime.now();
    for (final p in participants) {
      final own = p.sensors.isEmpty
          ? battery
          : battery.copyWith(sensors: [
              ...p.sensorsOr(battery.sensors),
              for (final sensor in battery.sensors)
                if (sensor.connection == 'video') sensor,
            ]);
      all[p.participantId] = RememberedSetup(
        battery: own,
        eventName: p.redcapEventName,
        savedAt: now,
      ).toJson();
    }
    await prefs.setString(_rememberedKey, jsonEncode(all));
    await prefs.setString(_lastProtocolKey, battery.protocolId);
  }

  static Future<String?> lastProtocolId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastProtocolKey);
  }

  /// Protocol to use when the visit changes to [moment]: [current] if it
  /// applies, otherwise one of the same study meant for that visit.
  static ActivityBattery? forMoment(
    ActivityBattery current,
    String moment,
    List<ActivityBattery> available,
  ) {
    if (current.appliesTo(moment)) return current;
    if (current.study == null) return null;
    for (final candidate in available) {
      if (candidate.study == current.study &&
          candidate.moments.contains(moment)) {
        return candidate;
      }
    }
    return null;
  }

  /// Setup for a participant who already has [remembered]: the same
  /// protocol comes back as it was used (activities and sensors); another
  /// protocol (e.g. the closing visit of WEARGAP) keeps its own sensor list,
  /// with the serial, sampling rate and range of the sensors with the same
  /// ID.
  static ActivityBattery applyRemembered(
    ActivityBattery protocol,
    RememberedSetup remembered,
  ) {
    if (remembered.battery.protocolId == protocol.protocolId) {
      return remembered.battery;
    }
    return carrySensorDetails(protocol, remembered.battery.sensors);
  }

  /// [protocol] with the serial, sampling rate and range of the sensors of
  /// [previous] that have the same ID and type.
  static ActivityBattery carrySensorDetails(
    ActivityBattery protocol,
    List<SessionSensor> previous,
  ) {
    final byId = {for (final s in previous) s.sensorId: s};
    return protocol.copyWith(
      sensors: [
        for (final sensor in protocol.sensors)
          if (byId[sensor.sensorId] case final old?
              when old.type == sensor.type && old.hasSerial)
            sensor.copyWith(
              serial: old.serial,
              samplingRateHz: old.samplingRateHz,
              rangeG: old.rangeG,
            )
          else
            sensor,
      ],
    );
  }
}
