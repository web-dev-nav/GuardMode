import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var appState: GuardAppState
    @State private var showSettings = false
    @State private var showGallery = false

    var body: some View {
        ZStack {
            CameraPreviewView(session: appState.cameraManager.session)
                .ignoresSafeArea()

            if appState.stealthBlackScreenMode {
                Color.black.ignoresSafeArea()
            }

            MotionTrackingOverlay(
                rect: appState.guardModeEnabled ? appState.lastMotionRect : nil,
                isTracking: appState.isTrackingMotion,
                isAlarmActive: appState.status == .alarmActive
            )

            // Tap to wake screen from auto screen-off
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture {
                    appState.userInteracted()
                }

            VStack(spacing: 0) {
                TopHUD(showSettings: $showSettings, showGallery: $showGallery)
                    .padding(.horizontal, 12)
                    .padding(.top, 6)

                // Screen-off countdown indicator
                if appState.guardModeEnabled && appState.screenOffCountdown > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 10))
                        Text("Screen off in \(appState.screenOffCountdown)s")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.6))
                    .clipShape(Capsule())
                    .padding(.top, 4)
                }

                Spacer()

                if appState.status == .alarmActive {
                    AlarmBanner()
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                }

                BottomControls()
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }
        }
        .preferredColorScheme(appState.nightMode ? .dark : .light)
        .animation(.easeInOut(duration: 0.25), value: appState.status == .alarmActive)
        .onAppear {
            appState.requestPermissionsAndStartCamera()
        }
        .fullScreenCover(isPresented: $showSettings) {
            settingsPage
        }
        .fullScreenCover(isPresented: $showGallery) {
            galleryPage
        }
    }

    private var settingsPage: some View {
        NavigationView {
            SettingsView()
                .toolbar {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Done") {
                            showSettings = false
                        }
                    }
                }
        }
        .navigationViewStyle(.stack)
    }

    private var galleryPage: some View {
        NavigationView {
            EventVideoGalleryView()
        }
        .navigationViewStyle(.stack)
    }
}

// MARK: - Top HUD

struct TopHUD: View {
    @EnvironmentObject private var appState: GuardAppState
    @Binding var showSettings: Bool
    @Binding var showGallery: Bool

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 4) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)

                Text(appState.status.rawValue)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.5))
            .clipShape(Capsule())

            if appState.isTrackingMotion {
                Text("TRACKING")
                    .font(.system(size: 8, weight: .heavy, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.8))
                    .clipShape(Capsule())
            }

            Spacer()

            if appState.guardModeEnabled {
                RecordingIndicator()
            }

            Button {
                showGallery = true
            } label: {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Circle())
            }

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.black.opacity(0.5))
                    .clipShape(Circle())
            }
        }
    }

    private var statusColor: Color {
        switch appState.status {
        case .idle: return .gray
        case .watching: return .green
        case .motionDetected: return .orange
        case .alarmActive: return .red
        }
    }
}

// MARK: - Recording Indicator

struct RecordingIndicator: View {
    @State private var pulse = false

    var body: some View {
        HStack(spacing: 3) {
            Circle()
                .fill(Color.red)
                .frame(width: 5, height: 5)
                .opacity(pulse ? 0.3 : 1.0)

            Text("GUARD")
                .font(.system(size: 8, weight: .heavy, design: .monospaced))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(Color.black.opacity(0.5))
        .clipShape(Capsule())
        .onAppear {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

// MARK: - Alarm Banner

struct AlarmBanner: View {
    @EnvironmentObject private var appState: GuardAppState
    @State private var flashPhase = false

    var body: some View {
        HStack(spacing: 10) {
            if let image = appState.latestSnapshot {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.white.opacity(0.4), lineWidth: 1)
                    )
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.white)

                    Text("MOTION DETECTED")
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(.white)
                }

                if let timestamp = appState.alertTimestamp {
                    Text(formatTime(timestamp))
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                }

                if appState.autoStopAlarmEnabled && appState.alarmClearCountdown > 0 {
                    Text("Auto-stop in \(appState.alarmClearCountdown)s if clear")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                }

                if let label = appState.lastDetectedObjectLabel {
                    Text(label)
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.white.opacity(0.2))
                        .clipShape(Capsule())
                }
            }

            Spacer()

            Button {
                appState.stopAlarm()
            } label: {
                Text("STOP")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundColor(.red)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.red.opacity(flashPhase ? 0.85 : 0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.white.opacity(0.3), lineWidth: 1)
        )
        .onAppear {
            withAnimation(.easeInOut(duration: 0.4).repeatForever(autoreverses: true)) {
                flashPhase = true
            }
        }
    }

