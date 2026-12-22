import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ble_search_report.dart';
import '../session/session_controller.dart';
import '../ui/app_theme.dart';
import '../windows/window_messages.dart';
import 'ble_search_view.dart';

/// How a live device (Polar) of the session is linked, as the Research
/// Monitor tells the waiting room.
class LiveDeviceState {
  const LiveDeviceState({
    required this.deviceId,
    required this.sensorId,
    this.participantId,
    required this.state,
    this.message = '',
    this.name,
    this.hr = 0,
    this.missing = const [],
    this.problem,
    this.pairing,
  });

  final String deviceId;
  final String sensorId;
  final String? participantId;

  /// `disconnected`, `connecting`, `pairing`, `configuring`, `connected`,
  /// `reconnecting` or `error`.
  final String state;
  final String message;
  final String? name;
  final int hr;

  /// Signals of a connected device that should be arriving and are not
  /// («ACC», «PPG»).
  final List<String> missing;

  /// Why they are not, in words for the evaluator; null when the monitor
  /// does not know.
  final String? problem;

  /// `notPaired`, `refused` or `refusedGaveUp` while Windows holds those
  /// signals back until the sensor is paired; null otherwise.
  final String? pairing;

  bool get connected => state == 'connected';

  /// Connected and sending everything its sheet lists. A Verity Sense that
  /// Windows has not paired is connected and gives only its heart rate.
  bool get ready => connected && missing.isEmpty;
  bool get busy => const {'connecting', 'pairing', 'configuring', 'reconnecting'}.contains(state);

  static LiveDeviceState? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['device_id']?.toString();
    final sensor = json['sensor_id']?.toString();
    if (id == null || sensor == null) return null;
    return LiveDeviceState(
      deviceId: id,
      sensorId: sensor,
      participantId: json['participant_id']?.toString(),
      state: json['state']?.toString() ?? 'disconnected',
      message: json['message']?.toString() ?? '',
      name: json['name']?.toString(),
      hr: (json['hr'] as num?)?.toInt() ?? 0,
      missing: [
        if (json['missing'] case final List list)
          for (final signal in list) signal.toString(),
      ],
      problem: json['problem']?.toString(),
      pairing: json['pairing']?.toString(),
    );
  }

  /// The devices the monitor has; null when it does not answer.
  static Future<List<LiveDeviceState>?> query(MonitorLink monitor) async {
    final answer = await monitor.send(WindowMessages.liveDevices);
    if (answer is! List) return null;
    return [
      for (final d in answer)
        if (fromJson(d) case final state?) state,
    ];
  }
}

/// Searches the Bluetooth for [device] through the monitor and links the
/// unit chosen. Returns the monitor's message, or null when closed.
Future<String?> showLiveConnectDialog(
  BuildContext context, {
  required MonitorLink monitor,
  required String deviceId,
  required String title,
}) {
  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _LiveConnectDialog(monitor: monitor, deviceId: deviceId, title: title),
  );
}

class _LiveConnectDialog extends StatefulWidget {
  const _LiveConnectDialog({required this.monitor, required this.deviceId, required this.title});

  final MonitorLink monitor;
  final String deviceId;
  final String title;

  @override
  State<_LiveConnectDialog> createState() => _LiveConnectDialogState();
}

class _LiveConnectDialogState extends State<_LiveConnectDialog> {
  BleSearchReport _report = const BleSearchReport();
  Timer? _poll;
  String? _connecting;

  /// The monitor is searching for this dialog: it has to be told to stop.
  bool _searching = false;

  @override
  void initState() {
    super.initState();
    _searching = true;
    unawaited(_scan('start'));
    _poll = Timer.periodic(const Duration(milliseconds: 700), (_) => unawaited(_scan('results')));
  }

  @override
  void dispose() {
    _poll?.cancel();
    // Closed by something other than its buttons: the search of the monitor
    // must not be left running.
    if (_searching) {
      unawaited(widget.monitor.send(WindowMessages.liveScan, {'device_id': widget.deviceId, 'action': 'stop'}));
    }
    super.dispose();
  }

  Future<void> _scan(String action) async {
    final answer = await widget.monitor.send(WindowMessages.liveScan, {
      'device_id': widget.deviceId,
      'action': action,
    });
    if (!mounted || _connecting != null || (answer is! Map && answer is! List)) return;
    setState(() => _report = BleSearchReport.fromJson(answer));
  }

  Future<void> _close() async {
    _poll?.cancel();
    _searching = false;
    await widget.monitor.send(WindowMessages.liveScan, {'device_id': widget.deviceId, 'action': 'stop'});
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _link(BleSearchEntry unit) async {
    _poll?.cancel();
    // Linking ends the search of this dialog on the monitor's side.
    _searching = false;
    setState(() => _connecting = unit.name);
    final answer = await widget.monitor.send(WindowMessages.liveConnect, {
      'device_id': widget.deviceId,
      'ble_id': unit.id,
    });
    if (!mounted) return;
    final message = answer is Map ? answer['message']?.toString() : null;
    Navigator.of(context).pop(message ?? 'El monitor no respondió');
  }

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final Widget body;
    if (_connecting != null) {
      body = Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          CircularProgressIndicator(color: pal.accent),
          const SizedBox(height: 16),
          Text('Conectando con $_connecting…', style: TextStyle(color: pal.on70)),
          const SizedBox(height: 6),
          Text('Puede tardar hasta un minuto.', style: TextStyle(color: pal.on38, fontSize: 12)),
        ]),
      );
    } else {
      body = BleSearchView(report: _report, onLink: _link);
    }
    return AlertDialog(
      backgroundColor: pal.surface,
      title: Row(children: [
        Icon(Icons.bluetooth_searching_rounded, color: pal.accent),
        const SizedBox(width: 10),
        Expanded(child: Text('Conectar ${widget.title}')),
      ]),
      content: SizedBox(
        width: BleSearchView.contentSize.width,
        height: BleSearchView.contentSize.height,
        child: body,
      ),
      actions: [
        if (_connecting == null) TextButton(onPressed: _close, child: const Text('Cerrar')),
      ],
    );
  }
}
