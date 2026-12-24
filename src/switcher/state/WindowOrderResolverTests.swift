import XCTest

/// Pins the switcher's window display order: `WindowOrderResolver.isOrderedBefore`. Each test builds
/// two `OrderWindow`s (a `WindowState` snapshot + `ApplicationState` + the query-derived search
/// rank) differing in one fact and asserts the comparator's answer under the right knobs. Pure data
/// in, `Bool` out.
///
/// Groups: A search ranking · B show-at-the-end buckets · C recentlyFocused · D recentlyCreated ·
/// E alphabetical · F space · G tiebreak/symmetry.
final class WindowOrderResolverTests: XCTestCase {

    private func w(searchMatches: Bool = false, searchRelevance: Double = 0,
                   isWindowlessApp: Bool = false, isHidden: Bool = false, isMinimized: Bool = false,
                   isOnAllSpaces: Bool = false, spaceIndexes: [Int] = [],
                   lastFocusOrder: Int = 0, creationOrder: Int = 0,
                   appName: String = "App", windowTitle: String = "Title") -> OrderWindow {
        let state = WindowState(id: "w", isPhantom: false, isWindowlessApp: isWindowlessApp,
                                isFullscreen: false, isMinimized: isMinimized, isTabbed: false,
                                isOnAllSpaces: isOnAllSpaces, spaceIds: [], spaceIndexes: spaceIndexes,
                                lastFocusOrder: lastFocusOrder, creationOrder: creationOrder, title: windowTitle)
        let app = ApplicationState(pid: 0, bundleIdentifier: nil, localizedName: appName, isHidden: isHidden)
        return OrderWindow(state: state, app: app, searchMatches: searchMatches, searchRelevance: searchRelevance)
    }

    // MARK: - A. Search ranking

    func testSearchMatchedSortsBeforeUnmatched() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(searchMatches: true), w(searchMatches: false),
                                                          searchActive: true))
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(searchMatches: false), w(searchMatches: true),
                                                           searchActive: true))
    }

    func testSearchHigherRelevanceSortsFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(searchMatches: true, searchRelevance: 2),
                                                          w(searchMatches: true, searchRelevance: 1),
                                                          searchActive: true))
    }

    func testSearchEqualRelevanceTiebreaksByLastFocusOrder() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(searchMatches: true, searchRelevance: 1, lastFocusOrder: 0),
                                                          w(searchMatches: true, searchRelevance: 1, lastFocusOrder: 1),
                                                          searchActive: true))
    }

    // MARK: - B. Show-at-the-end buckets

    func testWindowlessPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: true), w(isWindowlessApp: false),
                                                           windowlessAtEnd: true))
    }

    func testRealWindowBeforeWindowlessWhenConfigured() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: false), w(isWindowlessApp: true),
                                                          windowlessAtEnd: true))
    }

    func testWindowlessNotSeparatedWhenFlagOff() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isWindowlessApp: true, lastFocusOrder: 0),
                                                          w(isWindowlessApp: false, lastFocusOrder: 1),
                                                          windowlessAtEnd: false, sortType: .recentlyFocused))
    }

    func testHiddenPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isHidden: true), w(isHidden: false),
                                                           hiddenAtEnd: true))
    }

    func testMinimizedPushedToEndWhenConfigured() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isMinimized: true), w(isMinimized: false),
                                                           minimizedAtEnd: true))
    }

    // MARK: - C. Recently focused

    func testRecentlyFocusedLowerOrderFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(lastFocusOrder: 0), w(lastFocusOrder: 5),
                                                          sortType: .recentlyFocused))
    }

    // MARK: - D. Recently created

    func testRecentlyCreatedHigherCreationOrderFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(creationOrder: 5), w(creationOrder: 2),
                                                          sortType: .recentlyCreated))
    }

    // MARK: - E. Alphabetical

    func testAlphabeticalByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(appName: "Aaa"), w(appName: "Bbb"),
                                                          sortType: .alphabetical))
    }

    func testAlphabeticalTitleBreaksTieWithinSameApp() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(appName: "Same", windowTitle: "Alpha"),
                                                          w(appName: "Same", windowTitle: "Beta"),
                                                          sortType: .alphabetical))
    }

    func testAlphabeticalTiebreaksByLastFocusOrder() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(lastFocusOrder: 0, appName: "Same", windowTitle: "Same"),
                                                          w(lastFocusOrder: 1, appName: "Same", windowTitle: "Same"),
                                                          sortType: .alphabetical))
    }

    // MARK: - F. Space

    func testSpaceAllSpacesWindowsFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true),
                                                          w(isOnAllSpaces: false, spaceIndexes: [0]),
                                                          sortType: .space))
    }

    func testSpaceLowerSpaceIndexFirst() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(spaceIndexes: [0]), w(spaceIndexes: [2]),
                                                          sortType: .space))
    }

    func testSpaceTiebreaksByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(spaceIndexes: [1], appName: "Aaa"),
                                                          w(spaceIndexes: [1], appName: "Bbb"),
                                                          sortType: .space))
    }

    /// Both windows on all spaces → no space-index ordering, fall through to alphabetical tiebreak.
    func testSpaceBothOnAllSpacesTiebreaksByAppName() {
        XCTAssertTrue(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true, appName: "Aaa"),
                                                          w(isOnAllSpaces: true, appName: "Bbb"),
                                                          sortType: .space))
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: true, appName: "Bbb"),
                                                           w(isOnAllSpaces: true, appName: "Aaa"),
                                                           sortType: .space))
    }

    /// Symmetric to `testSpaceAllSpacesWindowsFirst`: when only `b` is on all spaces, `a` sorts
    /// AFTER `b` (b first). The existing test covers only the "a on all spaces" side of the
    /// branch — this pins the mirrored case so the comparator can't silently regress to
    /// asymmetric behavior (which would break strict-weak-ordering and `Array.sort`).
    func testSpaceOnlyBOnAllSpacesSortsBFirst() {
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(w(isOnAllSpaces: false, spaceIndexes: [0]),
                                                           w(isOnAllSpaces: true),
                                                           sortType: .space))
    }

    // MARK: - G. Tiebreak / symmetry

    func testEqualWindowsAreNotOrderedBeforeEachOther() {
        let a = w(lastFocusOrder: 3)
        XCTAssertFalse(WindowOrderResolver.isOrderedBefore(a, a, sortType: .recentlyFocused))
    }
}

