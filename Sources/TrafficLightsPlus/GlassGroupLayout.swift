import CoreGraphics
import Foundation

/// Geometry is in the caller's coordinate space. Expanded frames use the
/// window-server space, whose origin is at the top-left of each window.
struct GlassGroupLayout {
    static let padding: CGFloat = 8
    static let gap: CGFloat = 8
    static let activationPadding: CGFloat = 10
    static let retentionPadding: CGFloat = 8
    static let maximumMagnification: CGFloat = 1.45
    static let maximumAttraction: CGFloat = 2
    static let middleCapsuleAttraction: CGFloat = 0.3
    // Leave at least one point of visual separation even at full attraction.
    static let minimumHoverGap: CGFloat = 3
    static let gapCompression: CGFloat = 0.8
    static let materialBleed: CGFloat = 16
    private static let windowInset: CGFloat = 4

    // One growing button adds its own width and at most half that width
    // again for the radius of the opposite endcap.
    private static let hoverWidthFactor: CGFloat = 1.5
    private static let hoverRimReduction: CGFloat = 2

    private static func hoverGrowth(diameter: CGFloat, clearance: CGFloat) -> CGFloat {
        let room = max(0, clearance)
        return min(diameter * (maximumMagnification - 1), room, (room + hoverRimReduction) / hoverWidthFactor)
    }

    static func expandedFrames(
        nativeFrames: [WindowAction: CGRect],
        controlSize: CGFloat,
        displayFrame: CGRect
    ) -> [WindowAction: CGRect] {
        guard isUsable(displayFrame),
              let native = capsuleFrame(buttonFrames: nativeFrames, padding: 0),
              native.minX >= displayFrame.minX else { return [:] }
        let actions = WindowAction.allCases.filter { nativeFrames[$0].map(isUsable) == true }
        let count = CGFloat(actions.count)
        let nativeDiameter = actions.compactMap { nativeFrames[$0] }
            .map { max($0.width, $0.height) }.max() ?? 0
        let preferred = max(ControlLayout.effectiveSize(preferred: Double(controlSize)), nativeDiameter)

        // Grow across the window's left edge when there is desktop space.
        // Only the non-interactive glass rim may extend past the native lights.
        let right = min(native.maxX, displayFrame.maxX - padding - windowInset)
        let available = right - displayFrame.minX - padding
        let minimum = count * nativeDiameter + (count - 1) * minimumHoverGap
        guard available >= minimum else { return [:] }

        // Split spare room between reveal and hover. If the native row
        // already fills the space, use up to one compressed gap for hover
        // so a flush-left window still responds to individual lights.
        let reserve = min((available - minimum) / 2,
                          max(minimumHoverGap, (available - native.width) / 2),
                          preferred * (maximumMagnification - 1) * hoverWidthFactor)
        let rowWidth = available - reserve
        let diameter = min(preferred, (rowWidth - (count - 1) * minimumHoverGap) / count)
        let spacing = count > 1 ? min(gap, (rowWidth - count * diameter) / (count - 1)) : 0
        let clearance = available - count * diameter - (count - 1) * spacing
        let growth = hoverGrowth(diameter: diameter, clearance: clearance)
        let radius = diameter / 2 + padding + max(0, growth / 2 - hoverRimReduction)
        let centerY = min(max(native.midY, displayFrame.minY + windowInset + radius),
                          displayFrame.maxY - windowInset - radius)
        return Dictionary(uniqueKeysWithValues: actions.reversed().enumerated().map { index, action in
            (action, CGRect(x: right - diameter - CGFloat(index) * (diameter + spacing),
                            y: centerY - diameter / 2, width: diameter, height: diameter))
        })
    }

    /// The activation margin must not wake the overlay over the next toolbar item.
    static func activationRegion(nativeFrames: [WindowAction: CGRect]) -> CGRect? {
        guard let native = capsuleFrame(buttonFrames: nativeFrames, padding: 0) else { return nil }
        var region = native.insetBy(dx: -activationPadding, dy: -activationPadding)
        region.size.width = native.maxX - region.minX
        return region
    }

