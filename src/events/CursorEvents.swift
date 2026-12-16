import Cocoa
import Carbon.HIToolbox.Events

class CursorEvents {
    private static var eventTap: CFMachPort!
    private static var shouldBeEnabled: Bool!
    private static var mouseDownTarget: AnyObject?
    private static var mouseDownInsideSearchField = false
    /// true once the tap has observed a leftMouseDown since the switcher showed (reset per gesture and on
    /// each show). A drag from another app started before the switcher showed, so its down was never seen —
    /// that is how `handleLeftMouseUp` recognizes a drop's up and yields it (see `DragAndDropResolver`).
    private static var sawLeftMouseDown = false
    static var deadZoneInitialPosition: CGPoint?
    static var isAllowedToMouseHover = true

    static func observe() {
        observe_()
    }

    static func toggle(_ enabled: Bool) {
        guard enabled != shouldBeEnabled else { return }
        shouldBeEnabled = enabled
        if !enabled {
            deadZoneInitialPosition = nil
        } else {
            sawLeftMouseDown = false // fresh session: a drag in flight when we show has no down we saw
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: enabled)
        }
    }

    static func reEnableTapIfNeeded() {
        guard let eventTap, shouldBeEnabled, !CGEvent.tapIsEnabled(tap: eventTap) else { return }
        CGEvent.tapEnable(tap: eventTap, enable: true)
        Logger.warning { "" }
    }

    private static func observe_() {
        let eventMask = [CGEventType.leftMouseDown, CGEventType.leftMouseUp, CGEventType.rightMouseDown, CGEventType.rightMouseUp, CGEventType.otherMouseDown, CGEventType.otherMouseUp, CGEventType.mouseMoved].reduce(CGEventMask(0), { $0 | (1 << $1.rawValue) })
        // CGEvent.tapCreate returns nil if ensureAccessibilityCheckboxIsChecked() didn't pass
        eventTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: eventMask,
            callback: handleEvent,
            userInfo: nil)
        if let eventTap {
            toggle(false)
            let runLoopSource = CFMachPortCreateRunLoopSource(nil, eventTap, 0)
            // we run on main-thread directly since all we do is check NSEvent and UI coordinates, which we must do on main-thread
            CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        } else {
            App.restart()
        }
    }

    private static let handleEvent: CGEventTapCallBack = { _, type, cgEvent, _ in
        switch type {
            case .leftMouseDown: return handleLeftMouseDown(cgEvent)
            case .leftMouseUp: return handleLeftMouseUp(cgEvent)
            case .rightMouseDown: return handleRightMouseDown(cgEvent)
            case .rightMouseUp: return handleRightMouseUp(cgEvent)
            case .otherMouseDown: return handleOtherMouseDown(cgEvent)
            case .otherMouseUp: return handleOtherMouseUp(cgEvent)
            case .mouseMoved: return handleMouseMoved(cgEvent)
            case .tapDisabledByUserInput, .tapDisabledByTimeout:
                if shouldBeEnabled { CGEvent.tapEnable(tap: eventTap!, enable: true) }
                return Unmanaged.passUnretained(cgEvent)
            default: return Unmanaged.passUnretained(cgEvent)
        }
    }

    private static func handleLeftMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        sawLeftMouseDown = true // this gesture's down is ours; its up is a click, not a foreign drop
        if TilesView.hasMarkedText() || ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        if isPointerInsideSearchField() {
            mouseDownInsideSearchField = true
            return Unmanaged.passUnretained(cgEvent)
        }
        mouseDownInsideSearchField = false
        guard isPointerInsideUi() else { return nil }
        mouseDownTarget = (findButtonUnderPointer() ?? findTileViewUnderPointer()) as AnyObject?
        return nil
    }

    private static func handleLeftMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        let sawDown = sawLeftMouseDown
        sawLeftMouseDown = false
        // a drag from another app ends with a leftMouseUp whose matching down we never saw (it happened
        // before the switcher showed). Don't swallow it, or the drop never concludes and the file stays
        // stuck on the cursor — whether released on a tile, the padding around the tiles, or outside the
        // panel. Let AppKit / the source app conclude the drop (see DragAndDropResolver).
        if DragAndDropResolver.passesThroughMouseUp(mouseDownWasSeen: sawDown) {
            return Unmanaged.passUnretained(cgEvent)
        }
        if TilesView.hasMarkedText() || ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        if mouseDownInsideSearchField || isPointerInsideSearchField() {
            mouseDownInsideSearchField = false
            return Unmanaged.passUnretained(cgEvent)
        }
        guard isPointerInsideUi() else {
            if mouseDownTarget == nil { App.hideUi() }
            mouseDownTarget = nil
            return nil
        }
        let downTarget = mouseDownTarget
        mouseDownTarget = nil
        if let button = findButtonUnderPointer(), button === downTarget {
            button.onClick()
            return nil
        }
        if let target = findTileViewUnderPointer(), target === downTarget {
            target.mouseUpCallback()
            return nil
        }
        // The dense grid covers the whole screen, so "outside the panel" no longer exists: a click that starts and
        // ends on empty space closes the switcher instead, like in Mission Control.
        if Appearance.denseGridActive && downTarget == nil && findButtonUnderPointer() == nil && findTileViewUnderPointer() == nil {
            App.hideUi()
        }
        return nil
    }

    private static func handleRightMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen || isPointerInsideUi() { return Unmanaged.passUnretained(cgEvent) }
        return nil
    }

    private static func handleRightMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen { return Unmanaged.passUnretained(cgEvent) }
        guard isPointerInsideUi() else { return nil }
        // Own fork: a right click on a tile of the dense grid opens the "pin to a slot" menu.
        if Appearance.denseGridActive, !isPointerInsideSearchField(), let window = findTileViewUnderPointer()?.window_, !window.isWindowlessApp {
            PinMenu.show(for: window)
            return nil
        }
        return Unmanaged.passUnretained(cgEvent)
    }

    /// must stay symmetric with `handleOtherMouseUp`: we always swallow the up (it's our close-window click),
    /// so letting the down through would leave WindowServer thinking the button is still held
    /// The dense grid is opened and closed by a mouse button bound in another tool (e.g. BetterTouchTool running
    /// `AltTab --toggle=0`). That tool only hears the button again if we let it through while the switcher is up.
    /// The middle button (number 2) stays ours: it closes the window under the pointer.
    private static func passesThroughToOtherTools(_ cgEvent: CGEvent) -> Bool {
        Appearance.denseGridActive && cgEvent.getIntegerValueField(.mouseEventButtonNumber) != 2
    }

    private static func handleOtherMouseDown(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen || passesThroughToOtherTools(cgEvent) { return Unmanaged.passUnretained(cgEvent) }
        return nil
    }

    private static func handleOtherMouseUp(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if ContextMenuEvents.isMenuOpen || passesThroughToOtherTools(cgEvent) { return Unmanaged.passUnretained(cgEvent) }
        if isPointerInsideUi(),
           cgEvent.getIntegerValueField(.mouseEventButtonNumber) == 2,
           let target = findTileViewUnderPointer(),
           let window = target.window_ {
            window.isWindowlessApp ? window.application.quit() : window.close()
        }
        return nil
    }

    private static func handleMouseMoved(_ cgEvent: CGEvent) -> Unmanaged<CGEvent>? {
        if isAllowedToReactToPointerMovement(cgEvent.location) {
            TilesView.thumbnailOverView.updateHover()
        }
        return Unmanaged.passUnretained(cgEvent)
    }

    static func resetDeadzone() {
        deadZoneInitialPosition = nil
        isAllowedToMouseHover = false
    }

    static func isAllowedToReactToPointerMovement(_ location: CGPoint) -> Bool {
        updateDeadzoneSituation(location)
        return isAllowedToMouseHover
    }

    private static func pointerLocationInWindow() -> NSPoint {
        TilesPanel.shared.mouseLocationOutsideOfEventStream
    }

    private static func isPointerInsideUi() -> Bool {
        TilesPanel.shared.contentLayoutRect.contains(pointerLocationInWindow())
    }

    private static func isPointerInsideSearchField() -> Bool {
        let searchField = TilesView.searchField
        if searchField.isHidden { return false }
        let point = searchField.convert(pointerLocationInWindow(), from: nil)
        return searchField.bounds.contains(point)
    }

    private static func pointerInOverlay() -> (TileOverView, NSPoint) {
        let overlay = TilesView.thumbnailOverView
        return (overlay, overlay.convert(pointerLocationInWindow(), from: nil))
    }

    private static func findButtonUnderPointer() -> TrafficLightButton? {
        let (overlay, point) = pointerInOverlay()
        return overlay.findButton(point)
    }

    private static func findTileViewUnderPointer() -> TileView? {
        let (overlay, point) = pointerInOverlay()
        return overlay.findTarget(point)
    }

    /// when using the trackpad, the user may swipe with a slight mistake. This will create a small cursor movement
    /// we ignore those, as they are not intended. Intended movements will be larger and not ignored
    private static func updateDeadzoneSituation(_ location: CGPoint) {
        guard let deadZoneInitialPosition else {
            deadZoneInitialPosition = location
            isAllowedToMouseHover = false
            return
        }
        let deltaX = location.x - deadZoneInitialPosition.x
        let deltaY = location.y - deadZoneInitialPosition.y
        if hypot(deltaX, deltaY) > 25 { isAllowedToMouseHover = true }
    }
}

