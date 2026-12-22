import '../models/device_configuration.dart';
import 'ble_scanner.dart';

/// A unit the Bluetooth search offers for a live device of the session.
class BleSearchEntry {
  const BleSearchEntry({
    required this.id,
    required this.name,
    required this.match,
    this.rssi,
    this.system = false,
  });

  final String id;
  final String name;

  /// 0 the unit of the device sheet (its serial number), 1 right type,
  /// 2 another Polar, 3 anything else.
  final int match;

  /// Signal in dBm, when it was heard.
  final int? rssi;

  /// Windows already holds it connected.
  final bool system;

  /// «señal fuerte», «señal media», «señal débil» or null.
  String? get signal {
    final value = rssi;
    if (value == null) return null;
    if (value >= -65) return 'señal fuerte';
    if (value >= -80) return 'señal media';
    return 'señal débil';
  }

  /// Line under the name.
  String get detail => [
        if (match == 0) 'Coincide el número de serie',
        if (system) 'Windows ya la tiene conectada',
        if (signal != null) '$signal ($rssi dBm)',
        if (match != 0) id,
      ].join(' · ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'match': match,
        if (rssi != null) 'rssi': rssi,
        if (system) 'system': true,
      };

  static BleSearchEntry? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id']?.toString();
    if (id == null) return null;
    return BleSearchEntry(
      id: id,
      name: json['name']?.toString() ?? id,
      match: (json['match'] as num?)?.toInt() ?? 3,
      rssi: (json['rssi'] as num?)?.toInt(),
      system: json['system'] == true,
    );
  }
}

/// What the search dialog of a live device shows: the units found, what
/// the search is doing and, when the unit of the device sheet does not
/// appear, what to check. The Research Monitor builds it and the waiting
/// room (the other window) receives it as JSON.
class BleSearchReport {
  const BleSearchReport({
    this.entries = const [],
    this.status = '',
    this.problem,
    this.missing,
    this.advice = const [],
  });

  final List<BleSearchEntry> entries;

  /// What the search is doing: «Buscando… 12 s · 9 dispositivos…».
  final String status;

  /// The search cannot work (Bluetooth off…).
  final String? problem;

  /// «No aparece la Polar H10 9EF75224», once the search has had time.
  final String? missing;

  /// What to check when [missing], most likely first.
  final List<String> advice;

  Map<String, dynamic> toJson() => {
        'entries': [for (final e in entries) e.toJson()],
        'status': status,
        if (problem != null) 'problem': problem,
        if (missing != null) 'missing': missing,
        if (advice.isNotEmpty) 'advice': advice,
      };

  /// Also reads the list of units that the monitor answered until v1.5.5.
  static BleSearchReport fromJson(Object? json) {
    if (json is List) {
      return BleSearchReport(entries: [
        for (final e in json)
          if (BleSearchEntry.fromJson(e) case final entry?) entry,
      ]);
    }
    if (json is! Map) return const BleSearchReport();
    return BleSearchReport(
      entries: [
        for (final e in json['entries'] as List? ?? const [])
          if (BleSearchEntry.fromJson(e) case final entry?) entry,
      ],
      status: json['status']?.toString() ?? '',
      problem: json['problem']?.toString(),
      missing: json['missing']?.toString(),
      advice: [for (final a in json['advice'] as List? ?? const []) a.toString()],
    );
  }
}

/// Words of the advertised name that identify each live device type.
const bleNameHints = {
  'polar_h10': 'h10',
  'verity_sense': 'sense',
};

/// The first six hexadecimal digits of a Polar serial number are the last
/// three bytes of its Bluetooth address («22C4B933» is `24:ac:ac:22:c4:b9`),
/// so a unit is recognised even when Windows has not got its name yet.
bool bleAddressMatchesSerial(String address, String? serial) {
  if (serial == null) return false;
  final digits = serial.trim().toLowerCase();
  if (!RegExp(r'^[0-9a-f]{8}$').hasMatch(digits)) return false;
  final hex = address.toLowerCase().replaceAll(RegExp('[^0-9a-f]'), '');
  return hex.length == 12 && hex.endsWith(digits.substring(0, 6));
}

/// Address blocks of Polar Electro (the first three bytes): the H10 of the
/// laboratory starts with `a0:9e:1a` and the Verity Sense with `24:ac:ac`.
const _polarAddressBlocks = ['a09e1a', '24acac', '0022d0'];

/// A unit of Polar, by its Bluetooth address (its name may not have arrived).
bool bleAddressIsPolar(String address) {
  final hex = address.toLowerCase().replaceAll(RegExp('[^0-9a-f]'), '');
  return hex.length == 12 && _polarAddressBlocks.any(hex.startsWith);
}

