import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/models/device_configuration.dart';
import 'package:lab_protocol_timer/services/ble_scanner.dart';
import 'package:lab_protocol_timer/services/ble_search_report.dart';
import 'package:lab_protocol_timer/setup/ble_search_view.dart';
import 'package:universal_ble/universal_ble.dart';

/// The radio as the search sees it. Like the Windows plugin, it only gives
/// results between a start and a stop.
class _FakeRadio implements BleScanPlatform {
  final _results = StreamController<BleDevice>.broadcast();
  final List<String> calls = [];
  bool on = false;

  /// Errors the next starts throw, in order.
  final List<Object> startErrors = [];
  List<BleDevice> connected = [];

  @override
  Stream<BleDevice> get results => _results.stream;

  @override
  Future<void> start() async {
    if (startErrors.isNotEmpty) {
      calls.add('start!');
      throw startErrors.removeAt(0);
    }
    calls.add('start');
    on = true;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    on = false;
  }

  @override
  Future<List<BleDevice>> systemDevices() async => connected;

  /// An advertisement arrives; lost when the radio is not listening.
  void hear(String id, String name, {int rssi = -60}) {
    if (on) _results.add(BleDevice(deviceId: id, name: name, rssi: rssi));
  }

  int get starts => calls.where((c) => c == 'start').length;
}

const _h10 = DeviceConfiguration(
  deviceId: 'polar_h10',
  deviceName: 'Polar H10',
  type: 'polar_h10',
  placementLabel: 'Pecho',
  serial: '9EF75224',
);

const _h10Address = 'a0:9e:1a:9e:f7:52';
const _verityAddress = '24:ac:ac:22:c4:b9';

