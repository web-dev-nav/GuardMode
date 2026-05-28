import CoreVideo
import Foundation
import Vision

struct AIObjectFilterOptions {
    var personEnabled = true
    var vehicleEnabled = true
    var bicycleEnabled = true
    var animalEnabled = true
    var minimumConfidence: Float = 0.35

    var hasAnyEnabled: Bool {
        personEnabled || vehicleEnabled || bicycleEnabled || animalEnabled
    }
}

final class ObjectDetectionService {
    private let queue = DispatchQueue(label: "ai.object.filter.queue")
    private var isProcessing = false

    func detectRelevantObject(
        in pixelBuffer: CVPixelBuffer,
        options: AIObjectFilterOptions,
        completion: @escaping (Bool, String?) -> Void
    ) {
        queue.async { [weak self] in
            guard let self else { return }
            guard !self.isProcessing else {
                completion(false, nil)
                return
            }
            self.isProcessing = true
            defer { self.isProcessing = false }

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])

            do {
                if options.personEnabled {
                    let personRequest = VNDetectHumanRectanglesRequest()
                    try handler.perform([personRequest])
                    if let people = personRequest.results, !people.isEmpty {
                        completion(true, "Person")
                        return
                    }
                }

                if options.animalEnabled {
                    let animalRequest = VNRecognizeAnimalsRequest()
                    try handler.perform([animalRequest])
                    if let animals = animalRequest.results, !animals.isEmpty {
                        completion(true, "Animal")
                        return
                    }
                }

                let classifyRequest = VNClassifyImageRequest()
                try handler.perform([classifyRequest])
                let observations = classifyRequest.results ?? []
                let match = self.findRelevantLabel(in: observations, options: options)
                completion(match != nil, match)
            } catch {
                completion(false, nil)
            }
        }
    }

    private func findRelevantLabel(in observations: [VNClassificationObservation], options: AIObjectFilterOptions) -> String? {
        for observation in observations.prefix(20) where observation.confidence >= options.minimumConfidence {
            let label = observation.identifier.lowercased()

            if options.personEnabled && label.contains("person") {
                return observation.identifier
            }

            if options.vehicleEnabled {
                if label.contains("car")
                    || label.contains("truck")
                    || label.contains("bus")
                    || label.contains("vehicle")
                    || label.contains("van")
                    || label.contains("transport")
                    || label.contains("automobile")
                    || label.contains("motor")
                {
                    return observation.identifier
                }
            }

            if options.bicycleEnabled && (label.contains("bicycle") || label.contains("bike")) {
                return observation.identifier
            }

            if options.animalEnabled {
                if label.contains("animal") || label.contains("dog") || label.contains("cat") || label.contains("horse") || label.contains("bird") {
                    return observation.identifier
                }
            }
        }
        return nil
    }
}