    static func capsuleFrame(
        buttonFrames: [WindowAction: CGRect],
        padding: CGFloat = GlassGroupLayout.padding
    ) -> CGRect? {
        let frames = buttonFrames.values.filter(isUsable)
        guard var union = frames.first else { return nil }
        for frame in frames.dropFirst() { union = union.union(frame) }
        let safePadding = padding.isFinite ? max(padding, 0) : Self.padding
        return union.insetBy(dx: -safePadding, dy: -safePadding)
    }

    struct Presentation {
        let buttonFrames: [WindowAction: CGRect]
        let capsule: GlassCapsuleGeometry
        var capsuleFrame: CGRect { capsule.frame }
    }

    /// The circular lights and the short bridges between them form one input
    /// lane. The outer padding stays transparent to title-bar clicks.
    static func hoveredAction(buttonFrames: [WindowAction: CGRect], pointer: CGPoint) -> WindowAction? {
        guard pointer.x.isFinite, pointer.y.isFinite else { return nil }
        let actions = WindowAction.allCases.filter { buttonFrames[$0].map(isUsable) == true }
        if let action = actions.first(where: { contains(pointer, in: buttonFrames[$0]!) }) { return action }
        for (left, right) in zip(actions, actions.dropFirst()) {
            let a = buttonFrames[left]!, b = buttonFrames[right]!
            guard pointer.x >= a.midX, pointer.x <= b.midX, b.midX > a.midX else { continue }
            let fraction = (pointer.x - a.midX) / (b.midX - a.midX)
            let y = a.midY + (b.midY - a.midY) * fraction
            guard abs(pointer.y - y) <= min(a.height, b.height) / 2 else { continue }
            return pointer.x < (a.maxX + b.minX) / 2 ? left : right
        }
        return nil
    }

    static func magnificationWeights(
        buttonFrames: [WindowAction: CGRect], pointer: CGPoint
    ) -> [WindowAction: CGFloat] {
        guard pointer.x.isFinite, pointer.y.isFinite else { return [:] }
        let selected = hoveredAction(buttonFrames: buttonFrames, pointer: pointer)
        return Dictionary(uniqueKeysWithValues: buttonFrames.keys.map { ($0, $0 == selected ? 1 : 0) })
    }

    static func contains(_ pointer: CGPoint, in frame: CGRect) -> Bool {
        guard isUsable(frame), pointer.x.isFinite, pointer.y.isFinite else { return false }
        return hypot((pointer.x - frame.midX) / (frame.width / 2),
                     (pointer.y - frame.midY) / (frame.height / 2)) <= 1
    }

    /// Measure against the selected state's unmagnetized target, not last
    /// frame's moving center. This prevents attraction from feeding itself.
    static func magneticOffsets(
        buttonFrames: [WindowAction: CGRect], weights: [WindowAction: CGFloat], pointer: CGPoint
    ) -> [WindowAction: CGPoint] {
        guard pointer.x.isFinite, pointer.y.isFinite else { return [:] }
        return Dictionary(uniqueKeysWithValues: buttonFrames.compactMap { action, frame in
            guard isUsable(frame), (weights[action] ?? 0) > 0 else { return nil }
            let dx = (pointer.x - frame.midX) / (frame.width / 2)
            let dy = (pointer.y - frame.midY) / (frame.height / 2)
            let scale = maximumAttraction / max(1, hypot(dx, dy))
            return (action, CGPoint(x: dx * scale, y: dy * scale))
        })
    }

    static func magnifiedFrames(
        restingFrames: [WindowAction: CGRect],
        weights: [WindowAction: CGFloat],
        windowFrame: CGRect,
        attractions: [WindowAction: CGPoint] = [:]
    ) -> [WindowAction: CGRect] {
        magnifiedPresentation(restingFrames: restingFrames, weights: weights,
                              windowFrame: windowFrame, attractions: attractions)?.buttonFrames ?? [:]
    }

