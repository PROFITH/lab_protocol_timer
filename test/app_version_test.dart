import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/app_version.dart';

void main() {
  test('appVersion is the version of pubspec.yaml', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(appVersion, line.substring('version:'.length).trim());
  });

  test('the name of the version has no build number', () {
    expect(appVersionName, appVersion.split('+').first);
    expect(appVersionName, isNot(contains('+')));
  });
}
