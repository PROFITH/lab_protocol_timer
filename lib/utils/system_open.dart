import 'dart:io';

import 'package:flutter/foundation.dart';

/// Starts a program; [Process.run] outside the tests.
typedef ProgramRunner = Future<ProcessResult> Function(String executable, List<String> arguments);

/// Opens «Bluetooth y dispositivos» of the Windows settings, where a sensor
/// is paired by hand («Agregar dispositivo») or a pairing is removed
/// («Quitar dispositivo»). Returns false where there is no such page (not
/// Windows) or it could not be opened.
///
/// Windows shows its «Permitir» prompt for a sensor that asks to be paired
/// as a notification, and a notification can be silenced (Do not disturb,
/// which Windows 11 turns on by itself with an app in full screen or a
/// duplicated display) or missed. The settings page is the way that does
/// not depend on it.
Future<bool> openWindowsBluetoothSettings({ProgramRunner? run}) async {
  if (run == null && !Platform.isWindows) return false;
  try {
    // Explorer hands the address to the Settings app and returns at once;
    // its exit code says nothing.
    await (run ?? Process.run)('explorer.exe', const ['ms-settings:bluetooth']);
    return true;
  } catch (e) {
    debugPrint('[WINDOWS] No se pudo abrir la configuración de Bluetooth: $e');
    return false;
  }
}

/// Opens [path] in the file explorer of the computer. Returns false when it
/// could not be started.
Future<bool> openFolder(String path, {ProgramRunner? run}) async {
  final program = Platform.isWindows
      ? 'explorer.exe'
      : Platform.isMacOS
          ? 'open'
          : 'xdg-open';
  try {
    // Explorer returns at once, and with a code that says nothing.
    await (run ?? Process.run)(program, [path]);
    return true;
  } catch (e) {
    debugPrint('[WINDOWS] No se pudo abrir la carpeta $path: $e');
    return false;
  }
}
