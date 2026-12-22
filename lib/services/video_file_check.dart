import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// A track (picture or sound) of an MP4 file, as its index describes it.
class Mp4Track {
  const Mp4Track({
    required this.kind,
    required this.duration,
    required this.samples,
    required this.bytes,
    required this.longestSample,
    this.bytesPerMinute = const [],
    this.width = 0,
    this.height = 0,
  });

  /// `vide`, `soun`…
  final String kind;

  /// What its samples last, added up.
  final Duration duration;

  /// Images of the picture, or packets of the sound.
  final int samples;

  /// What its samples take in the file.
  final int bytes;

  /// The longest a single sample lasts: in the picture, the longest time
  /// one image stays because none follows it.
  final Duration longestSample;

  /// What the samples of each minute take.
  final List<int> bytesPerMinute;

  final int width;
  final int height;

  double get _seconds => duration.inMicroseconds / 1e6;

  double get samplesPerSecond => _seconds <= 0 ? 0 : samples / _seconds;

  double get bitsPerSecond => _seconds <= 0 ? 0 : bytes * 8 / _seconds;
}

/// What an MP4 file says about itself.
class Mp4Info {
  const Mp4Info({required this.fileSize, required this.tracks});

  final int fileSize;
  final List<Mp4Track> tracks;

  Mp4Track? get video => _first('vide');
  Mp4Track? get audio => _first('soun');

  Mp4Track? _first(String kind) {
    for (final track in tracks) {
      if (track.kind == kind) return track;
    }
    return null;
  }
}

class Mp4ProbeException implements Exception {
  const Mp4ProbeException(this.message);

  /// In words for the evaluator.
  final String message;

  @override
  String toString() => message;
}

/// Reads the index of an MP4 file (its `moov` box): how long the picture
/// and the sound last, how many images there are and what they take. It
/// does not decode anything, so it takes a moment even for a video of
/// hours.
Future<Mp4Info> probeMp4(String path) async {
  final file = File(path);
  final RandomAccessFile raf;
  try {
    raf = await file.open();
  } on FileSystemException catch (e) {
    throw Mp4ProbeException('No se pudo abrir el archivo: ${e.osError?.message ?? e.message}');
  }
  try {
    final length = await raf.length();
    if (length < 16) throw const Mp4ProbeException('El archivo está vacío.');
    var offset = 0;
    var boxes = 0;
    while (offset + 8 <= length && boxes < 10000) {
      boxes++;
      await raf.setPosition(offset);
      final header = ByteData.sublistView(await raf.read(16));
      if (header.lengthInBytes < 8) break;
      var size = header.getUint32(0);
      final type = String.fromCharCodes(header.buffer.asUint8List(header.offsetInBytes + 4, 4));
      var headerSize = 8;
      if (size == 1) {
        if (header.lengthInBytes < 16) break;
        size = header.getUint64(8);
        headerSize = 16;
      } else if (size == 0) {
        size = length - offset;
      }
      if (size < headerSize) break;
      if (type == 'moov') {
        final payload = size - headerSize;
        if (payload > 512 * 1024 * 1024 || offset + size > length) {
          throw const Mp4ProbeException('El índice del vídeo está dañado.');
        }
        await raf.setPosition(offset + headerSize);
        final moov = await raf.read(payload);
        return Mp4Info(fileSize: length, tracks: _tracks(ByteData.sublistView(moov)));
      }
      offset += size;
    }
    throw const Mp4ProbeException(
        'El archivo no tiene índice (moov): la grabación no se cerró bien y puede que no se abra.');
  } finally {
    await raf.close();
  }
}

/// A week: no video is longer, so an index that says more is damaged.
const _maxMinutes = 7 * 24 * 60;