final class ApplicationRepresentativeResolverTests: XCTestCase {
    private func c(_ id: String, current: Bool = false, attended: Bool = false,
                   main: Bool = false, focus: Int = 0, creation: Int = 0)
        -> ApplicationRepresentativeCandidate {
        ApplicationRepresentativeCandidate(id: id, isCurrentAttention: current,
            isLastAttention: attended, isMainWindow: main, lastFocusOrder: focus,
            creationOrder: creation)
    }

    func testCurrentAttentionWinsEveryFallback() {
        let candidates = [c("main", main: true, focus: 0), c("current", current: true, focus: 9)]
        XCTAssertEqual(ApplicationRepresentativeResolver.pick(candidates, stableId: "main"), "current")
    }

    func testStableRepresentativeWinsWhileStillEligible() {
        let candidates = [c("stable", focus: 8), c("attended", attended: true, focus: 0)]
        XCTAssertEqual(ApplicationRepresentativeResolver.pick(candidates, stableId: "stable"), "stable")
    }

    func testLastConfirmedAttentionWinsBeforeAxMain() {
        let candidates = [c("main", main: true, focus: 0), c("attended", attended: true, focus: 7)]
        XCTAssertEqual(ApplicationRepresentativeResolver.pick(candidates, stableId: nil), "attended")
    }

    func testAxMainIsColdStartFallback() {
        let candidates = [c("mru", focus: 0), c("main", main: true, focus: 5)]
        XCTAssertEqual(ApplicationRepresentativeResolver.pick(candidates, stableId: nil), "main")
    }

    func testMruAndCreationBreakFallbackTiesDeterministically() {
        XCTAssertEqual(ApplicationRepresentativeResolver.pick([
            c("old", focus: 2, creation: 1), c("new", focus: 1, creation: 1),
        ], stableId: nil), "new")
        XCTAssertEqual(ApplicationRepresentativeResolver.pick([
            c("old", focus: 1, creation: 1), c("new", focus: 1, creation: 2),
        ], stableId: nil), "new")
    }

    func testIneligibleStableRepresentativeDoesNotBlockReplacement() {
        XCTAssertEqual(ApplicationRepresentativeResolver.pick([c("available")], stableId: "filtered"),
            "available")
    }
}

