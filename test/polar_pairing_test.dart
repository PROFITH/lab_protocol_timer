import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/services/ble_scanner.dart';
import 'package:lab_protocol_timer/services/polar_ble_service.dart';
import 'package:lab_protocol_timer/setup/live_connect_dialog.dart';
import 'package:lab_protocol_timer/utils/system_open.dart';
import 'package:universal_ble/universal_ble.dart';

/// The Bluetooth of the computer with one Verity Sense in reach, as the
/// plugin shows it: the sensor always gives its heart rate, and the signals
/// of the Polar data service (PMD) only when Windows has paired it and the
/// sensor takes that pairing.
class _FakeBluetooth extends UniversalBlePlatform {
  static const address = 'a0:9e:1a:22:c3:ed';

  /// What Windows says.
  bool paired = false;

  /// The sensor takes the pairing Windows holds. False is a pairing kept by
  /// Windows that the sensor no longer has.
  bool sensorTakesPairing = true;

  /// PMD is refused this many more times whatever the pairing (a sensor
  /// that takes a while to accept the link after a reconnection).
  int refuseNext = 0;

  /// Windows connects to a sensor it knows: one it has paired, or one a
  /// search has heard since its last link ended. With this, a sensor that
  /// is not paired stops being known when its link ends.
  bool forgetsUnpaired = false;
  bool known = true;

  bool up = false;
  int connects = 0;
  int unpairs = 0;
  int scans = 0;

  /// Connections Windows turned down because it did not know the sensor.
  int unknown = 0;

  /// How the Polar data service answers on each of the next connections,
  /// whatever the pairing: `abort` (Windows starts pairing on its own, the
  /// call hangs for 9 s and is called off, and the link ends), `auth`
  /// (refused for lack of pairing) or `ok`. As Windows 11 did on 11/12/2026.
  final List<String> pmdOnNextConnections = [];
  String? _pmdNow;
  bool _calledOff = false;

  void _linkEnded() {
    up = false;
    if (forgetsUnpaired && !paired) known = false;
  }

  /// The sensor goes out of reach and comes back: the link is lost.
  void dropLink() {
    _linkEnded();
    updateConnection(address, false);
  }

  /// When each connection was made, in milliseconds of the test.
  final List<int> connectedAt = [];
  Duration Function() elapsed = () => Duration.zero;

  @override
  Future<AvailabilityState> getBluetoothAvailabilityState() async => AvailabilityState.poweredOn;

  @override
  Future<bool> enableBluetooth() async => true;

  @override
  Future<bool> disableBluetooth() async => true;

  @override
  Future<void> startScan({ScanFilter? scanFilter, PlatformConfig? platformConfig}) async {
    scans++;
    // A sensor without a link advertises, and a search hears it.
    if (up) return;
    known = true;
    updateScanResult(BleDevice(deviceId: address, name: 'Polar Sense 22C3ED3F', rssi: -60));
  }

  @override
  Future<void> stopScan() async {}

  @override
  Future<bool> isScanning() async => false;

  @override
  Future<void> connect(
    String deviceId, {
    Duration? connectionTimeout,
    bool autoConnect = false,
    ConnectionPlatformConfig? platformConfig,
  }) async {
    if (!paired && !known) {
      // What the plugin answers when Windows cannot give it the device.
      unknown++;
      updateConnection(deviceId, false, 'Failed to get device');
      return;
    }
    connects++;
    connectedAt.add(elapsed().inMilliseconds);
    up = true;
    _pmdNow = pmdOnNextConnections.isEmpty ? null : pmdOnNextConnections.removeAt(0);
    _calledOff = false;
    updateConnection(deviceId, true);
  }

  @override
  Future<void> disconnect(String deviceId) async {
    _linkEnded();
    updateConnection(deviceId, false);
  }

