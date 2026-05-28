import Foundation
import CoreGraphics

enum GuardStatus: String {
    case idle = "Idle"
    case watching = "Watching"
    case motionDetected = "Motion Detected"
    case alarmActive = "Alarm Active"
}

enum SensitivityLevel: String, CaseIterable, Identifiable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"

    var id: String { rawValue }

    var threshold: Float {
        switch self {
        case .low: return 0.03
        case .medium: return 0.02
        case .high: return 0.012
        }
    }
}

enum CloudAIProvider: String, CaseIterable, Identifiable {
    case openAI = "OpenAI"
    case anthropic = "Anthropic"

    var id: String { rawValue }
}

enum AlarmTone: String, CaseIterable, Identifiable {
    case siren = "Siren"
    case beep = "Beep"
    case horn = "Horn"
    case airRaid = "Air Raid"
    case klaxon = "Klaxon"
    case emergency = "Emergency"
    case intruder = "Intruder"

    var id: String { rawValue }
}

enum ScreenOffDelay: String, CaseIterable, Identifiable {
    case never = "Never"
    case sec5 = "5 sec"
    case sec10 = "10 sec"
    case sec30 = "30 sec"
    case min1 = "1 min"
    case min2 = "2 min"

    var id: String { rawValue }

    var seconds: Double? {
        switch self {
        case .never: return nil
        case .sec5: return 5
        case .sec10: return 10
        case .sec30: return 30
        case .min1: return 60
        case .min2: return 120
        }
    }
}

struct MotionAnalysis {
    let detected: Bool
    let normalizedRect: CGRect?
    let isTracking: Bool
}
