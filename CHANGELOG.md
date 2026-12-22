# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.5.9] - unreleased

Not published: tried from the pull request until there is a stable version.

### Added

- **Opened from study_hub, LPT starts filled in.** The participant code, the visit, its protocol, the sessions folder, the serial number of each unit (laboratory and free living) and its «Inicializado» mark come from the plan prepared in study_hub, and the preparation screen says so with how many serial numbers it brings. Everything stays editable. study_hub passes a file in the environment variable `STUDY_HUB_LAUNCH`; opened on its own, LPT works as before. An old serial number remembered on the computer does not stand in for one that is missing from the plan. If the visit or the protocol is not on that computer, it is said.
- **Each activity says where a clap or a jump is asked for**: `sync_before` and `sync_after` (`clap`, `jump` or `none`) in the protocol, or the two new lists of the activity in the protocol editor. They go over the protocol's `sync.auto`, which has a new value, `marked`: only where an activity asks for one. A jump asked for in an activity done lying or sitting is given too, and the timer tells the participant to stand up. The preparation screen lists the cues of the session, and says which ones will not be given because their static phase is under 16 s.
- The version is shown in a corner of the Research Monitor too (the start screen already had it).

### Changed

- **RUN4HEALTH asks for two jumps in each visit** instead of a clap in every static phase (17 on day 0), to lighten the video review. One on standing up from the rest lying down, one at the very end (day 0, version 7: after the final recovery; day 8, version 4: after the game in pairs). Jumps and not claps because the chest strap and the 12.5 Hz thigh sensor do not feel a clap well enough: in SAVES's simulated session two jumps synchronise every sensor and two claps do not.
- **RUN4HEALTH has no needless waits.** Between two activities there are 30 s at most (the 30 s after one and the 30 s before the next came together, 1 min), and none next to a manual pause. The session waits for the evaluator only at the start, before each treadmill block, before the bike, before the final recovery and, on day 8, before the game in pairs; the rest after the bike starts by itself after 30 s. Day 0 goes from 67.5 to 60.5 min (2 of them the 14 km/h stage, removed because few runners hold it) and day 8 from 18 to 16, without the manual pauses.

### Fixed

- **«CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate» with REDCap on some Windows computers.** On a new computer, «Probar conexión» with https://minerva.ugr.es/api/ failed although the token was right and the browser opened minerva. The app (Dart) uses the root certificates of Windows but does not fetch a missing intermediate certificate, nor a root Windows has not installed yet; the browser asks Windows, which does both. Now, when the app's own check fails, the certificate goes to Windows (`CertGetCertificateChain` and the SSL policy for the host name) and the connection goes on only if Windows accepts it for that server, as the browser would. Verification is never turned off.

## [1.5.8] - 2026-12-12

After the test of 12/12/2026 with v1.5.7: the Polar Verity Sense could not be connected because the Windows prompt to allow it («Permitir») did not appear. Pairing a sensor is done by Windows, not by the app, and the way the app connects and waits for it is the one of v1.4.1. Why Windows did not ask that day is not known: the log of that computer has not been seen. What the app did wrong around it is fixed here, and it no longer depends on that prompt being seen. Tried with a simulated Bluetooth only, not with a real sensor.

### Fixed

- **A Polar sensor that gives only its heart rate is not shown as connected and ready.** Windows holds back the signals of the Polar data service (ACC, PPG, PPI, ECG...) until the sensor is paired, so a Verity Sense that is not paired connects and gives its heart rate and nothing else. The waiting room showed it in green («Conectado · … lpm»), counted it as ready and let the session start; why the other signals were missing was a message that went away in 4 s (12 s in the monitor). It is now shown in orange («Conectado sin ACC, PPG · …»), it does not count as ready, it is named before the session starts, and the waiting room and the monitor keep a box, for as long as it lasts, with what happens and what to do.
- **A pairing that Windows holds and the sensor no longer accepts** made the app connect again every few seconds for ever, with nothing said but «Reconectando…»: 16 connections in the first minute and 181 in twelve minutes, with the v1.5.7 code and a simulated Bluetooth. It is now tried again each time later (12 times in about four minutes: on 02/11/2026 a Verity Sense that had been giving its signals was refused them for two minutes after a reconnection, and then got them back), it is said as such («Windows tiene emparejado este sensor, pero el sensor aún no acepta ese emparejamiento»), and then the sensor is left with its heart rate until the evaluator decides.
- **The watch for the pairing ended after five minutes.** A sensor paired later than that stayed with its heart rate until someone pressed «Reintentar». It is now watched for as long as it is connected.
- **Connecting again to a sensor that is not paired.** Windows only connects to a sensor it has paired or has just heard advertising; for any other the Bluetooth plugin answers «Failed to get device», and a retry went straight to Windows. «Reintentar» and «Olvidar emparejamiento» now run the search until the sensor is heard (8 s at most) before they connect, and so does the automatic reconnection once Windows has said it does not know the sensor. The message is «Windows no encuentra …» instead of the text of the plugin.
- **The signals of a sensor just linked are not «missing» while they start.** They start one after another and take a few seconds, during which the monitor showed «Sin ACC…»; it now says «Iniciando señales...».

