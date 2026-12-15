import Cocoa

class Appearance {
    // size
    static var resolvedSize = AppearanceSizePreference.medium
    static var hideThumbnails = Bool(false)
    static var windowPadding = CGFloat(1000)
    static var windowCornerRadius = CGFloat(1000)
    static var cellCornerRadius = CGFloat(1000)
    static var edgeInsetsSize = CGFloat(1000)
    static var maxWidthOnScreen = CGFloat(1000)
    static var maxTilesPerRow: Int?
    static var rowsCount = CGFloat(1000)
    static var iconSize = CGFloat(1000)
    static var fontHeight = CGFloat(3)
    static var font = NSFont.systemFont(ofSize: fontHeight)
    static var windowMinWidthInRow = CGFloat(1000)
    static var windowMaxWidthInRow = CGFloat(1000)

    // size: constants
    static var maxHeightOnScreen = CGFloat(0.95)
    static let expandedThumbnailsCoverage = CGFloat(0.99)
    static var interCellPadding = CGFloat(1)
    static let intraCellPadding = CGFloat(5)

    // Mission Control-like dense grid, part of the expanded thumbnails grid. Turn it off with:
    // defaults write com.lwouis.alt-tab-macos yunoDenseGrid -bool false
    static var usesDenseGrid: Bool { UserDefaults.standard.object(forKey: "yunoDenseGrid") as? Bool ?? true }
    static var denseGridActive = false
    // The dense grid hides the app icon and title row by default, like Mission Control. Bring them back with:
    // defaults write com.lwouis.alt-tab-macos yunoDenseHideTitles -bool false
    static var denseHidesTitles: Bool { denseGridActive && (UserDefaults.standard.object(forKey: "yunoDenseHideTitles") as? Bool ?? true) }
    static var denseRowsCount = CGFloat(4)
    static let appIconLabelSpacing = CGFloat(2)

    // theme
    static var fontColor = NSColor.red
    static var imagesShadowColor = NSColor.red // for icon, thumbnail and windowless images
    static var material = LegacyMaterial.ultraDark
    static var highlightBorderWidth = CGFloat(3)

    // theme: constants
    static var enablePanelShadow = true
    static var highlightFocusedBackgroundColor: NSColor { get { NSColor.systemAccentColor.withAlphaComponent(0.2) } }
    static var highlightHoveredBackgroundColor: NSColor { get { NSColor.systemAccentColor.withAlphaComponent(0.1) } }
    static var highlightFocusedBorderColor: NSColor { get { NSColor.systemAccentColor } }
    static var highlightHoveredBorderColor: NSColor { get { NSColor.systemAccentColor.withAlphaComponent(0.7) } }
    static var searchMatchHighlightColor: NSColor { get { NSColor.systemYellow.withAlphaComponent(0.5) } }
    static var searchMatchForegroundColor: NSColor { get { NSColor(calibratedWhite: 0.12, alpha: 1) } }

    private static var currentStyle: AppearanceStylePreference { Preferences.effectiveAppearanceStyle(SwitcherSession.activeShortcutIndex) }
    private static var currentSize: AppearanceSizePreference { Preferences.effectiveAppearanceSize(SwitcherSession.activeShortcutIndex) }
    static var currentTheme: AppearanceThemePreference {
        let theme = Preferences.effectiveAppearanceTheme(SwitcherSession.activeShortcutIndex)
        return theme == .system ? NSAppearance.current.getThemeName() : theme
    }

    static func update() {
        updateSize()
        updateTheme()
    }

    private static func updateSize() {
        let isHorizontalScreen = NSScreen.preferred.isHorizontal()
        // `.auto` is a Pro-only size and gets downgraded to `.medium`, so the dense grid takes over every size
        // but `.small`: it picks its own row count to fit the windows instead of relying on the size setting.
        let isHorizontalThumbnails = currentStyle == .thumbnails && isHorizontalScreen
        let visibleFrame = NSScreen.preferred.visibleFrame
        denseGridActive = isHorizontalThumbnails && usesDenseGrid && currentSize != .small
        let usesExpandedThumbnailGrid = isHorizontalThumbnails &&
            (currentSize == .large || currentSize == .auto || denseGridActive)
        // The dense grid covers the whole visible area of the screen in use, like Mission Control.
        let coverage = denseGridActive ? CGFloat(1) : expandedThumbnailsCoverage
        maxWidthOnScreen = usesExpandedThumbnailGrid
            ? coverage
            : AppearanceTestable.comfortableWidth(NSScreen.preferred.physicalSize().map { $0.width })
        maxHeightOnScreen = usesExpandedThumbnailGrid ? coverage : 0.95
        // The dense grid has no column cap: tiles flow until the row is full, like Mission Control.
        maxTilesPerRow = usesExpandedThumbnailGrid && !denseGridActive
            ? AppearanceTestable.expandedThumbnailColumns(visibleFrame.width / visibleFrame.height)
            : nil
        let sizeToApply: AppearanceSizePreference = currentSize == .auto ? .large : currentSize
        resolvedSize = sizeToApply
        applyConcreteSize(sizeToApply, isHorizontalScreen)
        updateFont()
    }

    static func applySize(_ size: AppearanceSizePreference) {
        let isHorizontalScreen = NSScreen.preferred.isHorizontal()
        resolvedSize = size
        applyConcreteSize(size, isHorizontalScreen)
        updateFont()
    }

    /// Dense grid: the tile height is one `rows`-th of the panel, so more rows means smaller, more numerous tiles.
    static func applyDenseRows(_ rows: CGFloat) {
        denseRowsCount = rows
        applySize(.large)
    }

