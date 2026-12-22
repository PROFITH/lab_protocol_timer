// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// Added for lab_protocol_timer (PROFITH): tells whether the image a camera
// delivers changes. A phone used as a webcam can freeze and go on delivering
// the same picture: the capture gives no error at all and the video is
// recorded frozen. Upstream camera_windows has no way to notice.

#ifndef PACKAGES_CAMERA_CAMERA_WINDOWS_WINDOWS_FRAME_MONITOR_H_
#define PACKAGES_CAMERA_CAMERA_WINDOWS_WINDOWS_FRAME_MONITOR_H_

#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>

#include <cstdint>
#include <memory>

namespace camera_windows {

// What a camera has delivered to its preview since it was opened.
struct FrameStats {
  // Preview frames received.
  uint64_t frames = 0;
  // Frames whose image differed from the frame before (the first one counts).
  uint64_t changed_frames = 0;
  // Milliseconds since the last frame, and since the last frame that
  // differed from the one before.
  int64_t ms_since_frame = 0;
  int64_t ms_since_change = 0;
  // Presentation time of the last frame, in microseconds.
  uint64_t sample_time_us = 0;
};

// Notes a preview frame (RGB32) of the camera whose texture is |texture_id|
// in |owner| (the texture registrar of its Flutter engine: texture ids
// repeat between the engines of one process). Called on the capture thread
// for every frame, so it only reads a few thousand pixels of it.
void NoteCameraFrame(const void* owner,
                     int64_t texture_id,
                     const uint8_t* data,
                     uint32_t data_length,
                     uint64_t sample_time_us);

// Forgets the camera |texture_id| of |owner|.
void ForgetCameraFrames(const void* owner, int64_t texture_id);

// Stats of the camera |texture_id| of |owner|; false if it has not
// delivered any frame.
bool GetCameraFrameStats(const void* owner,
                         int64_t texture_id,
                         FrameStats* stats);

// Channel "camera_windows/frame_monitor" with the method "stats" (argument:
// camera id; answer: a map, or null for a camera without frames).
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateFrameMonitorChannel(flutter::BinaryMessenger* messenger,
                          const void* owner);

}  // namespace camera_windows

#endif  // PACKAGES_CAMERA_CAMERA_WINDOWS_WINDOWS_FRAME_MONITOR_H_
