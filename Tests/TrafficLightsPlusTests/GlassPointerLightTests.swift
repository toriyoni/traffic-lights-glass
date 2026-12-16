import AppKit
import Testing
@testable import TrafficLightsPlus

@Test func pointerLightFadesWithoutOvershootAndReleasesItsTimer() {
    var state = GlassPointerLightState()
    let first = CGPoint(x: 11, y: 17), next = CGPoint(x: 29, y: 13)
    state.advance(pointer: first, inside: true, elapsed: 0, reduceMotion: false)
    #expect(state.isAnimating && state.sample == nil)
    for _ in 0..<90 {
        let before = state.intensity
        state.advance(pointer: first, inside: true, elapsed: 1.0/120, reduceMotion: false)
        #expect(state.intensity >= before && state.intensity <= 1)
    }
    #expect(state.sample == GlassLightSample(position: first, intensity: 1) && !state.isAnimating)
    state.advance(pointer: next, inside: true, elapsed: 0, reduceMotion: false)
    #expect(state.sample?.position == next)
    for _ in 0..<120 {
        let before = state.intensity
        state.advance(pointer: CGPoint(x: 1000, y: 1000), inside: false, elapsed: 1.0/120, reduceMotion: false)
        #expect(state.intensity <= before && state.intensity >= 0)
        if state.sample != nil { #expect(state.sample?.position == next) }
    }
    #expect(state.sample == nil && !state.isAnimating)
    state.advance(pointer: first, inside: true, elapsed: 0, reduceMotion: true)
    #expect(state.intensity == 1 && !state.isAnimating)
    state.reset()
    #expect(state.sample == nil && !state.isAnimating)
}

@Test func lightReflectionStrengthFollowsTheRealBoundary() {
    let circle = GlassLightGeometry(path: CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 32, height: 32), transform: nil))
    #expect(circle.edgeStrength(at: CGPoint(x: 16, y: 16)) == 0)
    let near = circle.edgeStrength(at: CGPoint(x: 30, y: 16))
    let closer = circle.edgeStrength(at: CGPoint(x: 31.5, y: 16))
    #expect(near > 0.8 && closer > near)
    #expect(circle.edgeStrength(at: CGPoint(x: 90, y: 16)) == 0)
    #expect(circle.edgeStrength(at: CGPoint(x: CGFloat.nan, y: 0)) == 0)
    let capsule = GlassCapsuleGeometry(start: CGPoint(x: 30, y: 30), end: CGPoint(x: 100, y: 32), radius: 22)
    let geometry = GlassLightGeometry(path: capsule.path)
    #expect(geometry.edgeStrength(at: CGPoint(x: 9, y: 30)) > 0.9)
    #expect(geometry.edgeStrength(at: CGPoint(x: 65, y: 31)) == 0)
}

@Test func whiteLightStaysClippedToTheGlassAndBrightensNearThePointer() throws {
    let width = 80, height = 64
    let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.15, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    let before = Array(UnsafeBufferPointer(start: data, count: width * height * 4))
    let geometry = GlassLightGeometry(path: CGPath(ellipseIn: CGRect(x: 16, y: 12, width: 40, height: 40), transform: nil))
    geometry.draw(sample: GlassLightSample(position: CGPoint(x: 50, y: 32), intensity: 1), dark: true, in: context)
    func red(_ x: Int, _ y: Int) -> Int { Int(data[(y * width + x) * 4]) }
    #expect(red(50, 32) > Int(before[(32 * width + 50) * 4]) + 25)
    #expect(red(50, 32) > red(23, 32))
    for (x, y) in [(0, 0), (15, 32), (57, 32), (36, 54)] {
        let i = (y * width + x) * 4
        #expect(Array(UnsafeBufferPointer(start: data + i, count: 4)) == Array(before[i..<(i + 4)]))
    }
}

@MainActor
@Test func lightLayerNeverConsumesClicks() {
    let view = GlassPointerLightView(frame: CGRect(x: 0, y: 0, width: 100, height: 50))
    view.update(path: CGPath(roundedRect: view.bounds, cornerWidth: 25, cornerHeight: 25, transform: nil),
                sample: GlassLightSample(position: CGPoint(x: 20, y: 20), intensity: 1))
    #expect(view.hitTest(CGPoint(x: 20, y: 20)) == nil)
}

