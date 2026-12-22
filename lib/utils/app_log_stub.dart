/// Sin archivos (web): no hace nada.
Future<void> startAppLog(int windowId) async {}

/// Carpeta del registro; null donde no hay.
String? get appLogDirectory => null;

/// Desde cuándo escribe el registro esta ventana; null donde no hay.
DateTime? get appLogStartedAt => null;

/// Sin archivos (web): no copia nada.
int copyAppLogSince(DateTime from, Object target, {String? directory}) => 0;