/// The boxes directly inside [data], as type and payload.
Iterable<MapEntry<String, ByteData>> _boxes(ByteData data) sync* {
  var offset = 0;
  while (offset + 8 <= data.lengthInBytes) {
    var size = data.getUint32(offset);
    final type = String.fromCharCodes(data.buffer.asUint8List(data.offsetInBytes + offset + 4, 4));
    var headerSize = 8;
    if (size == 1) {
      if (offset + 16 > data.lengthInBytes) return;
      size = data.getUint64(offset + 8);
      headerSize = 16;
    } else if (size == 0) {
      size = data.lengthInBytes - offset;
    }
    if (size < headerSize || offset + size > data.lengthInBytes) return;
    yield MapEntry(type, ByteData.sublistView(data, offset + headerSize, offset + size));
    offset += size;
  }
}

ByteData? _child(ByteData data, String type) {
  for (final box in _boxes(data)) {
    if (box.key == type) return box.value;
  }
  return null;
}

List<Mp4Track> _tracks(ByteData moov) {
  final tracks = <Mp4Track>[];
  for (final box in _boxes(moov)) {
    if (box.key != 'trak') continue;
    final track = _track(box.value);
    if (track != null) tracks.add(track);
  }
  return tracks;
}

Mp4Track? _track(ByteData trak) {
  final mdia = _child(trak, 'mdia');
  if (mdia == null) return null;
  final mdhd = _child(mdia, 'mdhd');
  final hdlr = _child(mdia, 'hdlr');
  final minf = _child(mdia, 'minf');
  final stbl = minf == null ? null : _child(minf, 'stbl');
  if (mdhd == null || hdlr == null || stbl == null || hdlr.lengthInBytes < 12 || mdhd.lengthInBytes < 20) return null;

  final kind = String.fromCharCodes(hdlr.buffer.asUint8List(hdlr.offsetInBytes + 8, 4));
  final version = mdhd.getUint8(0);
  if (version == 1 && mdhd.lengthInBytes < 32) return null;
  final timescale = version == 1 ? mdhd.getUint32(20) : mdhd.getUint32(12);
  final headerDuration = version == 1 ? mdhd.getUint64(24) : mdhd.getUint32(16);
  if (timescale == 0) return null;

  // Sizes of the samples.
  final stsz = _child(stbl, 'stsz');
  var samples = 0;
  var fixedSize = 0;
  ByteData? sizes;
  if (stsz != null && stsz.lengthInBytes >= 12) {
    fixedSize = stsz.getUint32(4);
    samples = stsz.getUint32(8);
    if (fixedSize == 0) {
      samples = math.min(samples, (stsz.lengthInBytes - 12) ~/ 4);
      sizes = ByteData.sublistView(stsz, 12);
    }
  }

  // Durations of the samples, in runs.
  final stts = _child(stbl, 'stts');
  var ticks = 0;
  var longest = 0;
  var bytes = 0;
  var counted = 0;
  final perMinute = <int>[];
  final ticksPerMinute = timescale * 60;
  if (stts != null && stts.lengthInBytes >= 8) {
    final runs = math.min(stts.getUint32(4), (stts.lengthInBytes - 8) ~/ 8);
    for (var run = 0; run < runs; run++) {
      final count = stts.getUint32(8 + run * 8);
      final delta = stts.getUint32(12 + run * 8);
      if (count > 0 && delta > longest) longest = delta;
      // Sample by sample only while there are sizes to add up; the rest of
      // a run (a damaged index can claim millions) is taken at once.
      final sized = math.min(count, math.max(0, samples - counted));
      for (var i = 0; i < sized; i++) {
        final size = sizes == null ? fixedSize : sizes.getUint32(counted * 4);
        bytes += size;
        final minute = ticks ~/ ticksPerMinute;
        if (minute < _maxMinutes) {
          while (perMinute.length <= minute) {
            perMinute.add(0);
          }
          perMinute[minute] += size;
        }
        counted++;
        ticks += delta;
      }
      counted += count - sized;
      ticks += delta * (count - sized);
    }
  }
  if (stts == null || counted == 0) {
    // No durations: the header of the track is all there is.
    ticks = headerDuration;
    for (var i = 0; i < samples; i++) {
      bytes += sizes == null ? fixedSize : sizes.getUint32(i * 4);
    }
  }
  if (samples == 0) samples = counted;

  var width = 0;
  var height = 0;
  final tkhd = _child(trak, 'tkhd');
  if (tkhd != null && tkhd.lengthInBytes >= 4) {
    final at = tkhd.getUint8(0) == 1 ? 88 : 76;
    if (tkhd.lengthInBytes >= at + 8) {
      width = tkhd.getUint32(at) >> 16;
      height = tkhd.getUint32(at + 4) >> 16;
    }
  }

  Duration span(int t) => Duration(microseconds: (t * 1e6 / timescale).round());
  return Mp4Track(
    kind: kind,
    duration: span(ticks),
    samples: samples,
    bytes: bytes,
    longestSample: span(longest),
    bytesPerMinute: perMinute,
    width: width,
    height: height,
  );
}