/// Pins the own-fork "pinned windows" order: `PinResolver`. Pure data in, index order out.
final class PinResolverTests: XCTestCase {
    private let chrome = "com.google.Chrome"
    private let left = PinRule(bundleId: "com.google.Chrome", x: 0, y: 30, width: 1280, height: 1410, titleContains: nil, name: "left", appWide: nil)
    private let right = PinRule(bundleId: "com.google.Chrome", x: 1280, y: 30, width: 1280, height: 1410, titleContains: nil, name: "right", appWide: nil)

    private func c(_ bundle: String? = "com.google.Chrome", title: String = "", at p: CGPoint? = nil, _ s: CGSize? = nil) -> PinCandidate {
        PinCandidate(bundleId: bundle, title: title, position: p, size: s)
    }
    private let leftFrame = (CGPoint(x: 0, y: 30), CGSize(width: 1280, height: 1410))
    private let rightFrame = (CGPoint(x: 1280, y: 30), CGSize(width: 1280, height: 1410))

    func testNoRulesKeepsOrder() {
        XCTAssertEqual(PinResolver.pinnedFirst([c(), c(), c()], rules: []), [0, 1, 2])
    }

    func testPinnedWindowsGoFirstInRuleOrder() {
        let list = [c(at: CGPoint(x: 300, y: 80), CGSize(width: 900, height: 700)),
                    c(at: rightFrame.0, rightFrame.1),
                    c("com.apple.finder", at: leftFrame.0, leftFrame.1),
                    c(at: leftFrame.0, leftFrame.1)]
        // rule order wins over the incoming order; the other app's window at the same place does not match
        XCTAssertEqual(PinResolver.pinnedFirst(list, rules: [left, right]), [3, 1, 0, 2])
    }

    func testFrameToleranceAndMismatch() {
        let near = c(at: CGPoint(x: 6, y: 35), CGSize(width: 1275, height: 1415))
        let far = c(at: CGPoint(x: 40, y: 30), CGSize(width: 1280, height: 1410))
        XCTAssertTrue(PinResolver.matches(left, near))
        XCTAssertFalse(PinResolver.matches(left, far))
    }

    func testTitleRuleAndEmptyRuleNeverMatchEverything() {
        let t = PinRule(bundleId: chrome, x: nil, y: nil, width: nil, height: nil, titleContains: "gmail", name: nil, appWide: nil)
        XCTAssertTrue(PinResolver.matches(t, c(title: "Inbox - Foo@Gmail.com")))
        XCTAssertFalse(PinResolver.matches(t, c(title: "Drive")))
        let empty = PinRule(bundleId: chrome, x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, appWide: nil)
        XCTAssertFalse(PinResolver.matches(empty, c(title: "anything")))
    }

    func testCornerOnlyRuleLetsTheSizeFloat() {
        let corner = PinRule(bundleId: chrome, x: 0, y: 30, width: nil, height: nil, titleContains: nil, name: nil, appWide: nil)
        XCTAssertTrue(PinResolver.matches(corner, c(at: CGPoint(x: 0, y: 30), CGSize(width: 1505, height: 1410))))
        XCTAssertTrue(PinResolver.matches(corner, c(at: CGPoint(x: 0, y: 30), CGSize(width: 1280, height: 1410))))
        XCTAssertFalse(PinResolver.matches(corner, c(at: CGPoint(x: 1280, y: 30), CGSize(width: 1280, height: 1410))))
        XCTAssertFalse(PinResolver.matches(corner, c()))   // no geometry known: not a match
    }

    func testAppWideRuleMatchesAnyWindowOfTheApp() {
        let app = PinRule(bundleId: "com.anthropic.claudefordesktop", x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, appWide: true)
        XCTAssertTrue(PinResolver.matches(app, c("com.anthropic.claudefordesktop", title: "x", at: CGPoint(x: 5, y: 5), CGSize(width: 10, height: 10))))
        XCTAssertTrue(PinResolver.matches(app, c("com.anthropic.claudefordesktop")))
        XCTAssertFalse(PinResolver.matches(app, c(chrome)))
    }

