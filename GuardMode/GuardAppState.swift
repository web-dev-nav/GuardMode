import SwiftUI
import Combine
import UIKit
import CoreGraphics

final class GuardAppState: ObservableObject {
    // MARK: - Published UI State
    @Published var status: GuardStatus = .idle
    @Published var guardModeEnabled = false
    @Published var lastDetectedObjectLabel: String?
    @Published var cloudStatusMessage: String = ""
    @Published var alertTimestamp: Date?
    @Published var latestSnapshot: UIImage?
    @Published var lastMotionRect: CGRect?
    @Published var permissionMessage: String = ""
    @Published var isTrackingMotion = false
    @Published var alarmClearCountdown: Int = 0
    @Published var latestEventVideoURL: URL?
    @Published var alarmToneDownloadStatus: String = ""

    // MARK: - Persisted Settings
    @AppStorage("sensitivity") var sensitivity: SensitivityLevel = .medium
    @AppStorage("cooldownSeconds") var cooldownSeconds: Double = 3
    @AppStorage("vibrationEnabled") var vibrationEnabled = true
    @AppStorage("saveSnapshots") var saveSnapshots = false
    @AppStorage("selectedAlarmTone") var selectedAlarmTone: AlarmTone = .siren
    @AppStorage("useDownloadedAlarmTone") var useDownloadedAlarmTone = false
    @AppStorage("downloadedAlarmTonePath") var downloadedAlarmTonePath: String = ""
    @AppStorage("downloadedAlarmToneName") var downloadedAlarmToneName: String = ""
    @AppStorage("autoStopAlarmEnabled") var autoStopAlarmEnabled = true
    @AppStorage("alarmClearSeconds") var alarmClearSeconds: Double = 15
    @AppStorage("recordMotionEvents") var recordMotionEvents = true
    @AppStorage("nightMode") var nightMode = false
    @AppStorage("stealthBlackScreenMode") var stealthBlackScreenMode = false
    @AppStorage("aiObjectFilterEnabled") var aiObjectFilterEnabled = false
    @AppStorage("cloudAIMotionEnabled") var cloudAIMotionEnabled = false
    @AppStorage("cloudAIProvider") var cloudAIProvider: CloudAIProvider = .openAI
    @AppStorage("openAIAPIKey") var openAIAPIKey: String = ""
    @AppStorage("anthropicAPIKey") var anthropicAPIKey: String = ""
    @AppStorage("openAIModel") var openAIModel: String = "gpt-4.1"
    @AppStorage("anthropicModel") var anthropicModel: String = "claude-sonnet-4-20250514"
    @AppStorage("cloudCheckInterval") var cloudCheckInterval: Double = 1.0
    @AppStorage("screenOffDelay") var screenOffDelay: ScreenOffDelay = .never

    @Published var aiOptions = AIObjectFilterOptions()
    @Published var screenOffCountdown: Int = 0

    // MARK: - Services
    let cameraManager = CameraManager()
    let detector = MotionDetector()
    let objectDetector = ObjectDetectionService()
    let cloudMotionService = CloudAIMotionService()
    let alarmManager = AlarmManager()
    let eventVideoRecorder = EventVideoRecorder()
    let permissions = PermissionsManager()

    // MARK: - Thread-safe frame processing state
    private let frameLock = NSLock()
    private var lastTriggerDate: Date?
    private var firstUnconfirmedAIMotionDate: Date?
    private var lastMotionSeenWhileAlarmActive: Date?
    private var cloudRequestInFlight = false
    private var lastCloudFrame: UIImage?
    private var lastCloudCheckDate: Date?
    private let aiFilterFailOpenSeconds: TimeInterval = 1.0

    private var previousBrightness: CGFloat?
    private var stealthWasActive = false
    private var screenOffTimer: Timer?
    private var autoScreenOff = false

    init() {
        cameraManager.onFrame = { [weak self] pixelBuffer in
            self?.handleFrame(pixelBuffer)
        }
        cameraManager.onSampleBuffer = { [weak self] sampleBuffer in
            self?.eventVideoRecorder.append(sampleBuffer)
        }
        eventVideoRecorder.onFinished = { [weak self] url in
            self?.latestEventVideoURL = url
        }
        // Pre-generate the default alarm tone so first trigger is instant
        alarmManager.preloadTone(.siren)
    }

    deinit {
        UIApplication.shared.isIdleTimerDisabled = false
        restoreBrightness()
    }

    func requestPermissionsAndStartCamera() {
        permissions.requestCamera { [weak self] granted in
            guard let self = self else { return }
            if granted {
                self.permissionMessage = ""
                self.cameraManager.start()
            } else {
                self.permissionMessage = "Camera access is required."
            }
        }
    }

