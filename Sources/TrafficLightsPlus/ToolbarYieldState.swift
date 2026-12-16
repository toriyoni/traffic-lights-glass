import Foundation

/// Recognize a pass through the last light. Work in AppKit screen coordinates
/// and measure the pointer, never the animated frame's movement underneath it.
struct ToolbarYieldState {
    private static let history: TimeInterval = 0.085
    private static let lookAhead: TimeInterval = 0.025

    private struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }
    private var samples: [Sample] = []
    private var enteredFromToolbar = true
    private(set) var isYielding = false

    mutating func update(
        pointer: CGPoint, now: TimeInterval, native: CGRect, resting: CGRect, green: CGRect,
        controls: [CGRect]?, menu: ZoomMenuPlacement?, alwaysVisible: Bool
    ) -> Bool {
        let right = max(green.maxX, resting.maxX)
        let radius = max(green.width, resting.width) / 2
        // Use the widest possible light for the exit margin. The live light
        // shrinks during retreat and must not un-latch its own protection.
        let margin = resting.width * (GlassGroupLayout.maximumMagnification - 1)
        let clear = pointer.x > resting.maxX + margin * 1.5 + 12
            || abs(pointer.y - resting.midY) > resting.height * GlassGroupLayout.maximumMagnification / 2 + 12

        // A shrinking button must not immediately catch the pointer again.
        // The original lights re-arm hover mode. Always-on mode also restores
        // itself once the pointer has cleared the overlapping toolbar area.
        if isYielding {
            guard native.contains(pointer) || (alwaysVisible && clear) else { return true }
            self = Self()
        }

        if clear {
            if menu == nil { self = Self() }
            return false
        }
        let overControl = controls?.contains { $0.contains(pointer) } == true
        let previous = samples.last
        if previous?.point == pointer {
            // Accessibility may have finished probing while the pointer
            // was stationary over an always-visible panel.
            isYielding = enteredFromToolbar && overControl && menu == nil && pointer.x > native.maxX
            return isYielding
        }
        samples.removeAll { now - $0.time > Self.history || now < $0.time }
        if let last = samples.last, pointer.x < last.point.x - 1 {
            samples.removeAll(keepingCapacity: true)
        }
        let start = samples.first ?? previous
        samples.append(Sample(point: pointer, time: now))
        if native.contains(pointer) { enteredFromToolbar = false }
        guard pointer.x > native.maxX else { return false }
        let stepX = pointer.x - (previous?.point.x ?? pointer.x)
        let stepY = pointer.y - (previous?.point.y ?? pointer.y)
        if let menu {
            let toward = menu.belowAnchor ? -stepY : stepY
            let beyondLight = menu.belowAnchor ? pointer.y < green.minY : pointer.y > green.maxY
            if menu.containsMenu(pointer) || (toward > 0 && toward >= abs(stepX) * 0.5)
                || (beyondLight && menu.containsApproach(pointer, source: green)) { return false }
        }

        // Coming in from the toolbar or outside the row should not require
        // traversing the magnified green button just to reach a native item.
        if pointer.x > right || abs(pointer.y - resting.midY) > radius + 5 { enteredFromToolbar = true }
        if overControl && (enteredFromToolbar || pointer.x >= green.maxX) {
            isYielding = true
            return true
        }

        guard let start, stepX > 0 else { return false }
        let dx = pointer.x - start.point.x, dy = pointer.y - start.point.y
        let center = max(green.midX, resting.midX)
        let outerEdge = overControl && pointer.x > center + radius * 0.8
        guard (dx >= 3 || outerEdge), dx > abs(dy) else { return false }
        let speed = dx / min(Self.history, max(now - start.time, 1.0 / 120))
        // Keep the center easy to acquire. A quick, straight sweep can yield
        // sooner than slow aiming. Project at most 8 pt into a real control.
        let threshold = max(0.28, 0.65 - speed / 1200)
        let lead = min(8, speed * Self.lookAhead)
        let projected = CGPoint(x: pointer.x + lead, y: pointer.y + lead * dy / dx)
        if let controls {
            let aimed = overControl || controls.contains { $0.contains(projected) }
            isYielding = aimed && pointer.x > center + max(3, radius * threshold)
        } else {
            // Custom title bars may not expose AX controls. Keep the inner
            // part clickable and yield only near the outside of the light.
            isYielding = pointer.x > center + radius * 0.75 && abs(pointer.y - green.midY) <= radius
        }
        return isYielding
    }
}