  @override
  Future<List<BleService>> discoverServices(String deviceId, bool withDescriptors) async {
    BleCharacteristic characteristic(String service, String uuid, List<CharacteristicProperty> properties) =>
        BleCharacteristic.withMetaData(
          deviceId: deviceId,
          serviceId: service,
          uuid: uuid,
          properties: properties,
          descriptors: [],
        );
    return [
      BleService(PolarBleService.hrServiceUuid, [
        characteristic(
          PolarBleService.hrServiceUuid,
          PolarBleService.hrMeasurementUuid,
          [CharacteristicProperty.notify],
        ),
      ]),
      BleService(PolarBleService.pmdServiceUuid, [
        characteristic(
          PolarBleService.pmdServiceUuid,
          PolarBleService.pmdControlPointUuid,
          [CharacteristicProperty.read, CharacteristicProperty.write, CharacteristicProperty.indicate],
        ),
        characteristic(
          PolarBleService.pmdServiceUuid,
          PolarBleService.pmdDataUuid,
          [CharacteristicProperty.notify],
        ),
      ]),
    ];
  }

  @override
  Future<void> setNotifiable(
    String deviceId,
    String service,
    String characteristic,
    BleInputProperty bleInputProperty,
  ) async {
    if (bleInputProperty == BleInputProperty.disabled) return;
    if (service != PolarBleService.pmdServiceUuid) return;
    switch (_pmdNow) {
      case 'abort':
        // The words of the plugin on a Windows in Spanish.
        if (_calledOff) throw Exception('Unknown devicesId:$deviceId');
        _calledOff = true;
        await Future<void>.delayed(const Duration(seconds: 9));
        dropLink();
        throw Exception('SetNotifiable exception: Operación anulada');
      case 'auth':
        throw Exception(
          'SetNotifiable exception: El atributo requiere autenticación para que se pueda leer o escribir.',
        );
      case 'ok':
        return;
    }
    if (refuseNext > 0 || !(paired && sensorTakesPairing)) {
      // Once per connection: the control point is asked first.
      if (characteristic == PolarBleService.pmdControlPointUuid && refuseNext > 0) refuseNext--;
      // What Windows answers for a characteristic that needs the link
      // encrypted.
      throw Exception('GATT error: Insufficient Authentication (0x05)');
    }
  }

  @override
  Future<Uint8List> readValue(String deviceId, String service, String characteristic, {Duration? timeout}) async =>
      // PMD features: PPG, ACC, PPI, gyroscope and magnetometer.
      Uint8List.fromList([0x0F, 0x6E, 0x00]);

  @override
  Future<Uint8List> readDescriptorValue(
    String deviceId,
    String service,
    String characteristic,
    String descriptor, {
    Duration? timeout,
  }) async =>
      Uint8List(0);

  @override
  Future<void> writeValue(
    String deviceId,
    String service,
    String characteristic,
    Uint8List value,
    BleOutputProperty bleOutputProperty,
  ) async {}

  @override
  Future<void> writeDescriptorValue(
    String deviceId,
    String service,
    String characteristic,
    String descriptor,
    Uint8List value,
  ) async {}

  @override
  Future<int> requestMtu(String deviceId, int expectedMtu) async => expectedMtu;

  @override
  Future<int> readRssi(String deviceId) async => -60;

  @override
  Future<void> requestConnectionPriority(String deviceId, BleConnectionPriority priority) async {}

  @override
  Future<bool> isPaired(String deviceId) async => paired;

  @override
  Future<bool> pair(String deviceId) async => true;

  @override
  Future<void> unpair(String deviceId) async {
    unpairs++;
    paired = false;
    if (forgetsUnpaired && !up) known = false;
  }

  @override
  Future<BleConnectionState> getConnectionState(String deviceId) async =>
      up ? BleConnectionState.connected : BleConnectionState.disconnected;

  @override
  Future<List<BleDevice>> getSystemDevices(List<String>? withServices) async => const [];
}

