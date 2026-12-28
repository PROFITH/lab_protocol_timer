import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/services/study_hub_launch.dart';
import 'package:lab_protocol_timer/session/session_controller.dart';
import 'package:lab_protocol_timer/setup/participant_setup_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The file study_hub writes; study_hub's test/lpt_launch_test.dart checks
/// that it writes these same keys.
Map<String, Object?> launchFile(String root, {bool day8 = true}) => {
      'schema_version': '1.0',
      'participant': 'R4H010',
      'visit': day8 ? 'D8' : 'D0',
      'visit_label': day8 ? 'Day 8' : 'Day 0',
      'redcap_event': day8 ? 'da_8__visita_final_arm_1' : 'da_0__visita_inici_arm_1',
      'lpt_protocol': day8 ? 'run4health_day8_base' : 'run4health_base',
      'data_root': root,
      'units': [
        {'slot': 'ax3_wnd', 'period': 'lab', 'serial': '17001', 'initialized_at': '2026-12-22T10:00:00.000'},
        {'slot': 'ax6_ankle_l', 'period': 'lab', 'serial': '6012345', 'initialized_at': null},
        {'slot': 'ax3_wd', 'period': 'lab', 'serial': '', 'initialized_at': null},
        if (!day8)
          {'slot': 'ax6_ankle_l', 'period': 'free_living', 'serial': '6099999', 'initialized_at': '2026-12-22T10:00:00.000'},
      ],
    };

void main() {
  late Directory root;
  setUp(() {
    final binding = TestWidgetsFlutterBinding.ensureInitialized();
    binding.platformDispatcher.views.first.physicalSize = const Size(1400, 2400);
    binding.platformDispatcher.views.first.devicePixelRatio = 1.0;
    // A load cached by the previous test would never complete in this one.
    rootBundle.clear();
    root = Directory.systemTemp.createTempSync('lpt_hub_');
  });
  tearDown(() {
    StudyHubLaunch.setForTests(null);
    root.deleteSync(recursive: true);
  });

  test('the file is found through the environment; without it, or broken, LPT starts as always', () {
    final file = File('${root.path}/launch.json')..writeAsStringSync(jsonEncode(launchFile(root.path)));
    final l = StudyHubLaunch.fromEnvironment({StudyHubLaunch.envVariable: file.path})!;
    expect(l.participant, 'R4H010');
    expect(l.units.first.initialized, isTrue);
    expect(l.units[1].initialized, isFalse);
    expect(StudyHubLaunch.fromEnvironment({}), isNull);
    expect(StudyHubLaunch.fromEnvironment({StudyHubLaunch.envVariable: '${root.path}/no.json'}), isNull);
    file.writeAsStringSync('{"units": 3}');
    expect(StudyHubLaunch.fromEnvironment({StudyHubLaunch.envVariable: file.path}), isNull);
  });

  for (final day8 in [true, false]) {
    testWidgets('code, visit, protocol, folder, serials and marks arrive filled in (${day8 ? 'D8' : 'D0'})',
        (tester) async {
      SharedPreferences.setMockInitialValues({'lpt_data_root': r'C:\other'});
      StudyHubLaunch.setForTests(StudyHubLaunch.parse(jsonEncode(launchFile(root.path, day8: day8))));
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData.dark(),
        home: ParticipantSetupPage(
          onStart: (_) async {},
          monitor: NoMonitor(),
          audioFactory: SilentAudio.new,
          checkUnfinished: false,
        ),
      ));
      Future<void> wait(bool Function() done) async {
        for (var i = 0; i < 200 && !done(); i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      final counts = day8 ? '2 de 3' : '3 de 4';
      final note = find.textContaining(
        'Preparado en study_hub: R4H010, ${day8 ? 'Day 8' : 'Day 0'}. $counts números de serie.',
      );
      final sep = Platform.pathSeparator;
      // The folder of study_hub, not the one saved on this computer.
      final folder = find.textContaining('${root.path}${sep}R4H010$sep${day8 ? 'D8' : 'D0'}');
      await wait(() => note.evaluate().isNotEmpty && folder.evaluate().isNotEmpty);
      expect(note, findsOneWidget);
      expect(folder, findsOneWidget);

      Finder keyed(String start, String end) => find.byWidgetPredicate((w) {
            final k = w.key;
            return k is ValueKey<String> && k.value.startsWith(start) && k.value.endsWith(end);
          });
      String field(String start, String id) =>
          tester.widget<TextFormField>(keyed(start, '-$id')).controller!.text;
      bool ticked(String key) => tester
          .widget<Checkbox>(find.descendant(of: keyed('init-', '-$key'), matching: find.byType(Checkbox)))
          .value!;

      await tester.tap(find.textContaining('PREPARAR SESIÓN'));
      await wait(() => keyed('serial-', '-ax3_wnd').evaluate().isNotEmpty);
      expect(field('serial-', 'ax3_wnd'), '17001');
      expect(field('serial-', 'ax6_ankle_l'), '6012345');
      expect(field('serial-', 'ax3_wd'), '');
      expect(ticked('lab:ax3_wnd'), isTrue);
      expect(ticked('lab:ax6_ankle_l'), isFalse);
      if (!day8) {
        expect(field('fl-serial-', 'ax6_ankle_l'), '6099999');
        expect(ticked('free_living:ax6_ankle_l'), isTrue);
      }
      // Read once: the next session of this same window starts empty.
      expect(StudyHubLaunch.take(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