    func testPlacingMovesAnExistingRuleInsteadOfDuplicating() {
        let app = PinRule(bundleId: "a", x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, appWide: true)
        // [left, right] -> move left to slot 2 -> [right, left]
        XCTAssertEqual(PinResolver.placing(left, slot: 2, in: [left, right], replacingIndex: 0), [right, left])
        // a new rule goes in at the slot and pushes the others down
        XCTAssertEqual(PinResolver.placing(app, slot: 1, in: [left, right], replacingIndex: nil), [app, left, right])
        // a slot past the end appends; a slot below 1 becomes 1
        XCTAssertEqual(PinResolver.placing(app, slot: 9, in: [left], replacingIndex: nil), [left, app])
        XCTAssertEqual(PinResolver.placing(app, slot: 0, in: [left], replacingIndex: nil), [app, left])
    }

    func testDropSlot() {
        // tiles: A B C D (rules 0..3), then two unpinned windows
        let rules: [Int?] = [0, 1, 2, 3, nil, nil]
        // an unpinned tile (4) dropped in front of C (index 2) becomes slot 3; behind D (index 4 = after the last pinned) appends
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 2, dragged: 4), 3)
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 4, dragged: 5), 5)
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 6, dragged: 4), 5)
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 0, dragged: 5), 1)
        // a pinned tile moved up / down: its own rule does not count
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 1, dragged: 3), 2)   // D in front of B
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 4, dragged: 0), 4)   // A behind D
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: rules, dropBefore: 2, dragged: 2), 3)   // dropped where it is: same slot
        // two tiles on one rule count once
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: [0, 1, 1, 2, nil], dropBefore: 3, dragged: 4), 3)
        // rules that have no tile here (other monitor, closed window) still hold their numbers: rules 0, 1 and 3 are hidden
        let hidden: [Int?] = [2, 4, 5, nil]
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: hidden, dropBefore: 1, dragged: 3), 4)   // unpinned, behind rule 2
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: hidden, dropBefore: 0, dragged: 3), 1)   // unpinned, in front of everything
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: hidden, dropBefore: 3, dragged: 0), 6)   // rule 2 moved behind rule 5 (all 6 rules, 0-based 2 -> 5)
        XCTAssertEqual(PinResolver.dropSlot(ruleIndices: hidden, dropBefore: 2, dragged: 2), 6)   // rule 5 dropped where it is, behind rule 4: stays last
    }

    func testPinsWholeAppOnlyForAppWideRules() {
        let app = PinRule(bundleId: "com.example.app", x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, appWide: true)
        XCTAssertTrue(PinResolver.pinsWholeApp("com.example.app", in: [left, app]))
        XCTAssertFalse(PinResolver.pinsWholeApp(chrome, in: [left, app]))   // pinned by place, not as an app
        XCTAssertFalse(PinResolver.pinsWholeApp("com.example.other", in: [left, app]))
        XCTAssertFalse(PinResolver.pinsWholeApp(nil, in: [left, app]))
        // the windowless tile has no place or size, yet sits in the slot of the app-wide rule
        let windowless = PinCandidate(bundleId: "com.example.app", title: "App", position: nil, size: nil)
        XCTAssertEqual(PinResolver.pinnedFirst([c(title: "x"), windowless], rules: [app]), [1, 0])
    }

    func testFirstMatchIndex() {
        let list = [left, right]
        XCTAssertEqual(PinResolver.firstMatchIndex(c(at: rightFrame.0, rightFrame.1), in: list), 1)
        XCTAssertNil(PinResolver.firstMatchIndex(c(), in: list))
    }

    func testAWindowIsPlacedByTheFirstRuleOnly() {
        let both = PinRule(bundleId: chrome, x: nil, y: nil, width: nil, height: nil, titleContains: "mail", name: nil, appWide: nil)
        let list = [c(title: "mail", at: rightFrame.0, rightFrame.1), c(title: "x", at: leftFrame.0, leftFrame.1)]
        XCTAssertEqual(PinResolver.pinnedFirst(list, rules: [both, right, left]), [0, 1])
    }

    func testRuleCodableRoundTrip() throws {
        let data = try JSONEncoder().encode([left, right])
        XCTAssertEqual(try JSONDecoder().decode([PinRule].self, from: data), [left, right])
    }
}

/// Pins the own-fork browser tab index: snapshot parsing, window matching, placeholder-URL unwrapping, URL rules.
final class BrowserSnapshotTests: XCTestCase {
    private let us = "\u{1F}", rs = "\u{1E}"

