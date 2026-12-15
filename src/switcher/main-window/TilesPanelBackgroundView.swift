protocol EffectView: NSView {
    func updateAppearance()
    /// Where `TilesView` places its content (scroll view, search field, empty-state label).
    /// For `NSVisualEffectView` that's the view itself; for `NSGlassEffectView` it's `contentView`,
    /// the only place Apple guarantees rendering for embedded views.
    var hostView: NSView { get }
}

@available(macOS 26.0, *)
extension NSGlassEffectView: EffectView {
    func updateAppearance() {
        cornerRadius = Appearance.windowCornerRadius
    }

    var hostView: NSView { contentView! }
}

class FrostedGlassEffectView: NSVisualEffectView, EffectView {
    var hostView: NSView { self }

    convenience init() {
        self.init(frame: .zero)
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        updateAppearance()
    }

    func updateAppearance() {
        material = Appearance.material
        updateRoundedCorners(Appearance.windowCornerRadius)
    }

    /// using layer!.cornerRadius works but the corners are aliased; this custom approach gives smooth rounded corners
    /// see https://stackoverflow.com/a/29386935/2249756
    private func updateRoundedCorners(_ cornerRadius: CGFloat) {
        if cornerRadius == 0 {
            maskImage = nil
        } else {
            let edgeLength = 2.0 * cornerRadius + 1.0
            let mask = NSImage(size: NSSize(width: edgeLength, height: edgeLength), flipped: false) { rect in
                let bezierPath = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
                NSColor.black.set()
                bezierPath.fill()
                return true
            }
            mask.capInsets = NSEdgeInsets(top: cornerRadius, left: cornerRadius, bottom: cornerRadius, right: cornerRadius)
            mask.resizingMode = .stretch
            maskImage = mask
        }
    }
}

/// The App Icons style uses the private `set_variant:` on `NSGlassEffectView` to get the macOS
/// Cmd-Tab-like clear glass look. `style = .clear` alone renders nearly fully transparent, so the
/// variant is what makes the panel visible. Lives here as a free helper (no NSGlassEffectView subclass).
enum LiquidGlass {
    private static let setVariantSelector = NSSelectorFromString("set_variant:")
    private typealias SetVariantFn = @convention(c) (AnyObject, Selector, Int) -> Void

    static let canUsePrivateLook: Bool = {
        if #available(macOS 26.0, *) {
            return class_getInstanceMethod(object_getClass(NSGlassEffectView()), setVariantSelector) != nil
        }
        return false
    }()

    @available(macOS 26.0, *)
    static func applyClearVariant(_ view: NSGlassEffectView) {
        guard let method = class_getInstanceMethod(object_getClass(view), setVariantSelector) else { return }
        let f = unsafeBitCast(method_getImplementation(method), to: SetVariantFn.self)
        f(view, setVariantSelector, 3)
    }
}

enum EffectViewKind {
    case frosted
    case liquidGlassRegular
    case liquidGlassClear
    /// The dense grid's own backdrop: no glass, so no frame line or blur, just the wallpaper laid in by `TilesView`.
    case wallpaperBackdrop
}

/// A bare view with square corners. The glass views draw a rim light along their edge; a screen-wide panel
/// doesn't want one.
final class WallpaperBackdropView: NSView, EffectView {
    var hostView: NSView { self }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer!.backgroundColor = NSColor.black.cgColor
        layer!.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func updateAppearance() {
        layer?.cornerRadius = 0
    }
}

func requiredEffectViewKind() -> EffectViewKind {
    if Appearance.denseGridActive && WallpaperBackgroundView.isEnabled && WallpaperBackgroundView.canProvideWallpaper(for: NSScreen.preferred) {
        return .wallpaperBackdrop
    }
    if #available(macOS 26.0, *) {
        if Preferences.effectiveAppearanceStyle(SwitcherSession.activeShortcutIndex) == .appIcons,
           LiquidGlass.canUsePrivateLook {
            return .liquidGlassClear
        }
        return .liquidGlassRegular
    }
    return .frosted
}

