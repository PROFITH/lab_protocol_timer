import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../app_version.dart';

String? _directory;
DateTime? _startedAt;

/// Folder of the log: `<app data>\logs` (on Windows,
/// `%APPDATA%\com.example\training_timer\logs`).
String? get appLogDirectory => _directory;

/// When this window of the app began to write its log; null if it does not.
DateTime? get appLogStartedAt => _startedAt;

/// Writes to [target] what the app (its two windows) logged from [from]
/// on: the lines of the `lpt_<date>.log` files of [directory] (the log
/// folder by default) with that time or a later one, in order. A session
/// keeps so, in its own folder, what happened with its sensors and its
/// camera. Returns how many lines it wrote (0: nothing to copy, no file).
/// It never throws.
int copyAppLogSince(DateTime from, File target, {String? directory}) {
  final folder = directory ?? _directory;
  if (folder == null) return 0;
  try {
    final files = Directory(folder).listSync().whereType<File>().where((f) {
      final name = f.path.split(Platform.pathSeparator).last;
      return name.startsWith('lpt_') && name.endsWith('.log');
    }).toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final lines = <String>[];
    for (final file in files) {
      // A file not touched since then has nothing of this session.
      if (file.lastModifiedSync().isBefore(from.subtract(const Duration(minutes: 1)))) continue;
      var keep = false;
      final text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      for (final line in const LineSplitter().convert(text)) {
        // «2026-12-11T19:20:59.123456 [w1] …»; a line without a time (the
        // rest of an error) goes with the one before.
        final space = line.indexOf(' ');
        final time = space < 19 ? null : DateTime.tryParse(line.substring(0, space));
        if (time != null) keep = !time.isBefore(from);
        if (keep) lines.add(line);
      }
    }
    if (lines.isEmpty) return 0;
    target.writeAsStringSync('${lines.join('\n')}\n', flush: true);
    return lines.length;
  } catch (_) {
    return 0;
  }
}

/// Starts writing to `lpt_<date>.log` what goes through debugPrint and the
/// uncaught errors, with the window ([windowId]) on each line. Kept 14 days.
/// On Windows the runner adds a line there, and a report next to it, when
/// the app closes because of an error outside Dart.
///
/// A line is handed to Windows as soon as it is printed, so the last ones
/// before an unexpected close of the app are in the file. It is not forced
/// to the disk (that costs milliseconds and this runs during a session): a
/// crash of the app loses nothing, only a power cut could.
Future<void> startAppLog(int windowId) async {
  if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  _startedAt = DateTime.now();
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}logs')..createSync(recursive: true);
    _directory = dir.path;
    pruneAppLogs(dir, DateTime.now());
    final now = DateTime.now();
    final day = '${now.year}-${_two(now.month)}-${_two(now.day)}';
    final writer = AppLogWriter(
      File('${dir.path}${Platform.pathSeparator}lpt_$day.log'),
      windowId: windowId,
    );

    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) writer.write(message);
      original(message, wrapWidth: wrapWidth);
    };

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      writer.write('[ERROR] ${details.exceptionAsString()}\n${details.stack ?? ''}');
      previousFlutterError?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      writer.write('[ERROR sin capturar] $error\n$stack');
      return true;
    };
    writer.write('[LOG] Inicio (pid $pid, versión $appVersion)');
  } catch (e) {
    debugPrint('[LOG] No se pudo abrir el registro: $e');
  }
}

/// Appends the lines of one window to a log file shared with the other
/// windows of the app (each window is an isolate with its own writer).
///
/// Made to be harmless during a session: a line costs a few system calls,
/// at most [maxLinesPerSecond] are written (the rest are counted and
/// reported in one line), nothing is written past [maxBytes] and a failure
/// never reaches the caller.
class AppLogWriter {
  AppLogWriter(
    this.file, {
    required this.windowId,
    this.maxLinesPerSecond = 40,
    this.maxBytes = 50 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final File file;
  final int windowId;
  final int maxLinesPerSecond;
  final int maxBytes;
  final DateTime Function() _clock;

  RandomAccessFile? _handle;
  int _failures = 0;
  bool _full = false;
  int _second = -1;
  int _linesThisSecond = 0;
  int _dropped = 0;

  void write(String text) {
    if (_failures >= _maxFailures || _full) return;
    final now = _clock();
    final second = now.millisecondsSinceEpoch ~/ 1000;
    if (second != _second) {
      final dropped = _dropped;
      _second = second;
      _linesThisSecond = 0;
      _dropped = 0;
      if (dropped > 0) _append(now, '[LOG] $dropped líneas omitidas (más de $maxLinesPerSecond por segundo)');
    }
    if (_linesThisSecond >= maxLinesPerSecond) {
      _dropped++;
      return;
    }
    _linesThisSecond++;
    _append(now, text);
  }

  void _append(DateTime now, String text) {
    try {
      final handle = _handle ??= file.openSync(mode: FileMode.append);
      // The other window writes to the same file through its own handle:
      // the lock keeps a line whole and the position is the real end.
      final locked = _lock(handle);
      try {
        final length = handle.lengthSync();
        if (length > maxBytes) {
          _full = true;
          handle.setPositionSync(length);
          handle.writeStringSync('${now.toIso8601String()} [w$windowId] [LOG] Registro lleno: no se escribe más hoy\n');
          return;
        }
        handle.setPositionSync(length);
        handle.writeStringSync('${now.toIso8601String()} [w$windowId] $text\n');
      } finally {
        if (locked) handle.unlockSync();
      }
      _failures = 0;
    } catch (_) {
      // The file is opened again for the next line; a log that keeps
      // failing is given up instead of being tried on every line.
      _failures++;
      close();
    }
  }

  static const _maxFailures = 5;

  /// Takes the file for this write without ever waiting for long: when the
  /// other window holds it, a few short tries, then the line is written
  /// anyway.
  static bool _lock(RandomAccessFile handle) {
    for (var attempt = 0; attempt < 5; attempt++) {
      try {
        handle.lockSync(FileLock.exclusive);
        return true;
      } on FileSystemException {
        sleep(const Duration(microseconds: 200));
      }
    }
    return false;
  }

  void close() {
    try {
      _handle?.closeSync();
    } catch (_) {}
    _handle = null;
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

/// Deletes the logs of [dir] older than 14 days at [now], and the crash
/// reports the Windows runner leaves there (`lpt_crash_*`, see
/// `windows/runner/crash_report.h`).
void pruneAppLogs(Directory dir, DateTime now) {
  final limit = now.subtract(const Duration(days: 14));
  try {
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.path.split(Platform.pathSeparator).last;
      final ours = name.endsWith('.log') || name.startsWith('lpt_crash_');
      if (ours && f.lastModifiedSync().isBefore(limit)) f.deleteSync();
    }
  } catch (_) {}
}