    func testParseReadsBoundsTitleAndUrls() {
        let text = "0\(us)30\(us)1280\(us)1440\(us)Inbox\(us)https://mail.google.com/mail/u/0/#inbox\(us)https://example.com/\(rs)" +
                   "1280\(us)30\(us)2560\(us)1440\(us)Cal\(us)https://calendar.google.com/\(rs)"
        let wins = BrowserSnapshot.parse(text)
        XCTAssertEqual(wins.count, 2)
        XCTAssertEqual(wins[0].bounds, [0, 30, 1280, 1440])
        XCTAssertEqual(wins[0].activeTitle, "Inbox")
        XCTAssertEqual(wins[0].urls, ["https://mail.google.com/mail/u/0/#inbox", "https://example.com/"])
        XCTAssertEqual(wins[1].urls, ["https://calendar.google.com/"])
    }

    func testParseIgnoresGarbageAndEmpty() {
        XCTAssertEqual(BrowserSnapshot.parse(""), [])
        XCTAssertEqual(BrowserSnapshot.parse("a\(us)b\(rs)"), [])
    }

    func testMatchByFrameThenByTitleAndNeverGuesses() {
        let a = BrowserWindowSnapshot(bounds: [0, 30, 1280, 1440], activeTitle: "Inbox", urls: [])
        let b = BrowserWindowSnapshot(bounds: [418, 1479, 2128, 2552], activeTitle: "Admin", urls: [])
        let c = BrowserWindowSnapshot(bounds: [418, 1479, 2128, 2552], activeTitle: "New Tab", urls: [])
        let snaps = [a, b, c]
        XCTAssertEqual(BrowserSnapshot.match(position: CGPoint(x: 2, y: 30), size: CGSize(width: 1278, height: 1410), title: "x", in: snaps), 0)
        // two windows on top of each other: the active tab's title decides
        XCTAssertEqual(BrowserSnapshot.match(position: CGPoint(x: 418, y: 1479), size: CGSize(width: 1710, height: 1073), title: "Admin - Google Chrome", in: snaps), 1)
        XCTAssertEqual(BrowserSnapshot.match(position: CGPoint(x: 418, y: 1479), size: CGSize(width: 1710, height: 1073), title: "New Tab - Google Chrome", in: snaps), 2)
        // still ambiguous (neither title) or no frame match: no answer
        XCTAssertNil(BrowserSnapshot.match(position: CGPoint(x: 418, y: 1479), size: CGSize(width: 1710, height: 1073), title: "Other", in: snaps))
        XCTAssertNil(BrowserSnapshot.match(position: CGPoint(x: 900, y: 900), size: CGSize(width: 100, height: 100), title: "Inbox", in: snaps))
    }

    func testRealURLUnwrapsSuspendedAndReplacedPlaceholders() {
        let suspended = "chrome-extension://noogafoofpebimajpfpamcfhoaifemoa/suspended.html#ttl=Foo&pos=380&uri=https://example.com/a?x=1&y=2"
        XCTAssertEqual(BrowserSnapshot.realURL(suspended), "https://example.com/a?x=1&y=2")
        let replaced = "chrome-extension://iaiomicjabeggjcfkbimgmglanimpnae/replaced/index.html?state=redirect&title=T&url=chrome-extension%3A%2F%2Fnoogafoofpebimajpfpamcfhoaifemoa%2Fsuspended.html%23ttl%3DInstagram%26pos%3D0%26uri%3Dhttps%3A%2F%2Fwww.instagram.com%2Fx%2F&favIconUrl=data%3Aimage%2Fpng%3Bbase64%2CAAAA"
        XCTAssertEqual(BrowserSnapshot.realURL(replaced), "https://www.instagram.com/x/")
        XCTAssertEqual(BrowserSnapshot.realURL("https://a.example/?url=https://b.example/"), "https://a.example/?url=https://b.example/")
        XCTAssertEqual(BrowserSnapshot.realURL("chrome-extension://x/nothing.html"), "chrome-extension://x/nothing.html")
        XCTAssertLessThanOrEqual(BrowserSnapshot.realURL("https://a.example/" + String(repeating: "x", count: 900)).count, 500)
    }