@available(macOS 26.0, *)
private func makeGlassEffectView(clear: Bool) -> NSGlassEffectView {
    let glass = NSGlassEffectView()
    glass.style = clear ? .clear : .regular
    if clear {
        LiquidGlass.applyClearVariant(glass)
    }
    // NSGlassEffectView only renders views embedded in `contentView`; this single host holds the
    // scroll view, search field and empty-state label so they all sit inside the glass.
    glass.contentView = NSView()
    glass.updateAppearance()
    // without this, there are weird shadows around the corners (most visible with .regular glass)
    glass.wantsLayer = true
    glass.layer!.masksToBounds = true
    return glass
}

func makeEffectView(for kind: EffectViewKind) -> EffectView {
    if #available(macOS 26.0, *) {
        switch kind {
            case .wallpaperBackdrop:
                return WallpaperBackdropView(frame: .zero)
            case .liquidGlassClear:
                return makeGlassEffectView(clear: true)
            case .liquidGlassRegular:
                if Preferences.effectiveAppearanceStyle(SwitcherSession.activeShortcutIndex) == .appIcons {
                    Logger.error {
                        let os = ProcessInfo.processInfo.operatingSystemVersion
                        return "Private API set_variant is no longer available. macOS version: \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)"
                    }
                }
                return makeGlassEffectView(clear: false)
            case .frosted:
                break
        }
    }
    if kind == .wallpaperBackdrop { return WallpaperBackdropView(frame: .zero) }
    return FrostedGlassEffectView()
}

/// Mission Control-like backdrop for the dense grid: the screen's own wallpaper, dimmed, laid over whatever
/// the panel's glass would blur. Switch it off with:
/// defaults write com.lwouis.alt-tab-macos yunoDenseWallpaper -bool false
/// and change the darkness (0...1, default 0.3) with:
/// defaults write com.lwouis.alt-tab-macos yunoDenseWallpaperDim -float 0.3
final class WallpaperBackgroundView: NSView {
    private static var cache: (key: String, image: CGImage)?
    private let dimLayer = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer!.masksToBounds = true
        layer!.contentsGravity = .resizeAspectFill
        dimLayer.backgroundColor = NSColor.black.cgColor
        layer!.addSublayer(dimLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        dimLayer.frame = bounds
    }

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: "yunoDenseWallpaper") as? Bool ?? true }

    static var dimAmount: CGFloat {
        CGFloat(max(0, min(1, UserDefaults.standard.object(forKey: "yunoDenseWallpaperDim") as? Double ?? 0.3)))
    }

    /// Puts the wallpaper of `screen` behind everything in `host`, aligned with the real desktop. Does nothing (and
    /// removes any previous one) when the wallpaper can't be read, e.g. a folder of rotating pictures.
    static func update(in host: NSView, existing: WallpaperBackgroundView?, screen: NSScreen) -> WallpaperBackgroundView? {
        guard let image = wallpaperImage(for: screen) else {
            existing?.removeFromSuperview()
            return nil
        }
        let view = existing ?? WallpaperBackgroundView(frame: .zero)
        if view.superview !== host {
            host.addSubview(view, positioned: .below, relativeTo: nil)
        }
        view.frame = AppearanceTestable.wallpaperFrame(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
        view.layer!.contents = image
        view.dimLayer.opacity = Float(dimAmount)
        view.needsLayout = true
        return view
    }

    /// Cheap check used to pick the backdrop kind: there is a single picture to show for this screen.
    static func canProvideWallpaper(for screen: NSScreen) -> Bool {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { return false }
        return !url.hasDirectoryPath && FileManager.default.isReadableFile(atPath: url.path)
    }

    private static func wallpaperImage(for screen: NSScreen) -> CGImage? {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen),
              !url.hasDirectoryPath,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let maxPixels = Int(max(screen.frame.width, screen.frame.height) * screen.backingScaleFactor)
        let key = "\(url.path)@\(maxPixels)"
        if let cached = cache, cached.key == key { return cached.image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        cache = (key, image)
        return image
    }
}
