import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../config/default_protocol_configuration.dart';
import '../services/lab_redcap_service.dart';
import '../services/protocol_library.dart';
import '../setup/live_connect_dialog.dart';
import '../windows/research_monitor_bridge.dart';

/// `LPT_SELFTEST=1`: opens the Research Monitor with RUN4HEALTH (base) as
/// «Preparar sesión» does, keeps both windows drawing for 30 s while it asks
/// the monitor for its devices every second like the waiting room, and
/// closes the app. Used by the release workflow and on a laboratory computer
/// to catch a build that closes when the monitor opens.
///
/// Both windows must draw at the same time: the builds made with Flutter
/// 3.50 (v1.4.3 to v1.5.3) closed while the monitor drew its first frames
/// and the participant window was drawing too, and a test that left the
/// participant window still passed with them.
bool get selfTestRequested => !kIsWeb && Platform.environment['LPT_SELFTEST'] == '1';

/// How long both windows are kept drawing: 30 s, or `LPT_SELFTEST_SECONDS`.
int get _seconds => int.tryParse(Platform.environment['LPT_SELFTEST_SECONDS'] ?? '') ?? 30;

int _frames = 0;

/// Counts the frames this window draws during the self-test and writes the
/// count to the log every 5 s (`[SELFTEST] fotogramas=…`, with the window).
void countSelfTestFrames() {
  SchedulerBinding.instance.addTimingsCallback((timings) => _frames += timings.length);
  Timer.periodic(const Duration(seconds: 5), (_) => debugPrint('[SELFTEST] fotogramas=$_frames'));
}

/// Keeps a window drawing on every frame during the self-test, over
/// whatever it shows.
class SelfTestOverlay extends StatelessWidget {
  const SelfTestOverlay({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        child,
        const Positioned.fill(
          child: IgnorePointer(
            child: ColoredBox(
              color: Color(0x99000000),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(width: 96, height: 96, child: CircularProgressIndicator(strokeWidth: 8)),
                    SizedBox(height: 24),
                    SizedBox(width: 360, child: LinearProgressIndicator(minHeight: 8)),
                    SizedBox(height: 24),
                    Text(
                      'Autoprueba en curso: no toques nada, se cierra sola',
                      textDirection: TextDirection.ltr,
                      style: TextStyle(color: Color(0xFFFFFFFF), fontSize: 20, decoration: TextDecoration.none),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Runs the self-test from the participant window: [open] opens the
/// Research Monitor and [close] closes the app as the evaluator would.
Future<void> runSelfTest({
  required Future<void> Function(dynamic configuration) open,
  required Future<void> Function() close,
}) async {
  await Future<void>.delayed(const Duration(seconds: 3));
  debugPrint('[SELFTEST] Inicio');
  final builtIns = await ProtocolLibrary.loadBuiltIns();
  final battery = builtIns.firstWhere((b) => b.protocolId == 'run4health_base');
  final configuration = protocolConfigurationFor(battery, [
    ParticipantEntry(participantId: 'R4H099', redcapEventName: 'da_0__visita_inici_arm_1'),
  ]);
  debugPrint('[SELFTEST] Abriendo el Research Monitor...');
  await open(configuration);
  debugPrint('[SELFTEST] Research Monitor abierto');
  var answered = false;
  for (var i = 0; i < _seconds; i++) {
    final live = await LiveDeviceState.query(ResearchMonitorBridge.instance);
    answered = live != null;
    debugPrint('[SELFTEST] t=${i}s dispositivos=${live?.length}');
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  debugPrint('[SELFTEST] fotogramas=$_frames');
  if (!answered) {
    debugPrint('[SELFTEST] FALLO: el Research Monitor no responde');
    exit(1);
  }
  debugPrint('[SELFTEST] OK');
  // Out through the app's own way of closing, which must end the process
  // with code 0; if it hangs, by force and with an error code.
  unawaited(close());
  await Future<void>.delayed(const Duration(seconds: 20));
  debugPrint('[SELFTEST] La aplicación no se cerró sola');
  exit(2);
}
