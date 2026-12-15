import AppKit
import QuartzCore

/// A single half-float radial texture shared by all window controls. Only
/// position, scale, opacity and the two contour masks change during hover.
@MainActor
final class GlassHDRHighlights {
    private let clip = CALayer()
    private let contour = CAShapeLayer()
    private let spot = CALayer()
    private let rim = CALayer()
    private let rimMask = CAShapeLayer()
    private let reflection = CALayer()

    @available(macOS 26.0, *)
    static let texture: CGImage? = {
        let peak: CGFloat = 1.9
        let flags = CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            | CGImageAlphaInfo.premultipliedLast.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.extendedLinearSRGB),
              let bitmap = CGContext(data: nil, width: 160, height: 160, bitsPerComponent: 16,
                                     bytesPerRow: 0, space: space, bitmapInfo: flags) else { return nil }
        // Sample (1 - r²)⁴ once. The slope flattens at the light source
        // and at the cutoff, so the widened light has no visible hard knee.
        let segments = 32
        var stops: [CGFloat] = []
        for index in 0...segments {
            let r = CGFloat(index) / CGFloat(segments)
            let taper = 1 - r * r
            let squared = taper * taper
            stops.append(contentsOf: [peak, peak, peak, squared * squared])
        }
        guard let gradient = CGGradient(colorSpace: space, colorComponents: stops,
                                        locations: nil, count: segments + 1) else { return nil }
        let center = CGPoint(x: 80, y: 80)
        bitmap.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                                  endCenter: center, endRadius: 80, options: [])
        guard let image = bitmap.makeImage() else { return nil }
        return CGImageCreateCopyWithContentHeadroom(Float(peak), image)
    }()

    init() {
        clip.mask = contour
        rimMask.fillColor = nil
        rimMask.strokeColor = NSColor.white.cgColor
        rimMask.lineWidth = 3
        rim.mask = rimMask
        clip.addSublayer(spot)
        clip.addSublayer(rim)
        rim.addSublayer(reflection)
    }

    @available(macOS 26.0, *)
    func present(in parent: CALayer, geometry: GlassLightGeometry, sample: GlassLightSample,
                 dark: Bool, onButton: Bool, scale: CGFloat) {
        guard let texture = Self.texture else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if clip.superlayer !== parent {
            for layer in [spot, reflection] {
                layer.contentsFormat = .RGBA16Float
                layer.contents = texture
                layer.contentsHeadroom = CGFloat(texture.contentHeadroom)
                layer.preferredDynamicRange = .high
            }
            parent.addSublayer(clip)
        }
        clip.frame = parent.bounds
        rim.frame = clip.bounds
        for mask in [contour, rimMask] {
            mask.frame = clip.bounds
            mask.contentsScale = scale
            if mask.path != geometry.path { mask.path = geometry.path }
        }
        let strength = min(1, sample.intensity)
        // The texture spans both sides of the pointer. Match the full reach
        // of the SDR glow and its offscreen culling on buttons and capsule.
        let diameter = geometry.lightRadius * 2
        let center = sample.position
        // Colored glass needs a gentler hotspot to leave the tint visible.
        // The specular core is deliberately stronger on white title bars.
        let gain: CGFloat = onButton ? (dark ? 0.15 : 0.24) : (dark ? 0.28 : 0.55)
        spot.bounds.size = CGSize(width: diameter, height: diameter)
        spot.position = center
        spot.opacity = Float(gain * strength)
        let edge = geometry.edgeStrength(at: center)
        reflection.bounds.size = spot.bounds.size
        reflection.position = center
        reflection.opacity = Float((dark ? 0.52 : 0.82) * edge * strength)
    }

    func clear() {
        guard clip.superlayer != nil else { return }
        // No visible EDR content or refresh timer while the pointer is away.
        clip.removeFromSuperlayer()
    }
}
