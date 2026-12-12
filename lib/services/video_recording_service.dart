import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Size;
import 'package:camera/camera.dart';
import 'package:camera_windows/audio_inputs.dart';
import 'package:camera_windows/frame_monitor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_windows/path_provider_windows.dart';
import 'package:disk_space_2/disk_space_2.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_file_check.dart';
import 'video_frame_watch.dart';
import 'video_growth_watchdog.dart';

/// Video quality. Windows encodes H.264 at a constant rate, so the file size
/// is almost exactly the bitrate times the duration; the bitrate follows the
/// size the camera really gives (a laptop camera asked for 1080p gives 720p).
enum VideoQuality {
  high('Alta', 0.18),
  normal('Normal', 0.09),
  compact('Ahorro de espacio', 0.045);

  const VideoQuality(this.label, this.bitsPerPixel);

  final String label;

  /// Bits per pixel and frame, at 30 frames/s.
  final double bitsPerPixel;
}

class VideoLogEntry {
  final String filePath;

  /// Camera of the session (`cam_room`...), empty in older logs.
  final String cameraId;
  final String participantId;
  final int activityIndex;

  /// Host UTC timestamp recorded when the camera recording
  /// command has completed successfully.
  ///
  /// This is a recording-start reference timestamp, not a
  /// guaranteed timestamp for encoded video frame 0.
  final DateTime recordingStartTime;

  /// Host UTC timestamp recorded after stopVideoRecording()
  /// has completed.
  final DateTime? recordingEndTime;

  /// What the image of the camera did while this video was recorded, when
  /// it was watched. It does not go into the video log (SAVES reads its
  /// columns): it goes into the session events and the summary.
  final VideoImageReport? imageReport;

  /// What the saved file holds (how long its picture and sound last),
  /// checked right after saving it.
  final VideoFileCheck? fileCheck;

  VideoLogEntry({
    required this.filePath,
    this.cameraId = '',
    required this.participantId,
    required this.activityIndex,
    required this.recordingStartTime,
    this.recordingEndTime,
    this.imageReport,
    this.fileCheck,
  });

  /// What is wrong with this video, in words for the evaluator: an image
  /// that was stopped while recording, or a file that does not hold what
  /// was recorded. Empty when the video is good (or was not checked).
  List<String> get problems => [
        if (imageReport case final image? when !image.ok) image.summary,
        ...?fileCheck?.problems,
      ];

  /// The checks of this video in one line, for the session log; null when
  /// nothing was checked.
  String? get checkSummary {
    final parts = [
      if (imageReport case final image?) image.summary,
      if (fileCheck case final file?) 'archivo: ${file.summary}',
      if (fileCheck case final file? when !file.ok && file.info != null) 'PROBLEMAS: ${file.problems.join('; ')}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Duration? get duration {
    if (recordingEndTime == null) {
      return null;
    }

    return recordingEndTime!.difference(recordingStartTime);
  }

  Map<String, dynamic> toJson() => {
      'file_path': filePath,
      'camera_id': cameraId,
      'participant_id': participantId,
      'activity_index': activityIndex,
      'recording_start_time_utc':
          recordingStartTime.toUtc().toIso8601String(),
      'recording_end_time_utc':
          recordingEndTime?.toUtc().toIso8601String(),
      'duration_seconds': duration == null
          ? null
          : duration!.inMicroseconds / 1000000.0,
    };

  factory VideoLogEntry.fromJson(Map<String, dynamic> json) =>
      VideoLogEntry(
        filePath: json['file_path'] as String,
        cameraId: json['camera_id'] as String? ?? '',
        participantId: json['participant_id'] as String,
        activityIndex: json['activity_index'] as int,
        recordingStartTime:
            DateTime.parse(
              json['recording_start_time_utc'] ??
                  json['start_time_iso'],
            ).toUtc(),
        recordingEndTime:
            (json['recording_end_time_utc'] ??
                    json['end_time_iso']) ==
                null
            ? null
            : DateTime.parse(
                json['recording_end_time_utc'] ??
                    json['end_time_iso'],
              ).toUtc(),
      );

  static const String csvHeader =
      'file_path,participant_id,activity_index,'
      'recording_start_time_utc,recording_end_time_utc,duration_seconds,'
      'camera_id';

  String toCsvRow() {
    final startIso =
        recordingStartTime.toUtc().toIso8601String();

    final endIso =
        recordingEndTime?.toUtc().toIso8601String() ?? '';

    final durationSec = duration == null
        ? ''
        : (duration!.inMicroseconds / 1000000.0)
            .toStringAsFixed(6);

    return '"$filePath",'
        '"$participantId",'
        '$activityIndex,'
        '$startIso,'
        '$endIso,'
        '$durationSec,'
        '"$cameraId"';
  }
}

class VideoRecordingService {
  /// Camera of the session; it goes into the video file name.
  final String cameraId;