### Added

- **What to do when Windows does not ask.** The box has three buttons. «Abrir Bluetooth de Windows» opens the settings page where a sensor is paired by hand («Agregar dispositivo») or removed. «Olvidar emparejamiento» removes the pairing Windows holds and connects again, so the sensor can be paired anew; it is only offered when the sensor turns that pairing down, and the app does not remove that pairing by itself. «Reintentar» connects again. The text also says where a prompt that was missed is (in the notifications of Windows, next to the clock) and what to do when the settings page does not list the sensor: disconnect it in the app, add it in Windows and connect it again.
- **«Carpeta del registro»**, next to the version on the start page, opens the folder of the log of the app (`%APPDATA%\com.example\training_timer\logs`). The log belongs to each computer and each Windows user and is in a folder that Windows hides, so the one that is needed is easy to miss.
- **What happens with the link of each Polar sensor is in the log of the app** (`[POLAR EVENT]`: connections, the signals Windows refuses, the state of the pairing, the retries). It was only in the `polar_connection_events_*.csv` of a session, which a sensor linked in the waiting room does not have yet.

## [1.5.7] - 2026-12-12

A participant has one code, the same everywhere: `R4H001`, `R4H002`... It is the REDCap record, the name of the participant's folder and the start of every file name, so nothing has to be matched between programs or databases. The data collection of January 2027 starts with it.

### Changed

- **The ID of a participant is their code.** With a protocol of a study, the code is the prefix of the study and a number of three digits, with nothing between them: `R4H001` in RUN4HEALTH (`WG001` in WEARGAP, by the same rule). The evaluator types the code or only its number: `8`, `008`, `r4h8`, `R4H_8` and `R4H-008` are all `R4H008`, and the start page says so under the field («Código del participante: R4H008»). That code is the `record_id` sent to REDCap; until now what was typed went as it was (`8`). A text that is not the prefix and a number (`P01`), and any ID in a protocol without a study, stay as typed.
- **The folder of a participant is their code, with nothing before it**: `R4H001\D0`, where it was `R4H_<ID>\D0` (`R4H_8\D0`, or `R4H_R4H_8\D0` when the code was typed whole). The names proposed for the files of the sensors start the same way (`R4H001_D0_matrix_wnd`).
- **A participant who started with an earlier version** stays as they were: their folder (`R4H_8`) and their REDCap record (`8`) are not touched, and a new session of theirs goes to `R4H008`. To keep one record and one folder, rename them in REDCap and on the computer before that session. Their sensors and serial numbers are still remembered for the closing visit, and a session left open is resumed with the ID and the folder it had.

### Fixed

- **REDCap answers from any network.** The message for «CERTIFICATE_VERIFY_FAILED: Hostname mismatch» (v1.5.6), the messages when the records of the phones cannot be sent and the README said that the UGR's REDCap only accepts connections from the university network or its VPN. It does not. The message now names what usually is behind it (a wifi that asks to sign in before letting out to the internet, or a network that cuts or diverts the connection) and what to do: open any page in the browser and try again.

## [1.5.6] - 2026-12-12

After the session of 11/12/2026 (v1.5.5, which ran for 2 h 44 min with both windows without closing): the Polar H10 did not appear in the Bluetooth search, the video was recorded with the image frozen almost all the time, and the gongs did not sound.

### Fixed

