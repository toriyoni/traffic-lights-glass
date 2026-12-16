import AppKit

/// A single, nonactivating surface for all three window controls. Geometry and
/// animation progress come from WindowOverlay, so the capsule and its controls
/// can never start independent reveal animations.
final class GlassGroupPanel: NSPanel {
    let buttonViews: [WindowAction: OverlayButtonView]
    private(set) var presentedCapsuleFrame: NSRect?
    private(set) var presentedButtonFrames: [WindowAction: NSRect] = [:]
    var shouldYieldMouse: ((CGPoint) -> Bool)?

    private let buttonContentView = GlassButtonContainerView(frame: .zero)
    private let pointerLightView = GlassPointerLightView(frame: .zero)
    var hdrHighlightsEnabled = true
    private var materialView: NSView?
    private var nativeLightMask: NativeLightMaskView?
    private var usesOpaqueMaterial = false
    private var presentedOutlinePath: CGPath?
    private var presentedNativeMaskFrames: [NSRect] = []

    init(actions: [WindowAction] = WindowAction.allCases) {
        buttonViews = Dictionary(uniqueKeysWithValues: actions.map {
            ($0, OverlayButtonView(action: $0))
        })
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none

        for view in buttonViews.values {
            buttonContentView.addSubview(view)
            view.interactionContains = { [weak buttonContentView, weak view] point in
                guard let buttonContentView, let view else { return false }
                return buttonContentView.action(at: view.convert(point, to: buttonContentView)) == view.action
            }
        }
        buttonContentView.buttons = buttonViews
        installMaterial()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(accessibilityAppearanceDidChange(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // The transparent canvas extends over the toolbar. Yield the next
        // click immediately, even before the tracker's next animation frame.
        if event.type == .mouseMoved, !ignoresMouseEvents {
            let point = convertPoint(toScreen: event.locationInWindow)
            if shouldYieldMouse?(point) == true ||
                GlassGroupLayout.hoveredAction(buttonFrames: presentedButtonFrames, pointer: point) == nil {
                ignoresMouseEvents = true
            }
        }
        super.sendEvent(event)
    }

    override func orderOut(_ sender: Any?) {
        // A window can disappear before the pointer's exit fade completes.
        pointerLightView.clear()
        for button in buttonViews.values { button.updatePointerLight(nil) }
        super.orderOut(sender)
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Only the transparent rendering margin may extend above the usable
        // screen. AppKit must not relocate the whole overlay on its first show;
        // GlassGroupLayout already positions the visible controls themselves.
        frameRect
    }

    // This panel deliberately never takes keyboard focus. AppKit otherwise
    // treats its NSGlassEffectView as inactive and suppresses the native rim
    // highlight, even while the window underneath is active. This appearance-
    // only AppKit hook keeps the system glass fully rendered without making
    // the panel key/main or drawing a replacement border. It is undocumented:
    // if AppKit stops consulting it, the normal inactive material remains.
    @objc(_hasActiveAppearance)
    private func glassHasActiveAppearance() -> Bool { true }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    /// All input rectangles use global AppKit coordinates (origin at the bottom
    /// left). The content view is deliberately not flipped; only each button's
    /// drawing coordinates are flipped.
    func present(
        buttonFrames: [WindowAction: NSRect],
        nativeButtonFrames: [NSRect],
        capsuleFrame: NSRect,
        progress: CGFloat,
        containerFrame: NSRect? = nil,
        capsulePath: CGPath? = nil,
        light: GlassLightSample? = nil
    ) {
        guard progress.isFinite, progress >= 0,
              Self.isValid(capsuleFrame), !buttonFrames.isEmpty else {
            presentedCapsuleFrame = nil
            presentedButtonFrames = [:]
            orderOut(nil)
            return
        }

        let visibleProgress = min(1, max(0, progress))
        if !isVisible { alphaValue = 0 }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let materialFrame = capsuleFrame
        let radius = min(capsuleFrame.width, capsuleFrame.height) / 2
        let outline = capsulePath ?? CGPath(roundedRect: capsuleFrame, cornerWidth: radius, cornerHeight: radius, transform: nil)
        // AppKit rounds top-level window frames. Resizing that window on every
        // animation frame shifts the visible center by up to a point, even when
        // the requested center is constant. Animate views in a stationary host.
        let hostFrame = containerFrame.flatMap { Self.isValid($0) ? $0 : nil } ?? capsuleFrame
        let integralHost = hostFrame.union(materialFrame)
            .insetBy(dx: -GlassGroupLayout.materialBleed, dy: -GlassGroupLayout.materialBleed).integral
        if frame != integralHost { setFrame(integralHost, display: false) }
        presentedCapsuleFrame = materialFrame
        presentedButtonFrames = buttonFrames
        // Keep both native rendering and input in a fixed canvas. Moving or
        // resizing a tight hosting view clips the glass rim at fractional pixels.
        let localFrame = CGRect(origin: .zero, size: frame.size)
        if materialView?.frame != localFrame { materialView?.frame = localFrame }
        var localTransform = CGAffineTransform(translationX: -frame.minX, y: -frame.minY)
        presentedOutlinePath = outline.copy(using: &localTransform)!
        updateMaterialOutline()
        if pointerLightView.frame != localFrame { pointerLightView.frame = localFrame }
        pointerLightView.update(path: presentedOutlinePath!, sample: light?.offsetBy(dx: -frame.minX, dy: -frame.minY),
                                hdrEnabled: hdrHighlightsEnabled)
        presentedNativeMaskFrames = nativeButtonFrames.filter(Self.isValid).map {
            $0.offsetBy(dx: -frame.minX, dy: -frame.minY)
        }
        if let nativeLightMask {
            nativeLightMask.outlinePath = presentedOutlinePath
            nativeLightMask.needsDisplay = true
            if nativeLightMask.frame != localFrame || nativeLightMask.buttonFrames != presentedNativeMaskFrames {
                nativeLightMask.frame = localFrame
                nativeLightMask.buttonFrames = presentedNativeMaskFrames
                nativeLightMask.needsDisplay = true
            }
        }
        layoutMaterialContent()

        var hasVisibleButton = false
        for (action, view) in buttonViews {
            guard let buttonFrame = buttonFrames[action], Self.isValid(buttonFrame) else {
                view.isHidden = true
                view.updatePointerLight(nil)
                view.resetInteractionState()
                continue
            }
            view.isHidden = false
            let local = buttonFrame.offsetBy(dx: -frame.minX, dy: -frame.minY)
            if view.frame != local { view.frame = local }
            let size = min(buttonFrame.width, buttonFrame.height)
            if view.controlSize != size { view.controlSize = size }
            view.updatePointerLight(light, hdrEnabled: hdrHighlightsEnabled)
            hasVisibleButton = true
        }

        guard hasVisibleButton else {
            CATransaction.commit()
            orderOut(nil)
            return
        }
        (materialView as? RoundedMaterialView)?.updateMask()
        buttonContentView.layoutSubtreeIfNeeded()
        CATransaction.commit()
        // Commit geometry before exposing the window. A zero-progress call
        // primes the hidden first frame exactly over the native small controls.
        contentView?.displayIfNeeded()
        CATransaction.flush()
        // One fade for the whole surface. Individual controls never cross-fade
        // independently or leave separate colored ghosts during expansion.
        if !isVisible { orderFrontRegardless() }
        alphaValue = min(1, visibleProgress * 4)
    }

    @objc private func accessibilityAppearanceDidChange(_ notification: Notification) {
        if Thread.isMainThread {
            refreshAccessibilityAppearance()
        } else {
            DispatchQueue.main.async { [weak self] in self?.refreshAccessibilityAppearance() }
        }
    }

    private func refreshAccessibilityAppearance() {
        let shouldBeOpaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if shouldBeOpaque != usesOpaqueMaterial { installMaterial() }
        materialView?.needsDisplay = true
        buttonViews.values.forEach { $0.needsDisplay = true }
    }

    private func installMaterial() {
        usesOpaqueMaterial = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        nativeLightMask = nil
        buttonContentView.removeFromSuperview()
        pointerLightView.removeFromSuperview()
        buttonContentView.translatesAutoresizingMaskIntoConstraints = true
        buttonContentView.autoresizingMask = [.width, .height]

        let surface: NSView
        if usesOpaqueMaterial {
            let opaque = OpaqueCapsuleView(frame: .zero)
            surface = opaque
        } else {
            surface = makeGlassMaterial()
        }
        surface.frame = NSRect(origin: .zero, size: frame.size)
        surface.autoresizingMask = []
        materialView = surface
        let container = NSView(frame: NSRect(origin: .zero, size: frame.size))
        if let nativeLightMask {
            nativeLightMask.frame = surface.frame
            nativeLightMask.buttonFrames = presentedNativeMaskFrames
            nativeLightMask.outlinePath = presentedOutlinePath
            container.addSubview(nativeLightMask)
        }
        container.addSubview(surface)
        pointerLightView.frame = container.bounds
        container.addSubview(pointerLightView)
        container.addSubview(buttonContentView)
        contentView = container
        layoutMaterialContent()
        // Accessibility can replace the material while the pointer is still
        // and the animation timer is stopped. Restore the visible outline now.
        updateMaterialOutline()
        (surface as? RoundedMaterialView)?.updateMask()
    }

    private func updateMaterialOutline() {
        guard let path = presentedOutlinePath else { return }
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), let glass = materialView as? MorphingGlassSurface {
            glass.updateGeometry(path: path)
        }
        #endif
        (materialView as? OpaqueCapsuleView)?.outlinePath = path
        (materialView as? RoundedMaterialView)?.outlinePath = path
    }

    private func layoutMaterialContent() {
        guard let materialView, !materialView.bounds.isEmpty else { return }
        // Both the native glass and fallback surfaces keep button content as a
        // sibling of the material, with exact frames and no implicit animation.
        if buttonContentView.translatesAutoresizingMaskIntoConstraints {
            buttonContentView.frame = materialView.bounds
        }
        materialView.layoutSubtreeIfNeeded()
    }

    private func makeGlassMaterial() -> NSView {
        // Native Liquid Glass requires the macOS 26 SDK (Xcode 26 / matching
        // Command Line Tools or newer). The compiler guard keeps ordinary older
        // Apple toolchains on the material fallback; runtime availability alone
        // cannot make an unknown SDK symbol compile.
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            let glass = MorphingGlassSurface()
            nativeLightMask = NativeLightMaskView(frame: .zero)
            return glass
        }
        #endif

        let material = RoundedMaterialView(frame: .zero)
        material.material = .popover
        material.blendingMode = .behindWindow
        material.state = .active
        return material
    }

