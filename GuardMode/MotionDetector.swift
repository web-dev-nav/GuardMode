import AVFoundation
import CoreImage
import CoreVideo
import UIKit

final class MotionDetector {
    // Downscaled resolution for processing — full 1080p is overkill and makes
    // per-pixel deltas tiny. 160x120 naturally averages out sensor noise.
    private let processWidth = 160
    private let processHeight = 120

    // We compare the current frame against a reference frame from N frames ago.
    // At 30fps, consecutive frames show almost zero change for real-world motion
    // (a person moves ~1-2 pixels per frame). Comparing against 4-6 frames back
    // accumulates enough displacement to be detectable.
    private var frameRing: [[UInt8]?]
    private let referenceFrameDelay = 5
    private var frameIndex = 0

    // Tracking state
    private var trackedRect: CGRect?
    private var trackedVelocity = CGPoint.zero
    private let smoothingFactor: CGFloat = 0.45
    private let velocityDamping: CGFloat = 0.5

    private var motionActiveFrames = 0
    private var noMotionFrames = 0
    private let motionConfirmFrames = 2
    private let motionLostFrames = 12

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private(set) var isTrackingMotion = false

    init() {
        frameRing = Array(repeating: nil, count: referenceFrameDelay + 1)
    }

    func reset() {
        frameRing = Array(repeating: nil, count: referenceFrameDelay + 1)
        frameIndex = 0
        trackedRect = nil
        trackedVelocity = .zero
        motionActiveFrames = 0
        noMotionFrames = 0
        isTrackingMotion = false
    }

    func analyze(pixelBuffer: CVPixelBuffer, threshold: Float) -> MotionAnalysis {
        let currentGray = extractAndDownscaleGrayscale(from: pixelBuffer)

        let ringPos = frameIndex % frameRing.count
        let refPos = (frameIndex + 1) % frameRing.count  // oldest frame in ring
        let referenceGray = frameRing[refPos]

        frameRing[ringPos] = currentGray
        frameIndex += 1

        guard let refGray = referenceGray else {
            return MotionAnalysis(detected: false, normalizedRect: nil, isTracking: false)
        }

        let pw = processWidth
        let ph = processHeight

        // Grid-based analysis on the downscaled image
        let gridCols = 20
        let gridRows = 15
        let cellW = pw / gridCols
        let cellH = ph / gridRows

        // Convert the persisted threshold into a 0...1 sensitivity scale.
        // High sensitivity must lower both gates; otherwise subtle real motion
        // never reaches the tracking/alarm state.
        let sensitivity = normalizedSensitivity(from: threshold)
        let perPixelGate = Int(round(18.0 - Double(sensitivity) * 10.0)) // Low 18, High 8
        let cellActivationRatio = 0.16 - sensitivity * 0.10 // Low 16%, High 6%
        let minimumMotionRatio = 0.0025 - sensitivity * 0.0015 // Low 0.25%, High 0.10%

        var activeCells = [(col: Int, row: Int)]()
        var candidateCells = [(col: Int, row: Int)]()
        var totalChangedPixels = 0

        for row in 0..<gridRows {
            let yStart = row * cellH
            for col in 0..<gridCols {
                let xStart = col * cellW
                var changedPixels = 0
                var totalPixels = 0

                for y in yStart..<min(yStart + cellH, ph) {
                    let rowOffset = y * pw
                    for x in xStart..<min(xStart + cellW, pw) {
                        let idx = rowOffset + x
                        let diff = abs(Int(currentGray[idx]) - Int(refGray[idx]))
                        if diff > perPixelGate {
                            changedPixels += 1
                            totalChangedPixels += 1
                        }
                        totalPixels += 1
                    }
                }

                if totalPixels > 0 {
                    if changedPixels > 0 {
                        candidateCells.append((col, row))
                    }
                    if Float(changedPixels) / Float(totalPixels) > cellActivationRatio {
                        activeCells.append((col, row))
                    }
                }
            }
        }

        let frameMotionRatio = Float(totalChangedPixels) / Float(pw * ph)
        let minActiveCells = sensitivity > 0.45 ? 1 : 2

        guard activeCells.count >= minActiveCells || frameMotionRatio >= minimumMotionRatio else {
            return updateTrackingState(detected: false, rawRect: nil)
        }

        let cellsForRegions = activeCells.isEmpty ? candidateCells : activeCells
        let regions = clusterCells(cellsForRegions, gridCols: gridCols, gridRows: gridRows)

        guard let largest = regions.max(by: { $0.count < $1.count }),
              largest.count >= 1 else {
            return updateTrackingState(detected: false, rawRect: nil)
        }

        var rMinCol = gridCols, rMaxCol = 0, rMinRow = gridRows, rMaxRow = 0
        for cell in largest {
            rMinCol = min(rMinCol, cell.col)
            rMaxCol = max(rMaxCol, cell.col)
            rMinRow = min(rMinRow, cell.row)
            rMaxRow = max(rMaxRow, cell.row)
        }

        let padding = 1
        rMinCol = max(0, rMinCol - padding)
        rMaxCol = min(gridCols - 1, rMaxCol + padding)
        rMinRow = max(0, rMinRow - padding)
        rMaxRow = min(gridRows - 1, rMaxRow + padding)

        let rawRect = CGRect(
            x: CGFloat(rMinCol) / CGFloat(gridCols),
            y: CGFloat(rMinRow) / CGFloat(gridRows),
            width: CGFloat(rMaxCol - rMinCol + 1) / CGFloat(gridCols),
            height: CGFloat(rMaxRow - rMinRow + 1) / CGFloat(gridRows)
        )

        return updateTrackingState(detected: true, rawRect: rawRect)
    }