    private static func applyConcreteSize(_ size: AppearanceSizePreference, _ isHorizontalScreen: Bool) {
        if currentStyle == .appIcons {
            appIconsSize(size)
        } else if currentStyle == .titles {
            titlesSize(isHorizontalScreen, size)
        } else {
            thumbnailsSize(isHorizontalScreen, size)
        }
    }

    private static func updateTheme() {
        highlightBorderWidth = currentStyle == .titles ? 2 : 3
        if currentTheme == .dark {
            darkTheme()
        } else {
            lightTheme()
        }
        // for Liquid Glass, we don't want a shadow around the panel
        if #available(macOS 26.0, *), currentStyle == .appIcons && LiquidGlass.canUsePrivateLook {
            enablePanelShadow = false
        } else {
            enablePanelShadow = true
        }
    }

    private static func thumbnailsSize(_ isHorizontalScreen: Bool, _ size: AppearanceSizePreference) {
        hideThumbnails = false
        windowPadding = 18
        windowCornerRadius = 23
        cellCornerRadius = 10
        edgeInsetsSize = 12
        if #available(macOS 26.0, *) {
            windowPadding = 28
            windowCornerRadius = 43
            cellCornerRadius = 18
        }
        switch size {
            case .small:
                rowsCount = isHorizontalScreen ? 5 : 8
                iconSize = 16
                fontHeight = 13
            case .medium:
                rowsCount = isHorizontalScreen ? 4 : 7
                iconSize = 26
                fontHeight = 14
            case .large, .auto:
                rowsCount = isHorizontalScreen ? 3 : 6
                iconSize = 28
                fontHeight = 16
        }
        interCellPadding = 1
        if denseGridActive {
            let metrics = AppearanceTestable.denseGridMetrics(denseRowsCount)
            rowsCount = denseRowsCount
            windowPadding = metrics.windowPadding
            windowCornerRadius = 18
            cellCornerRadius = 8
            edgeInsetsSize = metrics.edgeInsets
            interCellPadding = metrics.cellGap
            iconSize = metrics.iconSize
            fontHeight = metrics.fontHeight
        }
        let visibleFrame = NSScreen.preferred.visibleFrame
        let tilesPanelRatio = (visibleFrame.width * maxWidthOnScreen) / (visibleFrame.height * maxHeightOnScreen)
        (windowMinWidthInRow, windowMaxWidthInRow) = AppearanceTestable.goodValuesForThumbnailsWidthMinMax(tilesPanelRatio, rowsCount)
        // The row cap must also influence tile sizing. Without this, relaxing the cap from four to five
        // leaves landscape thumbnails wide enough that only four fit, even though the grid permits five.
        if let maxTilesPerRow {
            // Keep a small allowance for rounded tile widths and the padding before, between, and after them.
            windowMaxWidthInRow = min(windowMaxWidthInRow, 0.98 / CGFloat(maxTilesPerRow))
        }
    }

    private static func appIconsSize(_ size: AppearanceSizePreference) {
        hideThumbnails = true
        windowPadding = 25
        windowCornerRadius = 23
        cellCornerRadius = 10
        edgeInsetsSize = 5
        if #available(macOS 26.0, *) {
            edgeInsetsSize = 6
        }
        windowMinWidthInRow = 0.04
        windowMaxWidthInRow = 0.3
        rowsCount = 1
        switch size {
            case .small:
                iconSize = 70
                fontHeight = 13
                if #available(macOS 26.0, *) {
                    windowCornerRadius = 50
                    cellCornerRadius = 24
                }
            case .medium:
                iconSize = 110
                fontHeight = 14
                if #available(macOS 26.0, *) {
                    windowCornerRadius = 55
                    cellCornerRadius = 35
                }
            case .large, .auto:
                windowPadding = 28
                iconSize = 150
                fontHeight = 16
                if #available(macOS 26.0, *) {
                    windowCornerRadius = 75
                    cellCornerRadius = 45
                }
        }
    }

    private static func titlesSize(_ isHorizontalScreen: Bool, _ size: AppearanceSizePreference) {
        hideThumbnails = true
        windowPadding = 18
        windowCornerRadius = 23
        cellCornerRadius = 10
        edgeInsetsSize = 7
        windowMinWidthInRow = 0.6
        windowMaxWidthInRow = 0.9
        rowsCount = 1
        switch size {
            case .small:
                iconSize = 18
                fontHeight = 13
            case .medium:
                iconSize = 24
                fontHeight = 14
            case .large, .auto:
                iconSize = 30
                fontHeight = 16
        }
    }

    private static func updateFont() {
        if #available(macOS 26.0, *) {
            font = NSFont.systemFont(ofSize: fontHeight, weight: currentStyle == .appIcons ? .semibold : .medium)
        } else {
            font = NSFont.systemFont(ofSize: fontHeight)
        }
    }

    private static func lightTheme() {
        fontColor = .black.withAlphaComponent(0.8)
        imagesShadowColor = .gray.withAlphaComponent(0.8)
        material = LegacyMaterial.mediumLight
    }

    private static func darkTheme() {
        fontColor = .white.withAlphaComponent(0.85)
        imagesShadowColor = .gray.withAlphaComponent(0.8)
        material = LegacyMaterial.dark
    }
}

/// The only `NSVisualEffectView.Material` values that pin light or dark explicitly. Deprecated in
/// 10.14 in favour of semantic materials, which we can't use: those follow the view's
/// `NSAppearance`, whereas our theme comes from the user's own preference (see `updateTheme`).
/// Referenced by rawValue because naming the cases trips `SWIFT_TREAT_WARNINGS_AS_ERRORS`.
enum LegacyMaterial {
    static let dark = NSVisualEffectView.Material(rawValue: 2)!
    static let mediumLight = NSVisualEffectView.Material(rawValue: 8)!
    static let ultraDark = NSVisualEffectView.Material(rawValue: 9)!
}