/// How well a unit found fits [configuration]: 0 it is the unit of the
/// device sheet (the serial is in its name or in its address), 1 right
/// type, 2 another Polar, 3 anything else.
int bleMatch(DeviceConfiguration configuration, {required String id, required String name}) {
  final lower = name.toLowerCase();
  final serial = configuration.serial?.trim().toLowerCase();
  final hint = bleNameHints[configuration.type];
  if (serial != null && serial.isNotEmpty && lower.contains(serial)) return 0;
  if (bleAddressMatchesSerial(id, serial)) return 0;
  if (hint != null && lower.contains(hint)) return 1;
  if (lower.contains('polar') || bleAddressIsPolar(id)) return 2;
  return 3;
}

/// How long the search listens before it says that the unit is missing.
const bleMissingAfter = Duration(seconds: 8);

/// The report of the search for [configuration]. [taken] are the units
/// linked to other devices of the session.
BleSearchReport buildBleSearchReport({
  required DeviceConfiguration configuration,
  required BleScanState state,
  required Set<String> taken,
  required DateTime now,
}) {
  final serial = configuration.serial?.trim() ?? '';
  final wanted = serial.isEmpty ? configuration.deviceName : '${configuration.deviceName} $serial';

  final entries = <BleSearchEntry>[];
  var unnamed = 0;
  var polar = 0;
  for (final seen in state.devices) {
    if (taken.contains(seen.id)) continue;
    final match = bleMatch(configuration, id: seen.id, name: seen.name);
    if (match <= 2) polar++;
    if (seen.name.isEmpty && match == 3) {
      // A device without a name cannot be told from any other.
      unnamed++;
      continue;
    }
    entries.add(BleSearchEntry(
      id: seen.id,
      // Without a name yet: the unit of the sheet is known by its address,
      // and any other Polar by the address block of the maker.
      name: seen.name.isNotEmpty
          ? seen.name
          : match == 0
              ? wanted
              : 'Polar (aún sin nombre)',
      match: match,
      rssi: seen.rssi,
      system: seen.system,
    ));
  }
  entries.sort((a, b) {
    if (a.match != b.match) return a.match.compareTo(b.match);
    return (b.rssi ?? -200).compareTo(a.rssi ?? -200);
  });

  final listening = state.listeningFor(now);
  final seconds = listening.inSeconds;
  final total = entries.length + unnamed;
  final String status;
  if (state.error != null) {
    status = '';
  } else if (state.paused) {
    status = 'Búsqueda en pausa mientras se conecta otro sensor…';
  } else if (total == 0) {
    status = 'Buscando… $seconds s · todavía no se ve ningún dispositivo Bluetooth';
  } else {
    status = 'Buscando… $seconds s · $total ${total == 1 ? 'dispositivo Bluetooth' : 'dispositivos Bluetooth'} a la vista'
        '${polar == 0 ? ', ninguno Polar' : ', $polar Polar'}'
        '${unnamed == 0 ? '' : ' ($unnamed sin nombre, no se listan)'}';
  }

  final found = entries.any((e) => serial.isEmpty ? e.match <= 1 : e.match == 0);
  String? missing;
  var advice = const <String>[];
  if (!found && state.error == null && listening >= bleMissingAfter) {
    missing = 'No aparece la $wanted';
    final sameType = [
      for (final e in entries)
        if (e.match == 1) e.name,
    ];
    advice = [
      if (serial.isNotEmpty && sameType.isNotEmpty)
        'Se ve ${sameType.join(' y ')}, pero no la $serial de la ficha. Si es la que lleva puesta, '
            'vincúlala y corrige el número de serie.',
      ..._adviceFor(configuration.type),
      if (total == 0)
        'No se ve ningún dispositivo: comprueba que el Bluetooth del ordenador está encendido '
            'y, si es un adaptador USB, que está bien puesto.',
    ];
  }

  return BleSearchReport(
    entries: entries,
    status: status,
    problem: state.error,
    missing: missing,
    advice: advice,
  );
}

List<String> _adviceFor(String type) => switch (type) {
      'polar_h10' => const [
          'Banda puesta y con los electrodos mojados: la H10 solo emite cuando nota la piel.',
          'Que no la tenga cogida otro equipo: un móvil o un reloj con Polar Flow, Polar Beat u otra '
              'app (apaga su Bluetooth), u otro ordenador. La H10 solo admite una conexión, salvo que '
              'en Polar Flow se active «2 dispositivos Bluetooth».',
          'Quita el sensor de la banda 30 segundos y vuelve a ponerlo.',
          'Pila (CR2025): si lleva meses puesta, cámbiala.',
        ],
      'verity_sense' => const [
          'Encendida: pulsa su botón hasta que se encienda la luz.',
          'Que no la tenga cogida otro equipo: un móvil o un reloj con Polar Flow, Polar Beat u otra '
              'app (apaga su Bluetooth), u otro ordenador.',
          'Batería cargada.',
        ],
      _ => const [
          'Encendido y cerca del ordenador.',
          'Que no esté conectado a otro equipo (móvil, reloj u otro ordenador).',
        ],
    };