    // MARK: - Tracking State Machine

    private func updateTrackingState(detected: Bool, rawRect: CGRect?) -> MotionAnalysis {
        if detected, let raw = rawRect {
            noMotionFrames = 0
            motionActiveFrames += 1

            let smoothed: CGRect
            if let prev = trackedRect {
                let targetCenter = CGPoint(x: raw.midX, y: raw.midY)
                let prevCenter = CGPoint(x: prev.midX, y: prev.midY)

                let newVelX = targetCenter.x - prevCenter.x
                let newVelY = targetCenter.y - prevCenter.y
                trackedVelocity = CGPoint(
                    x: trackedVelocity.x * velocityDamping + newVelX * (1 - velocityDamping),
                    y: trackedVelocity.y * velocityDamping + newVelY * (1 - velocityDamping)
                )

                let predictedX = prevCenter.x + trackedVelocity.x * 0.25
                let predictedY = prevCenter.y + trackedVelocity.y * 0.25

                let sf = smoothingFactor
                let blendedCenterX = predictedX * (1 - sf) + targetCenter.x * sf
                let blendedCenterY = predictedY * (1 - sf) + targetCenter.y * sf
                let blendedW = prev.width * (1 - sf) + raw.width * sf
                let blendedH = prev.height * (1 - sf) + raw.height * sf

                smoothed = CGRect(
                    x: clamp(blendedCenterX - blendedW / 2, 0, 1 - blendedW),
                    y: clamp(blendedCenterY - blendedH / 2, 0, 1 - blendedH),
                    width: min(1, blendedW),
                    height: min(1, blendedH)
                )
            } else {
                smoothed = raw
                trackedVelocity = .zero
            }

            trackedRect = smoothed
            isTrackingMotion = motionActiveFrames >= motionConfirmFrames

            // `detected` = true on FIRST frame of motion (alarm trigger)
            // `isTracking` = true after confirmation (visual TRACKING badge)
            return MotionAnalysis(
                detected: true,
                normalizedRect: smoothed,
                isTracking: isTrackingMotion
            )
        } else {
            noMotionFrames += 1
            // Only decrement after several consecutive no-motion frames
            // to avoid oscillating 1→0→1→0 which prevents confirmation
            if noMotionFrames >= 3 {
                motionActiveFrames = max(0, motionActiveFrames - 1)
            }

            if noMotionFrames >= motionLostFrames {
                trackedRect = nil
                trackedVelocity = .zero
                isTrackingMotion = false
                motionActiveFrames = 0
                return MotionAnalysis(detected: false, normalizedRect: nil, isTracking: false)
            }

            // Coast: keep showing the box with decaying velocity
            if let prev = trackedRect {
                let drifted = CGRect(
                    x: prev.origin.x + trackedVelocity.x * 0.1,
                    y: prev.origin.y + trackedVelocity.y * 0.1,
                    width: prev.width * 0.98,
                    height: prev.height * 0.98
                )
                trackedRect = drifted
                trackedVelocity = CGPoint(
                    x: trackedVelocity.x * 0.7,
                    y: trackedVelocity.y * 0.7
                )
                return MotionAnalysis(
                    detected: false,
                    normalizedRect: drifted,
                    isTracking: isTrackingMotion
                )
            }

            return MotionAnalysis(detected: false, normalizedRect: nil, isTracking: false)
        }
    }

