# Lab Protocol Timer — Accelerometer & REDCap Sync

**Lab Protocol Timer** is a cross-platform and web application built with Flutter, designed to standardize timing, provide voice-guided transitions, and synchronize laboratory protocols for wearable sensor research (accelerometry).

The app captures high-precision timestamps to isolate active exercise windows from transition and surrounding intervals, guides mechanical sensor impact alignment for clock-drift correction, and exports structured batch data directly to the **REDCap API**.

> **Note:** The in-app interface, visual prompts, and Text-to-Speech voice guidance are in **Spanish (`es-ES`)**.

---

## Features

- **Accelerometer Time-Synchronization:** Visual and acoustic prompts during pre- and post-activity static phases for a sharp clap or a jump that every sensor feels, so SAVES can synchronize the offline sensors and the video.
- **Precise Activity Isolation:** Explicit logging of exact exercise boundaries (`activityStartTime`, `activityEndTime`), separating movement from static baseline and transition intervals.
- **Multi-Participant Setup:** Simultaneous tracking of multiple participants in a single lab trial. The start screen goes in three steps: the participants (ID and REDCap longitudinal event arm, e.g., *Day 0 — Initial Visit* or *Day 8 — Final Visit*), then the protocol with the sensors and serial numbers of each participant, then the parent folder, with the folder each participant gets listed below it; the second and third steps wait until every participant has an ID. Each participant's folder holds their own Polar files and manifest (keyed by sensor ID), plus the shared state, markers, sync windows and videos, so SAVES opens any of them on its own.
- **Aggregated REDCap Batch Export:** Automated flat-record data transfer delivering key aggregated metrics: total protocol duration, total activity duration, total transition time, and total completed stations.
- **Local State Persistence & Recovery:** Automatic local storage (`SharedPreferences`) on every lap/activity to restore interrupted sessions following accidental tab closures or browser reloads.
- **Audio & TTS Voice Prompts:** Integrated audio alerts and Text-to-Speech narration for phase transitions and sensor synchronization commands.
- **Session Setup:** Pick a base protocol (RUN4HEALTH, WEARGAP day 0 and day 8) or a saved one, edit its activities (order, 2024 Compendium code and MET, durations) and sensors (type, including ActiGraph GT3X, GENEActiv and SENS motion; placement with optional dominance and side; proposed sampling rate and range), and save it under a name; the closing visit reuses each participant's sensors. JSON import and export remain; see [docs/protocol_format.md](docs/protocol_format.md) and [docs/base_protocols.md](docs/base_protocols.md).
- **Waiting room:** after the session data, «Preparar sesión» opens the Research Monitor and a waiting room where serial numbers are typed, each device is ticked as initialized, the Polar and camera are connected and the sensors calibrated, while the participant fills the questionnaires; «Pasar a la sesión» goes on. Finishing asks whether to calibrate again.
- **Calibration:** the «Calibración» button of the waiting room guides the technician through the calibration of the offline sensors in the 12-face dodecahedron (or a 6-face box): a drawing that turns to the face that goes up, beeps before each turn and the face said aloud. It records the times of each face and the serial numbers of the devices (no sensor data), and when the session starts it moves to the folder of the participants whose sensors it has. See [docs/calibration.md](docs/calibration.md).
- **SAVES Session Output:** Each participant's folder holds `session_manifest.json` (format 1.1, with that participant's sensors), `sync_windows.csv` and `activity_markers.csv`, read by [SAVES](https://github.com/PROFITH/saves_app) to synchronize offline sensors and video.
- **Every signal of the live sensors:** the Research Monitor records everything a Polar sensor offers over Bluetooth, one CSV per signal on the host clock. H10: heart rate with RR intervals, ECG (130 Hz) and ACC (100 Hz). Verity Sense: heart rate, ACC (52 Hz), raw PPG (55 Hz, three channels plus ambient light), the pulse-to-pulse intervals of Polar's PPI algorithm, gyroscope (52 Hz, ±2000 dps) and magnetometer (50 Hz). Every heart-rate row says where the estimate comes from (`hr_source`: `h10_ecg_firmware`, `verity_ppg_firmware`, `verity_ppi_firmware`). See [docs/research_monitor.md](docs/research_monitor.md) and the file catalogue in SAVES's `docs/session_format.md`.

---

## Protocol Structure per Activity

1. **Initial Static Baseline (30 s default):** Subject remains motionless. A 3-2-1 countdown puts the go for the synchronization clap or jump in the middle of the phase (15 s into a 30-s phase).
2. **Main Activity (Configurable duration):** Active exercise phase. Triggers and records `activityStartTime`.
3. **Final Static Baseline (30 s default):** Immediate cessation of movement and logging of `activityEndTime`, with a second clap or jump after the same countdown.
4. **Lap / Transition Mode:** Manual pause interval for station rotation or protocol completion.

---

## Getting Started

Ensure you have the [Flutter SDK](https://docs.flutter.dev/get-started/install) installed.

1. **Clone the repository:**
   ```sh
   git clone [https://github.com/PROFITH/lab_protocol_timer.git](https://github.com/PROFITH/lab_protocol_timer.git)
   cd lab_protocol_timer
   ```

2. **Install dependencies**:
    ```sh
    flutter pub get
    ```

3. **Run the app**:
    ```sh
    flutter run --release
    ```

The Windows installer and the portable zip of each version are in the [releases](https://github.com/PROFITH/lab_protocol_timer/releases). They are built on GitHub with a pinned Flutter and published as pre-releases until tried on a laboratory computer: see [docs/releasing.md](docs/releasing.md).

## REDCap Configuration

REDCap is optional. On the start screen, **REDCap (opcional) → Conectar** asks for the API address (default `https://minerva.ugr.es/api/`, the address the UGR gives for its REDCap, which only accepts connections from the UGR network or its VPN) and the project's API token, tries them (**Probar conexión** shows the project title and its events) and keeps them on this computer. The same build works with any REDCap project: the visit list shows the events of the project the token belongs to (RUN4HEALTH's Day 0 and Day 8 until REDCap has answered once), and in a project without events the records go without `redcap_event_name`. **Quitar token** removes it.

Without a token, nothing is sent: each session is saved only in its folder, with the records in `redcap_records.json`, and **Enviar a REDCap una sesión guardada…** sends them once a token is set.

### Records from the phones (healthy_tracker)

The phones cannot reach the UGR's REDCap from home, so healthy_tracker leaves its records as `healthy_tracker_*.json` files in the study's Google Drive folder, or they are copied from the phone by cable (see healthy_tracker's `docs/drive_upload.md` and `docs/export_format.md`). **Enviar a REDCap los registros del móvil (healthy_tracker)…** on the start screen sends every such file of a folder and its subfolders (for example the Drive folder synced by Google Drive for desktop), with the VPN on:

- The participant must already exist in REDCap; the app never creates a record.
- Each new row gets the next free instance of `healthy_tracker` in its event. Rows REDCap already has, with the same type and times (to the minute), are skipped, so a file sent twice, or the same rows in a Drive file and a cable copy, add nothing. Photos (`meal_photo`) and videos (`act_video`) go to their instance unless REDCap already has a file there.
- A file fully sent is renamed `…_enviado_<fecha>.json`. On an error (for example, no VPN) the file stays as it was and the summary says why; pressing the button again sends only what is missing.

The folder chosen last is remembered on this computer (`lpt_phone_records_folder`). The code is in `lib/services/phone_records_import.dart`.

The token is never written in the code. A build can still bring one, used while none is set in the app:

```sh
flutter build windows --release --dart-define=REDCAP_TOKEN=<project token>
# another REDCap: --dart-define=REDCAP_URL=https://your-redcap-instance.org/api/
build\windows\x64\runner\Release\lab_protocol_timer.exe
```

Another project needs the same instruments and fields (below); if one is missing, REDCap refuses that import and the console says which.

At the end of a session the app sends these imports, so one that fails does not stop the others: the protocol summary (`protocol_feasibility`, fields below), the session (`wearable_session`) with one instance of the repeating instrument `lab_activity` per attempt, and the fitness-test fields of `physical_fitness`. `lab_activity` must be enabled as a repeating instrument in the visit events. If an import fails, the console shows why and **Reintentar REDCap** sends it again.

When a participant takes devices home at this visit (sensors with `use` `free_living` or `both`), two more imports fill `onboarding_config` of the visit event, so nobody types them and healthy_tracker gets them for the non-wear log:

- `device_1`-`device_4` and their references (`ref_dispositivo1`, `device2_ref`, `device_3_ref`, `device_4_ref`): each free-living device by its place («Tobillo, izquierda»), with the device, serial and code as reference («Axivity AX6 · nº 6021 · ax6_ankle_l»). These fields exist in every dictionary version.
- With dictionary v10: `device_5`, `device_6` (and `device_5_ref`, `device_6_ref`), `devices_lab` and `devices_free_living` (one line per device: device | place | code | serial | rate and range | initialized) and `devices_updated`. Without v10 this import fails alone and the console says to upload it.

A visit without free-living devices (day 8) sends only the second import (`devices_lab` and `devices_updated`) to the `onboarding_config` of its own event, which must be designated for that event in REDCap; `device_1`-`device_4` of day 0 are left as they are.

### Device sheet

Every participant folder gets `dispositivos.csv` (semicolons and a BOM, so Excel in Spanish opens it in columns): one row per device of the laboratory and of the free-living days, with place, code, serial number, rate, range and whether it was ticked as initialized. It is rewritten while the session runs. In the waiting room, **Ver ficha de dispositivos** shows the same table on screen and **Copiar (para Excel)** copies it.

### Required REDCap Data Dictionary Fields

Ensure your REDCap project instrument contains the following field variables to properly receive the batch sync payload:

| Variable Name | Field Type | Validation / Format | Description |
| :--- | :--- | :--- | :--- |
| `record_id` | Text Box | — | Unique Participant ID / Record Identifier |
| `redcap_event_name` | System / Event | — | Target longitudinal arm (`da_0__visita_inici_arm_1` / `da_8__visita_final_arm_1`) |
| `session_start_time` | Text Box | Datetime (Y-M-D H:M:S) or ISO-8601 | Global protocol session start timestamp |
| `session_end_time` | Text Box | Datetime (Y-M-D H:M:S) or ISO-8601 | Global protocol session end timestamp |
| `lab_total_stations` | Text Box | Integer | Total count of completed activities / stations |
| `total_protocol_seconds` | Text Box | Number (2 decimal places) | Total duration of the test session in seconds |
| `total_activity_seconds` | Text Box | Number (2 decimal places) | Aggregated time spent performing activities in seconds |
| `total_transition_seconds` | Text Box | Number (2 decimal places) | Total transition / baseline interval time in seconds |
| `act_{N}_start_time` | Text Box | Datetime (Y-M-D H:M:S) or ISO-8601 | Start timestamp for activity *N* (e.g., `act_1_start_time`, `act_2_start_time`) |
| `act_{N}_end_time` | Text Box | Datetime (Y-M-D H:M:S) or ISO-8601 | End timestamp for activity *N* (e.g., `act_1_end_time`, `act_2_end_time`) |

> **Note:** Define as many `act_{N}_start_time` and `act_{N}_end_time` pairs in your REDCap instrument as the maximum number of stations/activities planned in your lab protocol.

---

## Funding & Acknowledgments

This software was developed as part of the **RUN4HEALTH** research project, funded by the **Universidad de Granada (UGR)**.

- **Lead Developer & Protocol Adaptation:** Jairo Hidalgo Migueles (Universidad de Granada).
- **RUN4HEALTH Co-PI:** Marta de la Flor Alemany (Universidad de Granada)
- **Base Upstream Project:** Forked and extended from [plinkr/training_timer](https://github.com/plinkr/training_timer) by Aliet Expósito García (licensed under the MIT License).

---

## License

This project is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.