- **The gongs did not sound on the laboratory computer.** The start and end gongs were OGG files, which Windows only opens with an extension that is not on every computer; there the app waited 30 s for each, gave up and ran the session without them, with nothing on the screen. They are now WAV, like the beeps that did sound, and a sound that cannot be loaded is replaced by a beep instead of silence.
- **One Bluetooth search for the whole app.** The Bluetooth plugin has a single search and each Polar sensor started and stopped it on its own: linking or reconnecting one sensor stopped the search open for another, which then stayed on «Buscando…». The search now belongs to the dialog that is open, a connection only pauses it, and it starts again every 10 s (the Windows plugin passes on the first advertisement of each device and almost none after it, and never a device whose first packet heard was not connectable). It also lists the units Windows already holds connected, which do not advertise and no search can see.

### Added

- **The search says what it sees and what to check.** «Buscando… 12 s · 9 dispositivos Bluetooth a la vista, 2 Polar», the signal of each unit, and the unit of the device sheet recognised by its Bluetooth address even before its name arrives. When that unit has not appeared after 8 s, the dialog says so and lists what to check, most likely first (H10: electrodes wet and on the skin, another phone, watch or computer holding it, sensor off the strap for 30 s, battery). Bluetooth turned off is said. The log of the app keeps every device seen. With v1.5.5 nothing was recorded, so why the H10 did not appear on 11/12 cannot be known.
- **A frozen camera image is told at once.** A phone used as the camera (DroidCam) can freeze and Windows goes on delivering its last picture: the camera gives no error, the video file keeps growing (its sound goes on) and the session is recorded with a still image. The camera plugin now counts the images of each camera and whether each differs from the one before. When the image has not changed for 10 s (or changes fewer than 3 times a second), the monitor shows it in red over the video and on the camera («La imagen de la cámara está parada desde hace 25 s»), with what to look at, and `session_events.csv` gets `video_frozen`, then `video_moving`. The camera can be opened again by hand from there. The log keeps a line a minute with the images received and how many were different.
- **Every video is checked when it is saved.** How long the image was stopped while it was recorded, and what the file holds, read from its index: how long its picture and its sound last, how many images, the longest gap between two. A video much shorter than the session (10/11: 1 s of video in 33 min), without sound, with gaps or with the image stopped goes into `session_events.csv` (`video_check`) and in red into the summary of the session: «Vídeo guardado, PERO REVÍSALO antes de que se vaya el participante».
- **«Comprobar un vídeo grabado…»** on the start page does the same check for any video already recorded, without opening it and without taking it out of the computer, and adds what the picture takes minute by minute.
- **The session folder keeps the log and the version of the app.** `lpt_log_<stamp>.log` in each participant's folder has what the app logged while that session was prepared and run (the Bluetooth search and links, the camera, the errors); `session_manifest.json` (`software`) and `session_state.json` (`app_version`) say which build wrote them. On 11/12 the session files did not say either.
- **REDCap answered by another server.** «CERTIFICATE_VERIFY_FAILED: Hostname mismatch» at the end of a session now says what it usually is (the computer is outside the university network or its VPN, or the wifi asks to sign in) and that the records stay in the folder to be sent later.

## [1.5.5] - 2026-12-04

### Fixed

- **The app crashed when it was closed (also in v1.4.2).** It happened after the session is saved and the camera and Bluetooth are released, so it went unnoticed, but Windows recorded an error on each exit (`0xc0000005`, then `0xc000041d`, in `flutter_windows.dll`). The window plugin ends the app with its two windows still open, and the runner then destroyed them in an order that handed a window message to a Flutter view already gone. The process now ends as soon as the app asks to quit, and a window gives up its Flutter view before destroying it.

### Added

- **Crash report.** When the app closes because of an error outside Dart (what Windows records as «Application Error»), it now leaves `lpt_crash_<date>_<time>_<pid>.txt` next to the log, with the error and the calls that led to it, a `.dmp` with the stack of every thread, and a line in the log of the day that names the report. Until now only the Event Viewer knew, and it keeps a single address: finding the cause of the closes of 4 December took a day. The reports are kept 14 days, like the logs. Each release also carries the symbols of the runner and the plugins (`lab_protocol_timer_<version>_symbols.zip`, not installed): with them `tool/symbolize_crash.py` turns the addresses of a report into function names, those of the Flutter engine included, and WinDbg reads the dump.
- **A start that fails is said.** When the app could not open because the Flutter engine did not start (files of the installation missing or damaged), it ended without a trace and nothing appeared on the screen. It now writes why in the log and shows a message with the folder of the log.

