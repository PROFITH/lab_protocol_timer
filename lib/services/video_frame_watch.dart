import 'package:camera_windows/frame_monitor.dart';

/// What the image of a camera did during one recording.
class VideoImageReport {
  const VideoImageReport({
    required this.duration,
    required this.frames,
    required this.changedFrames,
    required this.stopped,
    required this.longestStop,
  });

  /// Time watched.
  final Duration duration;

  /// Images the camera delivered, and how many differed from the one before.
  final int frames;
  final int changedFrames;

  /// Time with the image stopped, in stretches of two seconds or more.
  final Duration stopped;
  final Duration longestStop;

  double get _seconds => duration.inMilliseconds / 1000;
  double get framesPerSecond => _seconds <= 0 ? 0 : frames / _seconds;
  double get changedPerSecond => _seconds <= 0 ? 0 : changedFrames / _seconds;
  double get stoppedFraction =>
      duration <= Duration.zero ? 0 : (stopped.inMilliseconds / duration.inMilliseconds).clamp(0, 1).toDouble();

  /// The video shows what happened: the image was not stopped for long.
  bool get ok {
    if (duration < const Duration(seconds: 5)) return true;
    if (frames == 0) return false;
    return longestStop < VideoFrameWatch.defaultFrozenAfter && stoppedFraction < 0.05 && changedPerSecond >= 3;
  }

  /// In words for the evaluator and for the session log.
  String get summary {
    if (duration >= const Duration(seconds: 5) && frames == 0) {
      return 'LA CÁMARA NO ENTREGÓ NINGUNA IMAGEN en ${formatSpan(duration)}';
    }
    final rate = '${changedPerSecond.toStringAsFixed(changedPerSecond < 10 ? 1 : 0)} imágenes distintas por segundo';
    if (stopped == Duration.zero) return 'imagen en movimiento todo el tiempo ($rate)';
    final percent = (stoppedFraction * 100).round();
    final text = 'imagen parada ${formatSpan(stopped)} de ${formatSpan(duration)}'
        ' (${percent < 1 ? '<1' : percent} %), parada más larga ${formatSpan(longestStop)}; $rate';
    return ok ? text : text.replaceFirst('imagen parada', 'IMAGEN PARADA');
  }

  Map<String, dynamic> toJson() => {
        'seconds': double.parse(_seconds.toStringAsFixed(1)),
        'frames': frames,
        'changed_frames': changedFrames,
        'stopped_seconds': double.parse((stopped.inMilliseconds / 1000).toStringAsFixed(1)),
        'longest_stop_seconds': double.parse((longestStop.inMilliseconds / 1000).toStringAsFixed(1)),
        'ok': ok,
      };

  /// «45 s», «3 min 05 s», «1 h 02 min».
  static String formatSpan(Duration span) {
    final seconds = span.inSeconds;
    if (seconds < 60) return '$seconds s';
    if (seconds < 3600) return '${seconds ~/ 60} min ${(seconds % 60).toString().padLeft(2, '0')} s';
    return '${seconds ~/ 3600} h ${((seconds % 3600) ~/ 60).toString().padLeft(2, '0')} min';
  }
}

class _Reading {
  const _Reading(this.at, this.frames, this.changed);
  final DateTime at;
  final int frames;
  final int changed;
}

/// Follows whether the image of a camera changes, from what the camera
/// plugin counts ([CameraFrameStats], read about once a second).
///
/// On 11/12/2026 the phone used as the laboratory camera (DroidCam) froze:
/// Windows went on delivering the same picture, the app got no error and
/// the video file kept growing (its sound went on), so an hour of session
/// was recorded with a frozen image. A camera can also deliver nothing at
/// all; both look the same here: the image does not change.
class VideoFrameWatch {
  VideoFrameWatch({
    this.frozenAfter = defaultFrozenAfter,
    this.stopAfter = const Duration(seconds: 2),
  });

  static const defaultFrozenAfter = Duration(seconds: 10);

  /// The image is frozen when it has not changed for this long.
  final Duration frozenAfter;

