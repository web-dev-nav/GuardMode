import UIKit

struct EventSnapshotStore {
    static var snapshotDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("EventSnapshots", isDirectory: true)
    }

    static func save(_ image: UIImage) -> URL? {
        try? FileManager.default.createDirectory(at: snapshotDirectory, withIntermediateDirectories: true)
        let url = snapshotDirectory.appendingPathComponent(filename())
        guard let data = image.jpegData(compressionQuality: 0.86) else { return nil }

        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    private static func filename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return "GuardMode-\(formatter.string(from: Date())).jpg"
    }
}
