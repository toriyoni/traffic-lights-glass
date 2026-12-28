import AppKit
import Testing
@testable import TrafficLightsPlus

private let glassNativeFrames: [WindowAction: CGRect] = [
    .close: CGRect(x: 12, y: 12, width: 14, height: 14),
    .minimize: CGRect(x: 32, y: 12, width: 14, height: 14),
    .zoom: CGRect(x: 52, y: 12, width: 14, height: 14)
]

@Test func netEaseMusicUsesTheVisibleRowForActivationAndRendering() throws {
    let window = CGRect(x: 328, y: 115, width: 1059, height: 933)
    let offsets = Dictionary(uniqueKeysWithValues: WindowAction.allCases.enumerated().map { index, action in
        let reported = CGRect(x: 338 + 20 * index, y: 94, width: 12, height: 14)
        return (action, WindowOverlay.nativeButtonOffset(reported, in: window, bundleIdentifier: "com.netease.163music"))
    })
    // The same offsets are reused by the fast path when dragging between displays.
    for origin in [window.origin, CGPoint(x: -850, y: -100)] {
        let native = offsets.mapValues { $0.offsetBy(dx: origin.x, dy: origin.y) }
        let region = try #require(GlassGroupLayout.activationRegion(nativeFrames: native))
        let display = CGRect(x: origin.x - 250, y: origin.y - 100, width: 1512, height: 982)
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: 25, displayFrame: display)
        let shown = try #require(GlassGroupLayout.presentation(nativeFrames: native, expandedFrames: expanded,
            progress: 1, windowFrame: display, magnification: [.minimize: 1]))
        for (index, action) in WindowAction.allCases.enumerated() {
            let center = CGPoint(x: origin.x + 16 + 20 * CGFloat(index), y: origin.y + 16)
            let frame = try #require(native[action])
            #expect(frame.midX == center.x && frame.midY == center.y)
            #expect(region.contains(center))
            #expect(!region.contains(CGPoint(x: center.x, y: origin.y - 14)))
            #expect(shown.capsule.path.contains(center))
        }
        #expect(shown.capsuleFrame.midY == origin.y + 16)
        #expect(shown.buttonFrames[.minimize]?.width == 36.25)
    }
}

@Test func netEaseMusicCorrectionLeavesValidFramesAndOtherAppsAlone() {
    let window = CGRect(x: 328, y: 115, width: 1059, height: 933)
    let valid = CGRect(x: 338, y: 133, width: 16, height: 16)
    let outside = CGRect(x: 338, y: 94, width: 12, height: 14)
    #expect(WindowOverlay.nativeButtonOffset(valid, in: window, bundleIdentifier: "com.netease.163music")
        == CGRect(x: 10, y: 18, width: 16, height: 16))
    for id in ["com.apple.finder", nil] {
        #expect(WindowOverlay.nativeButtonOffset(outside, in: window, bundleIdentifier: id)
            == CGRect(x: 10, y: -21, width: 12, height: 14))
    }
}

@Test func glassControlsExpandLeftAcrossTheWindowEdgeWithDistinctTargets() throws {
    let window = CGRect(x: 0, y: 0, width: 800, height: 600)
    let display = window.insetBy(dx: -250, dy: -100)
    let frames = GlassGroupLayout.expandedFrames(
        nativeFrames: glassNativeFrames, controlSize: 28, displayFrame: display
    )
    let close = try #require(frames[.close])
    let minimize = try #require(frames[.minimize])
    let zoom = try #require(frames[.zoom])
    let capsule = try #require(GlassGroupLayout.capsuleFrame(buttonFrames: frames))
    #expect(close.width == 28)
    #expect(minimize.minX - close.maxX == GlassGroupLayout.gap)
    #expect(zoom.minX - minimize.maxX == GlassGroupLayout.gap)
    #expect(!close.intersects(minimize))
    #expect(!minimize.intersects(zoom))
    #expect(capsule.minX < window.minX)
    #expect(zoom.maxX == glassNativeFrames[.zoom]?.maxX)
    #expect(zoom.midY == glassNativeFrames[.zoom]?.midY)
    #expect(display.contains(capsule))
}