    private static func isValid(_ rect: NSRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite
            && rect.width.isFinite && rect.height.isFinite
            && rect.width > 0 && rect.height > 0
    }
}

/// Input is continuous across visual gaps; drawing still uses separate circles.
private final class GlassButtonContainerView: NSView {
    var buttons: [WindowAction: OverlayButtonView] = [:]

    func action(at point: CGPoint) -> WindowAction? {
        let frames = buttons.filter { !$0.value.isHidden }.mapValues(\.frame)
        return GlassGroupLayout.hoveredAction(buttonFrames: frames, pointer: point)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard let action = action(at: local) else { return nil }
        return buttons[action]
    }
}

/// Cover only the original lights so the system glass samples a neutral
/// backdrop there. The glass still samples the surrounding title bar.
private final class NativeLightMaskView: NSView {
    var buttonFrames: [NSRect] = []
    var outlinePath: CGPath?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard !buttonFrames.isEmpty else { return }
        NSGraphicsContext.saveGraphicsState()
        if let outlinePath, let context = NSGraphicsContext.current?.cgContext {
            context.addPath(outlinePath)
            context.clip()
        }
        NSColor.windowBackgroundColor.setFill()
        for frame in buttonFrames {
            NSBezierPath(ovalIn: frame.insetBy(dx: -1, dy: -1)).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// Pre-Tahoe fallback, intentionally one rounded material rather than three
/// independently blurred windows. Native Liquid Glass is selected above on 26+.
private final class RoundedMaterialView: NSVisualEffectView {
    var outlinePath: CGPath? { didSet { updateMask() } }
    private let outlineMask = CAShapeLayer()

    func updateMask() {
        wantsLayer = true
        outlineMask.frame = bounds
        let radius = min(bounds.width, bounds.height) / 2
        outlineMask.path = outlinePath ?? CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        layer?.mask = outlineMask
    }

    override func layout() {
        super.layout()
        updateMask()
    }
}

private final class OpaqueCapsuleView: NSView {
    var outlinePath: CGPath? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let radius = min(bounds.width, bounds.height) / 2
        let capsule = outlinePath ?? CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
        context.addPath(capsule)
        context.setFillColor(NSColor.windowBackgroundColor.cgColor)
        context.fillPath()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            context.addPath(capsule)
            context.setStrokeColor(NSColor.labelColor.withAlphaComponent(0.5).cgColor)
            context.setLineWidth(1)
            context.strokePath()
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