  VideoRecordingService({this.cameraId = ''});

  /// Folder and file stamp of the running session: every segment, also one
  /// closed when the camera recovers from an error, is kept there.
  String? sessionDirectory;
  String? sessionFileStamp;

  /// Called with each saved segment (to write its row of the video log).
  void Function(VideoLogEntry entry)? onSegmentSaved;

  /// 1080p by default (the old 480p lost detail in a whole-room view).
  ResolutionPreset resolutionPreset = ResolutionPreset.veryHigh;

  /// Normal by default: 2.5 Mbit/s at 720p (about 1.1 GB per hour) and
  /// 5.6 Mbit/s at 1080p, enough to count steps and repetitions. The old
  /// fixed 12 Mbit/s filled 1 GB in 13 minutes at 720p.
  VideoQuality quality = VideoQuality.normal;

  /// Bitrate of the open camera (0 until one is open).
  int get videoBitrate => _videoBitrate;
  int _videoBitrate = 0;

  /// Frame size the camera gave, per camera and preset, so that the next
  /// opening asks for the right bitrate straight away.
  static final Map<String, Size> _capturedSizes = {};

  static const _resolutionKey = 'lpt_video_resolution';
  static const _qualityKey = 'lpt_video_quality';
  static const _audioInputKey = 'lpt_audio_input';

  /// Microphone the cameras record (Windows endpoint id); null means the
  /// Windows default recording device. One choice for the whole computer.
  static String? audioInputId;

  /// Microphones Windows offers, empty off Windows or if they cannot be
  /// listed (then the camera records the Windows default).
  static Future<List<AudioInput>> listAudioInputs() async {
    if (kIsWeb || !Platform.isWindows) return const [];
    try {
      return await CameraWindowsAudioInputs.list();
    } catch (e) {
      debugPrint('[VIDEO] No se pudieron listar los micrófonos: $e');
      return const [];
    }
  }

  /// Tells the camera plugin which microphone to open next.
  static Future<void> _applyAudioInput() async {
    if (kIsWeb || !Platform.isWindows) return;
    try {
      await CameraWindowsAudioInputs.select(audioInputId);
    } catch (e) {
      debugPrint('[VIDEO] No se pudo elegir el micrófono: $e');
    }
  }