@Test(arguments: [CGFloat(18), 25, 28, 48])
func fullSizeRevealUsesTheLeftSideBeforeBorrowingToolbarSpace(size: CGFloat) throws {
    let display = CGRect(x: -1440, y: -200, width: 1440, height: 900)
    for distance: CGFloat in [0, 12.5, 48, 120, 300] {
        let native = glassNativeFrames.mapValues { $0.offsetBy(dx: display.minX + distance, dy: 70) }
        let green = try #require(native[.zoom])
        let adjacent = CGPoint(x: green.maxX + 0.5, y: green.midY)
        let activation = try #require(GlassGroupLayout.activationRegion(nativeFrames: native))
        #expect(!activation.contains(adjacent))
        #expect(activation.contains(CGPoint(x: green.midX, y: green.midY)))
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: size, displayFrame: display)
        let close = try #require(expanded[.close])
        #expect(close.minX < native[.close]!.minX)
        #expect(close.width == size)
        let minimumRight = display.minX + GlassGroupLayout.padding + size * 3 + GlassGroupLayout.minimumHoverGap * 2
        #expect(expanded[.zoom]!.maxX == max(green.maxX, minimumRight))
        let host = try #require(GlassGroupLayout.presentationEnvelope(
            nativeFrames: native, expandedFrames: expanded, windowFrame: display
        ))
        for action in WindowAction.allCases {
            for t: CGFloat in [0, 0.1, 0.5, 0.95, 1] {
                let weights: [WindowAction: CGFloat] = action == .zoom ? [.zoom: t] : [action: t, .zoom: 1 - t]
                for progress: CGFloat in [0, 0.1, 0.5, 0.95, 1] {
                    let p = try #require(GlassGroupLayout.presentation(
                        nativeFrames: native, expandedFrames: expanded, progress: progress, windowFrame: display,
                        magnification: weights, attractions: [action: CGPoint(x: 2 * t, y: 0)]
                    ))
                    #expect(display.contains(p.capsuleFrame))
                    #expect(host.contains(p.capsuleFrame))
                    let last = try #require(p.buttonFrames[.zoom])
                    let growth = size * (GlassGroupLayout.maximumMagnification - 1)
                    let leftClearance = close.minX - display.minX - GlassGroupLayout.padding
                    if leftClearance >= growth * 1.5 {
                        #expect(last.maxX <= green.maxX + 0.000001)
                        #expect(GlassGroupLayout.hoveredAction(buttonFrames: p.buttonFrames, pointer: adjacent) == nil)
                        #expect(GlassGroupLayout.hoveredAction(buttonFrames: p.buttonFrames,
                            pointer: CGPoint(x: green.midX, y: green.midY)) == .zoom)
                    } else {
                        #expect(last.maxX <= max(green.maxX, minimumRight) + growth * 1.5 + 0.000001)
                        #expect(GlassGroupLayout.hoveredAction(buttonFrames: p.buttonFrames,
                            pointer: CGPoint(x: last.midX, y: last.midY)) == .zoom)
                    }
                }
            }
        }
    }
}

@Test func flushLeftStandardWindowStillMagnifiesTheHoveredLight() throws {
    // A 32 pt AppKit title bar can put the first native control 8 pt
    // from the edge, leaving exactly the width of the glass padding.
    let display = CGRect(x: 0, y: 0, width: 1280, height: 800)
    let native = Dictionary(uniqueKeysWithValues: WindowAction.allCases.enumerated().map {
        ($0.element, CGRect(x: 8 + CGFloat($0.offset) * 23, y: 108, width: 16, height: 16))
    })
    let resting = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: 25, displayFrame: display)
    for action in WindowAction.allCases {
        let p = try #require(GlassGroupLayout.magnifiedPresentation(
            restingFrames: resting, weights: [action: 1], windowFrame: display
        ))
        let light = try #require(p.buttonFrames[action])
        #expect(resting[action]!.width == 25)
        #expect(light.width == 36.25)
        #expect(p.buttonFrames[.zoom]!.maxX > native[.zoom]!.maxX)
        #expect(p.capsuleFrame.minX >= -0.000001)
        #expect(p.capsuleFrame.minX < native[.close]!.minX)
    }
}