    static func magnifiedPresentation(
        restingFrames: [WindowAction: CGRect], weights: [WindowAction: CGFloat],
        windowFrame: CGRect, attractions: [WindowAction: CGPoint] = [:]
    ) -> Presentation? {
        guard isUsable(windowFrame),
              let resting = capsuleFrame(buttonFrames: restingFrames) else { return nil }
        let actions = WindowAction.allCases.filter { restingFrames[$0].map(isUsable) == true }
        guard let first = actions.first, let last = actions.last else { return nil }
        let amounts = actions.map { action -> CGFloat in
            weights[action].flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 0
        }
        // A cross-fade between two lights shares one light's growth budget.
        let fullGrowth = hoverGrowth(diameter: resting.height - 2 * padding, clearance: resting.minX - windowFrame.minX)
        let scale = fullGrowth / max(1, amounts.reduce(0, +))

        // Keep the right endpoint fixed through hover transitions, too. Only
        // growth changes the row layout. Attraction is applied independently.
        var unmagnetized: [WindowAction: CGRect] = [:]
        var shift: CGFloat = 0
        for i in actions.indices.reversed() {
            let action = actions[i]
            let frame = restingFrames[action]!
            let increase = amounts[i] * scale
            let diameter = max(frame.width, frame.height) + increase
            shift -= increase
            unmagnetized[action] = CGRect(x: frame.minX + shift, y: frame.minY - increase / 2,
                                          width: diameter, height: diameter)
            if i > 0 {
                let spacing = frame.minX - restingFrames[actions[i - 1]]!.maxX
                let compression = (amounts[i - 1] + amounts[i]) * scale / 2 * gapCompression
                shift += min(max(0, spacing - minimumHoverGap), compression)
            }
        }
        // Radius depends on size, never the vertical pointer position. Keep a
        // generous clear rim instead of repeatedly resizing it while circling.
        let radius = resting.height / 2 + max(0, scale / 2 - hoverRimReduction) * (amounts.max() ?? 0)
        func capsule(for frames: [WindowAction: CGRect]) -> GlassCapsuleGeometry {
            let a = frames[first]!, b = frames[last]!
            return GlassCapsuleGeometry(start: CGPoint(x: a.midX, y: a.midY), end: CGPoint(x: b.midX, y: b.midY), radius: radius)
        }
        let outlineAtRest = capsule(for: unmagnetized)
        // Keep fractional positions exact at rest. Reapplying display
        // constraints to a fitted row can introduce a tiny last-frame shift.
        if amounts.allSatisfy({ $0 == 0 }), attractions.values.allSatisfy({ $0 == .zero }),
           windowFrame.contains(outlineAtRest.frame) {
            return Presentation(buttonFrames: unmagnetized, capsule: outlineAtRest)
        }
        let baseCapsule = outlineAtRest.frame
        let inset = windowFrame.insetBy(dx: 0, dy: windowInset)
        let dx = baseCapsule.width <= inset.width
            ? min(max(baseCapsule.minX, inset.minX), inset.maxX - baseCapsule.width) - baseCapsule.minX : 0
        let dy = baseCapsule.height <= inset.height
            ? min(max(baseCapsule.minY, inset.minY), inset.maxY - baseCapsule.height) - baseCapsule.minY : 0
        let frames = Dictionary(uniqueKeysWithValues: unmagnetized.map { action, frame in
            let base = frame.offsetBy(dx: dx, dy: dy)
            let offset = clampedAttraction(attractions[action] ?? .zero)
            var x = base.midX + offset.x, y = base.midY + offset.y
            // Apply display constraints before attraction, then limit only the
            // moving light. The other lights never inherit its correction.
            if action == first || action == last {
                if baseCapsule.width <= inset.width { x = min(inset.maxX - radius, max(inset.minX + radius, x)) }
                if baseCapsule.height <= inset.height { y = min(inset.maxY - radius, max(inset.minY + radius, y)) }
            }
            if action == last { x = min(x, base.midX) }
            return (action, base.offsetBy(dx: x - base.midX, dy: y - base.midY))
        })
        let outline = capsule(for: frames)
        // The middle light nudges the material, without moving either neighbor.
        // End-light attraction still defines concentric endcaps when selected.
        let middleOffset = actions.count == 3
            ? clampedAttraction(attractions[actions[1]] ?? .zero).y * middleCapsuleAttraction : 0
        let bob = min(inset.maxY - outline.frame.maxY, max(inset.minY - outline.frame.minY, middleOffset))
        return Presentation(buttonFrames: frames, capsule: outline.offsetBy(dx: 0, dy: middleOffset == 0 ? 0 : bob))
    }