  /// A stretch without change counts as a stop of the image from this long.
  final Duration stopAfter;

  /// Fewer different images than this per second, over [_jumpyWindow], is
  /// an image that jumps; it is fine again when it has changed all through
  /// [_steadyWindow] at [_steadyRate] or more.
  static const _jumpyRate = 3.0;
  static const _jumpyWindow = Duration(seconds: 20);
  static const _steadyRate = 5.0;
  static const _steadyWindow = Duration(seconds: 5);

  final List<_Reading> _recent = [];
  int _framesBase = 0;
  int _changedBase = 0;
  int _rawFrames = 0;
  int _rawChanged = 0;
  DateTime? _silentSince;

  bool _frozen = false;
  String? _problem;
  Duration _sinceChange = Duration.zero;

  // Of the recording being watched.
  DateTime? _recordingSince;
  int _recordingFrames = 0;
  int _recordingChanged = 0;
  Duration _stopped = Duration.zero;
  Duration _longestStop = Duration.zero;
  Duration _openStop = Duration.zero;

  // Of the minute being counted.
  DateTime? _minuteSince;
  int _minuteFrames = 0;
  int _minuteChanged = 0;
  Duration _minuteLongest = Duration.zero;

  /// The image is frozen or jumps.
  bool get frozen => _frozen;

  /// While [frozen]: what happens, in words for the evaluator.
  String? get problem => _problem;

  /// How long ago the image changed last.
  Duration get sinceChange => _sinceChange;

  int get _frames => _framesBase + _rawFrames;
  int get _changed => _changedBase + _rawChanged;

  /// The camera was opened again: its counts start from zero.
  void restartCounts() {
    _framesBase += _rawFrames;
    _changedBase += _rawChanged;
    _rawFrames = 0;
    _rawChanged = 0;
    _silentSince = null;
  }

  /// Feeds what the camera has delivered so far ([stats] null: nothing
  /// yet). Returns true when [frozen] has changed.
  bool update(CameraFrameStats? stats, DateTime now) {
    final Duration sinceFrame;
    if (stats == null) {
      _silentSince ??= now;
      sinceFrame = _sinceChange = now.difference(_silentSince!);
    } else {
      _silentSince = null;
      if (stats.frames < _rawFrames || stats.changedFrames < _rawChanged) restartCounts();
      _rawFrames = stats.frames;
      _rawChanged = stats.changedFrames;
      sinceFrame = stats.sinceFrame;
      _sinceChange = stats.sinceChange;
    }

    final previous = _recent.isEmpty ? null : _recent.last;
    final newFrames = previous == null ? 0 : _frames - previous.frames;
    final newChanged = previous == null ? 0 : _changed - previous.changed;
    _recent.add(_Reading(now, _frames, _changed));
    _recent.removeWhere((r) => now.difference(r.at) > _jumpyWindow + const Duration(seconds: 2));

    _countMinute(now, newFrames, newChanged);
    _countRecording(now, newFrames, newChanged);

    final was = _frozen;
    final still = _sinceChange >= frozenAfter;
    final jumpy = _rate(_jumpyWindow, now);
    if (!_frozen) {
      if (still || (jumpy != null && jumpy < _jumpyRate)) _frozen = true;
    } else if (!still && _steady(now)) {
      _frozen = false;
    }

    if (!_frozen) {
      _problem = null;
    } else if (sinceFrame >= frozenAfter) {
      _problem = 'La cámara no entrega imágenes desde hace ${VideoImageReport.formatSpan(sinceFrame)}';
    } else if (still) {
      _problem = 'La imagen de la cámara está parada desde hace ${VideoImageReport.formatSpan(_sinceChange)}';
    } else {
      final window = _recent.isEmpty ? Duration.zero : now.difference(_recent.first.at);
      final seconds = window > _jumpyWindow ? _jumpyWindow.inSeconds : window.inSeconds;
      final distinct = jumpy == null ? 0 : (jumpy * seconds).round();
      _problem = 'La imagen de la cámara va a saltos: $distinct imágenes distintas en los últimos $seconds s';
    }
    return was != _frozen;
  }