/// A saved video, checked against what was meant to be recorded.
class VideoFileCheck {
  const VideoFileCheck({
    required this.name,
    this.info,
    this.error,
    this.expected,
    this.audioExpected = true,
  });

  /// File name, without its folder.
  final String name;
  final Mp4Info? info;

  /// Why the file could not be read.
  final String? error;

  /// How long the recording lasted on the clock, if known.
  final Duration? expected;

  /// The camera was opened with sound.
  final bool audioExpected;

  static String _nameOf(String path) => path.split(RegExp(r'[\\/]')).last;

  /// Checks the video in [path]. It never throws and never takes long: a
  /// check that fails says so in [error].
  static Future<VideoFileCheck> run(
    String path, {
    Duration? expected,
    bool audioExpected = true,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final name = _nameOf(path);
    try {
      final info = await probeMp4(path).timeout(timeout);
      return VideoFileCheck(name: name, info: info, expected: expected, audioExpected: audioExpected);
    } on Mp4ProbeException catch (e) {
      return VideoFileCheck(name: name, error: e.message, expected: expected, audioExpected: audioExpected);
    } catch (e) {
      return VideoFileCheck(
        name: name,
        error: 'No se pudo comprobar el vídeo: $e',
        expected: expected,
        audioExpected: audioExpected,
      );
    }
  }

  /// How much shorter than the recording a track may be: the recording
  /// takes a moment to start and to stop (5 s, or 1 % of a long one).
  static Duration _slack(Duration expected) {
    final onePercent = Duration(milliseconds: expected.inMilliseconds ~/ 100);
    return onePercent > const Duration(seconds: 5) ? onePercent : const Duration(seconds: 5);
  }

  /// What is wrong with the file, in words for the evaluator; empty when
  /// it holds what was recorded.
  List<String> get problems {
    final info = this.info;
    if (info == null) return [error ?? 'No se pudo comprobar el vídeo.'];
    final problems = <String>[];
    final video = info.video;
    final expected = this.expected;
    if (video == null || video.samples == 0) {
      problems.add('el archivo no tiene imagen');
    } else {
      if (expected != null && video.duration + _slack(expected) < expected) {
        problems.add('la imagen dura ${_clock(video.duration)} y la grabación duró ${_clock(expected)}');
      }
      if (video.duration >= const Duration(seconds: 10)) {
        if (video.longestSample >= const Duration(seconds: 5)) {
          problems.add('hay un hueco de ${video.longestSample.inSeconds} s sin imágenes nuevas');
        }
        if (video.samplesPerSecond < 10) {
          problems.add('solo tiene ${video.samplesPerSecond.toStringAsFixed(1)} imágenes por segundo');
        }
      }
    }
    final audio = info.audio;
    if (audioExpected) {
      if (audio == null || audio.samples == 0) {
        problems.add('no tiene sonido');
      } else if (expected != null && audio.duration + _slack(expected) < expected) {
        problems.add('el sonido dura ${_clock(audio.duration)} y la grabación duró ${_clock(expected)}');
      }
    }
    return problems;
  }

  bool get ok => problems.isEmpty;

  /// One line: what the file holds.
  String get summary {
    final info = this.info;
    if (info == null) return error ?? 'No se pudo comprobar el vídeo.';
    final video = info.video;
    final audio = info.audio;
    return [
      if (video == null)
        'sin imagen'
      else
        'imagen ${_clock(video.duration)}, ${video.samples} imágenes '
            '(${video.samplesPerSecond.toStringAsFixed(1)}/s), ${video.width}×${video.height}, '
            '${(video.bitsPerSecond / 1e6).toStringAsFixed(2)} Mbit/s',
      if (audio == null) 'sin sonido' else 'sonido ${_clock(audio.duration)}',
      '${(info.fileSize / 1e6).toStringAsFixed(0)} MB',
    ].join(' · ');
  }

  /// The whole report, for the evaluator who checks a video by hand.
  String get report {
    final info = this.info;
    final lines = <String>[name, ''];
    if (info == null) {
      lines.add(error ?? 'No se pudo comprobar el vídeo.');
      return lines.join('\n');
    }
    final video = info.video;
    final audio = info.audio;
    lines.add('Tamaño: ${(info.fileSize / 1e6).toStringAsFixed(1)} MB');
    if (video == null) {
      lines.add('Imagen: no tiene');
    } else {
      lines
        ..add('Imagen: ${_clock(video.duration)}, ${video.width}×${video.height}, ${video.samples} imágenes '
            '(${video.samplesPerSecond.toStringAsFixed(1)} por segundo), '
            '${(video.bitsPerSecond / 1e6).toStringAsFixed(2)} Mbit/s de media')
        ..add('Mayor tiempo con la misma imagen por falta de otra nueva: '
            '${(video.longestSample.inMilliseconds / 1000).toStringAsFixed(2)} s');
    }
    lines.add(audio == null ? 'Sonido: no tiene' : 'Sonido: ${_clock(audio.duration)}');
    final found = problems;
    lines
      ..add('')
      ..add(found.isEmpty
          ? 'El archivo está completo.'
          : 'PROBLEMAS: ${found.join('; ')}.');
    if (video != null && video.bytesPerMinute.isNotEmpty) {
      lines
        ..add('')
        ..add('Lo que ocupa la imagen, minuto a minuto (Mbit/s). Una cámara que entrega siempre la misma '
            'imagen suele ocupar mucho menos que una que se mueve; el archivo no dice si la imagen estaba '
            'parada, eso lo vigila la app mientras graba.');
      final perMinute = video.bytesPerMinute;
      for (var start = 0; start < perMinute.length; start += 10) {
        final end = math.min(start + 10, perMinute.length);
        final values = [
          for (var m = start; m < end; m++) (perMinute[m] * 8 / 60 / 1e6).toStringAsFixed(2).padLeft(5),
        ].join(' ');
        lines.add('min ${start.toString().padLeft(3)}-${(end - 1).toString().padLeft(3)}: $values');
      }
    }
    return lines.join('\n');
  }

  Map<String, dynamic> toJson() {
    final video = info?.video;
    final audio = info?.audio;
    return {
      'file': name,
      'ok': ok,
      if (error != null) 'error': error,
      if (info != null) 'bytes': info!.fileSize,
      if (video != null) ...{
        'video_seconds': double.parse((video.duration.inMilliseconds / 1000).toStringAsFixed(1)),
        'video_frames': video.samples,
        'video_longest_frame_seconds': double.parse((video.longestSample.inMilliseconds / 1000).toStringAsFixed(2)),
      },
      if (audio != null) 'audio_seconds': double.parse((audio.duration.inMilliseconds / 1000).toStringAsFixed(1)),
      if (expected != null) 'recording_seconds': double.parse((expected!.inMilliseconds / 1000).toStringAsFixed(1)),
      if (problems.isNotEmpty) 'problems': problems,
    };
  }

  /// «1:02:20» or «4:05».
  static String _clock(Duration span) {
    final seconds = span.inSeconds;
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }
}