@MainActor
@Test func fastExitPastGreenReleasesTheToolbarBeforeTheNextRender() throws {
    let display = CGRect(x: 0, y: 0, width: 1000, height: 700)
    let native = glassNativeFrames.mapValues { $0.offsetBy(dx: 400, dy: 300) }
    let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: 25, displayFrame: display)
    let p = try #require(GlassGroupLayout.presentation(nativeFrames: native, expandedFrames: expanded,
        progress: 1, windowFrame: display, magnification: [.zoom: 1]))
    let panel = GlassGroupPanel()
    defer { panel.orderOut(nil) }
    panel.present(buttonFrames: p.buttonFrames, nativeButtonFrames: Array(native.values),
                  capsuleFrame: p.capsuleFrame, progress: 1, capsulePath: p.capsule.path)
    let green = try #require(p.buttonFrames[.zoom])
    func move(to x: CGFloat) throws {
        let point = CGPoint(x: x, y: green.midY)
        let event = try #require(NSEvent.mouseEvent(with: .mouseMoved,
            location: panel.convertPoint(fromScreen: point), modifierFlags: [], timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        panel.sendEvent(event)
    }
    panel.ignoresMouseEvents = false
    try move(to: green.midX)
    #expect(!panel.ignoresMouseEvents)
    let nextButton = native[.zoom]!.maxX + 1
    #expect(nextButton < p.capsuleFrame.maxX)
    try move(to: nextButton)
    #expect(panel.ignoresMouseEvents)
}

@Test func glassControlsClampAtTheRightEdgeAndSupportNegativeScreenCoordinates() throws {
    let window = CGRect(x: -800, y: -200, width: 300, height: 200)
    let native: [WindowAction: CGRect] = [
        .close: CGRect(x: -560, y: -188, width: 14, height: 14),
        .minimize: CGRect(x: -540, y: -188, width: 14, height: 14),
        .zoom: CGRect(x: -520, y: -188, width: 14, height: 14)
    ]
    let frames = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: 48, displayFrame: window)
    let capsule = try #require(GlassGroupLayout.capsuleFrame(buttonFrames: frames))
    #expect(capsule.maxX == window.maxX - 4)
    #expect(window.contains(capsule))
}

@Test func glassLayoutCompactsMissingButtonsWithoutInventingAnAction() throws {
    let native: [WindowAction: CGRect] = [.close: glassNativeFrames[.close]!, .zoom: glassNativeFrames[.zoom]!]
    let frames = GlassGroupLayout.expandedFrames(
        nativeFrames: native,
        controlSize: 28,
        displayFrame: CGRect(x: -200, y: 0, width: 1000, height: 600)
    )
    let close = try #require(frames[.close])
    let zoom = try #require(frames[.zoom])
    #expect(frames[.minimize] == nil)
    #expect(zoom.minX - close.maxX == GlassGroupLayout.gap)
    #expect(GlassGroupLayout.capsuleFrame(buttonFrames: [:]) == nil)
}

@Test func glassLayoutNeverShrinksLargeNativeButtonsOrOverlapsAtDisplayEdges() throws {
    let native: [WindowAction: CGRect] = [
        .close: CGRect(x: 12, y: 12, width: 32, height: 32),
        .minimize: CGRect(x: 50, y: 12, width: 32, height: 32)
    ]
    let frames = GlassGroupLayout.expandedFrames(
        nativeFrames: native,
        controlSize: 18,
        displayFrame: CGRect(x: -100, y: 0, width: 200, height: 80)
    )
    let close = try #require(frames[.close])
    let minimize = try #require(frames[.minimize])
    #expect(close.width == 32)
    #expect(minimize.minX - close.maxX == GlassGroupLayout.gap)
    let tooNarrow = GlassGroupLayout.expandedFrames(
        nativeFrames: native, controlSize: 18, displayFrame: CGRect(x: 0, y: 0, width: 80, height: 80)
    )
    #expect(tooNarrow.isEmpty)
}