### Changed

- **The self-test keeps both windows drawing and closes the app the way the evaluator does.** It fails when one of the windows did not draw, when the app does not close by itself or when it ends with an error code. The one before left the participant window still and passed with the builds that closed in the laboratory; this one fails with Flutter 3.50.1 and passes with 3.47.9 on GitHub's machines. `release-windows.yml` can also be run without a tag (build and tests only) and with another Flutter (`flutter_version`), to try one before changing the pinned version.

## [1.5.4] - 2026-12-04

### Fixed

- **The app closed when the Research Monitor opened (v1.4.3 to v1.5.3).** v1.4.2, built with Flutter 3.47.9, works; every release since was built with Flutter 3.50, which the release workflow took as the latest stable. The workflow now pins Flutter 3.47.9 and the packages of `pubspec.lock`. The changes tried in v1.5.2 (Impeller off) and v1.5.3 (Bluetooth in one engine, `sin-monitor` mode) did not fix it and are reverted: the Windows runner is that of v1.4.2. The `sin-monitor` mode is gone because it could not run a session, which is started and finished from the Research Monitor.

### Added

- **Log file.** `%APPDATA%\com.example\training_timer\logs\lpt_<date>.log` keeps what each window prints (`[w0]` participant window, `[w1]` Research Monitor) and the uncaught errors, for 14 days. A line is in the file as soon as it is printed, so the last ones before an unexpected close are there. It is made not to disturb a session: no forced write to the disk, at most 40 lines per second and 50 MB per day, and a log that fails is given up without an error.
- **Version on the start screen** (bottom left) and in the first line the log writes at each start.

### Changed

- **Releases are pre-releases until tried on a laboratory computer.** The workflow runs the tests, builds with the pinned tools and publishes a pre-release; `promote-release.yml` makes it the latest release after the check of `docs/releasing.md`.

## [1.5.0] - 2026-11-12

### Added

- **Devices to REDCap (`onboarding_config`).** At the end of a visit where the participant takes devices home, the app fills `device_1`-`device_4` and their references with the free-living devices (place, device, serial and code), so they are no longer typed by hand and healthy_tracker downloads them for the non-wear log. With dictionary v10 it also fills `device_5`-`device_6`, `devices_lab` and `devices_free_living` (every device of the laboratory and of the free-living days, one per line) and `devices_updated`. These are two imports of their own: a project without v10 still gets the first one, and the console says to upload v10. At a visit without free-living devices (day 8), only `devices_lab` and `devices_updated` are sent, to the `onboarding_config` of that visit's event.
- **Device sheet for the evaluator.** `dispositivos.csv` in each participant's folder (opens in Excel in columns) and **Ver ficha de dispositivos** in the waiting room: where each device goes, its code, serial number, rate, range and whether it is initialized, for the laboratory and the free-living days.

## [1.4.3] - 2026-11-10

### Added

- **Video that stops recording is caught during the session (Windows).** On 10/11 a 33 min session left a 1 s video: the camera (DroidCam) stopped giving frames to the recorder while the preview kept moving, and nobody could tell until the end. Every 5 s the app now checks that the file Windows is writing in the Videos folder (`VideoCapture_*.mp4`) keeps growing. After 20 s without growing, the monitor shows «El vídeo no se está grabando…» on that camera, `session_events.csv` gets `video_stalled`, and the camera is reopened: what was recorded is saved and a new segment starts (`camera_recovered`, then `video_resumed` when it grows again).

## [1.4.2] - 2026-11-09

### Changed

- **«RUN4HEALTH (demostración, 25 min)»:** rewritten to practise programming the treadmill and the bike: lying 5 min (resting HR), sitting 3 min, standing 2 min, treadmill walking at 3.0, 4.5 and 6.0 km/h (2 min stages in a row), bike at 60 and 90 rpm with a light load (2 min stages in a row) and the 30 s sit-to-stand. Claps instead of jumps, as in RUN4HEALTH (base); same sensors as day 0.