@Test func lightCapsuleRetainsLocalContrastOnPureWhiteSDR() throws {
    let context = try #require(CGContext(data: nil, width: 120, height: 60, bitsPerComponent: 8, bytesPerRow: 480,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let path = CGPath(roundedRect: CGRect(x: 5, y: 10, width: 110, height: 40), cornerWidth: 20, cornerHeight: 20, transform: nil)
    let glass = GlassLightGeometry(path: path)
    let light = GlassLightSample(position: CGPoint(x: 60, y: 30), intensity: 1)
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    func red(_ x: Int) -> Int { Int(bytes[(30 * 120 + x) * 4]) }
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 120, height: 60))
    glass.draw(sample: light, dark: false, in: context)
    #expect(red(60) > 250)
    #expect(red(60) - red(76) >= 6)
    #expect(red(100) == 255 && red(2) == 255)
}

@MainActor
@Test func hdrHighlightContainsExtendedPixelsAndARealFalloff() throws {
    guard #available(macOS 26.0, *) else { return }
    let image = try #require(GlassHDRHighlights.texture)
    // Metadata alone will not catch a gradient clipped to ordinary white.
    #expect(image.contentHeadroom > 1 && image.contentHeadroom <= 2)
    #expect(image.calculatedContentHeadroom > 1.5)
    let flags = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        | CGImageAlphaInfo.premultipliedLast.rawValue
    let space = try #require(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
    let context = try #require(CGContext(data: nil, width: 80, height: 80, bitsPerComponent: 32,
                                          bytesPerRow: 0, space: space, bitmapInfo: flags))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 80, height: 80))
    let pixels = try #require(context.data).assumingMemoryBound(to: Float.self)
    let center = 40 * (context.bytesPerRow / MemoryLayout<Float>.size) + 40 * 4
    #expect(pixels[center] > 1.5)
    #expect(pixels[center + 20 * 4] < pixels[center] * 0.5)
    #expect(pixels[3] == 0)
}

@MainActor
@Test func hdrHighlightTracksThePointerAndClearsOnExitOrOptOut() throws {
    guard #available(macOS 26.0, *) else { return }
    let panel = GlassGroupPanel()
    panel.ignoresMouseEvents = true
    defer { panel.orderOut(nil) }
    let frame = CGRect(x: 300, y: 300, width: 36, height: 36)
    let capsule = frame.insetBy(dx: -8, dy: -8)
    let pointer = CGPoint(x: frame.midX + 6, y: frame.midY + 7)
    let light = GlassLightSample(position: pointer, intensity: 1)
    func show(_ sample: GlassLightSample?) {
        panel.present(buttonFrames: [.close: frame], nativeButtonFrames: [], capsuleFrame: capsule,
                      progress: 1, light: sample)
    }
    func illuminators(_ view: NSView) -> [GlassPointerLightView] {
        if let light = view as? GlassPointerLightView { return [light] }
        return view.subviews.flatMap { illuminators($0) }
    }
    func extendedLayers(_ layer: CALayer) -> [CALayer] {
        if layer.preferredDynamicRange == .high && layer.contentsHeadroom > 1 { return [layer] }
        return (layer.sublayers ?? []).flatMap { extendedLayers($0) }
    }
    show(light)
    let content = try #require(panel.contentView)
    let lights = illuminators(content)
    func activeLights() -> [GlassPointerLightView] {
        lights.filter { view in view.layer.map { !extendedLayers($0).isEmpty } ?? false }
    }
    let potential = panel.screen?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1
    if potential > 1 && !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
        #expect(activeLights().count == 2)
        for view in activeLights() {
            let parent = try #require(view.layer)
            for layer in extendedLayers(parent) where layer.opacity > 0 {
                let center = view.convert(layer.convert(CGPoint(x: layer.bounds.midX, y: layer.bounds.midY), to: parent), to: nil)
                let source = panel.convertPoint(toScreen: center)
                #expect(hypot(source.x - pointer.x, source.y - pointer.y) < 0.01)
            }
        }
    } else {
        #expect(activeLights().isEmpty)
    }
    panel.hdrHighlightsEnabled = false
    show(light)
    #expect(activeLights().isEmpty)
    panel.hdrHighlightsEnabled = true
    show(light)
    show(nil)
    #expect(activeLights().isEmpty)
    show(light)
    panel.orderOut(nil)
    #expect(activeLights().isEmpty)
}