@Test func glassGroupStartsNearNativeControlsAndRetainsTheWholeExpandedCapsule() {
    var state = GlassGroupRevealState()
    let native = CGRect(x: 10, y: 10, width: 54, height: 14)
    let expanded = CGRect(x: 8, y: 8, width: 116, height: 44)
    let visibleBeforeApproach = state.desiredVisibility(
        pointer: CGPoint(x: 100, y: 24), nativeRegion: native, expandedRegion: expanded, now: 0
    )
    #expect(!visibleBeforeApproach)
    let visibleAtNativeButton = state.desiredVisibility(
        pointer: CGPoint(x: 15, y: 15), nativeRegion: native, expandedRegion: expanded, now: 1
    )
    #expect(visibleAtNativeButton)
    let visibleInsideCapsule = state.desiredVisibility(
        pointer: CGPoint(x: 100, y: 24), nativeRegion: native, expandedRegion: expanded, now: 1.1
    )
    #expect(visibleInsideCapsule)
    #expect(state.isEngaged)
    #expect(!state.isWaitingToCollapse)
}

@Test func glassExitGraceIsCancelledByReentryAndRestartsOnNextExit() {
    var state = GlassGroupRevealState()
    let region = CGRect(x: 0, y: 0, width: 100, height: 50)
    let inside = CGPoint(x: 20, y: 20)
    let outside = CGPoint(x: 200, y: 200)
    let visibleOnEntry = state.desiredVisibility(
        pointer: inside, nativeRegion: region, expandedRegion: region, now: 1
    )
    #expect(visibleOnEntry)
    let visibleOnFirstExit = state.desiredVisibility(
        pointer: outside, nativeRegion: region, expandedRegion: region, now: 2
    )
    #expect(visibleOnFirstExit)
    #expect(state.isWaitingToCollapse)
    let visibleOnReentry = state.desiredVisibility(
        pointer: inside, nativeRegion: region, expandedRegion: region, now: 2.05
    )
    #expect(visibleOnReentry)
    #expect(!state.isWaitingToCollapse)
    let visibleOnSecondExit = state.desiredVisibility(
        pointer: outside, nativeRegion: region, expandedRegion: region, now: 3
    )
    #expect(visibleOnSecondExit)
    let visibleDuringGracePeriod = state.desiredVisibility(
        pointer: outside, nativeRegion: region, expandedRegion: region, now: 3.09
    )
    #expect(visibleDuringGracePeriod)
    let visibleAfterGracePeriod = state.desiredVisibility(
        pointer: outside, nativeRegion: region, expandedRegion: region, now: 3.11
    )
    #expect(!visibleAfterGracePeriod)
    #expect(!state.isEngaged)
    #expect(!state.isWaitingToCollapse)
}

@Test func glassEaseOutStartsFastThenSlowsWithoutOvershooting() {
    var state = GlassGroupRevealState()
    state.advance(visible: true, elapsed: 0, reduceMotion: false)
    #expect(state.isAnimating)
    #expect(state.progress == 0)
    var previous: CGFloat = 0
    var previousStep = CGFloat.infinity
    for _ in 0..<60 {
        state.advance(visible: true, elapsed: 1.0 / 60, reduceMotion: false)
        let step = state.progress - previous
        #expect(step >= 0)
        #expect(step <= previousStep + 0.0000001)
        #expect(state.progress <= 1)
        previous = state.progress
        previousStep = step
    }
    #expect(state.progress == 1)
    #expect(state.velocity == 0)
    #expect(!state.isAnimating)

    previous = state.progress
    previousStep = .infinity
    for _ in 0..<60 {
        state.advance(visible: false, elapsed: 1.0 / 60, reduceMotion: false)
        let step = previous - state.progress
        #expect(step >= 0)
        #expect(step <= previousStep + 0.0000001)
        #expect(state.progress >= 0)
        previous = state.progress
        previousStep = step
    }
    #expect(state.progress == 0)
    #expect(!state.isAnimating)

    var response = GlassGroupRevealState()
    response.advance(visible: true, elapsed: 0.08, reduceMotion: false)
    #expect(response.progress > 0.65 && response.progress < 0.8)
    response.advance(visible: true, elapsed: 0.08, reduceMotion: false)
    #expect(response.progress > 0.95 && response.progress < 1)
    response.advance(visible: true, elapsed: 0.08, reduceMotion: false)
    #expect(response.progress == 1)
    #expect(!response.isAnimating)
}

