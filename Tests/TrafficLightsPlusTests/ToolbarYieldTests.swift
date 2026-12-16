import AppKit
import Testing
@testable import TrafficLightsPlus

// A flush-left AppKit window, 16 pt native lights, 25 pt preference, and a
// sidebar toggle 12 pt beyond the original green button's right edge.
private final class Sweep {
    let native = CGRect(x: 8, y: 482, width: 72, height: 36)
    let resting = CGRect(x: 64, y: 487.5, width: 25, height: 25)
    var green = CGRect(x: 67.625, y: 481.875, width: 36.25, height: 36.25)
    var controls: [CGRect]? = [CGRect(x: 92, y: 474, width: 40, height: 52)]
    var menu: ZoomMenuPlacement?
    var always = false
    var time: Double = 0
    var state = ToolbarYieldState()

    func move(_ x: CGFloat, _ dy: CGFloat = 0, dt: TimeInterval = 1.0 / 60) -> Bool {
        time += dt
        return state.update(pointer: CGPoint(x: x, y: 500 + dy), now: time, native: native,
            resting: resting, green: green, controls: controls, menu: menu, alwaysVisible: always)
    }
}

@Test(arguments: [30, 60, 120, 240])
func steadyAimAndSmallCirclesKeepGreenAvailable(hz: Int) {
    let sweep = Sweep()
    for x in 65...89 {
        #expect(!sweep.move(CGFloat(x), dt: 1 / Double(hz)))
    }
    for i in 0...hz {
        let angle = 2 * CGFloat.pi * CGFloat(i) / CGFloat(hz)
        let yielded = sweep.move(86 + 4 * cos(angle), 7 * sin(angle), dt: 1 / Double(hz))
        #expect(!yielded)
    }
    #expect(!sweep.move(86, dt: 0.6))
    #expect(!sweep.move(86, dt: 2))
    #expect(sweep.move(99, dt: 0.5))
}

@Test(arguments: [30, 60, 120, 240])
func deliberatePassReleasesBeforeTheToolbarCenterAndStaysReleased(hz: Int) {
    func releasePosition(speed: CGFloat) -> CGFloat {
        let sweep = Sweep()
        let step = speed / CGFloat(hz)
        for x in stride(from: CGFloat(72), through: 125, by: step) {
            if sweep.move(x, dt: 1 / Double(hz)) {
                #expect(x > sweep.green.midX + 3 && x <= 112)
                for next: CGFloat in [108, 112, 97, 92, 89, 85] {
                    #expect(sweep.move(next))
                }
                #expect(!sweep.move(71))
                #expect(!sweep.move(86))
                return x
            }
        }
        Issue.record("No release during rightward sweep")
        return .infinity
    }
    let quick = releasePosition(speed: 540)
    let precise = releasePosition(speed: 75)
    #expect(quick <= precise + 540 / CGFloat(hz))
}

@Test func emptyTitleBarAndUnknownControlsHaveDifferentExitBehavior() {
    let sweep = Sweep()
    sweep.controls = []
    for x: CGFloat in [72, 85, 99, 102] { #expect(!sweep.move(x)) }
    sweep.controls = nil
    for x: CGFloat in [72, 83, 91, 95] { #expect(!sweep.move(x)) }
    #expect(sweep.move(101))
}

@Test func approachingFromOutsideAndAlwaysVisibleRecovery() {
    let sweep = Sweep()
    sweep.always = true
    #expect(!sweep.move(150))
    #expect(sweep.move(112))
    #expect(sweep.move(98))
    #expect(sweep.move(88))
    #expect(!sweep.move(160))
    #expect(!sweep.move(96, 60))
    #expect(sweep.move(96))
    #expect(!sweep.move(74))
    #expect(!sweep.move(86))
}

@Test func aLateAccessibilityResponseDoesNotCoverAStationaryToolbarPointer() {
    let sweep = Sweep()
    sweep.always = true
    let targets = sweep.controls
    sweep.controls = nil
    #expect(!sweep.move(98))
    sweep.controls = targets
    #expect(sweep.move(98))
}

@Test func distantToolbarMotionCannotCollapseAnAlwaysVisibleRow() {
    let sweep = Sweep()
    sweep.always = true
    sweep.controls = [CGRect(x: 92, y: 475, width: 400, height: 50)]
    for x: CGFloat in [170, 190, 210, 320] { #expect(!sweep.move(x)) }
    #expect(sweep.move(100))
    #expect(!sweep.move(220))
    sweep.controls = nil
    #expect(!sweep.move(250))
    #expect(!sweep.move(290))
}

@Test func verySlowExitReleasesAtTheOuterEdge() {
    let sweep = Sweep()
    var released: CGFloat?
    for x in stride(from: CGFloat(72), through: 103, by: 0.25) {
        if sweep.move(x) { released = x; break }
    }
    #expect((99...102).contains(released ?? 0))
}

@Test(arguments: [true, false])
func diagonalMenuEntryWinsButHorizontalDepartureStillYields(below: Bool) {
    let sweep = Sweep()
    let screen = CGRect(x: 0, y: below ? 0 : 450, width: 1024, height: 900)
    let menu = ZoomMenuPlacement(anchor: sweep.green, visibleScreen: screen)
    #expect(menu.belowAnchor == below)
    #expect(!sweep.move(70))
    #expect(!sweep.move(86))
    sweep.menu = menu
    let sign: CGFloat = below ? -1 : 1
    for delta: CGFloat in [6, 12, 17, 22, 26, 32, 42] {
        #expect(!sweep.move(86 + delta, sign * delta))
    }
    #expect(!sweep.move(86))
    #expect(sweep.move(100, dt: 0.55))
}

@Test func toolbarRetreatSkipsExitGraceAndReversesWithoutJumping() {
    var reveal = GlassGroupRevealState()
    reveal.advance(visible: true, elapsed: 1, reduceMotion: false)
    reveal.advance(visible: false, elapsed: 0.03, reduceMotion: false, yielding: true)
    let retreat = reveal.progress
    #expect(retreat > 0 && retreat < 0.5 && !reveal.isWaitingToCollapse)
    reveal.advance(visible: true, elapsed: 0, reduceMotion: false)
    #expect(reveal.progress == retreat)
    reveal.advance(visible: true, elapsed: 0.05, reduceMotion: false)
    #expect(reveal.progress > retreat)
    reveal.advance(visible: false, elapsed: 0, reduceMotion: true, alwaysVisible: true, yielding: true)
    #expect(reveal.progress == 0 && !reveal.isAnimating)
}