    private func formatTime(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .medium
        return f.string(from: date)
    }
}

// MARK: - Bottom Controls

struct BottomControls: View {
    @EnvironmentObject private var appState: GuardAppState

    var body: some View {
        HStack(spacing: 8) {
            Button {
                appState.toggleGuardMode()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: appState.guardModeEnabled ? "stop.fill" : "shield.fill")
                        .font(.system(size: 11, weight: .bold))
                    Text(appState.guardModeEnabled ? "Stop" : "Guard")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    (appState.guardModeEnabled ? Color.orange : Color.green)
                        .opacity(0.85)
                )
                .clipShape(Capsule())
            }

            Picker("", selection: $appState.sensitivity) {
                ForEach(SensitivityLevel.allCases) { level in
                    Text(level.rawValue).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 160)

            Spacer()

            // Screen-off / stealth button
            Button {
                appState.toggleStealthBlackScreenMode()
            } label: {
                Image(systemName: appState.stealthBlackScreenMode ? "moon.fill" : "moon")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(appState.stealthBlackScreenMode ? Color.indigo.opacity(0.8) : Color.black.opacity(0.5))
                    .clipShape(Circle())
            }

            Button {
                appState.testAlarm()
            } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 28, height: 28)
                    .background(Color.blue.opacity(0.7))
                    .clipShape(Circle())
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.35))
                .background(
                    Capsule()
                        .fill(.ultraThinMaterial)
                )
                .clipShape(Capsule())
        )
    }
}

// MARK: - CCTV Motion Tracking Overlay

struct MotionTrackingOverlay: View {
    let rect: CGRect?
    let isTracking: Bool
    let isAlarmActive: Bool

    var body: some View {
        GeometryReader { proxy in
            if let rect = rect {
                let drawRect = CGRect(
                    x: rect.origin.x * proxy.size.width,
                    y: rect.origin.y * proxy.size.height,
                    width: rect.size.width * proxy.size.width,
                    height: rect.size.height * proxy.size.height
                )
                let w = max(30, drawRect.width)
                let h = max(30, drawRect.height)

                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(trackingColor.opacity(isAlarmActive ? 0.18 : 0.08))
                        .frame(width: w, height: h)

                    CCTVCornerBrackets(
                        width: w, height: h,
                        cornerLength: min(16, min(w, h) * 0.3),
                        lineWidth: isAlarmActive ? 3 : 2,
                        color: trackingColor
                    )

                    if isTracking {
                        CrosshairShape(size: min(12, min(w, h) * 0.2))
                            .stroke(trackingColor, lineWidth: 1)
                            .frame(width: min(12, min(w, h) * 0.2), height: min(12, min(w, h) * 0.2))
                    }
                }
                .frame(width: w, height: h)
                .position(x: drawRect.midX, y: drawRect.midY)
                .animation(.spring(response: 0.15, dampingFraction: 0.8), value: drawRect)
            }
        }
        .allowsHitTesting(false)
    }

    private var trackingColor: Color {
        isAlarmActive ? .red : (isTracking ? .orange : .yellow)
    }
}

// MARK: - CCTV Corner Brackets (Shape-based, iOS 15 compatible)

struct CCTVCornerBrackets: View {
    let width: CGFloat
    let height: CGFloat
    let cornerLength: CGFloat
    let lineWidth: CGFloat
    let color: Color

    var body: some View {
        CornerBracketShape(cornerLength: cornerLength)
            .stroke(color, lineWidth: lineWidth)
            .frame(width: width, height: height)
    }
}

struct CornerBracketShape: Shape {
    let cornerLength: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cl = cornerLength

        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + cl))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + cl, y: rect.minY))

        // Top-right
        path.move(to: CGPoint(x: rect.maxX - cl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + cl))

        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - cl))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - cl, y: rect.maxY))

        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + cl, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - cl))

        return path
    }
}

// MARK: - Crosshair (Shape-based, iOS 15 compatible)

struct CrosshairShape: Shape {
    let size: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let cx = rect.midX
        let cy = rect.midY
        let half = size / 2
        path.move(to: CGPoint(x: cx - half, y: cy))
        path.addLine(to: CGPoint(x: cx + half, y: cy))
        path.move(to: CGPoint(x: cx, y: cy - half))
        path.addLine(to: CGPoint(x: cx, y: cy + half))
        return path
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var appState: GuardAppState
    @State private var infoTitle = ""
    @State private var infoText = ""
    @State private var showInfoAlert = false
    @State private var showAlarmFileImporter = false