## [1.4.1] - 2026-11-09

### Added

- **«RUN4HEALTH (demostración, 8 min)»:** protocol for training evaluators and students: standing still, walking up and down the room, very slow walking, single steps and turns, jogging on the spot, heel tapping while seated, five sit-to-stands and sitting still, each with 15 s still before and after and a jump (a clap when seated). It has the same sensors as RUN4HEALTH day 0.
- **Windows release:** `.github/workflows/release-windows.yml` builds the app on GitHub, makes an installer (`lab_protocol_timer_setup_<version>.exe`, Inno Setup) and a portable `.zip`, and attaches both to the release of the tag (`v*`), or of the tag typed when it is run by hand.

### Fixed

- **Voice between activities without a still phase:** walking straight into the next speed (`prep_seconds` and `post_seconds` 0) no longer says «Para. Quédate quieto.» and «… Quédate quieto.» nor beeps the end in between: the next activity is announced as it starts («Actividad 3 de 5: caminar rápido. ¡Empieza!»).
- **H10 stuck behind:** in the test of 05/11, after the Verity Sense paired and reconnected on the same adapter, the H10 sent every frame 17 s late for the rest of the session and dropped 48 % of its ACC frames, even at 100 Hz (ECG complete; times right, checked against the Verity). When a Polar has been more than 5 s behind for 10 s, the app now stops and restarts its streams to empty the sensor's queue (at most once a minute), keeps its clock, and logs `pmd_flush` (or `pmd_flush_failed`) in its connection events.

### Changed

- **H10 accelerometer at 100 Hz** (was 200 Hz). In the test of 04/11 afternoon, with a Verity Sense on the same Bluetooth adapter, the H10 lost 76 % of its ACC frames from the moment the Verity connected (48.8 samples/s arrived out of 200; its ECG and every Verity stream were complete and the times were right). 100 Hz halves the data and is enough for steps and activity; it did not stop the losses on its own (see «H10 stuck behind»).
- **Devices ticked in the waiting room:** each offline device ticked as initialized shows a green dot in the monitor's device tab («Inicializado en la sala de espera; graba por su cuenta»), and the participant's manifest and session state keep it (`initialized`, `free_living_initialized`).
- **Device tab:** the cameras first, since they are what is left to connect in the monitor.
- **RUN4HEALTH sensors:** day 0 and day 8 list an AX6 on each ankle as well as on each shoe. The shoe AX6 are laboratory only; the ankle AX6 go home with the thigh SENS motion and the Matrix of the non-dominant wrist.

## [1.4.0] - 2026-11-03

### Added

- **Several evaluators per session:** the start page has two «EVALUADOR/A» fields and «Añadir evaluador/a» for more (the extra ones can be removed). Blank fields and repeated names are left out, and this computer remembers the last ones. The session state and each participant's manifest have the new list `operators` (`["JHM", "MDF"]`); `operator` stays, with all of them in one text (`JHM, MDF`), and so does REDCap's `ws_operator` (no change to the data dictionary). The monitor shows «Evaluadores: JHM, MDF».
- **Light and dark theme:** a sun/moon button at the top right of the start page and next to «FINALIZAR Y GUARDAR» in the monitor. Both windows follow it and this computer remembers it. The participant's screen stays dark (its phase colours are what it says).
- **Monitors in their own window:** each chart of the monitor has a button (↗) that opens it in a window of its own, which can be moved to another screen and resized; the grid shows «Monitor N en otra ventana» with «Mostrar ventana» and «Traer aquí». Closing that window puts the chart back in the grid. The window gets every sample of the chart about 20 times a second and follows the sensor, the VM/XYZ mode and the theme of the grid. Video stays in the monitor; any monitor, video included, can instead take the whole monitoring area (⤢ button).

