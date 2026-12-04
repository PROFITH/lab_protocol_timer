import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/utils/app_log_io.dart';

void main() {
  late Directory dir;
  late File file;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('lpt_log_test');
    file = File('${dir.path}${Platform.pathSeparator}lpt_2026-12-04.log');
  });

  tearDown(() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  List<String> lines() => file.readAsLinesSync();

  test('each line carries the time and the window', () {
    final writer = AppLogWriter(file, windowId: 1, clock: () => DateTime(2026, 12, 4, 10, 35, 27, 41));
    writer.write('[MONITOR] Configuración de protocolo actualizada: 11 dispositivos');
    writer.close();

    expect(lines(), [
      '2026-12-04T10:35:27.041 [w1] [MONITOR] Configuración de protocolo actualizada: 11 dispositivos',
    ]);
  });

  test('two windows write to the same file without overwriting each other', () {
    var now = DateTime(2026, 12, 4, 10);
    final main = AppLogWriter(file, windowId: 0, clock: () => now);
    final monitor = AppLogWriter(file, windowId: 1, clock: () => now);
    for (var i = 0; i < 20; i++) {
      now = now.add(const Duration(seconds: 1));
      main.write('principal $i');
      monitor.write('monitor $i');
    }
    main.close();
    monitor.close();

    final written = lines();
    expect(written, hasLength(40));
    for (var i = 0; i < 20; i++) {
      expect(written[2 * i], endsWith('[w0] principal $i'));
      expect(written[2 * i + 1], endsWith('[w1] monitor $i'));
    }
  });

  test('a line is in the file as soon as it is written, before the writer is closed', () {
    final writer = AppLogWriter(file, windowId: 0);
    writer.write('[SETUP] Abriendo el Research Monitor...');

    expect(lines().single, endsWith('[w0] [SETUP] Abriendo el Research Monitor...'));
    writer.close();
  });

  test('a burst is cut at the limit of lines per second and reported once', () {
    var now = DateTime(2026, 12, 4, 10);
    final writer = AppLogWriter(file, windowId: 1, maxLinesPerSecond: 5, clock: () => now);
    for (var i = 0; i < 12; i++) {
      writer.write('ráfaga $i');
    }
    now = now.add(const Duration(seconds: 1));
    writer.write('después');
    writer.close();

    final written = lines();
    expect(written, hasLength(7));
    expect(written[4], endsWith('ráfaga 4'));
    expect(written[5], endsWith('[LOG] 7 líneas omitidas (más de 5 por segundo)'));
    expect(written[6], endsWith('después'));
  });

  test('nothing is written past the size limit, which is said once', () {
    var now = DateTime(2026, 12, 4, 10);
    final writer = AppLogWriter(file, windowId: 0, maxBytes: 200, clock: () => now);
    for (var i = 0; i < 20; i++) {
      now = now.add(const Duration(seconds: 1));
      writer.write('línea de relleno número $i');
    }
    writer.close();

    final written = lines();
    expect(written.last, endsWith('[LOG] Registro lleno: no se escribe más hoy'));
    expect(written.where((l) => l.contains('Registro lleno')), hasLength(1));
    expect(file.lengthSync(), lessThan(400));
  });

  test('a log that cannot be opened never throws and stops trying', () {
    final missing = File('${dir.path}${Platform.pathSeparator}no_existe${Platform.pathSeparator}lpt.log');
    final writer = AppLogWriter(missing, windowId: 0);
    for (var i = 0; i < 20; i++) {
      writer.write('sin carpeta $i');
    }
    writer.close();

    expect(missing.existsSync(), isFalse);
  });

  test('only the logs and crash reports older than 14 days are deleted', () {
    final now = DateTime(2026, 12, 4, 10);
    File named(String name, DateTime modified) {
      final f = File('${dir.path}${Platform.pathSeparator}$name')..writeAsStringSync('x');
      f.setLastModifiedSync(modified);
      return f;
    }

    final old = named('lpt_2026-11-01.log', now.subtract(const Duration(days: 33)));
    final recent = named('lpt_2026-12-01.log', now.subtract(const Duration(days: 3)));
    final other = named('notas.txt', now.subtract(const Duration(days: 90)));
    final oldReport = named('lpt_crash_2026-11-01_101500_4321.txt', now.subtract(const Duration(days: 33)));
    final oldDump = named('lpt_crash_2026-11-01_101500_4321.dmp', now.subtract(const Duration(days: 33)));
    final recentDump = named('lpt_crash_2026-12-01_101500_4321.dmp', now.subtract(const Duration(days: 3)));

    pruneAppLogs(dir, now);

    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
    expect(other.existsSync(), isTrue);
    expect(oldReport.existsSync(), isFalse);
    expect(oldDump.existsSync(), isFalse);
    expect(recentDump.existsSync(), isTrue);
  });
}