    var body: some View {
        Form {
            Section(header: Text("Detection")) {
                LabeledInfoHeader(title: "Sensitivity") {
                    presentInfo(title: "Sensitivity", text: "Controls how much frame change triggers motion. High is most sensitive.")
                }
                Picker("Sensitivity", selection: $appState.sensitivity) {
                    ForEach(SensitivityLevel.allCases) { level in
                        Text(level.rawValue).tag(level)
                    }
                }

                HStack {
                    Text("Cooldown (sec)")
                    Spacer()
                    Text("\(Int(appState.cooldownSeconds))")
                    InfoButton {
                        presentInfo(title: "Cooldown", text: "Minimum seconds between alarm triggers.")
                    }
                }
                Slider(value: $appState.cooldownSeconds, in: 3...30, step: 1)
            }

            Section(header: Text("AI Object Filter")) {
                ToggleInfoRow(title: "Enable AI Object Filter", isOn: $appState.aiObjectFilterEnabled) {
                    presentInfo(title: "AI Object Filter", text: "When enabled, the alarm only fires if Vision detects a matching object category.")
                }
                Text("Alarm will only sound when a matching object is found.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                ToggleInfoRow(title: "Detect Person", isOn: $appState.aiOptions.personEnabled) {
                    presentInfo(title: "Person Detection", text: "Triggers on human detection.")
                }
                ToggleInfoRow(title: "Detect Vehicle/Truck", isOn: $appState.aiOptions.vehicleEnabled) {
                    presentInfo(title: "Vehicle Detection", text: "Car, truck, bus, van labels.")
                }
                ToggleInfoRow(title: "Detect Bicycle", isOn: $appState.aiOptions.bicycleEnabled) {
                    presentInfo(title: "Bicycle Detection", text: "Bicycle or bike labels.")
                }
                ToggleInfoRow(title: "Detect Animals", isOn: $appState.aiOptions.animalEnabled) {
                    presentInfo(title: "Animal Detection", text: "Dog, cat, horse, bird labels.")
                }
            }

            Section(header: Text("Cloud AI Motion")) {
                ToggleInfoRow(title: "Enable Cloud AI Motion", isOn: $appState.cloudAIMotionEnabled) {
                    presentInfo(title: "Cloud AI Motion", text: "Sends frames to an online model to confirm motion.")
                }
                Picker("Provider", selection: $appState.cloudAIProvider) {
                    ForEach(CloudAIProvider.allCases) { provider in
                        Text(provider.rawValue).tag(provider)
                    }
                }
                HStack {
                    Text("Model")
                    Spacer()
                    if appState.cloudAIProvider == .openAI {
                        TextField("gpt-4.1", text: $appState.openAIModel)
                            .multilineTextAlignment(.trailing)
                            .disableAutocorrection(true)
                    } else {
                        TextField("claude-sonnet-4-20250514", text: $appState.anthropicModel)
                            .multilineTextAlignment(.trailing)
                            .disableAutocorrection(true)
                    }
                }
                if appState.cloudAIProvider == .openAI {
                    HStack {
                        Text("OpenAI API Key")
                        Spacer()
                        SecureField("sk-proj-...", text: $appState.openAIAPIKey)
                            .multilineTextAlignment(.trailing)
                            .disableAutocorrection(true)
                    }
                } else {
                    HStack {
                        Text("Anthropic API Key")
                        Spacer()
                        SecureField("sk-ant-...", text: $appState.anthropicAPIKey)
                            .multilineTextAlignment(.trailing)
                            .disableAutocorrection(true)
                    }
                }
                HStack {
                    Text("Cloud Check (sec)")
                    Spacer()
                    Text(String(format: "%.1f", appState.cloudCheckInterval))
                }
                Slider(value: $appState.cloudCheckInterval, in: 0.5...3.0, step: 0.5)
                if !appState.cloudStatusMessage.isEmpty {
                    Text(appState.cloudStatusMessage)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }
            }

            Section(header: Text("Alarm")) {
                Text("Set volume to maximum for loudest alerts.")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                Picker("Alarm Tone", selection: selectedAlarmTone) {
                    ForEach(AlarmTone.allCases) { tone in
                        Text(tone.rawValue).tag(tone)
                    }
                }
                .pickerStyle(.inline)

                ToggleInfoRow(title: "Use Downloaded Tone", isOn: $appState.useDownloadedAlarmTone) {
                    presentInfo(title: "Imported MP3 Alarm", text: "Uses an MP3 file imported from Files instead of the generated in-app tone.")
                }

                if !appState.downloadedAlarmToneName.isEmpty {
                    Text("Current: \(appState.downloadedAlarmToneName)")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Button {
                    showAlarmFileImporter = true
                } label: {
                    Label("Import MP3 Alarm", systemImage: "square.and.arrow.down")
                }

                if !appState.alarmToneDownloadStatus.isEmpty {
                    Text(appState.alarmToneDownloadStatus)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Button {
                    appState.testAlarm()
                } label: {
                    Label(
                        "Preview \(appState.useDownloadedAlarmTone && !appState.downloadedAlarmToneName.isEmpty ? "Downloaded Tone" : appState.selectedAlarmTone.rawValue)",
                        systemImage: "speaker.wave.3.fill"
                    )
                }

                ToggleInfoRow(title: "Vibration", isOn: $appState.vibrationEnabled) {
                    presentInfo(title: "Vibration", text: "Rapid vibration pulses while alarm is active.")
                }
                ToggleInfoRow(title: "Auto-stop When Clear", isOn: $appState.autoStopAlarmEnabled) {
                    presentInfo(title: "Auto-stop When Clear", text: "Stops the alarm automatically after the camera sees no motion for the selected time.")
                }
                if appState.autoStopAlarmEnabled {
                    HStack {
                        Text("Clear Time (sec)")
                        Spacer()
                        Text("\(Int(appState.alarmClearSeconds))")
                    }
                    Slider(value: $appState.alarmClearSeconds, in: 5...60, step: 5)
                }
                ToggleInfoRow(title: "Save Snapshots", isOn: $appState.saveSnapshots) {
                    presentInfo(title: "Save Snapshots", text: "Saves motion snapshots inside the in-app Gallery under the Snapshots tab.")
                }
                ToggleInfoRow(title: "Record Event Videos", isOn: $appState.recordMotionEvents) {
                    presentInfo(title: "Record Event Videos", text: "Saves a full-frame video clip in the Event Gallery while an alarm event is active.")
                }
            }

            Section(header: Text("Display")) {
                ToggleInfoRow(title: "Night Mode", isOn: $appState.nightMode) {
                    presentInfo(title: "Night Mode", text: "Dark appearance for low-light use.")
                }
                Picker("Auto Screen Off", selection: $appState.screenOffDelay) {
                    ForEach(ScreenOffDelay.allCases) { delay in
                        Text(delay.rawValue).tag(delay)
                    }
                }
                Text("Screen turns off automatically after the selected delay when Guard mode is active. Tap the screen to wake. The moon button blacks out immediately.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .navigationTitle("Guard Mode")
        .alert(infoTitle, isPresented: $showInfoAlert) {
            Button("OK", role: .cancel) {
                showInfoAlert = false
            }
        } message: {
            Text(infoText)
        }
        .fileImporter(
            isPresented: $showAlarmFileImporter,
            allowedContentTypes: [Self.mp3Type],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                appState.importAlarmTone(from: url)
            case .failure(let error):
                appState.alarmToneDownloadStatus = "Could not open MP3: \(error.localizedDescription)"
            }
        }
    }

    private func presentInfo(title: String, text: String) {
        infoTitle = title
        infoText = text
        showInfoAlert = true
    }

    private var selectedAlarmTone: Binding<AlarmTone> {
        Binding(
            get: { appState.selectedAlarmTone },
            set: { tone in
                appState.selectedAlarmTone = tone
                appState.alarmManager.preloadTone(tone)
            }
        )
    }

    private static var mp3Type: UTType {
        UTType(filenameExtension: "mp3") ?? .audio
    }
}

// MARK: - Reusable Components

struct LabeledInfoHeader: View {
    let title: String
    let infoAction: () -> Void

    var body: some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
            InfoButton(action: infoAction)
            Spacer()
        }
    }
}

struct InfoButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "info.circle")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .buttonStyle(.plain)
    }
}

struct ToggleInfoRow: View {
    let title: String
    @Binding var isOn: Bool
    let infoAction: () -> Void

    var body: some View {
        HStack {
            Toggle(title, isOn: $isOn)
            InfoButton(action: infoAction)
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(GuardAppState())
}
