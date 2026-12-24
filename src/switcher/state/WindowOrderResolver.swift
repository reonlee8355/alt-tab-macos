import Foundation

/// Decides the display order of windows in the switcher. When a search query is active, ranks by
/// match-then-relevance; otherwise applies the user's chosen order (recently-focused / recently-created
/// / alphabetical / by-space), after pushing any "show at the end" buckets (windowless / hidden /
/// minimized) to the back, with a stable `lastFocusOrder` tiebreak. Pure kernel — mirrors the original
/// `Windows.sort` closure term-for-term.
///
/// `OrderWindow` bundles the canonical `WindowState` + `ApplicationState` for a window with its
/// **query-derived** search rank (`searchMatches` / `searchRelevance`) — that bundling earns its
/// keep because `OrderWindow`s are precomputed once per window and read repeatedly during sort.
/// The other config knobs are plain labeled params with defaults.

enum OrderSortType: Equatable { case recentlyFocused, recentlyCreated, alphabetical, space }

/// A window's data + its app's data + its (query-dependent) search rank, for ordering.
struct OrderWindow: Equatable {
    let state: WindowState
    let app: ApplicationState
    let searchMatches: Bool       // Search.matches (only meaningful when search is active)
    let searchRelevance: Double   // Search.relevance
}

struct ApplicationRepresentativeCandidate: Equatable {
    let id: String
    let isCurrentAttention: Bool
    let isLastAttention: Bool
    let isMainWindow: Bool
    let lastFocusOrder: Int
    let creationOrder: Int
}

enum ApplicationRepresentativeResolver {
    static func pick(_ candidates: [ApplicationRepresentativeCandidate], stableId: String?) -> String? {
        guard !candidates.isEmpty else { return nil }
        if let current = best(candidates.filter { $0.isCurrentAttention }) { return current.id }
        if let stableId, candidates.contains(where: { $0.id == stableId }) { return stableId }
        if let attended = best(candidates.filter { $0.isLastAttention }) { return attended.id }
        if let main = best(candidates.filter { $0.isMainWindow }) { return main.id }
        return best(candidates)?.id
    }

    private static func best(_ candidates: [ApplicationRepresentativeCandidate])
        -> ApplicationRepresentativeCandidate? {
        candidates.min {
            if $0.lastFocusOrder != $1.lastFocusOrder { return $0.lastFocusOrder < $1.lastFocusOrder }
            if $0.creationOrder != $1.creationOrder { return $0.creationOrder > $1.creationOrder }
            return $0.id < $1.id
        }
    }
}

enum WindowOrderResolver {
    /// Strict-weak-ordering "should `a` sort before `b`?", mirroring the original `Windows.sort` closure.
    static func isOrderedBefore(_ a: OrderWindow, _ b: OrderWindow,
                                searchActive: Bool = false,
                                windowlessAtEnd: Bool = false,   // showWindowlessApps == .showAtTheEnd
                                hiddenAtEnd: Bool = false,       // showHiddenWindows == .showAtTheEnd
                                minimizedAtEnd: Bool = false,    // showMinimizedWindows == .showAtTheEnd
                                sortType: OrderSortType = .recentlyFocused) -> Bool {
        if searchActive {
            if a.searchMatches != b.searchMatches { return a.searchMatches }
            if a.searchRelevance != b.searchRelevance { return a.searchRelevance > b.searchRelevance }
            return a.state.lastFocusOrder < b.state.lastFocusOrder
        }
        // separate buckets for these window types (pushed to the end)
        if windowlessAtEnd && a.state.isWindowlessApp != b.state.isWindowlessApp { return b.state.isWindowlessApp }
        if hiddenAtEnd && a.app.isHidden != b.app.isHidden { return b.app.isHidden }
        if minimizedAtEnd && a.state.isMinimized != b.state.isMinimized { return b.state.isMinimized }
        // sort within each bucket
        if sortType == .recentlyFocused { return a.state.lastFocusOrder < b.state.lastFocusOrder }
        if sortType == .recentlyCreated { return b.state.creationOrder < a.state.creationOrder }
        var order = ComparisonResult.orderedSame
        if sortType == .alphabetical {
            order = compareByAppNameThenTitle(a, b)
        }
        if sortType == .space {
            if a.state.isOnAllSpaces && b.state.isOnAllSpaces {
                order = .orderedSame
            } else if a.state.isOnAllSpaces {
                order = .orderedAscending
            } else if b.state.isOnAllSpaces {
                order = .orderedDescending
            } else if let s0 = a.state.spaceIndexes.first, let s1 = b.state.spaceIndexes.first {
                order = intOrder(s0, s1)
            }
            if order == .orderedSame {
                order = compareByAppNameThenTitle(a, b)
            }
        }
        if order == .orderedSame {
            order = intOrder(a.state.lastFocusOrder, b.state.lastFocusOrder)
        }
        return order == .orderedAscending
    }