    func testTabGroupNameFromTitle() {
        XCTAssertEqual(BrowserSnapshot.tabGroupName(inTitle: "スクリプト – Home Assistant - Ike グループの一部 - Google Chrome"), "Ike")
        XCTAssertEqual(BrowserSnapshot.tabGroupName(inTitle: "Inbox - Gmail - Mail 窓 グループの一部 - メモリを大量に使用 - 858 MB - Google Chrome"), "Mail 窓")
        XCTAssertNil(BrowserSnapshot.tabGroupName(inTitle: "Google カレンダー - 名前のないグループの一部 - Google Chrome"))
        XCTAssertNil(BrowserSnapshot.tabGroupName(inTitle: "Instagram - Google Chrome"))
        XCTAssertEqual(BrowserSnapshot.tabGroupMarker("Ike"), "Ike グループの一部")
    }

    func testGroupNameFromAxHeaderTitle() {
        XCTAssertEqual(BrowserSnapshot.tabGroupName(inAxTitle: " グループ「1」 - 21 個のタブ •  Inbox (2) - Mail"), "1")
        XCTAssertEqual(BrowserSnapshot.tabGroupName(inAxTitle: "グループ「Ike 」」 - 3 個のタブ • x"), "Ike 」")
        XCTAssertNil(BrowserSnapshot.tabGroupName(inAxTitle: " 名前のないグループ - 17 個のタブ •  Some page"))
        XCTAssertNil(BrowserSnapshot.tabGroupName(inAxTitle: "グループ「」 - 3 個のタブ"))
        XCTAssertNil(BrowserSnapshot.tabGroupName(inAxTitle: "Inbox - 1 グループの一部"))
    }

    func testTabGroupRuleNeedsAnExactGroupName() {
        let rule = PinRule(bundleId: "com.google.Chrome", x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, tabGroup: "1")
        var c = PinCandidate(bundleId: "com.google.Chrome", title: "t", position: nil, size: nil)
        XCTAssertFalse(PinResolver.matches(rule, c))   // unknown groups: no match, never "everything"
        c.tabGroups = ["11", "Ike"]
        XCTAssertFalse(PinResolver.matches(rule, c))   // exact name, not a substring
        c.tabGroups = ["Ike", "1"]
        XCTAssertTrue(PinResolver.matches(rule, c))
    }

    func testTabGroupRuleMatchesOnlyTheGroupSegment() {
        let rule = PinRule(bundleId: "com.google.Chrome", x: nil, y: nil, width: nil, height: nil,
            titleContains: BrowserSnapshot.tabGroupMarker("Ike"), name: "Ike")
        let inGroup = PinCandidate(bundleId: "com.google.Chrome", title: "HA - Ike グループの一部 - Google Chrome", position: nil, size: nil)
        let other = PinCandidate(bundleId: "com.google.Chrome", title: "About Ike - Google Chrome", position: nil, size: nil)
        XCTAssertTrue(PinResolver.matches(rule, inGroup))
        XCTAssertFalse(PinResolver.matches(rule, other))
    }

    func testSiteKey() {
        XCTAssertEqual(BrowserSnapshot.siteKey("https://mail.google.com/mail/u/0/#inbox"), "mail.google.com/mail/u/0")
        XCTAssertEqual(BrowserSnapshot.siteKey("https://calendar.google.com/calendar/r?x=1"), "calendar.google.com/calendar/r")
        XCTAssertEqual(BrowserSnapshot.siteKey("https://example.com"), "example.com")
        XCTAssertNil(BrowserSnapshot.siteKey("chrome://settings"))
        XCTAssertNil(BrowserSnapshot.siteKey("not a url"))
    }

    func testUrlRuleMatchesAnyTabAndNeedsUrls() {
        let rule = PinRule(bundleId: "com.google.Chrome", x: nil, y: nil, width: nil, height: nil, titleContains: nil, name: nil, appWide: nil, urlContains: "mail.google.com/mail/u/0")
        var c = PinCandidate(bundleId: "com.google.Chrome", title: "t", position: nil, size: nil)
        XCTAssertFalse(PinResolver.matches(rule, c))   // no tab index yet: no match, never "everything"
        c.urls = ["https://example.com/", "https://MAIL.google.com/mail/u/0/#inbox"]
        XCTAssertTrue(PinResolver.matches(rule, c))
        c.urls = ["https://mail.google.com/mail/u/1/#inbox"]
        XCTAssertFalse(PinResolver.matches(rule, c))
    }
}
