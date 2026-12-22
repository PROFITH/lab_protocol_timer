import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lab_protocol_timer/services/video_file_check.dart';

/// Real MP4 files (made with ffmpeg, 96×72, index at the end like the ones
/// Windows writes): 12 s of picture and sound; the same without sound; with
/// no new image between seconds 2 and 9; and with 1 s of picture for 12 s
/// of sound.
String fixture(String name) => 'test/fixtures/video/$name.mp4';

Uint8List _box(String type, List<int> payload, {bool large = false}) {
  final builder = BytesBuilder();
  final header = ByteData(large ? 16 : 8);
  header.setUint32(0, large ? 1 : payload.length + 8);
  for (var i = 0; i < 4; i++) {
    header.setUint8(4 + i, type.codeUnitAt(i));
  }
  if (large) header.setUint64(8, payload.length + 16);
  builder
    ..add(header.buffer.asUint8List())
    ..add(payload);
  return builder.toBytes();
}

Uint8List _u32s(List<int> values) {
  final data = ByteData(values.length * 4);
  for (var i = 0; i < values.length; i++) {
    data.setUint32(i * 4, values[i]);
  }
  return data.buffer.asUint8List();
}

/// A picture track at [timescale] ticks per second: each sample lasts
/// [delta] ticks and takes the bytes in [sizes].
Uint8List _videoTrack({required int timescale, required int delta, required List<int> sizes, bool version1 = false}) {
  final mdhd = version1
      ? [1, 0, 0, 0, ...List.filled(16, 0), ..._u32s([timescale]), ...List.filled(4, 0), ..._u32s([delta * sizes.length]), 0, 0, 0, 0]
      : [..._u32s([0, 0, 0, timescale, delta * sizes.length]), 0, 0, 0, 0];
  final hdlr = [..._u32s([0, 0]), ...'vide'.codeUnits, ...List.filled(12, 0)];
  final stts = _u32s([0, 1, sizes.length, delta]);
  final stsz = _u32s([0, 0, sizes.length, ...sizes]);
  final tkhd = [...List.filled(76, 0), ..._u32s([1920 << 16, 1080 << 16])];
  return _box('trak', [
    ..._box('tkhd', tkhd),
    ..._box('mdia', [
      ..._box('mdhd', mdhd),
      ..._box('hdlr', hdlr),
      ..._box('minf', _box('stbl', [..._box('stts', stts), ..._box('stsz', stsz)])),
    ]),
  ]);
}

