import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:universal_ble/universal_ble.dart';

/// What the Bluetooth of the computer does for a search. A seam, so the
/// search can be tested without a radio.
abstract class BleScanPlatform {
  /// Every advertisement the plugin passes on.
  Stream<BleDevice> get results;

  Future<void> start();

  Future<void> stop();

  /// Bluetooth LE devices that Windows already holds connected (by this app
  /// or any other): they do not advertise, so a search never sees them.
  Future<List<BleDevice>> systemDevices();
}

class UniversalBleScanPlatform implements BleScanPlatform {
  const UniversalBleScanPlatform();

  @override
  Stream<BleDevice> get results => UniversalBle.scanStream;

  @override
  Future<void> start() => UniversalBle.startScan();

  @override
  Future<void> stop() => UniversalBle.stopScan();

  @override
  Future<List<BleDevice>> systemDevices() =>
      UniversalBle.getSystemDevices(timeout: const Duration(seconds: 5));
}

/// A unit the search has seen.
class SeenBleDevice {
  SeenBleDevice({
    required this.device,
    required this.name,
    required this.rssi,
    required this.firstSeen,
    required this.lastSeen,
    this.system = false,
  });

  /// As the plugin gave it last; this is what a connection takes.
  BleDevice device;

  /// The longest name it has advertised, '' when none yet.
  String name;

  /// Signal of the last advertisement, in dBm; null when Windows had it
  /// connected and it was never heard.
  int? rssi;

  DateTime firstSeen;
  DateTime lastSeen;

  /// When its last advertisement was heard; null when Windows had it
  /// connected and it was never heard.
  DateTime? lastHeard;

  /// Windows holds it connected.
  bool system;

  String get id => device.deviceId;
}

/// The search as the windows show it.
@immutable
class BleScanState {
  const BleScanState({
    this.devices = const [],
    this.active = false,
    this.paused = false,
    this.error,
    this.since,
    this.pausedFor = Duration.zero,
  });

  final List<SeenBleDevice> devices;

  /// Someone is searching.
  final bool active;

  /// The radio is left to a connection in progress.
  final bool paused;

  /// Why the search could not start, in words for the evaluator.
  final String? error;

  /// When this search began.
  final DateTime? since;

  /// Time of this search spent paused, so far.
  final Duration pausedFor;

  /// How long the radio has really been listening at [now].
  Duration listeningFor(DateTime now) {
    final start = since;
    if (start == null) return Duration.zero;
    final total = now.difference(start) - pausedFor;
    return total.isNegative ? Duration.zero : total;
  }
}

/// Keeps a search alive until [release].
class BleScanLease {
  BleScanLease._(this._scanner, this.owner);

  final BleScanner _scanner;
  final String owner;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _scanner._release(this);
  }
}

/// The one Bluetooth search of the app.
///
/// Until v1.5.5 each Polar sensor of the session started and stopped the
/// search of the plugin, which is a single one for the whole app: linking
/// the Verity Sense (and every reconnection attempt of it) stopped the
/// search the evaluator had open for the H10, which then showed «Buscando…»
/// for ever. Here the search belongs to nobody: it runs while someone holds
/// a [BleScanLease], a connection only pauses it, and it says what it sees.
///
/// The Windows plugin passes on the first advertisement of each device and
/// then almost none (it only repeats one that carries less than what it
/// has cached, and it never passes a device whose first packet heard was
/// not connectable). So the search is started again every [restartEvery]:
/// each start is a new chance for every device, and it tells which ones are
/// still there.
class BleScanner extends ChangeNotifier {
  BleScanner({
    BleScanPlatform platform = const UniversalBleScanPlatform(),
    this.restartEvery = const Duration(seconds: 10),
    this.forgetAfter = const Duration(seconds: 35),
    DateTime Function()? clock,
  })  : _platform = platform,
        _now = clock ?? DateTime.now;

  /// The search every window and sensor of the app shares.
  static BleScanner instance = BleScanner();

  final BleScanPlatform _platform;
  final Duration restartEvery;
  final Duration forgetAfter;
  final DateTime Function() _now;

  final Set<BleScanLease> _leases = {};
  final Map<String, SeenBleDevice> _seen = {};
  StreamSubscription<BleDevice>? _results;
  Timer? _restartTimer;
  Timer? _notifyTimer;

  int _pauses = 0;
  bool _radioOn = false;
  String? _error;
  DateTime? _since;
  DateTime? _pausedAt;
  Duration _pausedFor = Duration.zero;
  int _starts = 0;

  /// Native calls run one after another, in the order they were asked for.
  /// A plain list (not a chain of futures): nothing here outlives the call
  /// that asked for it.
  final List<Future<void> Function()> _queue = [];
  bool _draining = false;
  Completer<void>? _idle;

