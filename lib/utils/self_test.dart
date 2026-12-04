import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/default_protocol_configuration.dart';
import '../services/lab_redcap_service.dart';
import '../services/protocol_library.dart';
import '../setup/live_connect_dialog.dart';
import '../windows/research_monitor_bridge.dart';

/// `LPT_SELFTEST=1`: opens the Research Monitor with RUN4HEALTH (base) as
/// «Preparar sesión» does, asks it for its devices every second like the
/// waiting room, and quits. Used by CI to catch crashes on Windows.
bool get selfTestRequested => !kIsWeb && Platform.environment['LPT_SELFTEST'] == '1';

Future<void> runSelfTest(Future<void> Function(dynamic configuration) open) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  debugPrint('[SELFTEST] Inicio');
  final builtIns = await ProtocolLibrary.loadBuiltIns();
  final battery = builtIns.firstWhere((b) => b.protocolId == 'run4health_base');
  final configuration = protocolConfigurationFor(battery, [
    ParticipantEntry(participantId: 'R4H_99', redcapEventName: 'da_0__visita_inici_arm_1'),
  ]);
  debugPrint('[SELFTEST] Abriendo el Research Monitor...');
  await open(configuration);
  debugPrint('[SELFTEST] Research Monitor abierto');
  for (var i = 0; i < 30; i++) {
    final live = await LiveDeviceState.query(ResearchMonitorBridge.instance);
    debugPrint('[SELFTEST] t=${i}s dispositivos=${live?.length}');
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  debugPrint('[SELFTEST] OK');
  exit(0);
}