- **Waiting room:** the start page now ends in «PREPARAR SESIÓN», which opens the Research Monitor and goes to a waiting room. There, while the participant fills the questionnaires with one evaluator, another one types each participant's serial numbers (moved here from step 2), ticks each device as **Inicializado** (offline sensors) or **Preparado** (Polar) as a to-do list («3/9 inicializados»), connects the Polar and the camera in the monitor («Mostrar monitor») and runs the calibration (moved here from the start page). «PASAR A LA SESIÓN» asks about devices not ticked, sensors without calibration and missing serials, as before, and goes to the participant's screen; the session is started in the monitor as before. «Volver a los datos de la sesión» goes back. Until then the monitor shows «SALA DE ESPERA» instead of «EMPEZAR SESIÓN».
- **Initialization guides:** an «i» next to each device of the waiting room opens how to initialize it (Axivity AX3/AX6, Parmay Matrix, SENS motion, Polar H10, Polar Verity Sense, SensWear), from the RUN4HEALTH protocols 14 to 17. They are Markdown files in `docs/device_guides/`, bundled with the app; a study can use its own without a new version by putting `guias_dispositivos/<type>.md` in the parent folder of the sessions.
- **Polar linked from the waiting room:** each Polar of the laboratory shows there whether it is linked («Conectado · Polar H10 … · 72 lpm») with «Conectar» / «Desconectar»; «Conectar» searches the Bluetooth (the unit with the serial on top) and links it. The link lives in the monitor, which keeps it when the session starts; its device bar is still there to reconnect during the session. A linked Polar counts as ready in «N/M listos». Showing the monitor again from the waiting room, and going on to the session, no longer rebuilds it (that would have dropped the links).
- **Final calibration:** «Finalizar y guardar» then asks «¿Volver a calibrar los sensores?» (Sí/No). With «Sí», when the session closes («Terminar» in the summary, or «Volver al inicio») the main window opens the calibration with the laboratory sensors of the session (the free-living ones went home). It is copied to the folder of each participant whose sensors it has as `calibracion_final_<time>.csv`, and the original stays in `calibraciones/`, so the next session of the day can use it as its starting calibration. It is not in the manifest (that was written when the session was saved).

### Fixed

