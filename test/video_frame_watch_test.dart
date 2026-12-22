import 'package:camera_windows/frame_monitor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/services/video_frame_watch.dart';

/// A camera as the plugin counts it, read once a second.
class _Camera {
  int frames = 0;
  int changed = 0;
  double sinceFrame = 0;
  double sinceChange = 0;

  /// One more second in which the camera delivers [fps] images, [distinct]
  /// of them different from the one before.
  CameraFrameStats second({int fps = 30, int? distinct}) {
    final moved = distinct ?? fps;
    frames += fps;
    changed += moved;
    sinceFrame = fps > 0 ? 0.02 : sinceFrame + 1;
    sinceChange = moved > 0 ? 0.02 : sinceChange + 1;
    return CameraFrameStats(
      frames: frames,
      changedFrames: changed,
      sinceFrame: Duration(milliseconds: (sinceFrame * 1000).round()),
      sinceChange: Duration(milliseconds: (sinceChange * 1000).round()),
    );
  }
}

void main() {
  late VideoFrameWatch watch;
  late _Camera camera;
  late DateTime now;

  setUp(() {
    watch = VideoFrameWatch();
    camera = _Camera();
    now = DateTime.utc(2026, 12, 11, 18, 32);
  });

  /// Feeds [seconds] readings; returns how many times the state changed.
  int run(int seconds, {int fps = 30, int? distinct}) {
    var changes = 0;
    for (var i = 0; i < seconds; i++) {
      now = now.add(const Duration(seconds: 1));
      if (watch.update(camera.second(fps: fps, distinct: distinct), now)) changes++;
    }
    return changes;
  }

  test('a camera that moves is never frozen', () {
    watch.startRecording(now);
    expect(run(120), 0);
    expect(watch.frozen, isFalse);
    expect(watch.problem, isNull);
    final report = watch.endRecording(now)!;
    expect(report.ok, isTrue);
    expect(report.frames, 3570, reason: 'the first reading only sets where the counts start');
    expect(report.stopped, Duration.zero);
    expect(report.summary, 'imagen en movimiento todo el tiempo (30 imágenes distintas por segundo)');
  });

  test('a source that repeats the same picture is frozen after 10 s, with no error from the camera', () {
    // 11/12/2026: the phone froze and Windows went on delivering its last
    // picture thirty times a second.
    watch.startRecording(now);
    run(30);
    expect(run(9, distinct: 0), 0);
    expect(watch.frozen, isFalse);
    expect(run(1, distinct: 0), 1);
    expect(watch.frozen, isTrue);
    expect(watch.problem, 'La imagen de la cámara está parada desde hace 10 s');
    run(110, distinct: 0);
    expect(watch.problem, 'La imagen de la cámara está parada desde hace 2 min 00 s');

    // The evaluator wakes the phone up.
    expect(run(4), 0, reason: 'a few images are not yet a camera that moves');
    expect(watch.frozen, isTrue);
    expect(run(2), 1);
    expect(watch.frozen, isFalse);
    expect(watch.problem, isNull);

    run(24);
    final report = watch.endRecording(now)!;
    expect(report.duration, const Duration(seconds: 180));
    expect(report.stopped.inSeconds, 120);
    expect(report.longestStop.inSeconds, 120);
    expect(report.ok, isFalse);
    expect(report.summary, startsWith('IMAGEN PARADA 2 min 00 s de 3 min 00 s (67 %), parada más larga 2 min 00 s'));
  });

  test('a camera that delivers nothing at all says so', () {
    run(20);
    run(12, fps: 0);
    expect(watch.frozen, isTrue);
    expect(watch.problem, 'La cámara no entrega imágenes desde hace 12 s');
  });

  test('a camera that never delivered an image is told too', () {
    for (var i = 0; i < 11; i++) {
      now = now.add(const Duration(seconds: 1));
      watch.update(null, now);
    }
    expect(watch.frozen, isTrue);
    expect(watch.problem, 'La cámara no entrega imágenes desde hace 10 s');
  });

  test('an image that only changes now and then is told as jumping', () {
    watch.startRecording(now);
    run(30);
    // A new picture every four seconds: never ten seconds without change.
    var told = 0;
    for (var i = 0; i < 15; i++) {
      told += run(3, distinct: 0);
      told += run(1, distinct: 1);
    }
    expect(told, 1);
    expect(watch.frozen, isTrue);
    expect(watch.problem, startsWith('La imagen de la cámara va a saltos: 5 imágenes distintas en los últimos 20 s'));
    final report = watch.endRecording(now)!;
    expect(report.ok, isFalse);
    expect(report.stopped.inSeconds, greaterThan(25));
    expect(report.longestStop.inSeconds, lessThan(5));
  });

  test('a slow camera (low light) is not frozen', () {
    expect(run(120, fps: 8), 0);
    expect(watch.frozen, isFalse);
  });

  test('a camera opened again goes on counting', () {
    watch.startRecording(now);
    run(10);
    camera = _Camera();
    watch.restartCounts();
    run(10);
    final report = watch.endRecording(now)!;
    expect(report.frames, 30 * 19);
    expect(report.ok, isTrue);
  });

  test('a camera whose counts start again without notice is not counted backwards', () {
    watch.startRecording(now);
    run(10);
    camera = _Camera();
    run(10);
    expect(watch.endRecording(now)!.frames, 30 * 19);
  });

  test('the stop of a recording that starts with the image already frozen counts from its start', () {
    run(5);
    run(300, distinct: 0);
    expect(watch.frozen, isTrue);
    watch.startRecording(now);
    run(60, distinct: 0);
    final report = watch.endRecording(now)!;
    expect(report.stopped.inSeconds, 60);
    expect(report.longestStop.inSeconds, 60);
    expect(report.summary, startsWith('IMAGEN PARADA 1 min 00 s de 1 min 00 s (100 %)'));
  });

  test('short stops are added up but do not spoil a video', () {
    watch.startRecording(now);
    run(100);
    run(3, distinct: 0);
    run(100);
    final report = watch.endRecording(now)!;
    expect(report.stopped.inSeconds, 3);
    expect(report.ok, isTrue);
    expect(report.summary, startsWith('imagen parada 3 s de 3 min 23 s (1 %), parada más larga 3 s'));
  });

  test('a camera that gave no image during a whole recording', () {
    watch.startRecording(now);
    for (var i = 0; i < 30; i++) {
      now = now.add(const Duration(seconds: 1));
      watch.update(null, now);
    }
    final report = watch.endRecording(now)!;
    expect(report.ok, isFalse);
    expect(report.summary, 'LA CÁMARA NO ENTREGÓ NINGUNA IMAGEN en 30 s');
  });

  test('no recording, no report', () {
    run(5);
    expect(watch.endRecording(now), isNull);
  });

  test('a line for the log of the app every minute', () {
    run(1);
    expect(watch.takeLine(now), isNull);
    run(40);
    run(5, distinct: 0);
    run(15);
    expect(watch.takeLine(now), '60 s: 1800 imágenes (30.0/s), 1650 distintas (27.5/s), mayor parada 5.0 s');
    run(59);
    expect(watch.takeLine(now), isNull);
    run(1);
    expect(watch.takeLine(now), '60 s: 1800 imágenes (30.0/s), 1800 distintas (30.0/s), mayor parada 0.0 s');
  });

  test('times in words', () {
    expect(VideoImageReport.formatSpan(const Duration(seconds: 45)), '45 s');
    expect(VideoImageReport.formatSpan(const Duration(seconds: 185)), '3 min 05 s');
    expect(VideoImageReport.formatSpan(const Duration(seconds: 3740)), '1 h 02 min');
  });
}
