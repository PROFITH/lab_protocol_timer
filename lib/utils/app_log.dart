/// Registro de la app en un archivo (solo escritorio): lo que escribe
/// debugPrint y los errores sin capturar. En Windows una versión publicada no
/// tiene consola, así que sin esto un cierre no deja rastro.
export 'app_log_stub.dart' if (dart.library.io) 'app_log_io.dart';
