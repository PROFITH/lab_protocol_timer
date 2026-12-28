import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One unit of the visit plan study_hub prepared.
class StudyHubUnit {
  /// The sensor ID of the protocol (`ax6_ankle_l`).
  final String sensorId;

  /// `lab` or `free_living`.
  final String period;
  final String serial;
  final bool initialized;

  const StudyHubUnit({required this.sensorId, required this.period, this.serial = '', this.initialized = false});

  bool get isLab => period != 'free_living';
}

/// What study_hub sends when it opens LPT for a participant's visit: the
/// participant code, the visit, the protocol, the sessions folder and the
/// serial number of each unit, so nothing is typed twice.
///
/// study_hub writes it to a file and passes its path in the environment
/// variable [envVariable]; it is read once, by the main window.
class StudyHubLaunch {
  static const envVariable = 'STUDY_HUB_LAUNCH';

  final String participant;
  final String? redcapEvent;
  final String? protocolId;
  final String? visitLabel;
  final String? dataRoot;
  final List<StudyHubUnit> units;

  const StudyHubLaunch({
    required this.participant,
    this.redcapEvent,
    this.protocolId,
    this.visitLabel,
    this.dataRoot,
    this.units = const [],
  });

  static StudyHubLaunch? _pending;
  static bool _read = false;

  /// The launch of this start, once: after it is taken, null.
  static StudyHubLaunch? take() {
    if (!_read) {
      _read = true;
      _pending = fromEnvironment(Platform.environment);
    }
    final p = _pending;
    _pending = null;
    return p;
  }

  @visibleForTesting
  static void setForTests(StudyHubLaunch? launch) {
    _read = true;
    _pending = launch;
  }

  static StudyHubLaunch? fromEnvironment(Map<String, String> env) {
    final path = env[envVariable]?.trim() ?? '';
    if (path.isEmpty) return null;
    try {
      final launch = parse(File(path).readAsStringSync());
      debugPrint('[STUDY_HUB] ${launch.participant} · ${launch.redcapEvent} · ${launch.units.length} unidades');
      return launch;
    } on Object catch (e) {
      debugPrint('[STUDY_HUB] No se pudo leer $path: $e');
      return null;
    }
  }

  static StudyHubLaunch parse(String text) {
    final data = jsonDecode(text);
    if (data is! Map || (data['participant']?.toString() ?? '').trim().isEmpty) {
      throw const FormatException('Sin participante.');
    }
    String? opt(String key) {
      final v = data[key]?.toString().trim() ?? '';
      return v.isEmpty ? null : v;
    }

    return StudyHubLaunch(
      participant: data['participant'].toString().trim(),
      redcapEvent: opt('redcap_event'),
      protocolId: opt('lpt_protocol'),
      visitLabel: opt('visit_label'),
      dataRoot: opt('data_root'),
      units: [
        for (final u in data['units'] as List? ?? const [])
          if (u is Map && (u['slot']?.toString() ?? '').isNotEmpty)
            StudyHubUnit(
              sensorId: u['slot'].toString(),
              period: u['period']?.toString() ?? 'lab',
              serial: u['serial']?.toString().trim() ?? '',
              initialized: u['initialized_at'] != null && u['initialized_at'].toString().isNotEmpty,
            ),
      ],
    );
  }
}