    static func compareByAppNameThenTitle(_ a: OrderWindow, _ b: OrderWindow) -> ComparisonResult {
        let order = (a.app.localizedName ?? "").localizedStandardCompare(b.app.localizedName ?? "")
        if order == .orderedSame {
            return a.state.title.localizedStandardCompare(b.state.title)
        }
        return order
    }

    private static func intOrder(_ a: Int, _ b: Int) -> ComparisonResult {
        a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }
}

// MARK: - Pinned windows (own fork)

/// A user-defined slot. Windows that match a rule are lifted to the front of the grid, in rule order, so a window
/// you use every day always sits in the same place. A rule needs an app (`bundleId`) and at least one of the other
/// facts; every fact it carries has to match. `x`/`y`/`width`/`height` (each optional) are screen coordinates in points (top-left origin,
/// the same space as the Accessibility API), which a window that was placed by hand keeps across an app restart —
/// unlike a window id, which does not.
struct PinRule: Codable, Equatable {
    var bundleId: String
    var x: Double?
    var y: Double?
    var width: Double?
    var height: Double?
    var titleContains: String?
    var name: String?
    /// The rule is about the app, not one window: every window of the app matches (a single-window app, wherever it sits).
    var appWide: Bool? = nil
    /// A browser window matches when any of its tabs has a URL containing this text (needs the tab index, see `ChromeTabIndex`).
    var urlContains: String? = nil
    /// A browser window matches when it has a tab group with exactly this name (read from the tab strip, see `ChromeTabGroups`).
    var tabGroup: String? = nil

    /// Whether the rule says anything about where the window is (any of the four numbers).
    var hasPlace: Bool { x != nil || y != nil || width != nil || height != nil }
}

struct PinCandidate: Equatable {
    var bundleId: String?
    var title: String
    var position: CGPoint?
    var size: CGSize?
    /// URLs of every tab of the window, real ones (see `PinResolver.realURL`). Empty when unknown or not a browser window.
    var urls: [String] = []
    /// Names of the named tab groups the window has (any tab, visible or not). Empty when unknown.
    var tabGroups: [String] = []
}

enum PinResolver {
    /// How far a window may sit from the stored frame and still count as the same window (points). Chrome and
    /// macOS round and snap frames by a few points.
    static let frameTolerance: Double = 12

    static func matches(_ rule: PinRule, _ c: PinCandidate) -> Bool {
        guard let bundleId = c.bundleId, bundleId == rule.bundleId else { return false }
        if rule.appWide == true { return true }
        // Every number the rule carries has to match; a rule may carry only the corner (x, y) and let the size float.
        if rule.hasPlace {
            let t = frameTolerance
            if let rx = rule.x { guard let p = c.position, abs(Double(p.x) - rx) <= t else { return false } }
            if let ry = rule.y { guard let p = c.position, abs(Double(p.y) - ry) <= t else { return false } }
            if let rw = rule.width { guard let s = c.size, abs(Double(s.width) - rw) <= t else { return false } }
            if let rh = rule.height { guard let s = c.size, abs(Double(s.height) - rh) <= t else { return false } }
        }
        if let needle = rule.titleContains, !needle.isEmpty,
           !c.title.localizedCaseInsensitiveContains(needle) { return false }
        if let needle = rule.urlContains, !needle.isEmpty,
           !c.urls.contains(where: { $0.localizedCaseInsensitiveContains(needle) }) { return false }
        if let group = rule.tabGroup, !group.isEmpty, !c.tabGroups.contains(group) { return false }
        return rule.hasPlace || !(rule.titleContains ?? "").isEmpty || !(rule.urlContains ?? "").isEmpty || !(rule.tabGroup ?? "").isEmpty
    }