  bool get active => _leases.isNotEmpty;
  bool get paused => _pauses > 0;

  BleScanState get state {
    final now = _now();
    final pausedAt = _pausedAt;
    return BleScanState(
      devices: _seen.values.toList(growable: false),
      active: active,
      paused: active && paused,
      error: _error,
      since: _since,
      pausedFor: _pausedFor + (pausedAt == null ? Duration.zero : now.difference(pausedAt)),
    );
  }

  /// The unit with this id, if the search has seen it.
  BleDevice? find(String id) {
    final wanted = id.toLowerCase();
    for (final seen in _seen.values) {
      if (seen.id.toLowerCase() == wanted) return seen.device;
    }
    return null;
  }

  /// Whether the unit with this id has been heard advertising at [since] or
  /// later. Windows only connects to a unit it has paired or has just
  /// heard: this is how a connection knows the second holds.
  bool heardSince(String id, DateTime since) {
    final wanted = id.toLowerCase();
    for (final seen in _seen.values) {
      if (seen.id.toLowerCase() != wanted) continue;
      final heard = seen.lastHeard;
      return heard != null && !heard.isBefore(since);
    }
    return false;
  }

  /// Starts the search (if nobody had it) and keeps it until the lease is
  /// released.
  BleScanLease acquire(String owner) {
    final lease = BleScanLease._(this, owner);
    final first = _leases.isEmpty;
    _leases.add(lease);
    if (first) {
      _seen.clear();
      _error = null;
      _since = _now();
      _pausedFor = Duration.zero;
      _pausedAt = paused ? _since : null;
      _starts = 0;
      _results ??= _platform.results.listen(_onResult, onError: (Object _) {});
      debugPrint('[BLE SCAN] Búsqueda abierta por $owner${paused ? ' (en pausa: hay una conexión en curso)' : ''}');
      if (!paused) _enqueue(_startRadio);
      _restartTimer?.cancel();
      _restartTimer = Timer.periodic(restartEvery, (_) => _restart());
    } else {
      debugPrint('[BLE SCAN] $owner se suma a la búsqueda (${_leases.length})');
    }
    _changed();
    return lease;
  }

  void _release(BleScanLease lease) {
    if (!_leases.remove(lease)) return;
    if (_leases.isNotEmpty) {
      debugPrint('[BLE SCAN] ${lease.owner} deja la búsqueda (${_leases.length} siguen)');
      return;
    }
    _restartTimer?.cancel();
    _restartTimer = null;
    final since = _since;
    final seconds = since == null ? 0 : _now().difference(since).inSeconds;
    debugPrint('[BLE SCAN] Búsqueda cerrada por ${lease.owner}: ${_summary()} en $seconds s, $_starts arranques');
    _enqueue(_stopRadio);
    _changed();
  }

  /// Leaves the radio to a connection. Call the function it returns when
  /// the connection has ended, well or badly: the search goes on if someone
  /// still wants it.
  Future<VoidCallback> pause(String reason) async {
    _pauses++;
    if (_pauses == 1) {
      if (active) {
        _pausedAt = _now();
        debugPrint('[BLE SCAN] En pausa: $reason');
        _changed();
      }
      _enqueue(_stopRadio);
    }
    await _settled();
    var resumed = false;
    return () {
      if (resumed) return;
      resumed = true;
      _pauses--;
      if (_pauses > 0) return;
      final pausedAt = _pausedAt;
      if (pausedAt != null) _pausedFor += _now().difference(pausedAt);
      _pausedAt = null;
      if (active) {
        debugPrint('[BLE SCAN] Sigue la búsqueda');
        _enqueue(_startRadio);
        _changed();
      }
    };
  }

  // ---------------------------------------------------------------------------
  // Radio
  // ---------------------------------------------------------------------------

  void _enqueue(Future<void> Function() action) {
    _queue.add(action);
    if (!_draining) unawaited(_drain());
  }

  Future<void> _drain() async {
    _draining = true;
    while (_queue.isNotEmpty) {
      final action = _queue.removeAt(0);
      try {
        await action();
      } catch (e) {
        debugPrint('[BLE SCAN] Error inesperado: $e');
      }
    }
    _draining = false;
    final idle = _idle;
    _idle = null;
    idle?.complete();
  }

  /// Completes when every native call asked for so far has ended.
  Future<void> _settled() {
    if (!_draining) return Future<void>.value();
    return (_idle ??= Completer<void>()).future;
  }