@Test func glassEaseOutRetargetingPreservesPositionAndImmediatelyChangesDirection() {
    var state = GlassGroupRevealState()
    state.advance(visible: true, elapsed: 0.07, reduceMotion: false)
    let opening = state
    #expect(opening.velocity > 0)
    state.advance(visible: false, elapsed: 0, reduceMotion: false)
    #expect(state.progress == opening.progress)
    #expect(state.velocity < 0)
    state.advance(visible: false, elapsed: 0.08, reduceMotion: false)
    let closing = state
    #expect(closing.progress < opening.progress)
    #expect(closing.velocity < 0)
    state.advance(visible: true, elapsed: 0, reduceMotion: false)
    #expect(state.progress == closing.progress)
    #expect(state.velocity > 0)
    state.advance(visible: true, elapsed: 1.0 / 240, reduceMotion: false)
    #expect(abs(state.progress - closing.progress) < 0.06)
    #expect(state.progress > closing.progress)
    for _ in 0..<60 { state.advance(visible: true, elapsed: 1.0 / 60, reduceMotion: false) }
    #expect(state.progress == 1)
    #expect(!state.isAnimating)
}

@Test func glassEaseOutProducesTheSameMotionAcrossFrameRatesAndDroppedFrames() {
    var uninterrupted = GlassGroupRevealState()
    uninterrupted.advance(visible: true, elapsed: 0.2, reduceMotion: false)
    for rate in [30, 60, 120] {
        var state = GlassGroupRevealState()
        for _ in 0..<(rate / 5) {
            state.advance(visible: true, elapsed: 1.0 / Double(rate), reduceMotion: false)
        }
        #expect(abs(state.progress - uninterrupted.progress) < 0.0000001)
        #expect(abs(state.velocity - uninterrupted.velocity) < 0.0000001)
    }
    var interrupted = GlassGroupRevealState()
    for elapsed in [0.016, 0.044, 0.09, 0.05] {
        interrupted.advance(visible: true, elapsed: elapsed, reduceMotion: false)
    }
    #expect(abs(interrupted.progress - uninterrupted.progress) < 0.0000001)
    #expect(abs(interrupted.velocity - uninterrupted.velocity) < 0.0000001)
}

@Test func rapidGlassEaseOutReversalsStayMonotonicAndCanFinishClosing() {
    var state = GlassGroupRevealState()
    for frame in 0..<240 {
        let visible = (frame / 5) % 2 == 0
        let previous = state.progress
        state.advance(visible: visible, elapsed: 1.0 / 60, reduceMotion: false)
        #expect(state.progress.isFinite && state.velocity.isFinite)
        #expect(state.progress >= 0 && state.progress <= 1)
        #expect(visible ? state.progress >= previous : state.progress <= previous)
    }
    for _ in 0..<60 { state.advance(visible: false, elapsed: 1.0 / 60, reduceMotion: false) }
    #expect(state.progress == 0)
    #expect(state.velocity == 0)
    #expect(!state.isAnimating)
}

@Test func glassEaseOutRespectsReducedMotionAndClearsMotionOnReset() {
    var state = GlassGroupRevealState()
    state.advance(visible: true, elapsed: 0.12, reduceMotion: false)
    state.advance(visible: true, elapsed: 0, reduceMotion: true)
    #expect(state.progress == 1)
    #expect(state.velocity == 0)
    #expect(!state.isAnimating)
    state.advance(visible: false, elapsed: 0, reduceMotion: true)
    #expect(state.progress == 0)
    #expect(!state.isAnimating)
    state.advance(visible: true, elapsed: 0.07, reduceMotion: false)
    state.advance(visible: false, elapsed: 0, reduceMotion: false, alwaysVisible: true)
    #expect(state.progress == 1)
    #expect(state.velocity == 0)
    #expect(!state.isAnimating)
    state.advance(visible: false, elapsed: 0.07, reduceMotion: false)
    state.reset()
    #expect(state.progress == 0)
    #expect(state.velocity == 0)
    #expect(!state.isAnimating)
    #expect(!state.isEngaged)
}

