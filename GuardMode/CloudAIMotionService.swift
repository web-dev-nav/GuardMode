import Foundation
import UIKit

struct CloudAIMotionResult {
    let motionDetected: Bool
    let objectLabel: String?
    let confidence: Double?
}

final class CloudAIMotionService {
    private let openAIEndpoint = URL(string: "https://api.openai.com/v1/responses")!
    private let anthropicEndpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    func analyzeMotionWithOpenAI(
        previousImage: UIImage,
        currentImage: UIImage,
        apiKey: String,
        model: String,
        completion: @escaping (CloudAIMotionResult?, String?) -> Void
    ) {
        guard let prevData = previousImage.jpegData(compressionQuality: 0.45),
              let currData = currentImage.jpegData(compressionQuality: 0.45) else {
            completion(nil, "Failed to encode images.")
            return
        }

        let prevURL = "data:image/jpeg;base64,\(prevData.base64EncodedString())"
        let currURL = "data:image/jpeg;base64,\(currData.base64EncodedString())"

        let prompt = """
        Compare these two consecutive security camera frames and determine if real motion occurred.
        Ignore tiny lighting flicker and sensor noise.
        Return strict JSON only:
        {"motion_detected":true|false,"object_label":"person|car|truck|bicycle|animal|unknown","confidence":0.0-1.0}
        """

        let payload: [String: Any] = [
            "model": model,
            "input": [[
                "role": "user",
                "content": [
                    ["type": "input_text", "text": prompt],
                    ["type": "input_image", "image_url": prevURL, "detail": "low"],
                    ["type": "input_image", "image_url": currURL, "detail": "low"]
                ]
            ]],
            "max_output_tokens": 120
        ]

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            completion(nil, "Failed to build request.")
            return
        }

        var request = URLRequest(url: openAIEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        request.timeoutInterval = 8

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(nil, "Network error: \(error.localizedDescription)")
                return
            }

            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data else {
                completion(nil, "No response data (HTTP \(statusCode)).")
                return
            }

            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil, "Invalid JSON response (HTTP \(statusCode)).")
                return
            }

            if let errorObj = root["error"] as? [String: Any], let message = errorObj["message"] as? String {
                completion(nil, "OpenAI error: \(message)")
                return
            }

            guard statusCode >= 200, statusCode < 300 else {
                completion(nil, "OpenAI HTTP \(statusCode).")
                return
            }

            guard let outputText = Self.extractOutputText(from: root),
                  let result = Self.parseResult(from: outputText) else {
                completion(nil, "Could not parse OpenAI response.")
                return
            }
            completion(result, nil)
        }.resume()
    }

    func analyzeMotionWithAnthropic(
        previousImage: UIImage,
        currentImage: UIImage,
        apiKey: String,
        model: String,
        completion: @escaping (CloudAIMotionResult?, String?) -> Void
    ) {
        guard let prevData = previousImage.jpegData(compressionQuality: 0.45),
              let currData = currentImage.jpegData(compressionQuality: 0.45) else {
            completion(nil, "Failed to encode images.")
            return
        }

        let prevBase64 = prevData.base64EncodedString()
        let currBase64 = currData.base64EncodedString()
        let prompt = """
        Compare these two consecutive security camera frames and determine if real motion occurred.
        Ignore tiny lighting flicker and sensor noise.
        Return strict JSON only:
        {"motion_detected":true|false,"object_label":"person|car|truck|bicycle|animal|unknown","confidence":0.0-1.0}
        """

        let payload: [String: Any] = [
            "model": model,
            "max_tokens": 120,
            "messages": [[
                "role": "user",
                "content": [
                    [
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": "image/jpeg",
                            "data": prevBase64
                        ]
                    ],
                    [
                        "type": "image",
                        "source": [
                            "type": "base64",
                            "media_type": "image/jpeg",
                            "data": currBase64
                        ]
                    ],
                    [
                        "type": "text",
                        "text": prompt
                    ]
                ]
            ]]
        ]

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else {
            completion(nil, "Failed to build request.")
            return
        }

        var request = URLRequest(url: anthropicEndpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.httpBody = body
        request.timeoutInterval = 8

        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error {
                completion(nil, "Network error: \(error.localizedDescription)")
                return
            }

            let statusCode = (response as? HTTPURLResponse)?.statusCode ?? 0

            guard let data else {
                completion(nil, "No response data (HTTP \(statusCode)).")
                return
            }

            guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                completion(nil, "Invalid JSON response (HTTP \(statusCode)).")
                return
            }

            if let errorObj = root["error"] as? [String: Any], let message = errorObj["message"] as? String {
                completion(nil, "Anthropic error: \(message)")
                return
            }

            guard statusCode >= 200, statusCode < 300 else {
                completion(nil, "Anthropic HTTP \(statusCode).")
                return
            }

            guard let content = root["content"] as? [[String: Any]],
                  let firstText = content.first?["text"] as? String,
                  let result = Self.parseResult(from: firstText) else {
                completion(nil, "Could not parse Anthropic response.")
                return
            }
            completion(result, nil)
        }.resume()
    }

    private static func extractOutputText(from root: [String: Any]) -> String? {
        if let text = root["output_text"] as? String, !text.isEmpty {
            return text
        }

        guard let output = root["output"] as? [[String: Any]] else { return nil }
        for item in output {
            guard let content = item["content"] as? [[String: Any]] else { continue }
            for part in content {
                if let text = part["text"] as? String {
                    return text
                }
            }
        }
        return nil
    }

    private static func parseResult(from output: String) -> CloudAIMotionResult? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        let jsonString: String

        if let start = trimmed.firstIndex(of: "{"), let end = trimmed.lastIndex(of: "}") {
            jsonString = String(trimmed[start...end])
        } else {
            return nil
        }

        guard let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let motion = obj["motion_detected"] as? Bool
        else { return nil }

        let label = obj["object_label"] as? String
        let confidence = obj["confidence"] as? Double
        return CloudAIMotionResult(motionDetected: motion, objectLabel: label, confidence: confidence)
    }
}