void main() {
  late _FakeBluetooth bluetooth;
  late PolarBleService service;
  var elapsed = Duration.zero;
  final verity = BleDevice(deviceId: _FakeBluetooth.address, name: 'Polar Sense 22C3ED3F');

  setUp(() {
    elapsed = Duration.zero;
    bluetooth = _FakeBluetooth()..elapsed = () => elapsed;
    UniversalBle.setInstance(bluetooth);
    // Each command on its own: the queue of the plugin is one for the whole
    // process and would carry what a test left in it into the next.
    UniversalBle.queueType = QueueType.none;
    // The search of the app is one for the whole process too, and it
    // listens to the Bluetooth it was first given.
    BleScanner.instance = BleScanner();
    service = PolarBleService()..deviceType = 'verity_sense';
  });

  /// Lets what is under way go on without time passing. The plugin answers
  /// some calls with futures of the root zone (the cancel of a stream
  /// subscription), which only go on when the real event loop turns; the
  /// time of the test does not move them.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
  }

  /// Lets [time] pass, a second at a time.
  Future<void> pass(WidgetTester tester, Duration time) async {
    for (var s = 0; s < time.inSeconds; s++) {
      await tester.pump(const Duration(seconds: 1));
      elapsed += const Duration(seconds: 1);
      await settle(tester);
    }
  }

  /// Waits for [future] while the time of the test passes.
  Future<T> wait<T>(WidgetTester tester, Future<T> future) async {
    late T value;
    Object? error;
    var done = false;
    unawaited(future.then<void>((v) {
      value = v;
      done = true;
    }, onError: (Object e) {
      error = e;
      done = true;
    }));
    await settle(tester);
    for (var i = 0; i < 600 && !done; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      elapsed += const Duration(milliseconds: 100);
      await settle(tester);
    }
    expect(done, isTrue, reason: 'still running after a minute');
    if (error != null) throw error!;
    return value;
  }

  Future<void> end(WidgetTester tester) async {
    await wait(tester, service.dispose());
  }

  group('a Verity Sense that Windows has not paired', () {
    testWidgets('stays connected with its heart rate, says what to do and is not reconnected', (tester) async {
      expect(await wait(tester, service.connectToDevice(verity)), isTrue);

      expect(service.isConnected, isTrue);
      expect(service.hasPmd, isFalse);
      expect(service.pairingProblem, PmdPairingProblem.notPaired);
      // What to do does not depend on a notification of Windows that was
      // seen: where a missed one is, and the way without it.
      expect(service.pmdProblem, contains('míralo en las notificaciones'));
      expect(service.pmdProblem, contains('Si no hay aviso'));
      expect(service.pmdProblem, contains('Agregar dispositivo'));
      // Windows may not list a sensor the app holds connected.
      expect(service.pmdProblem, contains('desconéctalo en LPT'));
      expect(service.connectionEvents.map((e) => e.event), containsAll(['pmd_needs_pairing', 'pairing_notPaired']));

      await pass(tester, const Duration(minutes: 2));
      expect(bluetooth.connects, 1, reason: 'nothing to gain from connecting again until it is paired');
      expect(service.isConnected, isTrue);
      await end(tester);
    });

    testWidgets('is still watched after five minutes: a pairing that comes late brings its signals too',
        (tester) async {
      await wait(tester, service.connectToDevice(verity));
      // The evaluator looks for the prompt, opens the settings, asks someone.
      await pass(tester, const Duration(minutes: 8));
      expect(bluetooth.connects, 1);
      expect(service.pairingProblem, PmdPairingProblem.notPaired);

      bluetooth.paired = true;
      await pass(tester, const Duration(seconds: 20));
      expect(bluetooth.connects, 2);
      expect(service.hasPmd, isTrue);
      expect(service.pairingProblem, isNull);
      await end(tester);
    });

    testWidgets('gets its signals as soon as Windows pairs it', (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(seconds: 40));

      // «Permitir», or «Agregar dispositivo» in the settings.
      bluetooth.paired = true;
      await pass(tester, const Duration(seconds: 6));

      expect(bluetooth.connects, 2);
      expect(service.hasPmd, isTrue);
      expect(service.pairingProblem, isNull);
      expect(service.pmdProblem, isNull);
      expect(service.linkStatus.value.state, PolarLinkState.connected);
      await end(tester);
    });
  });

  group('a pairing that Windows holds and the sensor turns down', () {
    setUp(() {
      bluetooth
        ..paired = true
        ..sensorTakesPairing = false;
    });

    testWidgets('is said as such from the first moment', (tester) async {
      expect(await wait(tester, service.connectToDevice(verity)), isTrue);
      expect(service.hasPmd, isFalse);
      expect(service.pairingProblem, PmdPairingProblem.refused);
      // It may only need a couple of minutes: that goes before the way out.
      expect(service.pmdProblem, contains('LPT lo reintenta solo'));
      expect(service.pmdProblem, contains('Olvidar emparejamiento'));
      await end(tester);
    });

    testWidgets('is retried each time later and then left alone, where it was a reconnection every few seconds for ever',
        (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(minutes: 12));

      final retries = PolarBleService.pairedRetryWaits.length;
      expect(bluetooth.connects, 1 + retries);
      expect(service.pairingProblem, PmdPairingProblem.refusedGaveUp);
      expect(service.pmdProblem, contains('ha dejado de reintentar'));
      // Still connected, with its heart rate.
      expect(service.isConnected, isTrue);

      // Each wait is the one listed (the test counts time in steps of a
      // second, so a connection is noted up to a second early).
      final gaps = [
        for (var i = 1; i < bluetooth.connectedAt.length; i++) bluetooth.connectedAt[i] - bluetooth.connectedAt[i - 1],
      ];
      for (var i = 0; i < retries; i++) {
        expect(
          gaps[i],
          greaterThanOrEqualTo(PolarBleService.pairedRetryWaits[i].inMilliseconds - 1000),
          reason: 'retry ${i + 1}',
        );
      }
      expect(gaps.last, greaterThanOrEqualTo(29000));
      // All of them within a few minutes: a sensor that takes two minutes
      // to accept the link (02/11/2026) is still caught.
      expect(bluetooth.connectedAt.last ~/ 1000, inInclusiveRange(240, 480));

      await pass(tester, const Duration(minutes: 10));
      expect(bluetooth.connects, 1 + retries, reason: 'no more reconnections on its own');
      await end(tester);
    });

    testWidgets('a retry by hand gets all its attempts again', (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(minutes: 12));
      final before = bluetooth.connects;

      expect(await wait(tester, service.retryConnection()), isTrue);
      expect(service.pairingProblem, PmdPairingProblem.refused);
      await pass(tester, const Duration(minutes: 12));
      expect(bluetooth.connects, before + 1 + PolarBleService.pairedRetryWaits.length);
      await end(tester);
    });

    testWidgets('recovers on its own when the sensor takes it after a while', (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(seconds: 20));
      expect(service.hasPmd, isFalse);

      bluetooth.sensorTakesPairing = true;
      await pass(tester, const Duration(seconds: 40));

      expect(service.hasPmd, isTrue);
      expect(service.pairingProblem, isNull);
      final connects = bluetooth.connects;
      await pass(tester, const Duration(minutes: 2));
      expect(bluetooth.connects, connects);
      await end(tester);
    });

    testWidgets('«Olvidar emparejamiento» removes it from Windows and leaves the sensor waiting for a new one',
        (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(seconds: 10));

      expect(await wait(tester, service.forgetPairingAndReconnect()), isTrue);
      expect(bluetooth.unpairs, 1);
      expect(service.isConnected, isTrue);
      expect(service.pairingProblem, PmdPairingProblem.notPaired);
      final connects = bluetooth.connects;
      await pass(tester, const Duration(minutes: 1));
      expect(bluetooth.connects, connects, reason: 'it waits for the pairing');

      // The evaluator pairs it again, and this pairing the sensor has.
      bluetooth
        ..paired = true
        ..sensorTakesPairing = true;
      await pass(tester, const Duration(seconds: 6));
      expect(service.hasPmd, isTrue);
      expect(service.pairingProblem, isNull);
      await end(tester);
    });

    testWidgets('removing it in the settings of Windows is seen, and what comes next is a new pairing',
        (tester) async {
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(minutes: 12));
      expect(service.pairingProblem, PmdPairingProblem.refusedGaveUp);
      await wait(tester, service.retryConnection());

      bluetooth.paired = false;
      await pass(tester, const Duration(seconds: 40));
      expect(service.pairingProblem, PmdPairingProblem.notPaired);

      bluetooth
        ..paired = true
        ..sensorTakesPairing = true;
      await pass(tester, const Duration(seconds: 6));
      expect(service.hasPmd, isTrue);
      await end(tester);
    });
  });

  testWidgets('a paired sensor that refuses PMD once after connecting is connected again at once, as before',
      (tester) async {
    bluetooth
      ..paired = true
      ..refuseNext = 1;
    await wait(tester, service.connectToDevice(verity));
    expect(service.hasPmd, isFalse);

    await pass(tester, const Duration(seconds: 6));
    expect(service.hasPmd, isTrue);
    expect(bluetooth.connects, 2);
    expect(service.pairingProblem, isNull);
    await end(tester);
  });

  testWidgets('the pairing of the session of 11/12/2026, as its log tells it, ends with every signal',
      (tester) async {
    bluetooth.pmdOnNextConnections.addAll(['abort', 'auth']);

    // Windows starts the pairing at the first signal asked for and shows
    // its prompt: the call hangs, is called off, and the link ends.
    expect(await wait(tester, service.connectToDevice(verity)), isFalse);
    expect(service.linkStatus.value.state, PolarLinkState.error);
    expect(service.connectionEvents.map((e) => e.event), contains('windows_pairing'));

    // Tried again, Windows answers at once that the sensor is not paired:
    // connected with its heart rate, and told what to do.
    expect(await wait(tester, service.retryConnection()), isTrue);
    expect(service.isConnected, isTrue);
    expect(service.hasPmd, isFalse);
    expect(service.pairingProblem, PmdPairingProblem.notPaired);

    // «Permitir»: 13 s later Windows has paired the sensor and the link
    // ends on its own. The next connection has everything.
    await pass(tester, const Duration(seconds: 13));
    bluetooth.paired = true;
    bluetooth.dropLink();
    await pass(tester, const Duration(seconds: 10));

    expect(service.isConnected, isTrue);
    expect(service.hasPmd, isTrue);
    expect(service.pairingProblem, isNull);
    expect(service.linkStatus.value.state, PolarLinkState.connected);
    await end(tester);
  });

  group('Windows only connects to a sensor it has paired or has just heard', () {
    setUp(() => bluetooth.forgetsUnpaired = true);

    testWidgets('«Reintentar» with a sensor that is not paired searches for it before connecting', (tester) async {
      await wait(tester, service.connectToDevice(verity));
      expect(service.pairingProblem, PmdPairingProblem.notPaired);
      expect(bluetooth.scans, 0);

      expect(await wait(tester, service.retryConnection()), isTrue);
      expect(bluetooth.scans, greaterThan(0));
      expect(bluetooth.unknown, 0, reason: 'heard before the connection was asked for');
      expect(bluetooth.connects, 2);
      expect(service.isConnected, isTrue);
      expect(service.pairingProblem, PmdPairingProblem.notPaired);
      expect(service.connectionEvents.map((e) => e.event), isNot(contains('connect_failed')));
      await end(tester);
    });

    testWidgets('«Olvidar emparejamiento» leaves a sensor Windows no longer knows, and finds it again',
        (tester) async {
      bluetooth
        ..paired = true
        ..sensorTakesPairing = false;
      await wait(tester, service.connectToDevice(verity));
      expect(service.pairingProblem, PmdPairingProblem.refused);

      expect(await wait(tester, service.forgetPairingAndReconnect()), isTrue);
      expect(bluetooth.unpairs, 1);
      expect(bluetooth.unknown, 0);
      expect(service.isConnected, isTrue);
      expect(service.pairingProblem, PmdPairingProblem.notPaired);
      await end(tester);
    });

    testWidgets('a paired sensor is connected again without a search', (tester) async {
      bluetooth
        ..paired = true
        ..refuseNext = 1;
      await wait(tester, service.connectToDevice(verity));
      await pass(tester, const Duration(seconds: 6));
      expect(service.hasPmd, isTrue);
      expect(await wait(tester, service.retryConnection()), isTrue);
      expect(bluetooth.scans, 0);
      await end(tester);
    });

    testWidgets('a link lost with a sensor that is not paired: after Windows says it does not know it, the '
        'next attempt searches first', (tester) async {
      await wait(tester, service.connectToDevice(verity));
      expect(service.pairingProblem, PmdPairingProblem.notPaired);

      bluetooth.dropLink();
      await pass(tester, const Duration(seconds: 30));

      expect(bluetooth.unknown, 1, reason: 'the first attempt went straight to Windows');
      expect(bluetooth.scans, greaterThan(0));
      expect(service.isConnected, isTrue);
      expect(bluetooth.connects, 2);
      await end(tester);
    });
  });

  group('what the waiting room is told', () {
    test('a sensor connected without every signal is not ready', () {
      final verityOnlyPulse = LiveDeviceState.fromJson({
        'device_id': 'verity_sense',
        'sensor_id': 'verity_sense',
        'state': 'connected',
        'name': 'Polar Sense 22C3ED3F',
        'hr': 71,
        'missing': ['ACC', 'PPG'],
        'problem': PolarBleService.pairingProblemText(PmdPairingProblem.notPaired),
        'pairing': 'notPaired',
      })!;
      expect(verityOnlyPulse.connected, isTrue);
      expect(verityOnlyPulse.ready, isFalse);
      expect(verityOnlyPulse.missing, ['ACC', 'PPG']);
      expect(verityOnlyPulse.pairing, 'notPaired');

      // A monitor of a version before 1.5.8 says nothing of this.
      final old = LiveDeviceState.fromJson({'device_id': 'h10', 'sensor_id': 'h10', 'state': 'connected'})!;
      expect(old.ready, isTrue);
      expect(old.missing, isEmpty);
      expect(old.problem, isNull);
    });

    test('every pairing problem has its words, and they say what to do', () {
      for (final problem in PmdPairingProblem.values) {
        final text = PolarBleService.pairingProblemText(problem)!;
        expect(text, startsWith('Solo llega el pulso'), reason: problem.name);
        expect(text.endsWith('.'), isFalse, reason: problem.name);
      }
      expect(PolarBleService.pairingProblemText(null), isNull);
    });
  });

  test('the Bluetooth settings of Windows are opened through Explorer', () async {
    final calls = <String>[];
    Future<ProcessResult> run(String executable, List<String> arguments) async {
      calls.add('$executable ${arguments.join(' ')}');
      return ProcessResult(1, 1, '', '');
    }

    expect(await openWindowsBluetoothSettings(run: run), isTrue);
    expect(calls, ['explorer.exe ms-settings:bluetooth']);

    // A computer where it cannot be started is not an error of the app.
    expect(await openWindowsBluetoothSettings(run: (_, __) async => throw const OSError('no')), isFalse);
    // Not Windows (these tests): nothing to open.
    if (!Platform.isWindows) expect(await openWindowsBluetoothSettings(), isFalse);
  });

  test('a folder is opened in the file explorer of the computer', () async {
    final calls = <String>[];
    Future<ProcessResult> run(String executable, List<String> arguments) async {
      calls.add('$executable|${arguments.join('|')}');
      return ProcessResult(1, 1, '', '');
    }

    // A path with spaces goes as one argument.
    const folder = r'C:\Users\Lab User\AppData\Roaming\com.example\training_timer\logs';
    expect(await openFolder(folder, run: run), isTrue);
    final program = Platform.isWindows
        ? 'explorer.exe'
        : Platform.isMacOS
            ? 'open'
            : 'xdg-open';
    expect(calls, ['$program|$folder']);
    expect(await openFolder(folder, run: (_, __) async => throw const OSError('no')), isFalse);
  });
}
