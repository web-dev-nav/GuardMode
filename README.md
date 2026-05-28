# GuardMode

GuardMode is an iOS security camera app that watches the live camera feed, tracks motion on screen in real time, and starts a loud alarm when motion is detected.

## Features

- Real-time camera preview using `AVCaptureSession`
- Motion detection with on-screen tracking brackets
- Loud looping alarm tones generated locally in-app
- Imported MP3 custom alarm tone support
- Alarm tone selection and preview in Settings
- Vibration support while the alarm is active
- Adjustable detection sensitivity and cooldown
- Optional AI object filter using Apple Vision
- Optional cloud AI motion confirmation with OpenAI or Anthropic API keys
- Optional local motion snapshots in the in-app Gallery
- Motion event video recording with an in-app Gallery
- Auto screen-off / stealth black-screen mode
- Custom iOS app icon

## Requirements

- Xcode with iOS SDK support
- iOS 15.0 or later
- Physical iPhone recommended for camera, vibration, and alarm testing

## Build

Open the project in Xcode:

```bash
open GuardMode.xcodeproj
```

Select the `GuardMode` scheme, choose an iOS device, then build and run.

For a command-line build without code signing:

```bash
/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild \
  -project GuardMode.xcodeproj \
  -scheme GuardMode \
  -destination generic/platform=iOS \
  -derivedDataPath /private/tmp/GuardModeDerived \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Permissions

GuardMode requests:

- Camera access for live monitoring

The camera permission is required for the app's core behavior.

## Using The App

1. Tap `Guard` to start monitoring.
2. Move in front of the camera to trigger motion tracking.
3. The tracking overlay should appear around detected motion.
4. When motion qualifies, the alarm starts and the alert banner appears.
5. Tap `STOP` to stop the alarm.

Use the speaker button to test the selected alarm tone without waiting for motion.

Use the play/gallery button in the top HUD to open the Gallery. The Gallery has `Videos` and `Snapshots` tabs. Recorded videos and snapshots show thumbnails, date, and file size. Tap an item to open it, swipe a single item to delete it, or use `Select` to select multiple items, select all items, and delete them together. Media is stored locally inside the app's Documents folder.

Use `Import MP3 Alarm` in Settings to choose an MP3 file from Files. GuardMode copies the file into local app storage and uses it as the alarm when `Use Downloaded Tone` is enabled.

## Alarm And AI Filter Behavior

By default, motion detection directly triggers the alarm after cooldown checks.

If `Enable AI Object Filter` is on, GuardMode asks Apple Vision to confirm a selected object type. If Vision confirms a match, the alarm fires immediately. If motion continues but Vision misses or times out, the app fails open after about one second and still fires the alarm. This keeps the security alarm from staying silent while motion is visibly being tracked.

## Settings

- `Sensitivity`: Low, Medium, High motion sensitivity
- `Cooldown`: Minimum time between alarm triggers
- `Alarm Tone`: Siren, Beep, Horn, Air Raid, Klaxon, Emergency, Intruder
- `Use Downloaded Tone`: Plays the imported MP3 alarm instead of the generated in-app tone
- `Vibration`: Enables repeated vibration during alarms
- `Auto-stop When Clear`: Stops the alarm after the scene has no motion for the selected time
- `Save Snapshots`: Saves motion snapshots inside the in-app Gallery
- `Record Event Videos`: Saves a full-frame video clip while an alarm event is active
- `Auto Screen Off`: Dims the display after a selected delay while guarding
- `Cloud AI Motion`: Optional online motion confirmation using configured API keys

## Project Structure

- `GuardMode/ContentView.swift`: Main UI, settings, overlays, controls
- `GuardMode/GuardAppState.swift`: App state, frame handling, alarm trigger flow
- `GuardMode/CameraManager.swift`: Camera session and frame capture
- `GuardMode/MotionDetector.swift`: Local motion detection and tracking box calculation
- `GuardMode/AlarmManager.swift`: Alarm tone generation, playback, vibration
- `GuardMode/EventVideoRecorder.swift`: Local event video recording
- `GuardMode/EventSnapshotStore.swift`: Local event snapshot storage
- `GuardMode/EventVideoGalleryView.swift`: In-app event video gallery and playback
- `GuardMode/ObjectDetectionService.swift`: Apple Vision object filtering
- `GuardMode/CloudAIMotionService.swift`: Optional cloud AI motion checks
- `GuardMode/PermissionsManager.swift`: Camera permission handling

## Notes

- Test on a real device for accurate camera, audio, and vibration behavior.
- Keep device volume high when using GuardMode as an alarm.
- Cloud AI features require valid API keys and network access.