- **Times of the Verity Sense ACC:** it streams at 52 Hz, but its samples were spread 5 ms apart as if at 200 Hz (the rate was only taken from the sensor's answer, which the Verity does not give): each frame of about 1.9 s took 0.5 s and `polar_acc` looked 74 % empty, with «frames lost» in the monitor, while every sample was there (tests of 04/11). The samples are now spread at the rate asked for, and the Verity is asked for 52 Hz explicitly; the H10 keeps 200 Hz.
- **Smooth live charts:** every chart of a Polar is drawn 2.5 s behind the computer's clock (the same for all devices, so they stay aligned) and scrolls every frame; the Verity Sense sends its frames about every 2 s and its charts moved in jumps.
- **Lost frames:** counted from the samples of each frame, not from the shortest gap between frames; the Verity Sense sends frames of different sizes and its gyroscope was reported with 27-39 % lost while the file had no gap.

### Changed

- Sessions saved by 1.3.x, with one `operator`, resume with that evaluator; the single evaluator remembered by an older version fills the first field.

## [1.3.3] - 2026-11-02

### Fixed

- **Polar times when the Bluetooth link falls behind:** in a test with the H10 the frames arrived up to 17 s late, twice, and the clock mapper took that delay for a change of the offset (it started again when a frame was more than 5 s above the minimum of the last 30 s): `timestamp_iso` moved by up to 13.6 s. The offset is now the lower envelope of `arrival - sensor time`, rising at most 150 ppm and coming down at most 90 % as fast as the sensor time; replaying the frames of that test it stays within 19 ms of the best frame seen.
- **Phase of each sample:** `activity_index` and `phase_name` are those of the moment the sample was measured, not of its arrival (late frames put the end of a phase in the next one).
- **Samples of a frame:** spread between consecutive frame times as the Polar SDK does; the H10 accelerometer runs at about 203 Hz and 5 ms steps overlapped each frame with the one before by 2.5 ms.
- **Heart rate:** its time is the arrival less the delay of the PMD frames at that moment, in the new last column `ble_delay_ms`.
- A device without the Polar data service (a Garmin HRM-Pro+ was retried 21 times) is not retried; the panel says to choose the H10 or the Verity Sense.
- **Verity Sense:** the device panel showed PPG, PPI, GYRO and MAG as stopped while they recorded (only ACC was checked); a stream now shows as receiving when its frames arrive. The data-loss watchdog tore down a Verity whose frames came 2-9 s late after 6 s without data, and reconnecting it on Windows failed for two minutes; it now waits 20 s, or 60 s while the heart rate keeps arriving.

### Added

- Live charts of the Verity Sense PPG (first green channel) and gyroscope.
- The device panel of the monitor warns when the link is more than 2 s behind and of the frames each stream lost (`ACC: 27 % de paquetes perdidos`); the connection events log `frames_lost`, `link_behind` and `link_caught_up`.

## [1.3.2] - 2026-11-02

### Added

- **Use of each sensor in the protocol:** the sensor editor has «Uso»: Laboratorio, Vida libre or Ambos (`use` in the protocol file: `lab`, `free_living`, `both`; an older `free_living: true` reads as `both`). Step 2 asks each participant for the serials the protocol needs: the laboratory one for laboratory sensors and the one taken home for free-living sensors (the «Vida libre» field is no longer shown for every offline sensor). A sensor only for free living is not in the session (not in the monitor, nor under `sensors` of the manifest) and is listed under `free_living_devices`.
- **Built-in protocols:** day 0 has the free-living set as `use: both`: RUN4HEALTH (v5) Matrix, SENS motion and both AX6; WEARGAP (v4) SensWear, thigh AX3, both AX6 and the Polar H10. Day 8 protocols are laboratory only.
- The session summary says to download every laboratory sensor and to put on the free-living set.

## [1.3.1] - 2026-11-02

### Added

- **Free-living serials:** in step 2, each offline sensor has an optional «Vida libre» field for the serial of the device the participant takes home. Its calibration (done before the participant arrives, with the lab set or apart) moves to the participant's folder too; the manifest lists it under `calibrations` with `set: free_living`, and each sensor carries `free_living_serial`. The warning before starting includes free-living devices without a calibration of today, and the calibration screen proposes them.

### Changed

- **Calibration without the 2-min still start:** 10 s to get ready with face 1 up (three beeps announce the knocks), three knocks, the faces and the closing knocks; about 8 min 20 s with 12 faces.

## [1.3.0] - 2026-11-02

### Added

- **Calibración:** a button of the start screen opens the calibration of the offline sensors, done by the technician before the participants arrive or after they leave (the instructions are addressed to them). A drawing of the dodecahedron turns to the face that goes up, three beeps come before each turn and the face is said aloud: 2 min still with face 1 up, three knocks, faces 1 to 12 for 40 s each (or a 6-face box, 60 s each), three knocks; about 10 min. Cancelling asks first.
- **Calibration by device:** the screen lists the devices in the dodecahedron with their serial numbers (proposed from the serials typed for the participants). Each calibration is a CSV `calibracion_<date>.csv` with the times of every face (no sensor data), waiting in `calibraciones/` until its session. When a session starts, it moves to the folder of each participant whose sensors it has (a copy in each) and leaves `calibraciones/`; the manifest lists the calibration of each sensor (`calibrations`: sensor ID, type, serial, file, start, end, faces) and REDCap gets `ws_calibration`, `ws_calib_start` and `ws_calib_end`. Calibrating in batches works: each sensor takes the latest calibration of the last 12 h with its serial.
- **Warning before an uncalibrated session:** «¿Seguro que quieres empezar la sesión sin haber calibrado los sensores?», listing the offline sensors of each participant without a calibration of today.
- **Proposed settings:** the sensor editor proposes the sampling rate and range from the device and its place: AX3 100 Hz ±8 g, AX6 and anything on a shoe 100 Hz ±16 g, Matrix 25 Hz ±8 g (with a note: gyroscope, real-time heart rate and temperature on, about 7 days and 8 h), SENS motion fixed at 12.5 Hz and not editable.

### Changed

- **Folders:** step 3 chooses only the parent folder and lists below it, in small type, the folder each participant gets (`<parent>/<study>_<ID>/<visit>`). Choosing a folder per participant is gone.
- **Sensor editor:** no serial number (they are typed per participant) and no «sigue puesto en vida libre» switch: every device is downloaded after the visit and replaced by the free-living ones, each with its own serial. The session summary says so.
- **Built-in protocols:** no calibration segments (the «Dodecaedro de calibración» activities are gone, and the editor no longer adds a calibration box); no sensor marked as free living. RUN4HEALTH has SENS motion on the thigh instead of the AX3. Versions: RUN4HEALTH day 0 v4, day 8 v2, WEARGAP day 0 and day 8 v3.

## [1.2.0] - 2026-11-02

### Changed

- **Participants first:** the start screen goes in three steps. 1 Participantes (ID and visit); 2 Protocolo y sensores, with a serial-number field for every sensor of the protocol **per participant** (cameras are the session's); 3 Carpetas de la sesión, one folder per participant, proposed as `<data folder>/<study>_<ID>/<visit>` and changeable one by one. Steps 2 and 3 are inactive until every participant has an ID, and IDs cannot repeat. Serials typed in the protocol editor are only the default for a session with one participant.
- **One folder per participant:** a session with several participants writes a folder for each one (before, one folder `R4H_001+002/D0` for all). Every folder holds the session state, event log, activity markers and sync windows; each manifest lists its participant (the others under `session_participants`) and that participant's sensors and serials, keyed by sensor ID; the Polar files of a participant's live sensors go to their folder, with `participant_id` set to that participant (before, `001;002`); the videos and the video log are copied to every folder. SAVES opens any folder on its own, and each one is uploaded separately. The Research Monitor tells the devices of different participants apart as `polar_h10@002`. Cancelling renames every folder; a session is resumed from any of its folders and listed once.
- **Remembered setups** keep the sensors and serials of each participant separately.
- **Built-in protocols:** «RUN4HEALTH (base)» brings the pilot batteries for day 0 and day 8; «RUN4HEALTH (WEARGAP)» is removed, so the app offers one pilot battery per visit.

## [1.1.0] - 2026-11-02

### Added

- **Microphone of the video:** the camera dialog of the Research Monitor has a «Micrófono» list. By default the video records the Windows default recording device (before, the first microphone Windows listed, which with DroidCam could be its virtual microphone); another one can be chosen and is remembered on that computer. It needs the vendored `camera_windows` in `packages/camera_windows` (0.2.6+5 with the choice of audio device).
- **Every signal of the Polar Verity Sense:** besides heart rate and ACC, the Research Monitor now records the raw PPG (`polar_ppg_*`, three channels plus ambient light, 55 Hz), the pulse-to-pulse intervals of Polar's PPI algorithm (`polar_ppi_*`, with its heart rate, error estimate and flags), the gyroscope (`polar_gyro_*`, dps) and the magnetometer (`polar_mag_*`, gauss), each with the sensor's own time and mapped to the host clock like ACC and ECG. The settings of each stream are negotiated with the sensor as the Polar SDK does.
- **Heart-rate source:** `polar_hr_*` files carry `hr_source` (`h10_ecg_firmware`, `verity_ppg_firmware`), and the PPI rows `verity_ppi_firmware`, so an analysis always knows which device and signal produced an estimate.
- **Manifest:** each live sensor lists its requested `signals` and the `files` that got rows (optional fields, format 1.1).
- **PPG rate of older firmware:** a Verity Sense with firmware 1.1.5 to 2.1.0 reports a PPG rate of 135 Hz while sampling at 55 Hz (Polar's known issue); the Research Monitor uses the real rate for the sample timestamps and notes it in `polar_connection_events_*` (`ppg_rate_corrected`).

## [1.0.0] - 2026-08-22

Initial release for the PROFITH Research Group laboratory protocol tracking workflow.

This project originated as a fork of `plinkr/training_timer` and has been redesigned for laboratory data collection:

- **Laboratory Protocol UI:** Customized acoustic alarms, voice prompts (`flutter_tts`), station counters, and layout tailored to standardized laboratory exercise and assessment protocols.
- **REDCap API Integration:** Replaced generic workout logging with an automated REDCap batch synchronization service (`lab_redcap_service`) to format and upload session timestamps to facilitate synchronization of sensors and video recording.
- **Multi-Participant Setup:** Added support for simultaneous multi-participant tracking, dynamic participant entries, and individualized starting station offsets.
- **Session Persistence & Recovery:** Implemented state caching using `shared_preferences` to restore in-progress protocol runs after accidental window closure or crashes.
- **Cross-Platform Compilation:** Refactored project architecture to support both Windows Desktop native builds (`.exe`) and Web deployments from a single codebase.
- **Web Exit Confirmation Guard:** Added conditional platform bindings to intercept `beforeunload` events on browsers without conflicting with desktop runtimes.