  /// Resolution and quality chosen last time on this computer.
  Future<void> loadSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final resolution = prefs.getString(_resolutionKey);
      final quality = prefs.getString(_qualityKey);
      resolutionPreset = ResolutionPreset.values.firstWhere((p) => p.name == resolution, orElse: () => resolutionPreset);
      this.quality = VideoQuality.values.firstWhere((q) => q.name == quality, orElse: () => this.quality);
      audioInputId = prefs.getString(_audioInputKey);
    } catch (e) {
      debugPrint('[VIDEO] No se pudieron leer los ajustes de vídeo: $e');
    }
  }

  Future<void> saveSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_resolutionKey, resolutionPreset.name);
      await prefs.setString(_qualityKey, quality.name);
      final audioInput = audioInputId;
      if (audioInput == null) {
        await prefs.remove(_audioInputKey);
      } else {
        await prefs.setString(_audioInputKey, audioInput);
      }
    } catch (e) {
      debugPrint('[VIDEO] No se pudieron guardar los ajustes de vídeo: $e');
    }
  }

  /// Nominal frame size of [preset] (the maximum height camera_windows
  /// accepts), used until the camera says its real size.
  static Size nominalSize(ResolutionPreset preset) => switch (preset) {
        ResolutionPreset.low => const Size(320, 240),
        ResolutionPreset.medium => const Size(640, 480),
        ResolutionPreset.high => const Size(1280, 720),
        ResolutionPreset.veryHigh => const Size(1920, 1080),
        ResolutionPreset.ultraHigh || ResolutionPreset.max => const Size(3840, 2160),
      };

  /// Video bitrate for frames of [size] at [quality], rounded to 0.1 Mbit/s
  /// and never below 0.5 Mbit/s.
  static int bitrateFor(Size size, VideoQuality quality) {
    final raw = size.width * size.height * 30 * quality.bitsPerPixel;
    return math.max((raw / 100000).round() * 100000, 500000);
  }

  /// GB per hour, as Windows counts them (1024³ bytes), with up to
  /// 192 kbit/s of audio.
  static double gigabytesPerHour(int videoBitrate, {bool withAudio = true}) =>
      (videoBitrate + (withAudio ? 192000 : 0)) * 3600 / 8 / (1024 * 1024 * 1024);

  /// "2,5 Mbit/s", "0,6 Mbit/s".
  static String formatBitrate(int bitrate) => '${(bitrate / 1e6).toStringAsFixed(1).replaceAll('.', ',')} Mbit/s';

  /// "≈1,1 GB por hora".
  static String formatPerHour(int bitrate, {bool withAudio = true}) {
    final gb = gigabytesPerHour(bitrate, withAudio: withAudio);
    return '≈${gb.toStringAsFixed(gb < 10 ? 1 : 0).replaceAll('.', ',')} GB por hora';
  }

  /// "Normal · 2,5 Mbit/s · ≈1,1 GB por hora" for the open camera.
  String get qualityLabel => _videoBitrate == 0
      ? quality.label
      : '${quality.label} · ${formatBitrate(_videoBitrate)} · '
          '${formatPerHour(_videoBitrate, withAudio: !audioUnavailable)}';

  /// True when the microphone could not be opened and the camera records
  /// video only.
  bool audioUnavailable = false;

  String get resolutionLabel {
    final size = _controller?.value.previewSize;
    if (size != null) {
      return '${size.width.round()}×${size.height.round()}';
    }
    return switch (resolutionPreset) {
      ResolutionPreset.high => '720p',
      ResolutionPreset.veryHigh => '1080p',
      ResolutionPreset.ultraHigh => '4K',
      _ => resolutionPreset.name,
    };
  }

  CameraController? _controller;
  List<CameraDescription> _camerasList = [];
  CameraDescription? _selectedCamera;

  bool _isInitialized = false;
  bool _isRecording = false;
  static const double minimumFreeSpaceGB = 10.0;

  /// Motivo concreto del último fallo al iniciar la grabación, para
  /// mostrarlo en la UI en lugar de un mensaje genérico.
  String? lastStartError;

  /// Último error reportado por la cámara (desconexión USB, fallo de
  /// MediaFoundation...). null si la cámara funciona.
  final ValueNotifier<String?> cameraError = ValueNotifier(null);

  /// Not null while the video being recorded has stopped growing on disk
  /// (the camera stopped giving frames to the recorder, even if the preview
  /// still moves). Only on Windows.
  final ValueNotifier<String?> recordingStalled = ValueNotifier(null);

  /// Not null while the image the camera delivers is frozen or jumps: what
  /// happens, in words. The camera gives no error then (Windows goes on
  /// delivering the last picture of a phone that froze) and the video is
  /// recorded just as frozen, so only this tells. Only on Windows.
  final ValueNotifier<String?> imageFrozen = ValueNotifier(null);

  final VideoFrameWatch _frameWatch = VideoFrameWatch();
  Timer? _frameTimer;
  bool _readingFrames = false;
  bool _frameMonitorMissing = false;

  /// Size of the file being recorded, as last seen.
  int? _recordingSize;

  final VideoGrowthWatchdog _watchdog = VideoGrowthWatchdog();
  Timer? _watchTimer;
  Set<String> _filesBeforeRecording = const {};
  String? _recordingFile;
  String? _videosFolder;

  /// Files of the Videos folder that a camera of this app is recording, so
  /// that two cameras never watch the same file.
  static final Set<String> _claimedFiles = {};

  /// Última cámara usada, para poder reintentar la conexión.
  CameraDescription? _lastCamera;
  CameraDescription? get lastCamera => _lastCamera;

  /// Carpeta donde se comprobó el espacio libre la última vez.
  String? lastCheckedPath;

  /// Se activa si la cámara abre con audio pero no consigue grabar con él;
  /// a partir de ahí se abre directamente sin audio.
  bool _recordWithoutAudio = false;

  DateTime? _currentRecordingStartTime;
  final List<VideoLogEntry> recordedVideoLogs = [];

  CameraController? get controller => _controller;
  bool get isInitialized => _isInitialized;
  bool get isRecording => _isRecording;
  List<CameraDescription> get camerasList => _camerasList;
  CameraDescription? get selectedCamera => _selectedCamera;

  // ===========================================================================
  // DETECCIÓN DE ESPACIO EN DISCO DISPONIBLE
  // ===========================================================================

  /// Free space where the videos go: [path] (the data folder), else the
  /// session folder, else Documents.
  Future<double?> getFreeDiskSpaceGB([String? path]) async {
    try {
      final target = path ?? sessionDirectory;
      final directory = target != null && Directory(target).existsSync()
          ? Directory(target)
          : await getApplicationDocumentsDirectory();

      debugPrint(
        '[VIDEO] Comprobando espacio en: ${directory.path}',
      );

      lastCheckedPath = directory.path;

      final freeSpaceMB =
          await DiskSpace.getFreeDiskSpaceForPath(directory.path);

      debugPrint(
        '[VIDEO] Free space reported by disk_space_2: '
        '$freeSpaceMB MB',
      );

      if (freeSpaceMB == null) {
        debugPrint(
          '[VIDEO] No se pudo obtener el espacio libre.',
        );
        return null;
      }

      final freeSpaceGB = freeSpaceMB / 1024;

      debugPrint(
        '[VIDEO] Espacio libre en disco: '
        '${freeSpaceGB.toStringAsFixed(2)} GB',
      );

      return freeSpaceGB;
    } catch (e, stackTrace) {
      debugPrint(
        '[VIDEO] Error comprobando espacio libre: '
        '$e\n$stackTrace',
      );

      return null;
    }
  }

  // ===========================================================================
  // DETECCIÓN DE CÁMARAS
  // ===========================================================================

  Future<List<CameraDescription>> discoverCameras() async {
    try {
      debugPrint('[VIDEO] Buscando cámaras...');

      _camerasList = await availableCameras();

      debugPrint(
        '[VIDEO] Cámaras encontradas: ${_camerasList.length}',
      );

      for (final camera in _camerasList) {
        debugPrint(
          '[VIDEO] Camera: '
          'name=${camera.name}, '
          'lensDirection=${camera.lensDirection}, '
          'sensorOrientation=${camera.sensorOrientation}',
        );
      }

      return _camerasList;
    } on CameraException catch (e) {
      debugPrint(
        '[VIDEO] CAMERA EXCEPTION buscando cámaras\n'
        'code: ${e.code}\n'
        'description: ${e.description}',
      );

      _camerasList = [];
      return [];
    } catch (e, stackTrace) {
      debugPrint(
        '[VIDEO] ERROR buscando cámaras: $e\n$stackTrace',
      );

      _camerasList = [];
      return [];
    }
  }

  // ===========================================================================
  // INICIALIZAR CÁMARA SELECCIONADA
  // ===========================================================================

  Future<bool> initializeCamera(CameraDescription camera) async {
    try {
      debugPrint(
        '[VIDEO] Inicializando cámara seleccionada: '
        '${camera.name}',
      );

      _lastCamera = camera;
      cameraError.value = null;

      // Liberar el controlador anterior, si existe.
      if (_controller != null) {
        _controller!.removeListener(_onControllerValueChanged);
        debugPrint('[VIDEO] Liberando controlador anterior...');

        try {
          await _controller!.dispose();
        } catch (e) {
          debugPrint('[VIDEO] Error liberando controlador anterior: $e');
        }

        _controller = null;
        _isInitialized = false;
        _selectedCamera = null;

        // Dar tiempo al sistema operativo para liberar el dispositivo.
        await Future.delayed(
          const Duration(milliseconds: 300),
        );
      }

      // Crear controlador para la cámara seleccionada, con audio (las
      // palmadas de sincronización). On Windows the audio comes from the
      // microphone in [audioInputId], or the Windows default recording
      // device; if it cannot be opened, the camera is opened again without
      // audio.
      audioUnavailable = _recordWithoutAudio;
      try {
        await _openController(camera, enableAudio: !_recordWithoutAudio);
      } on CameraException catch (e) {
        if (_recordWithoutAudio) rethrow;
        debugPrint(
          '[VIDEO] No se pudo abrir con audio (${e.code}); '
          'reintentando sin audio.',
        );
        try {
          await _controller?.dispose();
        } catch (_) {}
        _controller = null;
        await Future.delayed(const Duration(milliseconds: 300));
        await _openController(camera, enableAudio: false);
        audioUnavailable = true;
      }

      final freeSpaceGB = await getFreeDiskSpaceGB();

      debugPrint(
        '[VIDEO] Prueba espacio disponible: '
        '${freeSpaceGB?.toStringAsFixed(2) ?? 'desconocido'} GB',
      );

      if (!_controller!.value.isInitialized) {
        debugPrint('[VIDEO] La cámara no quedó inicializada.');

        await _controller!.dispose();
        _controller = null;
        _selectedCamera = null;
        _isInitialized = false;

        return false;
      }

      // Solo guardar la selección después de inicializar correctamente.
      _selectedCamera = camera;
      _isInitialized = true;

      _controller!.addListener(_onControllerValueChanged);
      _startFrameWatch();

      debugPrint(
        '[VIDEO] Cámara inicializada correctamente: '
        '${camera.name}',
      );

      return true;
    } on CameraException catch (e) {
      debugPrint(
        '[VIDEO] CAMERA EXCEPTION inicializando cámara\n'
        'code: ${e.code}\n'
        'description: ${e.description}',
      );

      _isInitialized = false;
      _selectedCamera = null;

      try {
        await _controller?.dispose();
      } catch (_) {}

      _controller = null;

      return false;
    } catch (e, stackTrace) {
      debugPrint(
        '[VIDEO] ERROR inicializando cámara: $e\n'
        '$stackTrace',
      );

      _isInitialized = false;
      _selectedCamera = null;

      try {
        await _controller?.dispose();
      } catch (_) {}

      _controller = null;

      return false;
    }
  }

  Future<void> _openController(
    CameraDescription camera, {
    required bool enableAudio,
  }) async {
    final key = '${camera.name}|${resolutionPreset.name}';
    if (enableAudio) await _applyAudioInput();
    await _createController(
      camera,
      enableAudio: enableAudio,
      bitrate: bitrateFor(_capturedSizes[key] ?? nominalSize(resolutionPreset), quality),
    );

    // The camera may give less than the preset (720p for 1080p): open it
    // again with the bitrate of the size it really gives.
    final size = _controller!.value.previewSize;
    if (size == null || size.isEmpty) return;
    _capturedSizes[key] = size;
    final bitrate = bitrateFor(size, quality);
    if (bitrate != _videoBitrate) {
      debugPrint('[VIDEO] La cámara da ${size.width.round()}×${size.height.round()}: '
          'se abre de nuevo a ${formatBitrate(bitrate)}.');
      try {
        await _controller!.dispose();
      } catch (_) {}
      _controller = null;
      await Future.delayed(const Duration(milliseconds: 300));
      await _createController(camera, enableAudio: enableAudio, bitrate: bitrate);
    }
  }

  Future<void> _createController(
    CameraDescription camera, {
    required bool enableAudio,
    required int bitrate,
  }) async {
    _controller = CameraController(
      camera,
      resolutionPreset,
      enableAudio: enableAudio,
      videoBitrate: bitrate,
      // No audio bitrate: camera_windows writes it as bytes per second, and
      // the AAC encoder only accepts 12000-24000, so 128000 can make Windows
      // refuse to record with audio. Without it the encoder keeps its own.
    );
    _videoBitrate = bitrate;
    // A camera opened again counts its images from zero.
    _frameWatch.restartCounts();

    debugPrint(
      '[VIDEO] CameraController creado '
      '(${resolutionPreset.name}, ${formatBitrate(bitrate)}, audio: $enableAudio).',
    );

    // Inicializar cámara.
    await _controller!.initialize();
  }

  void _onControllerValueChanged() {
    final value = _controller?.value;
    if (value == null) return;

    if (value.hasError) {
      final description = value.errorDescription ?? 'Error de cámara';
      if (cameraError.value != description) {
        debugPrint('[VIDEO] Error reportado por la cámara: $description');
        cameraError.value = description;
      }
    }
  }

  /// Cierra y vuelve a abrir el controlador de la cámara actual con otros
  /// ajustes (sin audio o a menor resolución).
  Future<void> _reopenController({required bool enableAudio}) async {
    final camera = _selectedCamera;
    if (camera == null) {
      throw StateError('No hay cámara seleccionada');
    }

    _controller?.removeListener(_onControllerValueChanged);
    try {
      await _controller?.dispose();
    } catch (_) {}
    _controller = null;
    _isInitialized = false;

    await Future.delayed(const Duration(milliseconds: 300));

    await _openController(camera, enableAudio: enableAudio);
    audioUnavailable = !enableAudio;
    _isInitialized = true;
    _controller!.addListener(_onControllerValueChanged);
    _startFrameWatch();
  }

  // ===========================================================================
  // LA IMAGEN: ¿CAMBIA?
  // ===========================================================================

  void _startFrameWatch() {
    if (!Platform.isWindows || _frameMonitorMissing) return;
    _frameTimer ??= Timer.periodic(const Duration(seconds: 1), (_) => _readFrames());
  }

  void _stopFrameWatch() {
    _frameTimer?.cancel();
    _frameTimer = null;
    if (imageFrozen.value != null) imageFrozen.value = null;
  }

  /// Reads what the camera has delivered and tells when its image stops
  /// changing or moves again.
  Future<void> _readFrames() async {
    if (_readingFrames) return;
    final controller = _controller;
    // No camera for a moment while it is opened again.
    if (controller == null || !_isInitialized || !controller.value.isInitialized) return;
    _readingFrames = true;
    try {
      final stats = await CameraWindowsFrameMonitor.stats(controller.cameraId);
      if (!identical(controller, _controller)) return;
      final now = DateTime.now();
      final name = cameraId.isEmpty ? 'cámara' : cameraId;
      if (_frameWatch.update(stats, now)) {
        debugPrint('[VIDEO] $name: ${_frameWatch.problem ?? 'la imagen vuelve a moverse'}.');
      }
      imageFrozen.value = _frameWatch.problem;
      final line = _frameWatch.takeLine(
        now,
        every: _isRecording ? const Duration(minutes: 1) : const Duration(minutes: 5),
      );
      if (line != null) {
        final size = _recordingSize;
        debugPrint('[VIDEO] $name · $line'
            '${!_isRecording ? '' : size == null ? ' · grabando' : ' · archivo ${(size / 1e6).toStringAsFixed(0)} MB'}');
      }
    } on MissingPluginException {
      // A camera plugin without the frame monitor: nothing to watch.
      _frameMonitorMissing = true;
      _stopFrameWatch();
    } catch (_) {
      // A reading that fails is skipped; the next one comes in a second.
    } finally {
      _readingFrames = false;
    }
  }

  /// Inicia la grabación. Si Windows no consigue grabar con audio o a la
  /// resolución pedida (la vista previa puede funcionar y la grabación no),
  /// lo reintenta sin audio y después a 720p.
  Future<void> _startRecordingWithFallback() async {
    final attempts = <String>[];

    try {
      await _controller!.startVideoRecording();
      return;
    } on CameraException catch (e) {
      attempts.add(
        '$resolutionLabel${audioUnavailable ? '' : ' + audio'}: '
        '${e.code} ${e.description ?? ''}'.trim(),
      );
      debugPrint('[VIDEO] Falló la grabación (${attempts.last}).');
    }

    if (!audioUnavailable) {
      try {
        await _reopenController(enableAudio: false);
        await _controller!.startVideoRecording();
        _recordWithoutAudio = true;
        debugPrint('[VIDEO] Grabando sin audio.');
        return;
      } on CameraException catch (e) {
        attempts.add('$resolutionLabel sin audio: ${e.code} ${e.description ?? ''}'.trim());
        debugPrint('[VIDEO] Falló la grabación (${attempts.last}).');
      }
    }

    if (resolutionPreset == ResolutionPreset.veryHigh ||
        resolutionPreset == ResolutionPreset.ultraHigh) {
      final previous = resolutionPreset;
      resolutionPreset = ResolutionPreset.high;
      try {
        await _reopenController(enableAudio: false);
        await _controller!.startVideoRecording();
        _recordWithoutAudio = true;
        debugPrint('[VIDEO] Grabando a 720p sin audio.');
        return;
      } on CameraException catch (e) {
        resolutionPreset = previous;
        attempts.add('720p sin audio: ${e.code} ${e.description ?? ''}'.trim());
        debugPrint('[VIDEO] Falló la grabación (${attempts.last}).');
      }
    }

    throw _RecordingStartFailed(attempts);
  }

  /// Vuelve a inicializar la última cámara usada. Si estaba grabando,
  /// intenta guardar lo grabado y empieza un nuevo segmento, que queda
  /// registrado como otra entrada del log de vídeo.
  Future<bool> recoverCamera({
    String participantSummary = '',
    int activityIndex = 0,
    bool? restartRecording,
  }) async {
    final camera = _lastCamera;
    if (camera == null) {
      lastStartError = 'No hay ninguna cámara seleccionada.';
      return false;
    }

    final wasRecording = _isRecording;
    final shouldRecord = restartRecording ?? wasRecording;

    if (wasRecording) {
      try {
        await stopSessionRecording(
          participantSummary: participantSummary,
          totalActivities: activityIndex,
        );
      } catch (e) {
        debugPrint('[VIDEO] No se pudo cerrar el segmento anterior: $e');
      }
      _isRecording = false;
    }

    final ok = await initializeCamera(camera);
    if (!ok) {
      lastStartError ??= 'No se pudo abrir la cámara ${camera.name}.';
      return false;
    }

    if (shouldRecord) {
      return startSessionRecording(
        participantSummary: participantSummary,
      );
    }

    return true;
  }

  // ===========================================================================
  // CONTROL DE GRABACIÓN DE SESIÓN CONTINUA
  // ===========================================================================

  Future<bool> startSessionRecording({
    required String participantSummary,
  }) async {
    lastStartError = null;

    if (!_isInitialized || _controller == null) {
      lastStartError =
          'La cámara no está inicializada. Vuelve a seleccionarla.';
      return false;
    }

    if (_isRecording) {
      lastStartError = 'Ya hay una grabación en curso.';
      return false;
    }

    try {

      final freeSpaceGB = await getFreeDiskSpaceGB();

      if (freeSpaceGB != null &&
          freeSpaceGB < minimumFreeSpaceGB) {
        lastStartError =
            'Espacio insuficiente en ${lastCheckedPath ?? 'la carpeta de '
            'documentos'}: ${freeSpaceGB.toStringAsFixed(1)} GB libres '
            '(mínimo ${minimumFreeSpaceGB.toStringAsFixed(0)} GB).';

        debugPrint('[VIDEO] $lastStartError');

        return false;
      }


      debugPrint('[VIDEO] Iniciando pipeline de grabación...');

      // El await completa una vez que Windows MediaFoundation inicia la captura
      await _startRecordingWithFallback();

      // Timestamp del host registrado inmediatamente después de iniciar la grabación.
      // No garantiza correspondencia exacta con el primer fotograma del vídeo.
      _currentRecordingStartTime = DateTime.now().toUtc();
      _isRecording = true;
      _frameWatch.startRecording(DateTime.now());
      _startWatching();

      debugPrint(
        '[VIDEO] Grabación iniciada en: '
        '${_currentRecordingStartTime!.toIso8601String()}',
      );

      return true;
    } on _RecordingStartFailed catch (e) {
      lastStartError =
          'La cámara no consiguió grabar. Intentos: ${e.attempts.join('; ')}.';
      debugPrint('[VIDEO] $lastStartError');
      _isRecording = false;
      return false;
    } on CameraException catch (e) {
      debugPrint('[VIDEO] CameraException: ${e.code} - ${e.description}');
      lastStartError =
          'La cámara rechazó iniciar la grabación '
          '(${e.code}: ${e.description ?? 'sin descripción'}).';
      _isRecording = false;
      return false;
    } catch (e, stackTrace) {
      debugPrint('[VIDEO] Error iniciando grabación: $e\n$stackTrace');
      lastStartError = 'Error iniciando la grabación: $e';
      _isRecording = false;
      return false;
    }
  }

  /// Stops the recording and keeps the video.
  ///
  /// With [destinationDirectory] (the session folder) the video goes there
  /// as `video_<camera>_<fileStamp>.mp4`; a second segment of the same
  /// session (resumed after a restart) gets `_2`, `_3`... Otherwise it goes
  /// to Documents/LabProtocolVideos as before.
  Future<VideoLogEntry?> stopSessionRecording({
    required String participantSummary,
    required int totalActivities,
    String? destinationDirectory,
    String? fileStamp,
  }) async {
    if (!_isInitialized || _controller == null || !_isRecording) {
      return null;
    }

    try {
      _stopWatching();
      final xFile = await _controller!.stopVideoRecording();
      final endTime = DateTime.now().toUtc();
      _isRecording = false;
      // Null off Windows and when the camera was never watched.
      final watched = _frameWatch.endRecording(DateTime.now());
      final imageReport = _frameTimer == null ? null : watched;

      final timeStr = endTime.toIso8601String().replaceAll(':', '-').split('.').first;
      final String destinationPath;
      final folder = destinationDirectory ?? sessionDirectory;
      if (folder != null) {
        final camera = cameraId.isEmpty ? 'camera' : cameraId;
        final stamp = fileStamp ?? sessionFileStamp ?? timeStr;
        final base = '$folder${Platform.pathSeparator}video_${camera}_$stamp';
        var candidate = '$base.mp4';
        for (var n = 2; await File(candidate).exists(); n++) {
          candidate = '${base}_$n.mp4';
        }
        destinationPath = candidate;
      } else {
        final appDir = await getApplicationDocumentsDirectory();
        final videosDir = Directory('${appDir.path}/LabProtocolVideos');
        if (!await videosDir.exists()) {
          await videosDir.create(recursive: true);
        }
        final cleanParticipant = participantSummary.replaceAll(';', '_').replaceAll(' ', '');
        final cameraPart = cameraId.isEmpty ? '' : '_$cameraId';
        destinationPath =
            '${videosDir.path}/video_session_$cleanParticipant${cameraPart}_$timeStr.mp4';
      }

      final savedFile = await _moveFile(File(xFile.path), destinationPath);

      // What the file holds, read from its index: a video much shorter
      // than the session (10/11/2026) or without sound is told now, with
      // the participant still in the laboratory.
      final startTime = _currentRecordingStartTime;
      final fileCheck = await VideoFileCheck.run(
        savedFile.path,
        expected: startTime == null ? null : endTime.difference(startTime),
        audioExpected: !audioUnavailable,
      );

      final logEntry = VideoLogEntry(
        filePath: savedFile.path,
        cameraId: cameraId,
        participantId: participantSummary,
        activityIndex: totalActivities,
        recordingStartTime: startTime ?? endTime,
        recordingEndTime: endTime,
        imageReport: imageReport,
        fileCheck: fileCheck,
      );
      debugPrint('[VIDEO] ${cameraId.isEmpty ? 'cámara' : cameraId}: ${logEntry.checkSummary}.');

      recordedVideoLogs.add(logEntry);
      _currentRecordingStartTime = null;
      onSegmentSaved?.call(logEntry);

      debugPrint('[VIDEO] Sesión continua guardada en: ${savedFile.path}');
      return logEntry;
    } catch (e) {
      debugPrint('[VIDEO] Error al detener grabación continua: $e');
      _isRecording = false;
      return null;
    }
  }

  /// FOLDERID_Videos (`WindowsKnownFolder.Videos`, which the analyzer only
  /// sees on Windows).
  static const _folderIdVideos = '{18989B1D-99B5-455B-841C-AB7C74E4DDFC}';

  /// Folder where camera_windows writes the video while it records
  /// (`FOLDERID_Videos`, which can be redirected to OneDrive).
  Future<String?> _videosDirectory() async {
    if (!Platform.isWindows) return null;
    try {
      return _videosFolder ??= await PathProviderWindows().getPath(_folderIdVideos);
    } catch (e) {
      debugPrint('[VIDEO] No se encontró la carpeta Vídeos: $e');
      return null;
    }
  }

  Future<List<File>> _captureFiles() async {
    final folder = await _videosDirectory();
    if (folder == null) return const [];
    try {
      return Directory(folder)
          .listSync()
          .whereType<File>()
          .where((f) {
            final name = f.uri.pathSegments.last;
            return name.startsWith('VideoCapture_') && name.endsWith('.mp4');
          })
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _startWatching() async {
    if (!Platform.isWindows) return;
    _stopWatching();
    _filesBeforeRecording = {for (final f in await _captureFiles()) f.path};
    _watchdog.reset(DateTime.now());
    _watchTimer = Timer.periodic(const Duration(seconds: 5), (_) => _checkGrowth());
  }

  void _stopWatching() {
    _watchTimer?.cancel();
    _watchTimer = null;
    if (_recordingFile != null) _claimedFiles.remove(_recordingFile);
    _recordingFile = null;
    _recordingSize = null;
    if (recordingStalled.value != null) recordingStalled.value = null;
  }

  Future<void> _checkGrowth() async {
    if (!_isRecording) return;
    if (_recordingFile == null) {
      final candidates = (await _captureFiles())
          .where((f) => !_filesBeforeRecording.contains(f.path) && !_claimedFiles.contains(f.path))
          .toList()
        // VideoCapture_<date and time>: the name sorts by start time.
        ..sort((a, b) => a.path.compareTo(b.path));
      if (candidates.isEmpty) return;
      _recordingFile = candidates.first.path;
      _claimedFiles.add(_recordingFile!);
    }
    int? size;
    try {
      size = File(_recordingFile!).lengthSync();
    } catch (_) {}
    _recordingSize = size;
    final now = DateTime.now();
    if (!_watchdog.update(size, now)) return;
    if (_watchdog.stalled) {
      final message = 'El vídeo no se está grabando: el archivo no crece desde hace '
          '${_watchdog.secondsSinceGrowth(now)} s';
      debugPrint('[VIDEO] $message ($_recordingFile)');
      recordingStalled.value = message;
    } else {
      debugPrint('[VIDEO] El vídeo vuelve a crecer.');
      recordingStalled.value = null;
    }
  }

  /// Renames the file (instant on the same drive) or copies it to another
  /// drive; the temporary file is removed only once the copy is complete.
  static Future<File> _moveFile(File source, String destination) async {
    try {
      return await source.rename(destination);
    } on FileSystemException {
      final copy = await source.copy(destination);
      if (await copy.length() == await source.length()) {
        try {
          await source.delete();
        } catch (e) {
          debugPrint('[VIDEO] No se pudo borrar el temporal ${source.path}: $e');
        }
      }
      return copy;
    }
  }

  // ===========================================================================
  // EXPORTAR REGISTRO DE VÍDEOS (SINCRONIZACIÓN)
  // ===========================================================================

  String exportVideoSyncCsv() => exportVideoSyncCsvFor(recordedVideoLogs);

  /// One CSV for the videos of every camera of the session.
  static String exportVideoSyncCsvFor(Iterable<VideoLogEntry> entries) {
    final buffer = StringBuffer();
    buffer.writeln(VideoLogEntry.csvHeader);
    for (final entry in entries) {
      buffer.writeln(entry.toCsvRow());
    }
    return buffer.toString();
  }

  // ===========================================================================
  // DISPOSE
  // ===========================================================================

  Future<void> dispose() async {
    _stopWatching();
    _stopFrameWatch();
    if (_isRecording) {
      try {
        await _controller?.stopVideoRecording();
      } catch (_) {}
    }
    await _controller?.dispose();
    _controller = null;
    _isInitialized = false;
  }
}

class _RecordingStartFailed implements Exception {
  final List<String> attempts;

  const _RecordingStartFailed(this.attempts);

  @override
  String toString() => 'Recording start failed: ${attempts.join('; ')}';
}