Future<String> _write(Directory dir, String name, List<int> bytes) async {
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes);
  return file.path;
}

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('lpt_video_check'));
  tearDown(() async => dir.delete(recursive: true));

  test('reads how long the picture and the sound of a video last', () async {
    final info = await probeMp4(fixture('ok'));
    final video = info.video!;
    expect(video.duration, const Duration(seconds: 12));
    expect(video.samples, 360);
    expect(video.samplesPerSecond, closeTo(30, 0.01));
    expect((video.width, video.height), (96, 72));
    expect(video.longestSample.inMilliseconds, closeTo(33, 1));
    expect(video.bytesPerMinute, hasLength(1));
    expect(video.bytesPerMinute.single, video.bytes);
    // ffprobe gives 7308 bit/s for this picture.
    expect(video.bitsPerSecond, closeTo(7308, 40));
    expect(info.audio!.duration.inMilliseconds, closeTo(12000, 150));
    expect(info.fileSize, File(fixture('ok')).lengthSync());
  });

  test('a complete video has no problems', () async {
    final check = await VideoFileCheck.run(fixture('ok'), expected: const Duration(seconds: 12));
    expect(check.problems, isEmpty);
    expect(check.ok, isTrue);
    expect(check.name, 'ok.mp4');
    expect(check.summary, startsWith('imagen 0:12, 360 imágenes (30.0/s), 96×72, 0.01 Mbit/s · sonido 0:1'));
    expect(check.toJson(), containsPair('video_frames', 360));
    expect(check.report, contains('El archivo está completo.'));
  });

  test('the recording takes a moment to start and to stop: a little shorter is fine', () async {
    final check = await VideoFileCheck.run(fixture('ok'), expected: const Duration(seconds: 16));
    expect(check.problems, isEmpty);
  });

  test('a video much shorter than the session is told (10/11/2026: a video of 1 s)', () async {
    final check = await VideoFileCheck.run(fixture('short_video'), expected: const Duration(seconds: 12));
    expect(check.problems, ['la imagen dura 0:01 y la grabación duró 0:12']);
    expect(check.toJson()['problems'], hasLength(1));
  });

  test('a video without the sound that was asked for is told', () async {
    final with_ = await VideoFileCheck.run(fixture('no_audio'), expected: const Duration(seconds: 12));
    expect(with_.problems, ['no tiene sonido']);
    final without = await VideoFileCheck.run(
      fixture('no_audio'),
      expected: const Duration(seconds: 12),
      audioExpected: false,
    );
    expect(without.problems, isEmpty);
  });

  test('a stretch without new images is told', () async {
    final check = await VideoFileCheck.run(fixture('gap'), expected: const Duration(seconds: 12));
    expect(check.problems, ['hay un hueco de 7 s sin imágenes nuevas']);
    expect(check.info!.video!.samples, 149);
  });

  test('a file that was not closed has no index', () async {
    final bytes = File(fixture('ok')).readAsBytesSync();
    final path = await _write(dir, 'cut.mp4', bytes.sublist(0, 30000));
    final check = await VideoFileCheck.run(path, expected: const Duration(seconds: 12));
    expect(check.ok, isFalse);
    expect(check.problems.single, contains('no tiene índice'));
    expect(check.summary, contains('no tiene índice'));
  });

  test('what is not a video does not break the check', () async {
    final empty = await VideoFileCheck.run(await _write(dir, 'empty.mp4', const []));
    expect(empty.problems.single, 'El archivo está vacío.');
    final text = await VideoFileCheck.run(await _write(dir, 'notes.mp4', List.filled(5000, 0x41)));
    expect(text.ok, isFalse);
    final missing = await VideoFileCheck.run('${dir.path}/nothing.mp4');
    expect(missing.problems.single, startsWith('No se pudo abrir el archivo'));
  });

  test('a video of more than 4 GB keeps its size in 64 bits', () async {
    // The box of the pictures with a 64-bit size, as in a long recording.
    final moov = _box('moov', _videoTrack(timescale: 30, delta: 1, sizes: List.filled(90, 1000)));
    final path = await _write(dir, 'large.mp4', [
      ..._box('ftyp', List.filled(8, 0)),
      ..._box('mdat', List.filled(64, 0), large: true),
      ...moov,
    ]);
    final video = (await probeMp4(path)).video!;
    expect(video.duration, const Duration(seconds: 3));
    expect(video.samples, 90);
    expect((video.width, video.height), (1920, 1080));
  });

  test('what the picture takes minute by minute shows a camera that stopped', () async {
    // Three minutes at one image a second: the second minute the camera
    // repeated the same picture, which takes almost nothing.
    final sizes = [...List.filled(60, 700000), ...List.filled(60, 300), ...List.filled(60, 700000)];
    for (final version1 in [false, true]) {
      final path = await _write(dir, 'minutes.mp4', [
        ..._box('ftyp', List.filled(8, 0)),
        ..._box('moov', _videoTrack(timescale: 1000, delta: 1000, sizes: sizes, version1: version1)),
      ]);
      final check = await VideoFileCheck.run(path, audioExpected: false);
      final video = check.info!.video!;
      expect(video.duration, const Duration(minutes: 3));
      expect(video.bytesPerMinute, [42000000, 18000, 42000000]);
      expect(check.report, contains('min   0-  2:  5.60  0.00  5.60'));
      // One image a second is too few for a video of a session.
      expect(check.problems, ['solo tiene 1.0 imágenes por segundo']);
    }
  });

  test('an index that claims millions of images does not hang the check', () async {
    final stts = _u32s([0, 1, 0xFFFFFFFF, 1]);
    final stsz = _u32s([0, 0, 0xFFFFFFFF, 10, 20]);
    final trak = _box('trak', [
      ..._box('mdia', [
        ..._box('mdhd', [..._u32s([0, 0, 0, 30, 0]), 0, 0, 0, 0]),
        ..._box('hdlr', [..._u32s([0, 0]), ...'vide'.codeUnits, ...List.filled(12, 0)]),
        ..._box('minf', _box('stbl', [..._box('stts', stts), ..._box('stsz', stsz)])),
      ]),
    ]);
    final path = await _write(dir, 'bad.mp4', _box('moov', trak));
    final check = await VideoFileCheck.run(path, timeout: const Duration(seconds: 5));
    expect(check.info, isNotNull);
    expect(check.info!.video!.bytes, 30);
  });
}