void main() {
  late _FakeRadio radio;
  late BleScanner scanner;
  late DateTime now;

  /// Lets [duration] pass for the timers and for the scanner's clock.
  Future<void> pass(WidgetTester tester, Duration duration) async {
    const step = Duration(milliseconds: 100);
    for (var done = Duration.zero; done < duration; done += step) {
      now = now.add(step);
      await tester.pump(step);
    }
  }

  setUp(() {
    radio = _FakeRadio();
    now = DateTime.utc(2026, 12, 11, 18, 20);
    scanner = BleScanner(platform: radio, clock: () => now);
  });

  tearDown(() => scanner.dispose());

  group('the one Bluetooth search of the app', () {
    testWidgets('the connection of another sensor pauses it and it goes on afterwards', (tester) async {
      // What happened on 11/12/2026: the H10 search was open while the
      // Verity Sense connected (and reconnected, and reconnected).
      final h10Dialog = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isTrue);
      radio.hear(_verityAddress, 'Polar Sense 22C4B933');
      await pass(tester, const Duration(milliseconds: 300));

      final resume = await scanner.pause('conexión con Polar Sense 22C4B933');
      expect(radio.on, isFalse, reason: 'the radio is left to the connection');
      expect(scanner.state.paused, isTrue);
      expect(scanner.state.devices.single.name, 'Polar Sense 22C4B933', reason: 'what was found is kept');

      await pass(tester, const Duration(seconds: 20));
      resume();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isTrue, reason: 'the H10 dialog is still open: its search goes on');
      expect(scanner.state.paused, isFalse);
      // 22 s have passed, 20 of them paused.
      expect(scanner.state.listeningFor(now).inSeconds, 2);

      radio.hear(_h10Address, 'Polar H10 9EF75224');
      await pass(tester, const Duration(milliseconds: 300));
      expect(scanner.find(_h10Address)?.name, 'Polar H10 9EF75224');

      h10Dialog.release();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isFalse);
    });

    testWidgets('two dialogs share it; it stops when the last one closes', (tester) async {
      final a = scanner.acquire('monitor');
      final b = scanner.acquire('sala de espera');
      await pass(tester, const Duration(seconds: 1));
      expect(radio.starts, 1);
      a.release();
      a.release();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isTrue);
      b.release();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isFalse);
      expect(scanner.state.active, isFalse);
    });

    testWidgets('a connection with no search open starts none', (tester) async {
      final resume = await scanner.pause('reconexión');
      resume();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.calls.where((c) => c.startsWith('start')), isEmpty);
    });

    testWidgets('a search opened during a connection waits for it', (tester) async {
      final resume = await scanner.pause('conexión');
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 5));
      expect(radio.on, isFalse);
      expect(scanner.state.paused, isTrue);
      expect(scanner.state.listeningFor(now), Duration.zero);
      resume();
      await pass(tester, const Duration(seconds: 1));
      expect(radio.on, isTrue);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('it starts again every 10 s and forgets what is no longer there', (tester) async {
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 1));
      radio.hear(_h10Address, 'Polar H10 9EF75224');
      radio.hear('11:22:33:44:55:66', 'Auriculares');
      await pass(tester, const Duration(seconds: 10));
      expect(radio.starts, 2, reason: 'a new start is a new chance for every device');

      // The H10 keeps advertising; the earphones left the room.
      for (var i = 0; i < 4; i++) {
        radio.hear(_h10Address, 'Polar H10 9EF75224');
        await pass(tester, const Duration(seconds: 10));
      }
      expect(scanner.state.devices.map((d) => d.name), ['Polar H10 9EF75224']);
      expect(radio.starts, 6);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('keeps the longest name a unit has advertised', (tester) async {
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 1));
      radio.hear(_h10Address, '', rssi: -70);
      radio.hear(_h10Address, 'Polar H10 9EF75224', rssi: -68);
      radio.hear(_h10Address, 'Polar H10', rssi: -66);
      await pass(tester, const Duration(milliseconds: 300));
      final seen = scanner.state.devices.single;
      expect(seen.name, 'Polar H10 9EF75224');
      expect(seen.rssi, -66);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('a start that Windows refuses for a moment is tried again', (tester) async {
      radio.startErrors.addAll([Exception('StoppingScan in progress'), Exception('StoppingScan in progress')]);
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 2));
      expect(radio.on, isTrue);
      expect(scanner.state.error, isNull);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('Bluetooth off is said, and the search recovers when it is back', (tester) async {
      radio.startErrors.addAll(List.filled(6, Exception('Code: bluetoothNotAvailable, Message: Bluetooth is not available')));
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 4));
      expect(radio.on, isFalse);
      expect(scanner.state.error, contains('Bluetooth de este ordenador está apagado'));

      // The evaluator turns it on; the next restart finds it.
      await pass(tester, const Duration(seconds: 10));
      expect(radio.on, isTrue);
      expect(scanner.state.error, isNull);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('a unit that Windows already holds connected is offered too', (tester) async {
      // It does not advertise, so the radio never hears it.
      radio.connected = [BleDevice(deviceId: _h10Address, name: 'Polar H10 9EF75224')];
      final lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 1));
      final seen = scanner.state.devices.single;
      expect(seen.system, isTrue);
      expect(seen.rssi, isNull);

      // It stays while Windows holds it, however long the search runs.
      await pass(tester, const Duration(seconds: 60));
      expect(scanner.state.devices.single.system, isTrue);

      radio.connected = [];
      await pass(tester, const Duration(seconds: 50));
      expect(scanner.state.devices, isEmpty);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('says whether a unit has been heard since a moment: what a connection to an unpaired unit needs',
        (tester) async {
      final lease = scanner.acquire('reconexión');
      await pass(tester, const Duration(seconds: 1));
      final asked = now;
      expect(scanner.heardSince(_verityAddress, asked), isFalse);

      // Windows holding it connected is not hearing it.
      radio.connected = [BleDevice(deviceId: _verityAddress, name: 'Polar Sense 22C4B925')];
      await pass(tester, const Duration(seconds: 11));
      expect(scanner.find(_verityAddress), isNotNull);
      expect(scanner.heardSince(_verityAddress, asked), isFalse);

      radio.hear(_verityAddress, 'Polar Sense 22C4B925');
      await pass(tester, const Duration(seconds: 1));
      expect(scanner.heardSince(_verityAddress, asked), isTrue);
      expect(scanner.heardSince(_verityAddress.toUpperCase(), asked), isTrue);
      // Heard before the moment asked about does not count.
      expect(scanner.heardSince(_verityAddress, now), isFalse);
      expect(scanner.heardSince(_h10Address, asked), isFalse);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });

    testWidgets('a new search starts from nothing', (tester) async {
      var lease = scanner.acquire('H10');
      await pass(tester, const Duration(seconds: 1));
      radio.hear(_verityAddress, 'Polar Sense 22C4B933');
      await pass(tester, const Duration(milliseconds: 300));
      lease.release();
      await pass(tester, const Duration(seconds: 1));
      expect(scanner.find(_verityAddress), isNotNull, reason: 'the unit chosen can still be linked');

      lease = scanner.acquire('H10');
      expect(scanner.state.devices, isEmpty);
      lease.release();
      await pass(tester, const Duration(seconds: 1));
    });
  });

  group('what the search dialog says', () {
    BleScanState state(
      List<SeenBleDevice> devices, {
      int seconds = 20,
      bool paused = false,
      String? error,
    }) =>
        BleScanState(
          devices: devices,
          active: true,
          paused: paused,
          error: error,
          since: now.subtract(Duration(seconds: seconds)),
        );

    SeenBleDevice seen(String id, String name, {int? rssi = -60, bool system = false}) => SeenBleDevice(
          device: BleDevice(deviceId: id, name: name, rssi: rssi),
          name: name,
          rssi: rssi,
          firstSeen: now,
          lastSeen: now,
          system: system,
        );

    test('a Polar serial number is in its Bluetooth address', () {
      // The Verity Sense of 11/12/2026, as Windows named it in an error.
      expect(bleAddressMatchesSerial('24:ac:ac:22:c4:b9', '22C4B933'), isTrue);
      expect(bleAddressMatchesSerial('24:AC:AC:22:C4:B9', '22c4b933'), isTrue);
      expect(bleAddressMatchesSerial('24:ac:ac:22:c4:b8', '22C4B933'), isFalse);
      expect(bleAddressMatchesSerial('24:ac:ac:22:c4:b9', null), isFalse);
      expect(bleAddressMatchesSerial('24:ac:ac:22:c4:b9', 'MATA2000959'), isFalse);
      expect(bleAddressMatchesSerial('', '22C4B933'), isFalse);
    });

    test('the unit of the device sheet first, then its type, then the rest by signal', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([
          seen('11:22:33:44:55:66', 'Auriculares', rssi: -40),
          seen(_verityAddress, 'Polar Sense 22C4B933', rssi: -50),
          seen('a0:9e:1a:a0:b0:f5', 'Polar H10 A0B0F527', rssi: -45),
          seen(_h10Address, 'Polar H10 9EF75224', rssi: -88),
          seen('77:88:99:aa:bb:cc', ''),
        ]),
        taken: const {},
        now: now,
      );
      expect(report.entries.map((e) => e.name),
          ['Polar H10 9EF75224', 'Polar H10 A0B0F527', 'Polar Sense 22C4B933', 'Auriculares']);
      expect(report.entries.map((e) => e.match), [0, 1, 2, 3]);
      expect(report.entries.first.detail, 'Coincide el número de serie · señal débil (-88 dBm)');
      expect(report.status, contains('5 dispositivos Bluetooth a la vista, 3 Polar (1 sin nombre, no se listan)'));
      expect(report.missing, isNull);
      expect(report.problem, isNull);
    });

    test('a unit without a name is recognised by its address', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([seen(_h10Address, '')]),
        taken: const {},
        now: now,
      );
      expect(report.entries.single.name, 'Polar H10 9EF75224');
      expect(report.entries.single.match, 0);
      expect(report.missing, isNull);
    });

    test('a Polar without a name yet is listed; any other device without a name is not', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([
          seen('a0:9e:1a:a0:b0:f5', '', rssi: -50),
          seen('77:88:99:aa:bb:cc', '', rssi: -40),
        ]),
        taken: const {},
        now: now,
      );
      expect(report.entries.single.name, 'Polar (aún sin nombre)');
      expect(report.entries.single.match, 2);
      expect(report.entries.single.detail, 'señal fuerte (-50 dBm) · a0:9e:1a:a0:b0:f5');
      expect(report.status, contains('2 dispositivos Bluetooth a la vista, 1 Polar (1 sin nombre, no se listan)'));
    });

    test('says what to check when the unit does not appear, but not at once', () {
      final devices = [
        seen(_verityAddress, 'Polar Sense 22C4B933'),
        seen('a0:9e:1a:a0:b0:f5', 'Polar H10 A0B0F527'),
      ];
      final early = buildBleSearchReport(
        configuration: _h10,
        state: state(devices, seconds: 5),
        taken: const {},
        now: now,
      );
      expect(early.missing, isNull);

      final late = buildBleSearchReport(
        configuration: _h10,
        state: state(devices, seconds: 9),
        taken: const {},
        now: now,
      );
      expect(late.missing, 'No aparece la Polar H10 9EF75224');
      expect(late.advice.first, contains('Se ve Polar H10 A0B0F527, pero no la 9EF75224'));
      expect(late.advice[1], contains('electrodos mojados'));
      expect(late.advice.any((a) => a.contains('Polar Flow')), isTrue);
      expect(late.advice.any((a) => a.contains('CR2025')), isTrue);
    });

    test('the time a connection kept the search paused does not count', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: BleScanState(
          active: true,
          since: now.subtract(const Duration(seconds: 30)),
          pausedFor: const Duration(seconds: 25),
        ),
        taken: const {},
        now: now,
      );
      expect(report.missing, isNull);
      expect(report.status, 'Buscando… 5 s · todavía no se ve ningún dispositivo Bluetooth');
    });

    test('while another sensor connects it says so', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state(const [], paused: true),
        taken: const {},
        now: now,
      );
      expect(report.status, 'Búsqueda en pausa mientras se conecta otro sensor…');
    });

    test('nothing in sight at all points at the Bluetooth of the computer', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state(const []),
        taken: const {},
        now: now,
      );
      expect(report.missing, isNotNull);
      expect(report.advice.last, contains('Bluetooth del ordenador'));
    });

    test('the unit linked to the other sensor is not offered', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([seen(_verityAddress, 'Polar Sense 22C4B933')]),
        taken: const {_verityAddress},
        now: now,
      );
      expect(report.entries, isEmpty);
    });

    test('a unit Windows holds is offered and said', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([seen(_h10Address, 'Polar H10 9EF75224', rssi: null, system: true)]),
        taken: const {},
        now: now,
      );
      expect(report.entries.single.detail, 'Coincide el número de serie · Windows ya la tiene conectada');
      expect(report.missing, isNull);
    });

    test('without a serial number any unit of the type will do', () {
      const verity = DeviceConfiguration(deviceId: 'verity_arm', deviceName: 'Polar Verity Sense', type: 'verity_sense');
      final found = buildBleSearchReport(
        configuration: verity,
        state: state([seen(_verityAddress, 'Polar Sense 22C4B933')]),
        taken: const {},
        now: now,
      );
      expect(found.missing, isNull);
      final missing = buildBleSearchReport(
        configuration: verity,
        state: state([seen(_h10Address, 'Polar H10 9EF75224')]),
        taken: const {},
        now: now,
      );
      expect(missing.missing, 'No aparece la Polar Verity Sense');
      expect(missing.advice.first, contains('pulsa su botón'));
    });

    test('Bluetooth off replaces everything else', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state(const [], error: 'El Bluetooth de este ordenador está apagado.'),
        taken: const {},
        now: now,
      );
      expect(report.problem, 'El Bluetooth de este ordenador está apagado.');
      expect(report.missing, isNull);
    });

    test('goes to the other window and back', () {
      final report = buildBleSearchReport(
        configuration: _h10,
        state: state([seen(_verityAddress, 'Polar Sense 22C4B933', system: true)]),
        taken: const {},
        now: now,
      );
      final copy = BleSearchReport.fromJson(report.toJson());
      expect(copy.toJson(), report.toJson());
      expect(copy.entries.single.system, isTrue);
      expect(copy.missing, 'No aparece la Polar H10 9EF75224');
      expect(copy.advice, report.advice);

      // The list a monitor of v1.5.5 answered.
      final old = BleSearchReport.fromJson([
        {'id': 'x', 'name': 'Polar H10 9EF75224', 'match': 0},
      ]);
      expect(old.entries.single.name, 'Polar H10 9EF75224');
      expect(BleSearchReport.fromJson(null).entries, isEmpty);
    });
  });

  testWidgets('the dialog lists the units, links the one chosen and shows what to check', (tester) async {
    BleSearchEntry? linked;
    const report = BleSearchReport(
      entries: [
        BleSearchEntry(id: _verityAddress, name: 'Polar Sense 22C4B933', match: 2, rssi: -55),
      ],
      status: 'Buscando… 12 s · 1 dispositivo Bluetooth a la vista, 1 Polar',
      missing: 'No aparece la Polar H10 9EF75224',
      advice: ['Banda puesta y con los electrodos mojados.', 'Pila (CR2025).'],
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: BleSearchView.contentSize.width,
            height: BleSearchView.contentSize.height,
            child: BleSearchView(report: report, onLink: (e) => linked = e),
          ),
        ),
      ),
    ));
    expect(find.text('Buscando… 12 s · 1 dispositivo Bluetooth a la vista, 1 Polar'), findsOneWidget);
    expect(find.text('No aparece la Polar H10 9EF75224. Comprueba, por este orden:'), findsOneWidget);
    expect(find.text('1. Banda puesta y con los electrodos mojados.'), findsOneWidget);
    expect(find.text('2. Pila (CR2025).'), findsOneWidget);
    await tester.tap(find.text('Vincular'));
    expect(linked?.id, _verityAddress);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: BleSearchView(
          report: const BleSearchReport(problem: 'El Bluetooth de este ordenador está apagado.'),
          onLink: (_) {},
        ),
      ),
    ));
    expect(find.byKey(const ValueKey('ble-problem')), findsOneWidget);
    expect(find.byKey(const ValueKey('ble-status')), findsNothing);
  });
}
