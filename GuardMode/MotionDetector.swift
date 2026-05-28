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
    private var pendingRect: CGRect?
    private var pendingFrames = 0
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
        pendingRect = nil
        pendingFrames = 0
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
        let globalShift = estimateGlobalShift(currentGray: currentGray, referenceGray: refGray)
        let globalBrightnessDelta = averageBrightnessDelta(
            currentGray: currentGray,
            referenceGray: refGray,
            shift: globalShift
        )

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
                var cellDeltaSum = 0

                for y in yStart..<min(yStart + cellH, ph) {
                    let rowOffset = y * pw
                    for x in xStart..<min(xStart + cellW, pw) {
                        guard let refIdx = shiftedReferenceIndex(x: x, y: y, shift: globalShift) else { continue }
                        let idx = rowOffset + x
                        cellDeltaSum += Int(currentGray[idx]) - Int(refGray[refIdx])
                        totalPixels += 1
                    }
                }

                guard totalPixels > 0 else { continue }

                let localBrightnessDelta = cellDeltaSum / totalPixels
                let compensation = abs(localBrightnessDelta) > abs(globalBrightnessDelta)
                    ? localBrightnessDelta
                    : globalBrightnessDelta

                for y in yStart..<min(yStart + cellH, ph) {
                    let rowOffset = y * pw
                    for x in xStart..<min(xStart + cellW, pw) {
                        guard let refIdx = shiftedReferenceIndex(x: x, y: y, shift: globalShift) else { continue }
                        let idx = rowOffset + x
                        let current = Int(currentGray[idx])
                        let reference = Int(refGray[refIdx])
                        let diff = abs((current - reference) - compensation)
                        if diff > perPixelGate && !isLightSourceChange(current: current, reference: reference, diff: diff) {
                            changedPixels += 1
                            totalChangedPixels += 1
                        }
                    }
                }

                if changedPixels > 0 {
                    candidateCells.append((col, row))
                }
                if Float(changedPixels) / Float(totalPixels) > cellActivationRatio {
                    activeCells.append((col, row))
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
            if trackedRect == nil && !confirmDisplacement(for: raw) {
                noMotionFrames = 0
                return MotionAnalysis(detected: false, normalizedRect: nil, isTracking: false)
            }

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
                pendingRect = nil
                pendingFrames = 0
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

    private func confirmDisplacement(for raw: CGRect) -> Bool {
        guard let pending = pendingRect else {
            pendingRect = raw
            pendingFrames = 1
            return false
        }

        pendingFrames += 1
        let centerDistance = hypot(raw.midX - pending.midX, raw.midY - pending.midY)
        let confirmed = centerDistance >= 0.035 || (pendingFrames >= 4 && centerDistance >= 0.02)

        if confirmed {
            pendingRect = nil
            pendingFrames = 0
            return true
        }

        // Slowly adapt the pending region so tiny stationary shimmer never builds
        // artificial displacement, but real translation still crosses the gate.
        pendingRect = CGRect(
            x: pending.origin.x * 0.8 + raw.origin.x * 0.2,
            y: pending.origin.y * 0.8 + raw.origin.y * 0.2,
            width: pending.width * 0.8 + raw.width * 0.2,
            height: pending.height * 0.8 + raw.height * 0.2
        )
        return false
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

    private func estimateGlobalShift(currentGray: [UInt8], referenceGray: [UInt8]) -> (dx: Int, dy: Int) {
        guard currentGray.count == referenceGray.count, !currentGray.isEmpty else { return (0, 0) }

        let maxOffset = 3
        let sampleStep = 4
        var bestShift = (dx: 0, dy: 0)
        var bestScore = Int.max
        var zeroScore = Int.max

        for dy in -maxOffset...maxOffset {
            for dx in -maxOffset...maxOffset {
                var total = 0
                var count = 0

                let yStart = max(0, -dy)
                let yEnd = min(processHeight, processHeight - dy)
                let xStart = max(0, -dx)
                let xEnd = min(processWidth, processWidth - dx)

                var y = yStart
                while y < yEnd {
                    var x = xStart
                    while x < xEnd {
                        let current = Int(currentGray[y * processWidth + x])
                        let reference = Int(referenceGray[(y + dy) * processWidth + (x + dx)])

                        // Bright headlight areas are unstable, so use darker scene
                        // structure to estimate device/camera jitter.
                        if max(current, reference) < 170 {
                            total += abs(current - reference)
                            count += 1
                        }

                        x += sampleStep
                    }
                    y += sampleStep
                }

                guard count > 40 else { continue }

                let score = total / count
                if dx == 0 && dy == 0 {
                    zeroScore = score
                }
                if score < bestScore {
                    bestScore = score
                    bestShift = (dx, dy)
                }
            }
        }

        guard bestShift.dx != 0 || bestShift.dy != 0 else { return (0, 0) }

        // Only compensate when shifted alignment is clearly better. This avoids
        // a moving object dragging the reference frame and hiding real motion.
        let requiredImprovement = max(2, zeroScore / 10)
        return zeroScore - bestScore >= requiredImprovement ? bestShift : (0, 0)
    }

    private func shiftedReferenceIndex(x: Int, y: Int, shift: (dx: Int, dy: Int)) -> Int? {
        let refX = x + shift.dx
        let refY = y + shift.dy
        guard refX >= 0, refX < processWidth, refY >= 0, refY < processHeight else { return nil }
        return refY * processWidth + refX
    }

    private func averageBrightnessDelta(
        currentGray: [UInt8],
        referenceGray: [UInt8],
        shift: (dx: Int, dy: Int)
    ) -> Int {
        guard currentGray.count == referenceGray.count, !currentGray.isEmpty else { return 0 }

        var sum = 0
        var count = 0

        for y in 0..<processHeight {
            for x in 0..<processWidth {
                guard let refIdx = shiftedReferenceIndex(x: x, y: y, shift: shift) else { continue }
                let idx = y * processWidth + x
                sum += Int(currentGray[idx]) - Int(referenceGray[refIdx])
                count += 1
            }
        }

        return count > 0 ? sum / count : 0
    }

    private func isLightSourceChange(current: Int, reference: Int, diff: Int) -> Bool {
        let brighter = max(current, reference)
        let dimmer = min(current, reference)

        // Headlights and their halos are not reliable motion evidence at night.
        // Ignore bright/near-bright pixel changes so the detector reacts to the
        // vehicle/body/person moving, not the light source breathing or clipping.
        if brighter >= 165 {
            return true
        }

        // Suppress smaller auto-exposure shimmer around clipped highlights.
        return brighter >= 245 && dimmer >= 130 && diff < 70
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
