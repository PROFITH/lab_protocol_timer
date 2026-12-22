// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.
//
// Added for lab_protocol_timer (PROFITH); see frame_monitor.h.

#include "frame_monitor.h"

#include <flutter/standard_method_codec.h>
#include <windows.h>

#include <map>
#include <mutex>
#include <utility>

namespace camera_windows {

namespace {

struct Entry {
  uint64_t frames = 0;
  uint64_t changed_frames = 0;
  uint64_t last_hash = 0;
  uint32_t last_length = 0;
  ULONGLONG last_frame_tick = 0;
  ULONGLONG last_change_tick = 0;
  uint64_t sample_time_us = 0;
};

std::mutex frames_mutex;
std::map<std::pair<const void*, int64_t>, Entry> frames_by_camera;

// Pixels read from each frame. A frozen source repeats its last frame bit by
// bit, so any difference in them means a new image; reading the whole frame
// (8 MB at 1080p, thirty times a second) would cost too much.
constexpr uint32_t kSampledPixels = 8192;
constexpr uint64_t kFnvOffset = 14695981039346656037ULL;
constexpr uint64_t kFnvPrime = 1099511628211ULL;

// FNV-1a over pixels spread across the whole frame. RGB32: the fourth byte
// of each pixel carries nothing.
uint64_t HashFrame(const uint8_t* data, uint32_t data_length) {
  const uint32_t pixels = data_length / 4;
  uint64_t hash = kFnvOffset;
  if (pixels == 0) {
    return hash;
  }
  // An odd stride visits every column of the image instead of a few.
  const uint32_t stride = (pixels / kSampledPixels) | 1;
  for (uint32_t pixel = 0; pixel < pixels; pixel += stride) {
    const uint8_t* p = data + static_cast<size_t>(pixel) * 4;
    hash = (hash ^ p[0]) * kFnvPrime;
    hash = (hash ^ p[1]) * kFnvPrime;
    hash = (hash ^ p[2]) * kFnvPrime;
  }
  return hash;
}

flutter::EncodableValue Int(int64_t value) {
  return flutter::EncodableValue(value);
}

}  // namespace

void NoteCameraFrame(const void* owner,
                     int64_t texture_id,
                     const uint8_t* data,
                     uint32_t data_length,
                     uint64_t sample_time_us) {
  if (texture_id < 0 || !data) {
    return;
  }
  const uint64_t hash = HashFrame(data, data_length);
  const ULONGLONG now = GetTickCount64();

  const std::lock_guard<std::mutex> lock(frames_mutex);
  Entry& entry = frames_by_camera[std::make_pair(owner, texture_id)];
  const bool first = entry.frames == 0;
  entry.frames++;
  entry.last_frame_tick = now;
  entry.sample_time_us = sample_time_us;
  if (first || hash != entry.last_hash || data_length != entry.last_length) {
    entry.changed_frames++;
    entry.last_hash = hash;
    entry.last_length = data_length;
    entry.last_change_tick = now;
  }
}

void ForgetCameraFrames(const void* owner, int64_t texture_id) {
  const std::lock_guard<std::mutex> lock(frames_mutex);
  frames_by_camera.erase(std::make_pair(owner, texture_id));
}

bool GetCameraFrameStats(const void* owner,
                         int64_t texture_id,
                         FrameStats* stats) {
  if (!stats) {
    return false;
  }
  const std::lock_guard<std::mutex> lock(frames_mutex);
  const auto it = frames_by_camera.find(std::make_pair(owner, texture_id));
  if (it == frames_by_camera.end() || it->second.frames == 0) {
    return false;
  }
  // Read with the lock held: no frame can be noted after this instant.
  const ULONGLONG now = GetTickCount64();
  const Entry& entry = it->second;
  stats->frames = entry.frames;
  stats->changed_frames = entry.changed_frames;
  stats->ms_since_frame = static_cast<int64_t>(now - entry.last_frame_tick);
  stats->ms_since_change = static_cast<int64_t>(now - entry.last_change_tick);
  stats->sample_time_us = entry.sample_time_us;
  return true;
}

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
CreateFrameMonitorChannel(flutter::BinaryMessenger* messenger,
                          const void* owner) {
  auto channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "camera_windows/frame_monitor",
          &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler(
      [owner](const flutter::MethodCall<flutter::EncodableValue>& call,
              std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                  result) {
        if (call.method_name() != "stats") {
          result->NotImplemented();
          return;
        }
        // Dart sends a small integer as 32 bits and a large one as 64.
        int64_t texture_id = -1;
        const flutter::EncodableValue* arguments = call.arguments();
        if (arguments) {
          if (const auto* id32 = std::get_if<int32_t>(arguments)) {
            texture_id = *id32;
          } else if (const auto* id64 = std::get_if<int64_t>(arguments)) {
            texture_id = *id64;
          }
        }
        FrameStats stats;
        if (!GetCameraFrameStats(owner, texture_id, &stats)) {
          result->Success();
          return;
        }
        result->Success(flutter::EncodableValue(flutter::EncodableMap{
            {flutter::EncodableValue("frames"),
             Int(static_cast<int64_t>(stats.frames))},
            {flutter::EncodableValue("changedFrames"),
             Int(static_cast<int64_t>(stats.changed_frames))},
            {flutter::EncodableValue("msSinceFrame"),
             Int(stats.ms_since_frame)},
            {flutter::EncodableValue("msSinceChange"),
             Int(stats.ms_since_change)},
            {flutter::EncodableValue("sampleTimeUs"),
             Int(static_cast<int64_t>(stats.sample_time_us))},
        }));
      });
  return channel;
}

}  // namespace camera_windows
