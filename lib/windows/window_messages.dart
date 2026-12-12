/// Messages between the participant window (main) and the Research Monitor.
class WindowMessages {
  // ===========================================================================
  // Main -> monitor
  // ===========================================================================

  /// The session started (or was resumed): its folder and the stamp of the
  /// Polar and video file names. The monitor writes the Polar files there.
  static const String sessionStarted = 'session_started';

  /// Protocol, participants and settings of the session (sent when they
  /// change, not every second).
  static const String sessionInfo = 'session_info';

  /// State of the timer, several times a second.
  static const String sessionSnapshot = 'session_snapshot';

  /// The session is ending: the monitor stops the cameras, moves the videos
  /// into the session folder, closes the Polar files and answers with the
  /// files it wrote.
  static const String sessionStopping = 'session_stopping';

  /// The app is closing in the middle of a session: the monitor flushes
  /// its files and stops the cameras so the videos are kept.
  static const String sessionSuspending = 'session_suspending';

  /// The session was saved: summary for the evaluator.
  static const String sessionSaved = 'session_saved';

  /// The session was cancelled.
  static const String sessionCancelled = 'session_cancelled';

  /// Mean heart rate of a time span (resting heart rate).
  static const String restingHrRequested = 'resting_hr_requested';

  /// Asks the monitor to stop the camera and Bluetooth before its window is
  /// hidden at the end of an evaluation.
  static const String releaseResources = 'release_resources';

  /// Rebuilds the hidden monitor from scratch for a new evaluation.
  static const String resetMonitor = 'reset_monitor';

  static const String protocolConfiguration = 'protocol_configuration';

  /// The live devices of the session and how they are linked (the waiting
  /// room shows them): a list of `{device_id, sensor_id, participant_id,
  /// state, message, name, hr, missing, problem, pairing}`. `missing` lists
  /// the signals of a connected device that should be arriving and are not
  /// (`['ACC', 'PPG']`), `problem` says why in words for the evaluator, and
  /// `pairing` is the name of its `PmdPairingProblem` (`notPaired`,
  /// `refused`, `refusedGaveUp`) when Windows holds those signals back
  /// until the sensor is paired.
  static const String liveDevices = 'live_devices';

  /// Searches the Bluetooth for a live device from the waiting room:
  /// `{device_id, action: 'start' | 'results' | 'stop'}`; answers what the
  /// search dialog shows (`BleSearchReport.toJson`): `{entries: [{id, name,
  /// match, rssi, system}], status, problem, missing, advice}`, the units
  /// best first (`match`: 0 the unit of the device sheet, 1 right type,
  /// 2 another Polar, 3 anything else). Until v1.5.5 it answered the list
  /// of units alone, which the dialog still reads.
  static const String liveScan = 'live_scan';

  /// Links a live device to a unit found: `{device_id, ble_id}`; answers
  /// `{ok, message}`.
  static const String liveConnect = 'live_connect';

  /// Unlinks a live device: `{device_id}`.
  static const String liveDisconnect = 'live_disconnect';

  /// Connects a live device again, to bring the signals it lacks:
  /// `{device_id, action: 'retry' | 'forget'}` (`forget` removes first the
  /// pairing Windows holds of it); answers `{ok, message}`.
  static const String liveRetry = 'live_retry';

  // ===========================================================================
  // Monitor -> main
  // ===========================================================================

  static const String researchMonitorReady = 'research_monitor_ready';

  /// A command of the evaluator: `{'command': 'start' | 'pause' | ...}`.
  /// The answer is `{'ok': bool, 'message': String?}`.
  static const String sessionCommand = 'session_command';

  // ===========================================================================
  // Both ways
  // ===========================================================================

  /// The evaluator switched the theme: `'light'` or `'dark'`.
  static const String themeChanged = 'theme_changed';

  // ===========================================================================
  // Monitor <-> a monitor opened in its own window
  // ===========================================================================

  /// The window of a monitor is ready to receive (window -> monitor).
  static const String popoutReady = 'popout_ready';

  /// The evaluator closed the window of a monitor: it goes back to the
  /// grid of the Research Monitor (window -> monitor, `{'slot': int}`).
  static const String popoutClosed = 'popout_closed';

  /// What a monitor shows and every sample it has (monitor -> window).
  static const String popoutConfig = 'popout_config';

  /// The samples that arrived since the last message (monitor -> window,
  /// about 20 times a second).
  static const String popoutSamples = 'popout_samples';
}
