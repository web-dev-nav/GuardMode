import AVFoundation
import Foundation

final class EventVideoRecorder {
    static var eventDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("EventVideos", isDirectory: true)
    }

    private let queue = DispatchQueue(label: "event.video.recorder.queue")
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var outputURL: URL?
    private var recordingRequested = false
    private var isFinishing = false

    var onFinished: ((URL) -> Void)?

    func startRecording() {
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.recordingRequested, !self.isFinishing else { return }
            self.recordingRequested = true
        }
    }

    func stopRecording() {
        queue.async { [weak self] in
            self?.finishRecording()
        }
    }

    func append(_ sampleBuffer: CMSampleBuffer) {
        queue.async { [weak self] in
            guard let self else { return }
            guard self.recordingRequested, !self.isFinishing else { return }

            if self.writer == nil {
                self.startWriter(with: sampleBuffer)
            }

            guard let writer = self.writer,
                  let input = self.input,
                  writer.status == .writing,
                  input.isReadyForMoreMediaData else { return }

            input.append(sampleBuffer)
        }
    }

    private func startWriter(with sampleBuffer: CMSampleBuffer) {
        guard let formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        let width = Int(dimensions.width)
        let height = Int(dimensions.height)
        guard width > 0, height > 0 else { return }

        do {
            try FileManager.default.createDirectory(at: Self.eventDirectory, withIntermediateDirectories: true)
            let url = Self.eventDirectory.appendingPathComponent(Self.filename())
            let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
            let outputSettings: [String: Any] = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: 4_000_000,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: outputSettings, sourceFormatHint: formatDescription)
            input.expectsMediaDataInRealTime = true

            guard writer.canAdd(input) else { return }
            writer.add(input)

            outputURL = url
            self.writer = writer
            self.input = input

            let startTime = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            writer.startWriting()
            writer.startSession(atSourceTime: startTime)
        } catch {
            reset()
        }
    }

    private func finishRecording() {
        guard recordingRequested else { return }
        recordingRequested = false

        guard let writer = writer,
              let input = input,
              let url = outputURL else {
            reset()
            return
        }

        isFinishing = true
        input.markAsFinished()
        writer.finishWriting { [weak self] in
            guard let self else { return }
            self.queue.async {
                let finished = writer.status == .completed
                self.reset()
                if finished {
                    DispatchQueue.main.async {
                        self.onFinished?(url)
                    }
                } else {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
    }

    private func reset() {
        writer = nil
        input = nil
        outputURL = nil
        isFinishing = false
    }

    private static func filename() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "GuardMode-\(formatter.string(from: Date())).mov"
    }
}