/// Own fork: the menu behind a right click on a tile. Pins the window (by its top-left corner) or its whole app to a numbered
/// slot, or removes the pin. Slot 1 is the top-left tile. Choosing a slot that is already used moves that rule down.
final class PinMenu: NSObject {
    private static var current: PinMenu?
    private let window: Window

    private init(_ window: Window) { self.window = window }

    /// Opened on the next turn of the run loop: the right-click arrives inside an event-tap callback, which must not sit in a
    /// menu's tracking loop.
    static func show(for window: Window) {
        let menu = PinMenu(window)
        current = menu
        DispatchQueue.main.async { menu.popUp() }
    }

    private func popUp() {
        guard let view = TilesPanel.shared.contentView else { PinMenu.current = nil; return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let current = PinStore.slot(of: window)
        let header = NSMenuItem(title: (window.application.localizedName ?? "") + (current.map { "  —  固定中: \($0)番" } ?? ""), action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)
        menu.addItem(.separator())
        menu.addItem(submenuItem("このアプリを固定（全部の窓）", appWide: true))
        if let urlItem = urlSubmenuItem() { menu.addItem(urlItem) }
        if let groupItem = tabGroupSubmenuItem() { menu.addItem(groupItem) }
        menu.addItem(.separator())
        if current != nil {
            let unpin = NSMenuItem(title: "固定を解除", action: #selector(unpinWindow), keyEquivalent: "")
            unpin.target = self
            menu.addItem(unpin)
        }
        let prune = NSMenuItem(title: "窓が見つからない固定を整理（現在 \(PinStore.rules.count)件）", action: #selector(pruneStale), keyEquivalent: "")
        prune.target = self
        menu.addItem(prune)
        let point = view.convert(TilesPanel.shared.mouseLocationOutsideOfEventStream, from: nil)
        menu.popUp(positioning: nil, at: point, in: view)
        // Keep `self` alive while the menu runs; the actions have fired by the time popUp returns.
        PinMenu.current = nil
    }

    private func submenuItem(_ title: String, appWide: Bool) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let count = PinStore.rules.count
        let slots = min(9, max(1, PinStore.slot(of: window) == nil ? count + 1 : count))
        for slot in 1...slots {
            // one selector per kind: no value has to survive a round trip through the menu item
            let slotItem = NSMenuItem(title: "\(slot)番", action: appWide ? #selector(pickApp(_:)) : #selector(pickWindow(_:)), keyEquivalent: "")
            slotItem.target = self
            slotItem.tag = slot
            sub.addItem(slotItem)
        }
        item.submenu = sub
        return item
    }

    /// Chrome windows only: pin by a website the window has open in any tab. Lists the sites (host plus up to three path
    /// segments, so two Gmail accounts differ) of this window, then the slot.
    private func urlSubmenuItem() -> NSMenuItem? {
        guard window.application.bundleIdentifier == ChromeTabIndex.bundleId else { return nil }
        let item = NSMenuItem(title: "このChrome窓をURLで固定", action: nil, keyEquivalent: "")
        let sites = NSMenu()
        guard let urls = ChromeTabIndex.urls(of: window, in: ChromeTabIndex.snapshot) else {
            let none = NSMenuItem(title: ChromeTabIndex.snapshot.isEmpty ? "タブの情報を取得中（もう一度右クリック）" : "この窓のタブを特定できません", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sites.addItem(none)
            ChromeTabIndex.refreshIfStale(maxAge: 0)
            item.submenu = sites
            return item
        }
        var seen = Set<String>()
        let keys = urls.compactMap { BrowserSnapshot.siteKey($0) }.filter { seen.insert($0).inserted }.prefix(15)
        let count = PinStore.rules.count
        let slots = min(9, max(1, PinStore.slot(of: window) == nil ? count + 1 : count))
        for key in keys {
            let siteItem = NSMenuItem(title: key, action: nil, keyEquivalent: "")
            let slotMenu = NSMenu()
            for slot in 1...slots {
                slotMenu.addItem(actionItem("\(slot)番") { [window] in
                    let rule = PinRule(bundleId: ChromeTabIndex.bundleId, x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: key, urlContains: key)
                    PinStore.place(rule: rule, for: window, slot: slot)
                    App.refreshOpenUiImmediatelyAfterExternalEvent([])
                })
            }
            siteItem.submenu = slotMenu
            sites.addItem(siteItem)
        }
        if keys.isEmpty {
            let none = NSMenuItem(title: "固定に使えるURLがありません", action: nil, keyEquivalent: "")
            none.isEnabled = false
            sites.addItem(none)
        }
        item.submenu = sites
        return item
    }

    /// Chrome windows: pin by a named tab group the window has (any tab, not just the visible one). The groups come from the tab strip
    /// through the Accessibility API; the first right click after a change may need a second one while they are read.
    private func tabGroupSubmenuItem() -> NSMenuItem? {
        guard window.application.bundleIdentifier == ChromeTabIndex.bundleId else { return nil }
        let item = NSMenuItem(title: "このChrome窓をタブグループで固定", action: nil, keyEquivalent: "")
        let groupsMenu = NSMenu()
        let known = window.cgWindowId.flatMap { ChromeTabGroups.byWindow[$0] }
        let groups = known ?? BrowserSnapshot.tabGroupName(inTitle: window.title).map { [$0] } ?? []
        if known == nil { ChromeTabGroups.refreshIfStale(Windows.list, maxAge: 0) }
        let count = PinStore.rules.count
        let slots = min(9, max(1, PinStore.slot(of: window) == nil ? count + 1 : count))
        for name in groups {
            let groupItem = NSMenuItem(title: "グループ「\(name)」", action: nil, keyEquivalent: "")
            let slotMenu = NSMenu()
            for slot in 1...slots {
                slotMenu.addItem(actionItem("\(slot)番") { [window] in
                    let rule = PinRule(bundleId: ChromeTabIndex.bundleId, x: nil, y: nil, width: nil, height: nil, titleContains: nil,
                        name: "グループ: " + name, tabGroup: name)
                    PinStore.place(rule: rule, for: window, slot: slot)
                    App.refreshOpenUiImmediatelyAfterExternalEvent([])
                })
            }
            groupItem.submenu = slotMenu
            groupsMenu.addItem(groupItem)
        }
        if groups.isEmpty {
            let none = NSMenuItem(title: known == nil ? "グループを取得中（もう一度右クリック）" : "名前のあるタブグループがありません", action: nil, keyEquivalent: "")
            none.isEnabled = false
            groupsMenu.addItem(none)
        }
        item.submenu = groupsMenu
        return item
    }

    private var actions = [PinMenuAction]()

    private func actionItem(_ title: String, _ run: @escaping () -> Void) -> NSMenuItem {
        let action = PinMenuAction(run)
        actions.append(action)
        let item = NSMenuItem(title: title, action: #selector(PinMenuAction.fire), keyEquivalent: "")
        item.target = action
        return item
    }

    @objc private func pickWindow(_ sender: NSMenuItem) { place(slot: sender.tag, appWide: false) }
    @objc private func pickApp(_ sender: NSMenuItem) { place(slot: sender.tag, appWide: true) }

    private func place(slot: Int, appWide: Bool) {
        PinStore.place(window: window, slot: slot, appWide: appWide)
        App.refreshOpenUiImmediatelyAfterExternalEvent([])
    }

    @objc private func pruneStale() {
        PinStore.pruneUnmatched(Windows.list)
        App.refreshOpenUiImmediatelyAfterExternalEvent([])
    }

    @objc private func unpinWindow() {
        PinStore.unpin(window: window)
        App.refreshOpenUiImmediatelyAfterExternalEvent([])
    }
}

/// Runs a closure from a menu item (the menu keeps only a weak target, `PinMenu` keeps these alive while the menu is open).
final class PinMenuAction: NSObject {
    private let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}