@Test func invalidElapsedTimeDoesNotCorruptTheGlassEaseOut() {
    var state = GlassGroupRevealState()
    state.advance(visible: true, elapsed: 0.07, reduceMotion: false)
    let previous = state
    for elapsed in [Double.nan, Double.infinity, -0.5] {
        state.advance(visible: true, elapsed: elapsed, reduceMotion: false)
        #expect(state.progress == previous.progress)
        #expect(state.velocity == previous.velocity)
    }
    state.advance(visible: false, elapsed: 100, reduceMotion: false)
    #expect(state.progress == 0)
    #expect(!state.isAnimating)
}

@Test(arguments: [CGFloat(18), 24, 28, 48])
func glassEaseOutGeometryBoundsSizesAndKeepsDistinctButtonsInsideWindow(size: CGFloat) throws {
    let window = CGRect(x: -800, y: -200, width: 800, height: 600)
    for atRightEdge in [false, true] {
        let native = glassNativeFrames.mapValues {
            $0.offsetBy(dx: window.minX + (atRightEdge ? 720 : 0), dy: window.minY)
        }
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: size, displayFrame: window)
        for progress: CGFloat in [-0.2, 0, 0.3, 0.8, 1, 1.16, 2] {
            let presentation = try #require(GlassGroupLayout.presentation(
                nativeFrames: native, expandedFrames: expanded, progress: progress, windowFrame: window
            ))
            let presented = presentation.buttonFrames
            let capsule = presentation.capsuleFrame
            #expect(window.contains(capsule))
            let close = try #require(presented[.close])
            let minimize = try #require(presented[.minimize])
            let zoom = try #require(presented[.zoom])
            #expect(!close.intersects(minimize))
            #expect(!minimize.intersects(zoom))
            #expect(close.width == close.height)
            #expect(close.width <= size)
            if progress <= 0 { #expect(presented == native) }
            if progress >= 1 { #expect(presented == expanded) }
        }
    }
}

@Test(arguments: [CGFloat(18), 24, 28, 48])
func glassEaseOutCentersFollowMonotonicPathsOnBothWindowEdges(size: CGFloat) throws {
    let window = CGRect(x: -800.25, y: -200.75, width: 800, height: 600)
    for atRightEdge in [false, true] {
        let native = glassNativeFrames.mapValues {
            $0.offsetBy(dx: window.minX + (atRightEdge ? 720 : 0), dy: window.minY)
        }
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: size, displayFrame: window)
        let resting = try #require(GlassGroupLayout.capsuleFrame(buttonFrames: expanded))
        let host = try #require(GlassGroupLayout.presentationEnvelope(
            nativeFrames: native, expandedFrames: expanded, windowFrame: window
        ))
        var previous = native
        var state = GlassGroupRevealState()
        for _ in 0..<60 {
            state.advance(visible: true, elapsed: 1.0 / 120, reduceMotion: false)
            let presentation = try #require(GlassGroupLayout.presentation(
                nativeFrames: native, expandedFrames: expanded, progress: state.progress, windowFrame: window
            ))
            let capsule = presentation.capsuleFrame
            #expect(window.contains(capsule))
            #expect(host.insetBy(dx: -0.000001, dy: -0.000001).contains(capsule))
            #expect(capsule.width <= resting.width + 0.000001)
            for action in WindowAction.allCases {
                let start = try #require(native[action])
                let end = try #require(expanded[action])
                let before = try #require(previous[action])
                let current = try #require(presentation.buttonFrames[action])
                // Individual targets must not briefly reverse even if the
                // capsule's overall size is monotonic.
                for (initial, target, last, value) in [
                    (start.midX, end.midX, before.midX, current.midX),
                    (start.midY, end.midY, before.midY, current.midY)
                ] {
                    #expect(value >= min(initial, target) - 0.000001)
                    #expect(value <= max(initial, target) + 0.000001)
                    #expect((value - last) * (target - initial) >= -0.000001)
                }
            }
            previous = presentation.buttonFrames
        }
        #expect(previous == expanded)
    }
}