  Future<void> _startRadio() async {
    if (!active || paused || _radioOn) return;
    Object? last;
    // After a stop Windows needs a moment before it takes a new search
    // («StoppingScan in progress»).
    for (var attempt = 0; attempt < 6; attempt++) {
      if (!active || paused) return;
      try {
        await _platform.start();
        _radioOn = true;
        _starts++;
        if (_error != null) {
          _error = null;
          _changed();
        }
        unawaited(_addSystemDevices());
        return;
      } catch (e) {
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    final message = describeError(last);
    debugPrint('[BLE SCAN] No se pudo iniciar la búsqueda: $last');
    if (_error != message) {
      _error = message;
      _changed();
    }
  }

  Future<void> _stopRadio() async {
    if (!_radioOn) return;
    _radioOn = false;
    try {
      await _platform.stop();
    } catch (e) {
      debugPrint('[BLE SCAN] Error deteniendo la búsqueda: $e');
    }
  }

  void _restart() {
    if (!active || paused) return;
    final limit = _now().subtract(forgetAfter);
    final gone = [
      for (final seen in _seen.values)
        if (seen.lastSeen.isBefore(limit)) seen,
    ];
    for (final seen in gone) {
      _seen.remove(seen.id);
      debugPrint('[BLE SCAN] Ya no se ve: ${_label(seen)}');
    }
    if (gone.isNotEmpty) _changed();
    _enqueue(_stopRadio);
    _enqueue(_startRadio);
  }

  Future<void> _addSystemDevices() async {
    List<BleDevice> connected;
    try {
      connected = await _platform.systemDevices();
    } catch (e) {
      debugPrint('[BLE SCAN] No se pudo preguntar a Windows por sus dispositivos conectados: $e');
      return;
    }
    if (!active) return;
    final now = _now();
    final ids = {for (final d in connected) d.deviceId.toLowerCase()};
    var changed = false;
    for (final seen in _seen.values) {
      if (seen.system && !ids.contains(seen.id.toLowerCase())) {
        seen.system = false;
        changed = true;
      }
    }
    for (final device in connected) {
      final existing = _seen[device.deviceId];
      if (existing != null) {
        existing.lastSeen = now;
        if (!existing.system) {
          existing.system = true;
          changed = true;
        }
        continue;
      }
      final seen = SeenBleDevice(
        device: device,
        name: device.name ?? '',
        rssi: null,
        firstSeen: now,
        lastSeen: now,
        system: true,
      );
      _seen[device.deviceId] = seen;
      changed = true;
      debugPrint('[BLE SCAN] Windows ya tiene conectado: ${_label(seen)}');
    }
    if (changed) _changed();
  }

  void _onResult(BleDevice device) {
    if (!active) return;
    final now = _now();
    final name = device.name ?? '';
    final existing = _seen[device.deviceId];
    if (existing == null) {
      final seen = SeenBleDevice(device: device, name: name, rssi: device.rssi, firstSeen: now, lastSeen: now)
        ..lastHeard = now;
      _seen[device.deviceId] = seen;
      debugPrint('[BLE SCAN] Visto: ${_label(seen)}');
    } else {
      existing.device = device;
      existing.lastSeen = now;
      existing.lastHeard = now;
      if (device.rssi != null) existing.rssi = device.rssi;
      if (name.length > existing.name.length) {
        final unnamed = existing.name.isEmpty;
        existing.name = name;
        if (unnamed) debugPrint('[BLE SCAN] Nombre: ${_label(existing)}');
      }
    }
    _changed();
  }

  // ---------------------------------------------------------------------------
  // Words
  // ---------------------------------------------------------------------------

  static String _label(SeenBleDevice seen) {
    final name = seen.name.isEmpty ? 'sin nombre' : seen.name;
    final rssi = seen.rssi == null ? '' : ', ${seen.rssi} dBm';
    return '$name (${seen.id}$rssi)';
  }

  String _summary() {
    final polar = [
      for (final seen in _seen.values)
        if (seen.name.toLowerCase().contains('polar')) _label(seen),
    ];
    return '${_seen.length} dispositivos vistos'
        '${polar.isEmpty ? ', ningún Polar' : '; Polar: ${polar.join(', ')}'}';
  }

  /// Why a search did not start, for the evaluator.
  static String describeError(Object? error) {
    final text = '$error';
    final lower = text.toLowerCase();
    if (lower.contains('not available') || lower.contains('notavailable') || lower.contains('poweredoff')) {
      return 'El Bluetooth de este ordenador está apagado o no tiene adaptador. '
          'Enciéndelo en Configuración > Bluetooth y dispositivos.';
    }
    return 'No se pudo iniciar la búsqueda Bluetooth: '
        '${text.length > 140 ? '${text.substring(0, 140)}…' : text}';
  }

  /// Listeners are told at most five times a second: a room can hold
  /// dozens of devices advertising several times a second.
  void _changed() {
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(const Duration(milliseconds: 200), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  @override
  void dispose() {
    _restartTimer?.cancel();
    _notifyTimer?.cancel();
    _results?.cancel();
    super.dispose();
  }
}