    func toggleGuardMode() {
        guardModeEnabled.toggle()
        if guardModeEnabled {
            detector.reset()
            lastMotionRect = nil
            isTrackingMotion = false
            frameLock.lock()
            lastTriggerDate = nil
            firstUnconfirmedAIMotionDate = nil
            lastMotionSeenWhileAlarmActive = nil
            frameLock.unlock()
            alarmClearCountdown = 0
            alarmManager.preloadTone(selectedAlarmTone)
            UIApplication.shared.isIdleTimerDisabled = true
            status = .watching
            // Start auto screen-off countdown if configured
            if screenOffDelay.seconds != nil {
                startScreenOffTimer()
            }
        } else {
            UIApplication.shared.isIdleTimerDisabled = false
            lastMotionRect = nil
            isTrackingMotion = false
            alarmClearCountdown = 0
            status = .idle
            cancelScreenOffTimer()
            autoScreenOff = false
            stopAlarm()
        }
    }

    func stopAlarm() {
        alarmManager.stopAlarm()
        eventVideoRecorder.stopRecording()
        frameLock.lock()
        lastMotionSeenWhileAlarmActive = nil
        frameLock.unlock()
        alarmClearCountdown = 0

        if guardModeEnabled {
            status = .watching
            if stealthWasActive {
                stealthWasActive = false
                // Don't immediately go dark — restart the countdown so user has time
                if screenOffDelay.seconds != nil {
                    startScreenOffTimer()
                } else {
                    enableStealthScreen()
                }
            } else if screenOffDelay.seconds != nil {
                // Restart auto screen-off countdown after alarm dismissed
                startScreenOffTimer()
            }
        } else {
            status = .idle
        }
    }

    func toggleStealthBlackScreenMode() {
        if stealthBlackScreenMode {
            disableStealthScreen()
        } else {
            enableStealthScreen()
        }
    }

    private func enableStealthScreen() {
        guard let screen = activeScreen() else { return }
        if previousBrightness == nil {
            previousBrightness = screen.brightness
        }
        screen.brightness = 0.0
        stealthBlackScreenMode = true
    }

    private func disableStealthScreen() {
        restoreBrightness()
        stealthBlackScreenMode = false
    }

    func testAlarm() {
        alarmManager.vibrationEnabled = vibrationEnabled
        alarmManager.selectedTone = selectedAlarmTone
        alarmManager.customToneURL = activeDownloadedAlarmURL
        alarmManager.testAlarmPulse()
    }

    func importAlarmTone(from sourceURL: URL) {
        guard sourceURL.pathExtension.lowercased() == "mp3" else {
            alarmToneDownloadStatus = "Only MP3 files are supported."
            return
        }

        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if didAccess {
                sourceURL.stopAccessingSecurityScopedResource()
            }
        }