@MainActor
@Test func repeatedRevealsPrimeAnInvisibleFrameAtTheNativeLights() throws {
    let panel = GlassGroupPanel()
    panel.ignoresMouseEvents = true
    defer { panel.orderOut(nil) }
    for cycle in 0..<16 {
        let base = CGPoint(x: 200.25 + CGFloat(cycle % 2) * 220, y: 300.5 + CGFloat(cycle % 3) * 70)
        let native = Dictionary(uniqueKeysWithValues: WindowAction.allCases.enumerated().map {
            ($0.element, CGRect(x: base.x + CGFloat($0.offset) * 20, y: base.y, width: 14, height: 14))
        })
        let window = CGRect(x: base.x - 16, y: base.y - 16, width: 600, height: 400)
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: cycle.isMultiple(of: 2) ? 23 : 48, displayFrame: window)
        let host = try #require(GlassGroupLayout.presentationEnvelope(nativeFrames: native, expandedFrames: expanded, windowFrame: window))
        for progress: CGFloat in [0, 0.03, 0.2, 1] {
            let p = try #require(GlassGroupLayout.presentation(nativeFrames: native, expandedFrames: expanded, progress: progress, windowFrame: window))
            panel.present(buttonFrames: p.buttonFrames, nativeButtonFrames: Array(native.values), capsuleFrame: p.capsuleFrame,
                progress: progress, containerFrame: host, capsulePath: p.capsule.path)
            if progress == 0 { #expect(panel.alphaValue == 0 && p.buttonFrames == native) }
            else { #expect(panel.alphaValue > 0) }
            for (action, view) in panel.buttonViews {
                let actual = panel.convertToScreen(view.convert(view.bounds, to: nil))
                let expected = try #require(p.buttonFrames[action])
                #expect(abs(actual.midX - expected.midX) < 0.000001)
                #expect(abs(actual.midY - expected.midY) < 0.000001)
            }
        }
        panel.orderOut(nil)
    }
}

@MainActor
@Test func firstShowNearTheMenuBarDoesNotShiftTheControlsDown() throws {
    let screen = try #require(NSScreen.screens.first)
    for phase: CGFloat in [0, 0.05, 1] {
        let panel = GlassGroupPanel()
        panel.ignoresMouseEvents = true
        defer { panel.orderOut(nil) }
        let native = Dictionary(uniqueKeysWithValues: WindowAction.allCases.enumerated().map {
            ($0.element, CGRect(x: screen.visibleFrame.minX + 150 + CGFloat($0.offset) * 20,
                                y: screen.visibleFrame.maxY - 30, width: 14, height: 14))
        })
        let expanded = GlassGroupLayout.expandedFrames(nativeFrames: native, controlSize: 23, displayFrame: screen.frame)
        let p = try #require(GlassGroupLayout.presentation(nativeFrames: native, expandedFrames: expanded, progress: phase, windowFrame: screen.frame))
        let host = try #require(GlassGroupLayout.presentationEnvelope(nativeFrames: native, expandedFrames: expanded, windowFrame: screen.frame))
        let expectedHost = host.union(p.capsuleFrame).insetBy(dx: -GlassGroupLayout.materialBleed, dy: -GlassGroupLayout.materialBleed).integral
        #expect(expectedHost.maxY > screen.visibleFrame.maxY)
        panel.present(buttonFrames: p.buttonFrames, nativeButtonFrames: Array(native.values), capsuleFrame: p.capsuleFrame,
                      progress: phase, containerFrame: host, capsulePath: p.capsule.path)
        #expect(panel.frame == expectedHost)
        for (action, view) in panel.buttonViews {
            let actual = panel.convertToScreen(view.convert(view.bounds, to: nil))
            #expect(abs(actual.midY - p.buttonFrames[action]!.midY) < 0.000001)
        }
    }
}
