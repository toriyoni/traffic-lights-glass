import AppKit

struct GlassLightSample: Equatable {
    let position: CGPoint
    let intensity: CGFloat

    func offsetBy(dx: CGFloat, dy: CGFloat) -> Self {
        Self(position: CGPoint(x: position.x + dx, y: position.y + dy), intensity: intensity)
    }
}

/// One shared source illuminates the capsule and all three colored surfaces.
/// Only entry/exit fades need a timer; the light position follows pointer events.
struct GlassPointerLightState {
    private(set) var position: CGPoint?
    private(set) var intensity: CGFloat = 0
    private var target: CGFloat = 0
    var isAnimating: Bool { intensity != target }
    var sample: GlassLightSample? {
        guard intensity > 0, let position else { return nil }
        return GlassLightSample(position: position, intensity: intensity)
    }

    mutating func advance(pointer: CGPoint, inside: Bool, elapsed: TimeInterval, reduceMotion: Bool) {
        target = inside && pointer.x.isFinite && pointer.y.isFinite ? 1 : 0
        if target == 1 { position = pointer }
        if reduceMotion { intensity = target }
        else if elapsed.isFinite && elapsed > 0 {
            let response: TimeInterval = target == 1 ? 0.035 : 0.055
            intensity += (target - intensity) * CGFloat(-expm1(-elapsed / response))
            if abs(target - intensity) < 0.0005 { intensity = target }
        }
        if intensity == 0 && target == 0 { position = nil }
    }

    mutating func reset() { position = nil; intensity = 0; target = 0 }
}

/// Optical additions are clipped to the actual material contour. Nothing here
/// replaces the native glass fill/refraction or creates a permanent outline.
struct GlassLightGeometry {
    let path: CGPath
    let bounds: CGRect
    private let boundary: [CGPoint]
    private let broadRim: CGPath
    private let fineRim: CGPath

    init(path: CGPath) {
        self.path = path
        bounds = path.boundingBoxOfPath
        broadRim = path.copy(strokingWithWidth: 5, lineCap: .round, lineJoin: .round, miterLimit: 2)
        fineRim = path.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 2)
        var points: [CGPoint] = []
        var current = CGPoint.zero, start = CGPoint.zero
        path.applyWithBlock { item in
            let element = item.pointee
            switch element.type {
            case .moveToPoint:
                current = element.points[0]; start = current; points.append(current)
            case .addLineToPoint:
                current = element.points[0]; points.append(current)
            case .addQuadCurveToPoint:
                let origin = current, control = element.points[0], end = element.points[1]
                for step in 1...12 {
                    let t = CGFloat(step) / 12, u = 1 - t
                    // Explicit coefficients avoid a Swift 6.2 type-checker
                    // timeout in the C path callback. Sampling is unchanged.
                    let w0: CGFloat = u * u
                    let w1: CGFloat = 2 * u * t
                    let w2: CGFloat = t * t
                    let x: CGFloat = w0 * origin.x + w1 * control.x + w2 * end.x
                    let y: CGFloat = w0 * origin.y + w1 * control.y + w2 * end.y
                    points.append(CGPoint(x: x, y: y))
                }
                current = end
            case .addCurveToPoint:
                let origin = current, a = element.points[0], b = element.points[1], end = element.points[2]
                for step in 1...16 {
                    let t = CGFloat(step) / 16, u = 1 - t
                    let w0: CGFloat = u * u * u
                    let w1: CGFloat = 3 * u * u * t
                    let w2: CGFloat = 3 * u * t * t
                    let w3: CGFloat = t * t * t
                    let x: CGFloat = w0 * origin.x + w1 * a.x + w2 * b.x + w3 * end.x
                    let y: CGFloat = w0 * origin.y + w1 * a.y + w2 * b.y + w3 * end.y
                    points.append(CGPoint(x: x, y: y))
                }
                current = end
            case .closeSubpath: points.append(start); current = start
            @unknown default: break
            }
        }
        boundary = points
    }

    func distanceToBoundary(from point: CGPoint) -> CGFloat {
        guard point.x.isFinite, point.y.isFinite else { return .infinity }
        return zip(boundary, boundary.dropFirst()).reduce(CGFloat.infinity) { distance, pair in
            let a = pair.0, b = pair.1
            let dx = b.x - a.x, dy = b.y - a.y
            let lengthSquared = dx*dx + dy*dy
            let t = lengthSquared > 0 ? min(1, max(0, ((point.x-a.x)*dx + (point.y-a.y)*dy) / lengthSquared)) : 0
            return min(distance, hypot(point.x-a.x-dx*t, point.y-a.y-dy*t))
        }
    }

    func edgeStrength(at point: CGPoint) -> CGFloat {
        let reach = min(14, max(8, bounds.height * 0.3))
        let amount = max(0, 1 - distanceToBoundary(from: point) / reach)
        return amount * amount * (3 - 2 * amount)
    }

    static func lightRadius(in bounds: CGRect) -> CGFloat {
        max(16, min(40, min(bounds.width, bounds.height) * 0.9))
    }

    var lightRadius: CGFloat { Self.lightRadius(in: bounds) }

    func draw(sample: GlassLightSample?, dark: Bool, in context: CGContext, onButton: Bool = false) {
        guard let sample, sample.intensity.isFinite, sample.intensity > 0,
              sample.position.x.isFinite, sample.position.y.isFinite,
              bounds.width > 0, bounds.height > 0 else { return }
        let opacity = min(1, sample.intensity)
        let radius = lightRadius
        context.saveGState()
        context.addPath(path); context.clip()
        if !dark && !onButton {
            // A white reflection needs a little contrast even when SDR white
            // is already the brightest pixel. Let the cool shoulder trail off
            // before the edge of the spot, never along the whole outline.
            let shoulder: [CGFloat] = [
                0.31, 0.40, 0.54, 0,
                0.31, 0.40, 0.54, 0.095 * opacity,
                0.31, 0.40, 0.54, 0
            ]
            if let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: shoulder,
                                         locations: [0, 0.62, 1], count: 3) {
                context.setBlendMode(.normal)
                context.drawRadialGradient(gradient, startCenter: sample.position, startRadius: 0,
                                           endCenter: sample.position, endRadius: radius, options: [])
            }
        }
        context.setBlendMode(.screen)
        glow(in: context, at: sample.position, radius: radius, opacity: opacity * (dark ? 0.18 : 0.24))
        glow(in: context, at: sample.position, radius: radius * 0.65, opacity: opacity * (dark ? 0.12 : 0.21))
        let edge = edgeStrength(at: sample.position) * opacity
        if edge > 0.001 {
            context.saveGState()
            context.addPath(broadRim); context.clip()
            glow(in: context, at: sample.position, radius: radius * 0.8, opacity: edge * 0.24)
            context.restoreGState()
            context.addPath(fineRim); context.clip()
            glow(in: context, at: sample.position, radius: radius * 0.7, opacity: edge * (dark ? 0.78 : 0.9))
        }
        context.restoreGState()
    }

    private func glow(in context: CGContext, at point: CGPoint, radius: CGFloat, opacity: CGFloat) {
        let components: [CGFloat] = [1, 1, 1, opacity, 1, 1, 1, opacity * 0.35, 1, 1, 1, 0]
        guard let gradient = CGGradient(colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: components,
                                        locations: [0, 0.45, 1], count: 3) else { return }
        context.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
    }
}