    /// Interpolate position and size together so every button travels directly
    /// toward its target. Timing is eased once by GlassGroupRevealState.
    static func presentation(
        nativeFrames: [WindowAction: CGRect],
        expandedFrames: [WindowAction: CGRect],
        progress: CGFloat,
        windowFrame: CGRect,
        magnification: [WindowAction: CGFloat] = [:],
        attractions: [WindowAction: CGPoint] = [:]
    ) -> Presentation? {
        guard isUsable(windowFrame), progress.isFinite else { return nil }
        let amount = min(1, max(0, progress))
        var result: [WindowAction: CGRect] = [:]
        guard let target = magnifiedPresentation(restingFrames: expandedFrames, weights: magnification,
                windowFrame: windowFrame, attractions: attractions) else { return nil }
        if amount == 1, target.buttonFrames.keys.allSatisfy({ nativeFrames[$0].map(isUsable) == true }) {
            return target
        }
        for (action, expanded) in target.buttonFrames {
            guard let native = nativeFrames[action], isUsable(native), isUsable(expanded) else { continue }
            result[action] = CGRect(
                x: native.minX + (expanded.minX - native.minX) * amount,
                y: native.minY + (expanded.minY - native.minY) * amount,
                width: native.width + (expanded.width - native.width) * amount,
                height: native.height + (expanded.height - native.height) * amount
            )
        }
        guard let first = WindowAction.allCases.first(where: { result[$0] != nil }),
              let last = WindowAction.allCases.last(where: { result[$0] != nil }) else { return nil }
        let nativeRadius = nativeFrames.values.filter(isUsable).map { $0.height / 2 }.max() ?? 0
        let startOffset = target.capsule.start.y - target.buttonFrames[first]!.midY
        let endOffset = target.capsule.end.y - target.buttonFrames[last]!.midY
        let capsule = GlassCapsuleGeometry(start: CGPoint(x: result[first]!.midX, y: result[first]!.midY + startOffset * amount),
            end: CGPoint(x: result[last]!.midX, y: result[last]!.midY + endOffset * amount),
            radius: nativeRadius + (target.capsule.radius - nativeRadius) * amount)
        let bounds = capsule.frame
        var offset = CGPoint.zero

        // Keep the interpolated glass on the display.
        if bounds.width <= windowFrame.width {
            offset.x = min(max(bounds.minX, windowFrame.minX), windowFrame.maxX - bounds.width) - bounds.minX
        }
        if bounds.height <= windowFrame.height {
            offset.y = min(max(bounds.minY, windowFrame.minY), windowFrame.maxY - bounds.height) - bounds.minY
        }
        return Presentation(
            buttonFrames: result.mapValues { $0.offsetBy(dx: offset.x, dy: offset.y) },
            capsule: capsule.offsetBy(dx: offset.x, dy: offset.y)
        )
    }