        let directory = Self.downloadedAlarmDirectory
        let fileName = sourceURL.deletingPathExtension().lastPathComponent
        let destinationURL = directory.appendingPathComponent("ImportedAlarm.mp3")

        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: destinationURL.path) {
                try FileManager.default.removeItem(at: destinationURL)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)

            downloadedAlarmTonePath = destinationURL.path
            downloadedAlarmToneName = fileName.isEmpty ? "Imported MP3 Alarm" : fileName
            useDownloadedAlarmTone = true
            alarmManager.customToneURL = destinationURL
            alarmToneDownloadStatus = "Using \(downloadedAlarmToneName) as the alarm."
        } catch {
            alarmToneDownloadStatus = "Could not import MP3: \(error.localizedDescription)"
        }
    }

    // MARK: - Auto Screen Off (Alfred Camera style)

    func startScreenOffTimer() {
        cancelScreenOffTimer()
        guard let delay = screenOffDelay.seconds else {
            screenOffCountdown = 0
            return
        }
        screenOffCountdown = Int(delay)
        screenOffTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] timer in
            guard let self = self else { timer.invalidate(); return }
            if self.screenOffCountdown > 1 {
                self.screenOffCountdown -= 1
            } else {
                self.screenOffCountdown = 0
                timer.invalidate()
                self.screenOffTimer = nil
                self.autoScreenOff = true
                self.enableStealthScreen()
            }
        }
    }

    func cancelScreenOffTimer() {
        screenOffTimer?.invalidate()
        screenOffTimer = nil
        screenOffCountdown = 0
    }

    /// Called when user touches the screen — wakes display and restarts timer
    func userInteracted() {
        guard guardModeEnabled else { return }
        if autoScreenOff && stealthBlackScreenMode {
            autoScreenOff = false
            disableStealthScreen()
        }
        if screenOffDelay.seconds != nil {
            startScreenOffTimer()
        }
    }

    // MARK: - Frame Processing (called on camera background queue)

    private func handleFrame(_ pixelBuffer: CVPixelBuffer) {
        guard guardModeEnabled else {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.lastMotionRect = nil
                self.isTrackingMotion = false
            }
            return
        }

        evaluateCloudMotionIfNeeded(from: pixelBuffer)

        let analysis = detector.analyze(pixelBuffer: pixelBuffer, threshold: sensitivity.threshold)

        // Capture snapshot on the camera queue while the pixel buffer is still valid.
        // Must do this BEFORE dispatching to main — camera recycles the buffer.
        let snapshot: UIImage? = analysis.detected ? detector.imageFromBuffer(pixelBuffer) : nil

        // Run AI object filter on the camera queue too (buffer is still valid here)
        let needsAIFilter = analysis.detected && !isAlarmInCooldown() && aiObjectFilterEnabled && aiOptions.hasAnyEnabled
        var aiMatched = false
        var aiLabel: String?

        if needsAIFilter {
            let options = aiOptions
            // Synchronous object detection on camera queue where buffer is valid
            let semaphore = DispatchSemaphore(value: 0)
            objectDetector.detectRelevantObject(in: pixelBuffer, options: options) { matched, label in
                aiMatched = matched
                aiLabel = label
                semaphore.signal()
            }
            // Vision can be slow on-device. If it times out, the main alarm path
            // fails open after continuous motion instead of suppressing sound.
            _ = semaphore.wait(timeout: .now() + 0.75)
        }

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.lastMotionRect = analysis.normalizedRect
            self.isTrackingMotion = analysis.isTracking

            // Use our own alarmActive flag — never overwrite status while alarm is active.
            if self.alarmManager.alarmActive {
                self.updateAlarmAutoStopState(analysis: analysis)
                return
            }

            // Trigger alarm only after the detector confirms real displacement.
            // This prevents stationary illuminated areas from firing the alarm.
            if analysis.detected {
                self.status = .motionDetected

                guard !self.isAlarmInCooldown() else { return }

                if needsAIFilter {
                    if aiMatched {
                        self.firstUnconfirmedAIMotionDate = nil
                        self.lastDetectedObjectLabel = aiLabel
                        self.fireAlarm(snapshot: snapshot)
                    } else if self.shouldFailOpenAIFilter() {
                        self.lastDetectedObjectLabel = "Motion"
                        self.fireAlarm(snapshot: snapshot)
                    }
                } else {
                    self.firstUnconfirmedAIMotionDate = nil
                    self.fireAlarm(snapshot: snapshot)
                }
            } else if !analysis.isTracking {
                self.firstUnconfirmedAIMotionDate = nil
                self.status = .watching
            }
        }
    }

    private func fireAlarm(snapshot: UIImage?) {
        frameLock.lock()
        lastTriggerDate = Date()
        firstUnconfirmedAIMotionDate = nil
        lastMotionSeenWhileAlarmActive = Date()
        frameLock.unlock()
        alarmClearCountdown = autoStopAlarmEnabled ? Int(alarmClearSeconds) : 0

        alertTimestamp = Date()
        cancelScreenOffTimer()
        if recordMotionEvents {
            eventVideoRecorder.startRecording()
        }

        if stealthBlackScreenMode {
            stealthWasActive = true
            autoScreenOff = false
            disableStealthScreen()
        }

        alarmManager.vibrationEnabled = vibrationEnabled
        alarmManager.selectedTone = selectedAlarmTone
        alarmManager.customToneURL = activeDownloadedAlarmURL
        alarmManager.startAlarm()
        status = .alarmActive

        if let image = snapshot {
            latestSnapshot = image
            if saveSnapshots {
                saveSnapshot(image)
            }
        }
    }

    private func saveSnapshot(_ image: UIImage) {
        _ = EventSnapshotStore.save(image)
    }

    private var activeDownloadedAlarmURL: URL? {
        guard useDownloadedAlarmTone, !downloadedAlarmTonePath.isEmpty else { return nil }
        let url = URL(fileURLWithPath: downloadedAlarmTonePath)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private static var downloadedAlarmDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("AlarmTones", isDirectory: true)
    }

    private func isAlarmInCooldown() -> Bool {
        frameLock.lock()
        defer { frameLock.unlock() }
        guard let last = lastTriggerDate else { return false }
        return Date().timeIntervalSince(last) < cooldownSeconds
    }

    private func shouldFailOpenAIFilter() -> Bool {
        let now = Date()
        frameLock.lock()
        defer { frameLock.unlock() }

        if let first = firstUnconfirmedAIMotionDate {
            return now.timeIntervalSince(first) >= aiFilterFailOpenSeconds
        }

        firstUnconfirmedAIMotionDate = now
        return false
    }

    private func updateAlarmAutoStopState(analysis: MotionAnalysis) {
        guard autoStopAlarmEnabled else {
            alarmClearCountdown = 0
            return
        }

        let now = Date()
        if analysis.detected || analysis.isTracking {
            frameLock.lock()
            lastMotionSeenWhileAlarmActive = now
            frameLock.unlock()
            alarmClearCountdown = Int(alarmClearSeconds)
            return
        }

        frameLock.lock()
        let lastMotion = lastMotionSeenWhileAlarmActive ?? now
        if lastMotionSeenWhileAlarmActive == nil {
            lastMotionSeenWhileAlarmActive = now
        }
        frameLock.unlock()

        let remaining = alarmClearSeconds - now.timeIntervalSince(lastMotion)
        if remaining <= 0 {
            stopAlarm()
        } else {
            alarmClearCountdown = max(1, Int(ceil(remaining)))
        }
    }

    private func restoreBrightness() {
        if let prev = previousBrightness, let screen = activeScreen() {
            screen.brightness = prev
            self.previousBrightness = nil
        }
    }

    private func activeScreen() -> UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let foregroundScene = scenes.first { $0.activationState == .foregroundActive }
        return foregroundScene?.screen ?? scenes.first?.screen
    }

    // MARK: - Cloud AI

    private func evaluateCloudMotionIfNeeded(from pixelBuffer: CVPixelBuffer) {
        guard cloudAIMotionEnabled else { return }
        let selectedKey = cloudAIProvider == .openAI
            ? openAIAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
            : anthropicAPIKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selectedKey.isEmpty else {
            DispatchQueue.main.async { [weak self] in
                self?.cloudStatusMessage = "Cloud AI enabled but API key is empty."
            }
            return
        }

        frameLock.lock()
        guard !cloudRequestInFlight else { frameLock.unlock(); return }
        if let last = lastCloudCheckDate, Date().timeIntervalSince(last) < cloudCheckInterval {
            frameLock.unlock()
            return
        }
        frameLock.unlock()

        guard let currentImage = detector.imageFromBuffer(pixelBuffer) else { return }

        frameLock.lock()
        let previousImage = lastCloudFrame
        lastCloudCheckDate = Date()
        lastCloudFrame = currentImage
        frameLock.unlock()

        guard let previousImage = previousImage else { return }

        frameLock.lock()
        cloudRequestInFlight = true
        frameLock.unlock()

        let apiKey = selectedKey
        let model: String
        if cloudAIProvider == .openAI {
            model = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "gpt-4.1" : openAIModel
        } else {
            model = anthropicModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "claude-sonnet-4-20250514" : anthropicModel
        }

        let callback: (CloudAIMotionResult?, String?) -> Void = { [weak self] result, errorMsg in
            guard let self = self else { return }
            self.frameLock.lock()
            self.cloudRequestInFlight = false
            self.frameLock.unlock()

            DispatchQueue.main.async {
                if let errorMsg = errorMsg {
                    self.cloudStatusMessage = errorMsg
                    return
                }

                guard let result = result else {
                    self.cloudStatusMessage = "Cloud AI: no response."
                    return
                }

                if let label = result.objectLabel, !label.isEmpty {
                    self.lastDetectedObjectLabel = label
                }
                self.cloudStatusMessage = result.motionDetected ? "Cloud AI: motion confirmed." : "Cloud AI: no motion."

                guard result.motionDetected else { return }

                self.frameLock.lock()
                let inCooldown: Bool
                if let last = self.lastTriggerDate {
                    inCooldown = Date().timeIntervalSince(last) < self.cooldownSeconds
                } else {
                    inCooldown = false
                }
                self.frameLock.unlock()

                guard !inCooldown else { return }

                self.fireAlarm(snapshot: currentImage)
            }
        }

        if cloudAIProvider == .openAI {
            cloudMotionService.analyzeMotionWithOpenAI(previousImage: previousImage, currentImage: currentImage, apiKey: apiKey, model: model, completion: callback)
        } else {
            cloudMotionService.analyzeMotionWithAnthropic(previousImage: previousImage, currentImage: currentImage, apiKey: apiKey, model: model, completion: callback)
        }
    }
}
