import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/models/activity_battery.dart';
import 'package:lab_protocol_timer/session/protocol_engine.dart';
import 'package:lab_protocol_timer/session/session_clock.dart';
import 'package:lab_protocol_timer/setup/protocol_editor_page.dart';

ActivityBattery protocol(String id) =>
    ActivityBattery.parse(File('assets/protocols/$id.json').readAsStringSync());

/// Runs the whole battery with no waits and returns its engine.
ProtocolEngine runAll(ActivityBattery b) {
  final clock = FakeSessionClock();
  final e = ProtocolEngine(
    clock: clock,
    planFor: (i) {
      final a = b.activityAt(i)!;
      return ActivityPlan(
        index: i,
        name: a.name,
        prepSeconds: a.prepSeconds ?? 30,
        mainSeconds: a.durationSeconds!,
        postSeconds: a.postSeconds ?? 30,
        animation: a.animationOrGuess,
        syncBefore: a.syncBefore,
        syncAfter: a.syncAfter,
      );
    },
    lastIndex: b.activities.length,
    lapMode: false,
    sync: b.sync,
  );
  e.start();
  for (var ms = 0; ms < (b.plannedSeconds() + 60) * 1000; ms += 200) {
    clock.advance(const Duration(milliseconds: 200));
    e.tick();
  }
  expect(e.protocolComplete, isTrue);
  return e;
}

BatteryActivity activity(Map<String, Object?> extra) =>
    BatteryActivity.fromJson({'name': 'Sentado', 'duration_seconds': 60, 'animation': 'sit', ...extra});

ActivityBattery battery(List<BatteryActivity> activities, String auto) => ActivityBattery.fromJson({
      'protocol_id': 'x',
      'title': 'x',
      'sync': {'kind': 'clap', 'auto': auto},
      'activities': [for (final a in activities) a.toJson()],
      'sensors': <Object?>[],
    });

void main() {
  test('RUN4HEALTH asks for two jumps in each visit', () {
    for (final (id, first, last) in [('run4health_base', 1, 30), ('run4health_day8_base', 1, 10)]) {
      final b = protocol(id);
      final e = runAll(b);
      final windows = e.syncWindows;
      expect(windows.map((w) => w.syncKind), ['jump', 'jump'], reason: id);
      expect(windows.map((w) => w.activityIndex), [first, last], reason: id);
      expect(windows.map((w) => w.phase), everyElement('static_post'));
      // After the last activity the button repeats a jump that went wrong.
      expect(e.phase, SessionPhase.wait);
      expect(e.syncAvailable, isTrue);
      expect(e.syncKindNow, 'jump');
      final planned = b.plannedSyncs(minSeconds: ProtocolEngine.minStaticForAutoCue);
      expect(planned.cues, hasLength(2));
      expect(planned.tooShort, isEmpty);
    }
  });

  test('RUN4HEALTH: 30 s at most between activities, and a manual pause at each change of machine', () {
    for (final id in ['run4health_base', 'run4health_day8_base']) {
      final activities = protocol(id).activities;
      String? machine(BatteryActivity a) => a.name.contains('en cinta')
          ? 'treadmill'
          : a.name.startsWith('Bicicleta')
              ? 'bike'
              : null;
      String? last;
      for (var i = 0; i < activities.length; i++) {
        final a = activities[i];
        // Written in the file: the Research Monitor cannot change them.
        expect(a.prepSeconds, isNotNull, reason: a.name);
        expect(a.postSeconds, isNotNull, reason: a.name);
        if (i > 0) expect(activities[i - 1].postSeconds! + a.prepSeconds!, lessThanOrEqualTo(30), reason: a.name);
        final now = machine(a);
        if (now != null && now != last) expect(a.waitBefore, isTrue, reason: a.name);
        if (now != null) last = now;
        // The rest between the bike and the treadmill is a new machine too.
        if (a.name == 'Descanso sentado') last = null;
      }
    }
  });

  test('what an activity asks for goes over the protocol', () {
    final b = battery([
      activity({'sync_before': 'none', 'sync_after': 'jump'}),
      activity({}),
    ], 'every_static');
    final windows = runAll(b).syncWindows;
    expect(windows.map((w) => (w.activityIndex, w.phase, w.syncKind)), [
      (1, 'static_post', 'jump'),
      (2, 'static_prep', 'clap'),
      (2, 'static_post', 'clap'),
    ]);
  });

  test('a cue asked for in a static phase too short is told, not given', () {
    final b = battery([activity({'prep_seconds': 10, 'sync_before': 'clap'})], 'marked');
    expect(runAll(b).syncWindows, isEmpty);
    final planned = b.plannedSyncs(minSeconds: ProtocolEngine.minStaticForAutoCue);
    expect(planned.cues, isEmpty);
    expect(planned.tooShort.single.activityIndex, 1);
  });

  test('the marks are kept in the JSON, and a wrong one is refused', () {
    final a = activity({'sync_before': 'clap', 'sync_after': 'none'});
    expect(jsonDecode(jsonEncode(a.toJson())), containsPair('sync_before', 'clap'));
    expect(BatteryActivity.fromJson(a.toJson()).syncAfter, SyncMark.none);
    expect(activity({}).toJson().keys, isNot(contains('sync_before')));
    expect(() => activity({'sync_after': 'salto'}), throwsFormatException);
  });

  testWidgets('the editor sets the cue of an activity', (tester) async {
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    ActivityBattery? result;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => result = await Navigator.of(context).push<ActivityBattery>(
            MaterialPageRoute(
              builder: (_) => ProtocolEditorPage(initial: battery([activity({})], 'every_static')),
            ),
          ),
          child: const Text('abrir'),
        ),
      ),
    ));
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sync_auto')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Solo donde lo pide cada actividad').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Sentado'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('sync_after')));
    await tester.tap(find.byKey(const ValueKey('sync_after')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Salto').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Aceptar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('al acabar: salto'), findsOneWidget);
    await tester.tap(find.text('Usar en esta sesión'));
    await tester.pumpAndSettle();
    expect(result!.sync.auto, AutoSync.marked);
    expect(result!.activities.single.syncAfter, SyncMark.jump);
    expect(result!.activities.single.syncBefore, isNull);
  });
}