@MainActor
@Test(arguments: [CGFloat(24), 48])
func glassPanelDoesNotRoundItsCenterDuringEaseOut(size: CGFloat) throws {
    let window = CGRect(x: 600.25, y: 400.5, width: 800, height: 600)
    let native = glassNativeFrames.mapValues { $0.offsetBy(dx: window.minX, dy: window.minY) }
    let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: size, displayFrame: window)
    let host = try #require(GlassGroupLayout.presentationEnvelope(
        nativeFrames: native, expandedFrames: expanded, windowFrame: window
    ))
    let panel = GlassGroupPanel()
    panel.ignoresMouseEvents = true
    defer { panel.orderOut(nil) }
    var windowFrame: CGRect?
    for progress: CGFloat in [0.01, 0.1, 0.25, 0.5, 0.8, 0.9, 0.95, 0.98, 0.99, 0.995, 0.999, 1] {
        let presentation = try #require(GlassGroupLayout.presentation(
            nativeFrames: native, expandedFrames: expanded, progress: progress, windowFrame: window
        ))
        panel.present(buttonFrames: presentation.buttonFrames, nativeButtonFrames: Array(native.values),
                      capsuleFrame: presentation.capsuleFrame, progress: progress, containerFrame: host,
                      capsulePath: presentation.capsule.path)
        panel.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
        if let windowFrame { #expect(panel.frame == windowFrame) }
        windowFrame = panel.frame
        #expect(panel.presentedCapsuleFrame == presentation.capsuleFrame)
        let content = try #require(panel.contentView)
        #expect(content.subviews.allSatisfy { $0.frame == content.bounds })
        for (action, view) in panel.buttonViews {
            let center = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: panel.contentView)
            #expect(panel.contentView?.hitTest(center) === view)
            let actual = panel.convertToScreen(view.convert(view.bounds, to: nil))
            let intended = try #require(presentation.buttonFrames[action])
            #expect(abs(actual.midX - intended.midX) < 0.000001)
            #expect(abs(actual.midY - intended.midY) < 0.000001)
        }
    }
}

@Test func reenteringVisibleCapsuleReversesCollapseButHiddenCapsuleDoesNotActivate() {
    var state = GlassGroupRevealState()
    let native = CGRect(x: 10, y: 10, width: 54, height: 14)
    let expanded = CGRect(x: 8, y: 8, width: 116, height: 44)
    let expandedOnlyPoint = CGPoint(x: 100, y: 30)
    let visibleAtNativeButton = state.desiredVisibility(
        pointer: CGPoint(x: 15, y: 15), nativeRegion: native, expandedRegion: expanded, now: 1
    )
    #expect(visibleAtNativeButton)
    state.advance(visible: true, elapsed: 0.24, reduceMotion: false)
    let visibleOnExit = state.desiredVisibility(
        pointer: CGPoint(x: 200, y: 200), nativeRegion: native, expandedRegion: expanded, now: 2
    )
    #expect(visibleOnExit)
    let visibleAfterGracePeriod = state.desiredVisibility(
        pointer: CGPoint(x: 200, y: 200), nativeRegion: native, expandedRegion: expanded, now: 2.11
    )
    #expect(!visibleAfterGracePeriod)
    state.advance(visible: false, elapsed: 0.09, reduceMotion: false)
    #expect(state.progress > 0)
    let visibleOnReentry = state.desiredVisibility(
        pointer: expandedOnlyPoint, nativeRegion: native, expandedRegion: expanded, now: 2.2
    )
    #expect(visibleOnReentry)
    state.reset()
    let visibleWhenFullyHidden = state.desiredVisibility(
        pointer: expandedOnlyPoint, nativeRegion: native, expandedRegion: expanded, now: 3
    )
    #expect(!visibleWhenFullyHidden)
}

@Test func alwaysVisibleModeClearsPendingExitSoTheAnimationTimerCanStop() {
    var state = GlassGroupRevealState()
    let region = CGRect(x: 0, y: 0, width: 100, height: 50)
    _ = state.desiredVisibility(pointer: CGPoint(x: 20, y: 20), nativeRegion: region, expandedRegion: region, now: 1)
    _ = state.desiredVisibility(pointer: CGPoint(x: 200, y: 200), nativeRegion: region, expandedRegion: region, now: 2)
    #expect(state.isWaitingToCollapse)

    state.advance(visible: true, elapsed: 0, reduceMotion: false, alwaysVisible: true)
    #expect(state.progress == 1)
    #expect(!state.isWaitingToCollapse)
    #expect(!state.isEngaged)
    #expect(!state.isAnimating)
}