    /// The new order of `candidates` as indices into the input: windows matching rule 0 first, then rule 1, …;
    /// everything else keeps its relative order behind them. A window is placed by the first rule it matches.
    static func pinnedFirst(_ candidates: [PinCandidate], rules: [PinRule]) -> [Int] {
        guard !rules.isEmpty else { return Array(candidates.indices) }
        var taken = Set<Int>()
        var result = [Int]()
        for rule in rules {
            for (i, c) in candidates.enumerated() where !taken.contains(i) && matches(rule, c) {
                taken.insert(i)
                result.append(i)
            }
        }
        for i in candidates.indices where !taken.contains(i) { result.append(i) }
        return result
    }

    /// The 1-based slot a tile gets when it is dropped in front of the displayed tile at `dropBefore` (`tiles.count` = after the last).
    /// `ruleIndices[i]` is the index, in the FULL rule list, of the rule that claims displayed tile `i` (nil = not pinned); `dragged` is the
    /// tile being moved. The tile goes right behind the last rule that has a tile in front of the drop point, so rules without a tile on
    /// this screen (another monitor, a window that is closed) are stepped over instead of miscounted. The dragged tile's own rule is
    /// removed first (see `placing`), which shifts the rules behind it down by one.
    static func dropSlot(ruleIndices: [Int?], dropBefore: Int, dragged: Int) -> Int {
        let draggedRule = ruleIndices.indices.contains(dragged) ? ruleIndices[dragged] : nil
        var last: Int?
        for i in 0..<min(max(dropBefore, 0), ruleIndices.count) where i != dragged {
            if let r = ruleIndices[i], r != draggedRule { last = max(last ?? r, r) }
        }
        guard let last else { return 1 }
        if let d = draggedRule, d < last { return last + 1 }
        return last + 2
    }

    /// Whether an app-wide rule pins `bundleId`. Such an app keeps its tile (an icon) even while it has no window.
    static func pinsWholeApp(_ bundleId: String?, in rules: [PinRule]) -> Bool {
        guard let bundleId else { return false }
        return rules.contains { $0.appWide == true && $0.bundleId == bundleId }
    }

    /// Index of the first rule that claims `candidate` (the rule that decides where that window sits now).
    static func firstMatchIndex(_ candidate: PinCandidate, in rules: [PinRule]) -> Int? {
        rules.firstIndex { matches($0, candidate) }
    }

    /// `rules` with `rule` at 1-based `slot` (clamped to the end). The rule at `replacingIndex` is removed first, so moving a
    /// window that is already pinned reorders the list instead of leaving a second copy behind.
    static func placing(_ rule: PinRule, slot: Int, in rules: [PinRule], replacingIndex: Int?) -> [PinRule] {
        var all = rules
        if let i = replacingIndex, all.indices.contains(i) { all.remove(at: i) }
        all.insert(rule, at: min(max(slot - 1, 0), all.count))
        return all
    }
}

// MARK: - Browser tab index (own fork)

/// One browser window as the browser itself reports it: frame (left, top, right, bottom), the active tab's title and every tab's URL.
struct BrowserWindowSnapshot: Equatable {
    var bounds: [Double]
    var activeTitle: String
    var urls: [String]
}

enum BrowserSnapshot {
    /// Parses the text the snapshot script prints: windows separated by RS (30), fields by US (31) —
    /// left, top, right, bottom, active-tab title, then one field per tab URL.
    static func parse(_ text: String) -> [BrowserWindowSnapshot] {
        text.split(separator: "\u{1E}", omittingEmptySubsequences: true).compactMap { row in
            let f = row.trimmingCharacters(in: .newlines).components(separatedBy: "\u{1F}")
            guard f.count >= 5 else { return nil }
            let b = f[0..<4].compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard b.count == 4 else { return nil }
            return BrowserWindowSnapshot(bounds: b, activeTitle: f[4], urls: f[5...].map { realURL($0) })
        }
    }