  /// Different images per second over the last [window]; null until that
  /// much has been watched.
  double? _rate(Duration window, DateTime now) {
    _Reading? first;
    for (final reading in _recent) {
      // The oldest reading that is not older than the window (with the
      // slack of one late reading).
      if (now.difference(reading.at) <= window + const Duration(milliseconds: 500)) {
        first = reading;
        break;
      }
    }
    if (first == null) return null;
    final span = now.difference(first.at);
    if (span < window - const Duration(milliseconds: 500)) return null;
    return (_changed - first.changed) / (span.inMilliseconds / 1000);
  }

  /// The image moves again: over the last [_steadyWindow] it has changed
  /// between every two readings, at [_steadyRate] or more. A single new
  /// picture after a freeze is not a camera that works.
  bool _steady(DateTime now) {
    final rate = _rate(_steadyWindow, now);
    if (rate == null || rate < _steadyRate) return false;
    _Reading? previous;
    for (final reading in _recent) {
      if (now.difference(reading.at) > _steadyWindow + const Duration(milliseconds: 500)) continue;
      if (previous != null && reading.changed <= previous.changed) return false;
      previous = reading;
    }
    return true;
  }

  // ---------------------------------------------------------------------------
  // The recording
  // ---------------------------------------------------------------------------

  void startRecording(DateTime now) {
    _recordingSince = now;
    _recordingFrames = 0;
    _recordingChanged = 0;
    _stopped = Duration.zero;
    _longestStop = Duration.zero;
    _openStop = Duration.zero;
  }

  void _countRecording(DateTime now, int newFrames, int newChanged) {
    final since = _recordingSince;
    if (since == null) return;
    _recordingFrames += newFrames;
    _recordingChanged += newChanged;
    // The stretch without change, as far as it belongs to this recording.
    final recorded = now.difference(since);
    final stretch = _sinceChange < recorded ? _sinceChange : recorded;
    if (stretch >= stopAfter && stretch >= _openStop) {
      _openStop = stretch;
    } else {
      // The image changed: the stop that was open has ended.
      _closeStop();
      if (stretch >= stopAfter) _openStop = stretch;
    }
  }

  void _closeStop() {
    _stopped += _openStop;
    if (_openStop > _longestStop) _longestStop = _openStop;
    _openStop = Duration.zero;
  }

  /// Ends the recording being watched; null if none was.
  VideoImageReport? endRecording(DateTime now) {
    final since = _recordingSince;
    if (since == null) return null;
    _closeStop();
    _recordingSince = null;
    return VideoImageReport(
      duration: now.difference(since),
      frames: _recordingFrames,
      changedFrames: _recordingChanged,
      stopped: _stopped,
      longestStop: _longestStop,
    );
  }

  // ---------------------------------------------------------------------------
  // The minute, for the log of the app
  // ---------------------------------------------------------------------------

  void _countMinute(DateTime now, int newFrames, int newChanged) {
    _minuteSince ??= now;
    _minuteFrames += newFrames;
    _minuteChanged += newChanged;
    if (_sinceChange > _minuteLongest) _minuteLongest = _sinceChange;
  }

  /// A line with what the camera delivered since the last one, once
  /// [every] has passed; null before.
  String? takeLine(DateTime now, {Duration every = const Duration(minutes: 1)}) {
    final since = _minuteSince;
    if (since == null) return null;
    final span = now.difference(since);
    if (span < every) return null;
    final seconds = span.inMilliseconds / 1000;
    final line = '${seconds.round()} s: $_minuteFrames imágenes (${(_minuteFrames / seconds).toStringAsFixed(1)}/s), '
        '$_minuteChanged distintas (${(_minuteChanged / seconds).toStringAsFixed(1)}/s), '
        'mayor parada ${(_minuteLongest.inMilliseconds / 1000).toStringAsFixed(1)} s';
    _minuteSince = now;
    _minuteFrames = 0;
    _minuteChanged = 0;
    _minuteLongest = Duration.zero;
    return line;
  }
}