final class GlassPointerLightView: NSView {
    private var geometry: GlassLightGeometry?
    private var sample: GlassLightSample?
    private var hdrEnabled = true
    private var highlights: GlassHDRHighlights?
    private let onButton: Bool
    private var dark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    init(frame: CGRect, onButton: Bool = false) {
        self.onButton = onButton
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(path: CGPath, sample: GlassLightSample?, hdrEnabled: Bool = true) {
        guard let sample, sample.position.x.isFinite, sample.position.y.isFinite,
              sample.intensity.isFinite, sample.intensity > 0, !path.isEmpty else {
            clear()
            return
        }
        let box = path.boundingBoxOfPath
        let reach = GlassLightGeometry.lightRadius(in: box)
        guard box.insetBy(dx: -reach, dy: -reach).contains(sample.position) else {
            clear()
            return
        }
        let newPath = geometry?.path != path
        if newPath { geometry = GlassLightGeometry(path: path) }
        if newPath || self.sample != sample { needsDisplay = true }
        self.sample = sample
        self.hdrEnabled = hdrEnabled
        refreshHighlights()
    }

    func clear() {
        guard sample != nil else { return }
        sample = nil
        highlights?.clear()
        needsDisplay = true
    }

    private func refreshHighlights() {
        // Current headroom can be 1 until content actually requests EDR.
        // Use the destination display's capability and allow Core Animation
        // to adapt the tagged highlights as the available headroom changes.
        guard #available(macOS 26.0, *), let sample, hdrEnabled, let layer, let geometry,
              let screen = window?.screen, screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency else {
            highlights?.clear()
            return
        }
        if highlights == nil { highlights = GlassHDRHighlights() }
        highlights?.present(in: layer, geometry: geometry, sample: sample, dark: dark, onButton: onButton,
                            scale: window?.backingScaleFactor ?? screen.backingScaleFactor)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        geometry?.draw(sample: sample, dark: dark, in: context, onButton: onButton)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        center.removeObserver(self, name: NSWindow.didChangeScreenNotification, object: nil)
        if let window {
            center.addObserver(self, selector: #selector(screenChanged(_:)), name: NSWindow.didChangeScreenNotification,
                               object: window)
        }
        refreshHighlights()
    }

    @objc private func screenChanged(_ notification: Notification) { refreshHighlights() }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        refreshHighlights()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshHighlights()
        needsDisplay = true
    }
}