    /// Which snapshot window is the one at `position`/`size` showing `title`. Frames tell windows apart; the active tab's title
    /// settles two windows that sit exactly on top of each other. Anything still ambiguous is no match (never a guess).
    static func match(position: CGPoint, size: CGSize, title: String, in snapshots: [BrowserWindowSnapshot], tolerance: Double = 8) -> Int? {
        let frame = [Double(position.x), Double(position.y), Double(position.x + size.width), Double(position.y + size.height)]
        let byFrame = snapshots.indices.filter { i in
            zip(frame, snapshots[i].bounds).allSatisfy { abs($0 - $1) <= tolerance }
        }
        if byFrame.count == 1 { return byFrame[0] }
        let byTitle = byFrame.filter { !snapshots[$0].activeTitle.isEmpty && title.contains(snapshots[$0].activeTitle) }
        return byTitle.count == 1 ? byTitle[0] : nil
    }

    /// Restored tabs (Tab Session Manager, tab suspenders) sit behind a placeholder page whose address carries the real one in a
    /// `url=` / `uri=` parameter, sometimes wrapped twice. Returns the real address, cut to 500 characters.
    static func realURL(_ raw: String) -> String {
        var url = raw
        for _ in 0..<4 {
            guard url.hasPrefix("chrome-extension://"), let inner = parameter(in: url) else { break }
            url = inner
        }
        return String(url.prefix(500))
    }

    private static func parameter(in url: String) -> String? {
        let keys = ["uri=", "url="]
        var best: Range<String.Index>?
        for key in keys {
            for marker in ["?", "#", "&"] {
                if let r = url.range(of: marker + key), best == nil || r.lowerBound < best!.lowerBound { best = r }
            }
            if best != nil { break }   // `uri=` wins over `url=` when both exist
        }
        guard let found = best else { return nil }
        var value = String(url[found.upperBound...])
        for stop in ["&ttl=", "&pos=", "&favIconUrl=", "&state=", "&title="] {
            if let r = value.range(of: stop) { value = String(value[..<r.lowerBound]) }
        }
        if value.contains("%3A") || value.contains("%2F") { value = value.removingPercentEncoding ?? value }
        return value.isEmpty ? nil : value
    }

    /// The tab group the window's visible tab belongs to, read from the title Chrome gives the window
    /// (`… - Ike グループの一部 - Google Chrome`). Nil for a tab outside any group and for the unnamed group
    /// (`… - 名前のないグループの一部 - …`), which cannot tell windows apart.
    static func tabGroupName(inTitle title: String) -> String? {
        let suffix = "グループの一部"
        for part in title.components(separatedBy: " - ") where part.hasSuffix(suffix) {
            let name = part.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            if name.isEmpty || name == "名前のない" { return nil }
            return name
        }
        return nil
    }

    /// The group name in the accessibility title of a tab-strip group header
    /// (` グループ「1」 - 21 個のタブ • …` → `1`). Nil for the unnamed group (` 名前のないグループ - 17 個のタブ • …`) and for anything else.
    static func tabGroupName(inAxTitle title: String) -> String? {
        guard let open = title.range(of: "グループ「"), let close = title.range(of: "」 - ", range: open.upperBound..<title.endIndex) else { return nil }
        let name = String(title[open.upperBound..<close.lowerBound])
        guard !name.isEmpty, title[close.upperBound...].contains("個のタブ") else { return nil }
        return name
    }

    /// The text a title carries when a tab of group `name` is showing; what a "tab group" pin rule looks for.
    static func tabGroupMarker(_ name: String) -> String { name + " グループの一部" }

    /// A short key to pin by: host plus up to three path segments of an `http(s)` address (no query, no fragment).
    /// `https://mail.google.com/mail/u/0/#inbox` → `mail.google.com/mail/u/0`.
    static func siteKey(_ url: String) -> String? {
        guard let comps = URLComponents(string: url), let scheme = comps.scheme, scheme.hasPrefix("http"),
              let host = comps.host, !host.isEmpty else { return nil }
        let segments = comps.path.split(separator: "/").prefix(3)
        return ([host] + segments.map(String.init)).joined(separator: "/")
    }
}
