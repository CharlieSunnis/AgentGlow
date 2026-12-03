import AppKit
import Foundation

/// Subtle, click-through top-edge / notch ambient iris glow for Type-C external monitors,
/// Mac mini / Mac Studio, or open-lid workflows where MagSafe 3 isn't visible.
/// Strictly mirrors the exact calibrated MagSafe 3 emerald/amber color and two-phase optical fade.
final class EdgeIrisOverlayController: ObservableObject {
    @Published var enabled: Bool {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "agentiris.edgeIris.enabled")
            if enabled {
                rebuildWindows()
                updateDisplay()
            } else {
                teardownWindows()
            }
        }
    }

    private var windows: [NSWindow] = []
    private var glowViews: [EdgeIrisGlowView] = []
    private var screenObserver: NSObjectProtocol?
    private var currentColor: MagSafeColor = .system
    private var currentIntensity: CGFloat = 0.0
    private var isSuppressed: Bool = false

    init() {
        self.enabled = UserDefaults.standard.bool(forKey: "agentiris.edgeIris.enabled")
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self, self.enabled else { return }
            self.rebuildWindows()
            self.updateDisplay()
        }
        if enabled {
            DispatchQueue.main.async { [weak self] in
                self?.rebuildWindows()
                self?.updateDisplay()
            }
        }
    }

    deinit {
        if let obs = screenObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        teardownWindows()
    }

    func setSuppressed(_ suppressed: Bool) {
        guard isSuppressed != suppressed else { return }
        isSuppressed = suppressed
        updateDisplay()
    }

    func update(color: MagSafeColor, intensity: CGFloat) {
        currentColor = color
        currentIntensity = max(0.0, min(1.0, intensity))
        guard enabled else { return }
        if windows.isEmpty {
            rebuildWindows()
        }
        updateDisplay()
    }

    func stop() {
        teardownWindows()
    }

    private func rebuildWindows() {
        teardownWindows()
        guard enabled else { return }

        let stripHeight: CGFloat = 18
        for screen in NSScreen.screens {
            let f = screen.frame
            let hasNotch = screen.safeAreaInsets.top > 0
            let winFrame = NSRect(x: f.minX, y: f.maxY - stripHeight, width: f.width, height: stripHeight)

            let win = NSWindow(
                contentRect: winFrame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            win.isReleasedWhenClosed = false

            let view = EdgeIrisGlowView(frame: NSRect(origin: .zero, size: winFrame.size), hasNotch: hasNotch)
            win.contentView = view
            win.orderFrontRegardless()

            windows.append(win)
            glowViews.append(view)
        }
    }

    private func teardownWindows() {
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        windows.removeAll()
        glowViews.removeAll()
    }

    private func updateDisplay() {
        guard enabled else { return }
        let active = !isSuppressed && (currentColor == .green || currentColor == .orange) && currentIntensity > 0.01
        let effectiveIntensity = active ? currentIntensity : 0.0
        for (idx, view) in glowViews.enumerated() {
            view.ledColor = currentColor
            view.intensity = effectiveIntensity
            view.needsDisplay = true
            if idx < windows.count {
                windows[idx].alphaValue = active ? 1.0 : 0.0
            }
        }
    }
}

private final class EdgeIrisGlowView: NSView {
    var ledColor: MagSafeColor = .system
    var intensity: CGFloat = 0.0
    private let hasNotch: Bool

    init(frame: NSRect, hasNotch: Bool) {
        self.hasNotch = hasNotch
        super.init(frame: frame)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        self.hasNotch = false
        super.init(coder: coder)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard intensity > 0.01,
              ledColor == .green || ledColor == .orange,
              let ctx = NSGraphicsContext.current?.cgContext else {
            return
        }

        ctx.clear(bounds)
        let rgb: (CGFloat, CGFloat, CGFloat) = (ledColor == .green)
            ? (0.16, 0.89, 0.36)
            : (1.00, 0.54, 0.04)

        let cs = CGColorSpaceCreateDeviceRGB()
        let w = bounds.width
        let h = bounds.height
        let centerX = w / 2.0
        let span = hasNotch ? min(w * 0.42, 460.0) : min(w * 0.40, 480.0)
        let x0 = centerX - span / 2.0

        // Soft downward atmospheric halo (top of view is y = h in non-flipped AppKit coordinates)
        ctx.saveGState()
        let haloCenter = CGPoint(x: centerX, y: h)
        let haloRadius = span * 0.46
        if let grad = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.48 * intensity),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.16 * intensity),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.0)
            ] as CFArray,
            locations: [0.0, 0.38, 1.0]
        ) {
            ctx.translateBy(x: haloCenter.x, y: haloCenter.y)
            ctx.scaleBy(x: 1.0, y: h / max(1.0, haloRadius))
            ctx.drawRadialGradient(grad, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: haloRadius, options: [])
        }
        ctx.restoreGState()

        // Crisp 2.5pt tapered iris hairline right along the top screen edge
        let lineH: CGFloat = 2.6
        let lineRect = CGRect(x: x0, y: h - lineH, width: span, height: lineH)
        ctx.saveGState()
        ctx.clip(to: lineRect)
        if let hGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.0),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.92 * intensity),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1.0 * intensity),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.92 * intensity),
                CGColor(red: rgb.0, green: rgb.1, blue: rgb.2, alpha: 0.0)
            ] as CFArray,
            locations: [0.0, 0.24, 0.50, 0.76, 1.0]
        ) {
            ctx.drawLinearGradient(
                hGrad,
                start: CGPoint(x: x0, y: h),
                end: CGPoint(x: x0 + span, y: h),
                options: []
            )
        }
        ctx.restoreGState()
    }
}
