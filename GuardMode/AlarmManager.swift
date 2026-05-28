import AVFoundation
import AudioToolbox
import UIKit

final class AlarmManager: NSObject, AVAudioPlayerDelegate {
    private var audioPlayer: AVAudioPlayer?
    private var previewPlayer: AVPlayer?
    private var vibrationTimer: Timer?
    private var testStopTimer: Timer?
    private var cachedToneURLs: [AlarmTone: URL] = [:]

    var vibrationEnabled = true
    var selectedTone: AlarmTone = .siren
    var customToneURL: URL?

    /// Reliable alarm state flag — set by startAlarm, cleared by stopAlarm.
    /// Unlike AVAudioPlayer.isPlaying, this never silently becomes false.
    private(set) var alarmActive = false

    override init() {
        super.init()
        // Observe audio session interruptions to restart alarm if needed
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: nil
        )
    }

    func preloadTone(_ tone: AlarmTone) {
        _ = toneURL(for: tone)
    }

    func startAlarm() {
        // Cancel any pending test-pulse stop so it doesn't kill the real alarm
        testStopTimer?.invalidate()
        testStopTimer = nil

        // Stop any existing playback first
        audioPlayer?.stop()
        vibrationTimer?.invalidate()

        alarmActive = true
        configureAudioSession()
        playLoopingTone()

        // If custom tone failed, fire system alert sound as fallback
        if !(audioPlayer?.isPlaying ?? false) {
            AudioServicesPlayAlertSound(SystemSoundID(1005))
        }

        if vibrationEnabled {
            startVibrationLoop()
        }
    }

    func stopAlarm() {
        alarmActive = false
        testStopTimer?.invalidate()
        testStopTimer = nil
        audioPlayer?.stop()
        previewPlayer?.pause()
        previewPlayer = nil
        audioPlayer = nil
        vibrationTimer?.invalidate()
        vibrationTimer = nil
    }

    func testAlarmPulse() {
        // Cancel any existing test timer
        testStopTimer?.invalidate()
        configureAudioSession()
        playLoopingTone()
        if vibrationEnabled {
            vibrate()
        }
        // Stop test after 2.5s using an invalidatable timer instead of asyncAfter
        testStopTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            // Only stop if this is still a test (not a real alarm)
            if !self.alarmActive {
                self.audioPlayer?.stop()
                self.audioPlayer = nil
            }
            self.testStopTimer = nil
        }
    }

    func previewRemoteTone(url: URL) {
        testStopTimer?.invalidate()
        previewPlayer?.pause()
        configureAudioSession()

        let player = AVPlayer(url: url)
        previewPlayer = player
        player.play()

        testStopTimer = Timer.scheduledTimer(withTimeInterval: 4.0, repeats: false) { [weak self] _ in
            self?.previewPlayer?.pause()
            self?.previewPlayer = nil
            self?.testStopTimer = nil
        }
    }

    // MARK: - AVAudioPlayerDelegate

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        // If alarm is still supposed to be active but player finished, restart it
        guard alarmActive else { return }
        configureAudioSession()
        playLoopingTone()
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        guard alarmActive else { return }
        // Fallback to system sound if decode fails
        AudioServicesPlayAlertSound(SystemSoundID(1005))
    }

    @objc private func handleInterruption(_ notification: Notification) {
        guard alarmActive,
              let info = notification.userInfo,
              let typeValue = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

        if type == .ended {
            // Restart alarm after interruption (e.g., phone call ended)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self = self, self.alarmActive else { return }
                self.configureAudioSession()
                self.playLoopingTone()
            }
        }
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [.duckOthers])
        try? session.setActive(true)
    }

    private func playLoopingTone() {
        guard let url = toneURL(for: selectedTone) else { return }

        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.numberOfLoops = -1
            player.volume = 1.0
            player.delegate = self
            player.prepareToPlay()
            player.play()
            audioPlayer = player
        } catch {
            audioPlayer = nil
        }
    }

    private func vibrate() {
        AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
    }

    private func startVibrationLoop() {
        vibrate()
        vibrationTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.vibrate()
        }
    }

    private func toneURL(for tone: AlarmTone) -> URL? {
        if let customToneURL,
           FileManager.default.fileExists(atPath: customToneURL.path) {
            return customToneURL
        }

        if let cached = cachedToneURLs[tone],
           FileManager.default.fileExists(atPath: cached.path) {
            return cached
        }
        guard let url = makeToneWav(tone: tone) else { return nil }
        cachedToneURLs[tone] = url
        return url
    }

    private func makeToneWav(tone: AlarmTone) -> URL? {
        let sampleRate = 44_100
        let duration = 2.0
        let numSamples = Int(Double(sampleRate) * duration)

        var samples = [Int16](repeating: 0, count: numSamples)
        for i in 0..<numSamples {
            let t = Double(i) / Double(sampleRate)
            let value: Double

            switch tone {
            case .siren:
                let f = (Int(t * 4) % 2 == 0) ? 720.0 : 1220.0
                value = sin(2 * .pi * f * t)

            case .beep:
                let phase = t.truncatingRemainder(dividingBy: 0.22)
                let gate = phase < 0.09 ? 1.0 : 0.0
                value = sin(2 * .pi * 980.0 * t) * gate

            case .horn:
                value = 0.65 * sin(2 * .pi * 420.0 * t) + 0.35 * sin(2 * .pi * 520.0 * t)

            case .airRaid:
                let cyclePos = t.truncatingRemainder(dividingBy: 2.0) / 2.0
                let sweep = cyclePos < 0.5 ? cyclePos * 2.0 : (1.0 - cyclePos) * 2.0
                let freq = 400.0 + sweep * 800.0
                let p = 2.0 * .pi * freq * t
                value = sin(p) * 0.7 + sin(p * 2.02) * 0.3

            case .klaxon:
                let cycleLen = 0.5
                let pos = t.truncatingRemainder(dividingBy: cycleLen) / cycleLen
                let gate = pos < 0.7 ? 1.0 : 0.0
                let base = sin(2 * .pi * 280.0 * t)
                let harmonic = sin(2 * .pi * 560.0 * t) * 0.5
                let buzz = sin(2 * .pi * 840.0 * t) * 0.25
                value = (base + harmonic + buzz) * gate / 1.75

            case .emergency:
                let triPhase = Int(t * 8) % 3
                let freq: Double
                switch triPhase {
                case 0: freq = 1500.0
                case 1: freq = 1200.0
                default: freq = 900.0
                }
                let envelope = 1.0 - (t * 8).truncatingRemainder(dividingBy: 1.0) * 0.3
                value = sin(2 * .pi * freq * t) * envelope

            case .intruder:
                let pulseRate = 6.0
                let envelope = (sin(2 * .pi * pulseRate * t) + 1.0) / 2.0
                let base = sin(2 * .pi * 600.0 * t)
                let dist = sin(2 * .pi * 601.5 * t)
                let high = sin(2 * .pi * 1200.0 * t) * 0.4
                value = (base * 0.5 + dist * 0.3 + high) * envelope
            }

            let clamped = max(-1.0, min(1.0, value))
            samples[i] = Int16(clamped * Double(Int16.max) * 0.92)
        }

        return writeWav(samples: samples, sampleRate: sampleRate, name: "alarm_\(tone.rawValue)")
    }

    private func writeWav(samples: [Int16], sampleRate: Int, name: String) -> URL? {
        let dataSize = samples.count * MemoryLayout<Int16>.size
        var wav = Data()

        wav.append("RIFF".data(using: .ascii)!)
        wav.append(UInt32(36 + dataSize).littleEndianData)
        wav.append("WAVEfmt ".data(using: .ascii)!)
        wav.append(UInt32(16).littleEndianData)
        wav.append(UInt16(1).littleEndianData)
        wav.append(UInt16(1).littleEndianData)
        wav.append(UInt32(sampleRate).littleEndianData)
        wav.append(UInt32(sampleRate * 2).littleEndianData)
        wav.append(UInt16(2).littleEndianData)
        wav.append(UInt16(16).littleEndianData)
        wav.append("data".data(using: .ascii)!)
        wav.append(UInt32(dataSize).littleEndianData)

        samples.withUnsafeBytes { wav.append(contentsOf: $0) }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).wav")
        do {
            try wav.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

private extension FixedWidthInteger {
    var littleEndianData: Data {
        withUnsafeBytes(of: self.littleEndian) { Data($0) }
    }
}
