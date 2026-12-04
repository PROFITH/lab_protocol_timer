import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

String? _directory;

/// Carpeta del registro: `<datos de la app>\logs` (en Windows,
/// `%APPDATA%\<empresa>\lab_protocol_timer\logs`).
String? get appLogDirectory => _directory;

/// Empieza a escribir en `lpt_<fecha>.log` todo lo que pasa por debugPrint
/// y los errores sin capturar, con la ventana ([windowId]) en cada línea.
/// Cada línea se escribe al momento (sin búfer), para que un cierre
/// inesperado no se lleve las últimas. Se guardan 14 días.
Future<void> startAppLog(int windowId) async {
  if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) return;
  try {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}logs')..createSync(recursive: true);
    _directory = dir.path;
    _prune(dir);
    final now = DateTime.now();
    final day = '${now.year}-${_two(now.month)}-${_two(now.day)}';
    final file = File('${dir.path}${Platform.pathSeparator}lpt_$day.log');

    void write(String text) {
      try {
        file.writeAsStringSync('${DateTime.now().toIso8601String()} [w$windowId] $text\n',
            mode: FileMode.append, flush: true);
      } catch (_) {}
    }

    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) write(message);
      original(message, wrapWidth: wrapWidth);
    };

    final previousFlutterError = FlutterError.onError;
    FlutterError.onError = (details) {
      write('[ERROR] ${details.exceptionAsString()}\n${details.stack ?? ''}');
      previousFlutterError?.call(details);
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      write('[ERROR sin capturar] $error\n$stack');
      return true;
    };
    write('[LOG] Inicio (pid $pid)');
  } catch (e) {
    debugPrint('[LOG] No se pudo abrir el registro: $e');
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

void _prune(Directory dir) {
  final limit = DateTime.now().subtract(const Duration(days: 14));
  try {
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path.endsWith('.log') && f.lastModifiedSync().isBefore(limit)) f.deleteSync();
    }
  } catch (_) {}
}