    // MARK: - Clustering

    private func clusterCells(_ cells: [(col: Int, row: Int)], gridCols: Int, gridRows: Int) -> [[(col: Int, row: Int)]] {
        var grid = [[Bool]](repeating: [Bool](repeating: false, count: gridCols), count: gridRows)
        for cell in cells {
            grid[cell.row][cell.col] = true
        }

        var visited = [[Bool]](repeating: [Bool](repeating: false, count: gridCols), count: gridRows)
        var regions = [[(col: Int, row: Int)]]()

        for cell in cells {
            guard !visited[cell.row][cell.col] else { continue }
            var region = [(col: Int, row: Int)]()
            var stack = [cell]

            while let current = stack.popLast() {
                guard current.row >= 0, current.row < gridRows,
                      current.col >= 0, current.col < gridCols,
                      !visited[current.row][current.col],
                      grid[current.row][current.col] else { continue }

                visited[current.row][current.col] = true
                region.append(current)

                // 8-connected neighbors
                for dy in -1...1 {
                    for dx in -1...1 {
                        if dx == 0 && dy == 0 { continue }
                        stack.append((current.col + dx, current.row + dy))
                    }
                }
            }

            if !region.isEmpty {
                regions.append(region)
            }
        }

        return regions
    }

    // MARK: - Image Processing

    /// Downscale the full-resolution BGRA pixel buffer to a small grayscale array.
    /// The area-averaging during downscale acts as a natural low-pass filter,
    /// suppressing sensor noise that would otherwise cause false positives.
    private func extractAndDownscaleGrayscale(from pixelBuffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        let srcWidth = CVPixelBufferGetWidth(pixelBuffer)
        let srcHeight = CVPixelBufferGetHeight(pixelBuffer)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pixelBuffer)
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer)?.assumingMemoryBound(to: UInt8.self) else {
            return [UInt8](repeating: 128, count: processWidth * processHeight)
        }

        let pw = processWidth
        let ph = processHeight
        var gray = [UInt8](repeating: 0, count: pw * ph)

        // For each destination pixel, sample the center of the corresponding
        // source region. This is faster than full area averaging and sufficient
        // for motion detection.
        let xRatio = Float(srcWidth) / Float(pw)
        let yRatio = Float(srcHeight) / Float(ph)

        for dy in 0..<ph {
            let sy = Int(Float(dy) * yRatio + yRatio * 0.5)
            let srcRow = min(sy, srcHeight - 1) * bytesPerRow
            let dstRow = dy * pw
            for dx in 0..<pw {
                let sx = Int(Float(dx) * xRatio + xRatio * 0.5)
                let srcIdx = srcRow + min(sx, srcWidth - 1) * 4
                let b = UInt16(base[srcIdx])
                let g = UInt16(base[srcIdx + 1])
                let r = UInt16(base[srcIdx + 2])
                gray[dstRow + dx] = UInt8((r * 77 + g * 150 + b * 29) >> 8)
            }
        }

        return gray
    }

    private func normalizedSensitivity(from threshold: Float) -> Float {
        let low: Float = 0.03
        let high: Float = 0.012
        let value = (low - threshold) / (low - high)
        return max(0, min(1, value))
    }

    func imageFromBuffer(_ buffer: CVPixelBuffer) -> UIImage? {
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cgImage = ciContext.createCGImage(ciImage, from: ciImage.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }

    private func clamp(_ value: CGFloat, _ minVal: CGFloat, _ maxVal: CGFloat) -> CGFloat {
        max(minVal, min(maxVal, value))
    }
}