    /// Reserve the maximum magnified size once, so the host never rounds or
    /// shifts as different buttons grow. Only the views inside it deform.
    static func presentationEnvelope(
        nativeFrames: [WindowAction: CGRect],
        expandedFrames: [WindowAction: CGRect],
        windowFrame: CGRect
    ) -> CGRect? {
        guard isUsable(windowFrame), let resting = capsuleFrame(buttonFrames: expandedFrames) else { return nil }
        let native = capsuleFrame(buttonFrames: nativeFrames) ?? resting
        // The largest right rim occurs when another light grows. The farthest
        // left reach occurs when the green light pushes both neighbors away.
        let growth = hoverGrowth(diameter: resting.height - 2 * padding, clearance: resting.minX - windowFrame.minX)
        let extraRadius = max(0, growth / 2 - hoverRimReduction)
        let widestRim = resting.insetBy(dx: -extraRadius, dy: -extraRadius)
        let leftTravel = growth + max(0, widestRim.maxX - windowFrame.maxX)
        return widestRim.union(widestRim.offsetBy(dx: -leftTravel, dy: 0)).union(native)
            .insetBy(dx: -maximumAttraction * 3, dy: -maximumAttraction * 3)
    }

    static func clampedAttraction(_ point: CGPoint) -> CGPoint {
        guard point.x.isFinite, point.y.isFinite else { return .zero }
        let scale = min(1, maximumAttraction / max(0.0001, hypot(point.x, point.y)))
        return CGPoint(x: point.x * scale, y: point.y * scale)
    }

    private static func isUsable(_ frame: CGRect) -> Bool {
        !frame.isNull && !frame.isInfinite &&
            frame.minX.isFinite && frame.minY.isFinite &&
            frame.width.isFinite && frame.height.isFinite &&
            frame.width > 0 && frame.height > 0
    }
}

/// Frame-rate independent ease-out between discrete hover states.
/// Each step stays between the current and target values: no momentum, overshoot
/// or rebound when the pointer changes direction. Exact settling releases timers.
struct GlassMagnificationState {
    static let responseTime: TimeInterval = 0.045
    private static let settlingTolerance: CGFloat = 0.0001
    private(set) var weights: [WindowAction: CGFloat] = [:]
    private(set) var attractions: [WindowAction: CGPoint] = [:]
    private var targets: [WindowAction: CGFloat] = [:]
    private var targetAttractions: [WindowAction: CGPoint] = [:]

    var isAnimating: Bool {
        WindowAction.allCases.contains { (weights[$0] ?? 0) != (targets[$0] ?? 0) }
            || WindowAction.allCases.contains { (attractions[$0] ?? .zero) != (targetAttractions[$0] ?? .zero) }
    }
    var isMagnified: Bool { weights.values.contains { $0 > 0 } }

    mutating func advance(
        targetWeights: [WindowAction: CGFloat], elapsed: TimeInterval, reduceMotion: Bool,
        targetAttractions: [WindowAction: CGPoint] = [:]
    ) {
        targets = Dictionary(uniqueKeysWithValues: WindowAction.allCases.map { action in
            let value = targetWeights[action].flatMap { $0.isFinite ? min(1, max(0, $0)) : nil } ?? 0
            return (action, value)
        })
        self.targetAttractions = Dictionary(uniqueKeysWithValues: WindowAction.allCases.map { action in
            (action, (targets[action] ?? 0) > 0
                ? GlassGroupLayout.clampedAttraction(targetAttractions[action] ?? .zero) : .zero)
        })
        if reduceMotion {
            weights = targets
            attractions = self.targetAttractions
            return
        }
        guard elapsed.isFinite, elapsed > 0 else { return }
        let blend = CGFloat(-expm1(-elapsed / Self.responseTime))
        for action in WindowAction.allCases {
            let target = targets[action] ?? 0
            let current = weights[action] ?? 0
            let next = current + (target - current) * blend
            weights[action] = abs(next - target) < Self.settlingTolerance ? target : next
            let position = attractions[action] ?? .zero
            let goal = self.targetAttractions[action] ?? .zero
            let moved = CGPoint(x: position.x + (goal.x - position.x) * blend,
                                y: position.y + (goal.y - position.y) * blend)
            attractions[action] = hypot(moved.x - goal.x, moved.y - goal.y) < 0.001 ? goal : moved
        }
    }

