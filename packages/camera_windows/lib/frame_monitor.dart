// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// Added for lab_protocol_timer (PROFITH): tells whether the image a camera
// delivers changes. A phone used as a webcam can freeze and go on delivering
// the same picture, with no error at all. Upstream camera_windows has no way
// to notice.

import 'package:flutter/services.dart';

/// What a camera has delivered to its preview since it was opened.
class CameraFrameStats {
  const CameraFrameStats({
    required this.frames,
    required this.changedFrames,
    required this.sinceFrame,
    required this.sinceChange,
    this.sampleTimeUs = 0,
  });

  /// Preview frames received.
  final int frames;

  /// Frames whose image differed from the frame before (the first counts).
  final int changedFrames;

  /// Time since the last frame.
  final Duration sinceFrame;

  /// Time since the last frame whose image differed from the one before.
  final Duration sinceChange;

  /// Presentation time of the last frame, in microseconds.
  final int sampleTimeUs;

  static CameraFrameStats? fromMap(Object? raw) {
    if (raw is! Map) return null;
    int number(String key) => (raw[key] as num?)?.toInt() ?? 0;
    return CameraFrameStats(
      frames: number('frames'),
      changedFrames: number('changedFrames'),
      sinceFrame: Duration(milliseconds: number('msSinceFrame')),
      sinceChange: Duration(milliseconds: number('msSinceChange')),
      sampleTimeUs: number('sampleTimeUs'),
    );
  }
}

/// Reads how many frames a camera has delivered and how long ago its image
/// changed last.
class CameraWindowsFrameMonitor {
  static const MethodChannel _channel = MethodChannel('camera_windows/frame_monitor');

  /// Stats of the camera [cameraId] (`CameraController.cameraId`); null when
  /// it has not delivered any frame yet or is no longer open.
  static Future<CameraFrameStats?> stats(int cameraId) async =>
      CameraFrameStats.fromMap(await _channel.invokeMethod<Object?>('stats', cameraId));
}
