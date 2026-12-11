/// Version of the app, the same as `version:` in `pubspec.yaml` (a test
/// keeps them equal). Shown on the start screen and written to the log, so
/// it is always known which build is running on a computer.
const appVersion = '1.5.6+18';

/// [appVersion] without the build number: `1.5.6`.
String get appVersionName => appVersion.split('+').first;