    mutating func reset() {
        weights.removeAll(keepingCapacity: true)
        targets.removeAll(keepingCapacity: true)
        attractions.removeAll(keepingCapacity: true)
        targetAttractions.removeAll(keepingCapacity: true)
    }
}

/// One ease-out drives the glass and all buttons. Retargeting starts at the
/// current position; a short exit grace avoids collapse near an edge.
struct GlassGroupRevealState {
    static let exitGrace: TimeInterval = 0.10
    static let expandDuration: TimeInterval = 0.24
    static let collapseDuration: TimeInterval = 0.18

    private(set) var progress: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    private var target: CGFloat = 0
    private var startProgress: CGFloat = 0
    private var animationElapsed: TimeInterval = 0
    private var animationDuration: TimeInterval = 0
    private(set) var isEngaged = false
    private(set) var exitStartedAt: TimeInterval?

    var isWaitingToCollapse: Bool { exitStartedAt != nil }
    var isAnimating: Bool { progress != target || velocity != 0 }

    mutating func desiredVisibility(
        pointer: CGPoint,
        nativeRegion: CGRect?,
        expandedRegion: CGRect?,
        now: TimeInterval
    ) -> Bool {
        guard let nativeRegion else {
            isEngaged = false
            exitStartedAt = nil
            return false
        }

        // While any part of the capsule is still visible, re-entering it
        // reverses the animation without requiring a trip to the native lights.
        let retentionRegion = expandedRegion.map { nativeRegion.union($0) } ?? nativeRegion
        if !isEngaged {
            guard nativeRegion.contains(pointer) ||
                    (progress > 0 && retentionRegion.contains(pointer)) else { return false }
            isEngaged = true
            exitStartedAt = nil
            return true
        }

        // Regions already include their caller-selected padding. The union
        // also keeps the path from the native controls to the capsule active.
        if retentionRegion.contains(pointer) {
            exitStartedAt = nil
            return true
        }

        if exitStartedAt == nil { exitStartedAt = now }
        if let exitStartedAt, now - exitStartedAt >= Self.exitGrace {
            isEngaged = false
            self.exitStartedAt = nil
            return false
        }
        return true
    }

    mutating func advance(
        visible: Bool,
        elapsed: TimeInterval,
        reduceMotion: Bool,
        alwaysVisible: Bool = false
    ) {
        let nextTarget: CGFloat = alwaysVisible || visible ? 1 : 0
        if nextTarget != target {
            target = nextTarget
            startProgress = progress
            animationElapsed = 0
            // Short reversals should not replay the full duration. Start from
            // the visible size and immediately head toward the new target.
            let distance = abs(target - progress)
            animationDuration = (visible ? Self.expandDuration : Self.collapseDuration) * sqrt(Double(distance))
            velocity = animationDuration > 0 ? 3 * (target - progress) / CGFloat(animationDuration) : 0
        }
        if alwaysVisible {
            isEngaged = false
            exitStartedAt = nil
        }
        if alwaysVisible || reduceMotion {
            progress = target
            velocity = 0
            animationElapsed = animationDuration
            return
        }
        guard elapsed.isFinite, elapsed > 0, isAnimating else { return }
        animationElapsed = min(animationElapsed + elapsed, animationDuration)
        guard animationDuration > 0, animationElapsed < animationDuration else {
            progress = target
            velocity = 0
            return
        }

        // Cubic ease-out: fast initial response, continuously decreasing speed,
        // and exactly zero speed at the endpoint. No overshoot or oscillation.
        let remaining = CGFloat(1 - animationElapsed / animationDuration)
        progress = target + (startProgress - target) * remaining * remaining * remaining
        velocity = 3 * (target - startProgress) * remaining * remaining / CGFloat(animationDuration)
    }

    mutating func reset() {
        progress = 0
        velocity = 0
        target = 0
        startProgress = 0
        animationElapsed = 0
        animationDuration = 0
        isEngaged = false
        exitStartedAt = nil
    }
}
