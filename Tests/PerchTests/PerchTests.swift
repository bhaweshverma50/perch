import XCTest
@testable import Perch

final class NotchGeometryTests: XCTestCase {
    let geo = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                            notchWidth: 200, notchHeight: 32, isSynthetic: false)

    func testCollapsedRectHugsNotchExactly() {
        let r = geo.collapsedRect
        XCTAssertEqual(r.midX, 756, accuracy: 0.5)
        XCTAssertEqual(r.maxY, 982, accuracy: 0.5)                  // top-anchored
        XCTAssertEqual(r.height, 32, "idle collapsed rect must match the hardware notch — no lip poking over windows")
        XCTAssertEqual(r.width, 200)
    }

    func testGlowRectAddsLipOnHardwareOnly() {
        // Pomodoro glow needs pixels BELOW the notch (the notch occludes its own bounds)…
        let r = geo.glowRect
        XCTAssertEqual(r.height, 32 + NotchGeometry.lip)
        XCTAssertEqual(r.maxY, 982, accuracy: 0.5)
        // …but a synthetic pill is fully visible already, so no lip there.
        let synth = NotchGeometry(screen: geo.screen, notchWidth: 220, notchHeight: 24, isSynthetic: true)
        XCTAssertEqual(synth.glowRect, synth.collapsedRect)
    }

    func testContentDeadZoneCoversNotchOnHardwareOnly() {
        // Expanded layouts must keep content out of the physically-occluded center strip.
        XCTAssertGreaterThanOrEqual(geo.contentDeadZoneWidth, geo.notchWidth)
        let synth = NotchGeometry(screen: geo.screen, notchWidth: 220, notchHeight: 24, isSynthetic: true)
        XCTAssertEqual(synth.contentDeadZoneWidth, 0)
    }

    func testSecondaryScreenOffsetsAreRespected() {
        // Screens left of the main display have negative origins — the island must
        // still center on THAT screen, not the global origin.
        let g = NotchGeometry(screen: CGRect(x: -2000, y: 100, width: 1000, height: 800),
                              notchWidth: 220, notchHeight: 24, isSynthetic: true)
        XCTAssertEqual(g.collapsedRect.midX, -1500, accuracy: 0.5)
        XCTAssertEqual(g.collapsedRect.maxY, 900, accuracy: 0.5)
    }
}

final class IslandMetricsTests: XCTestCase {
    let m = IslandMetrics(notch: CGSize(width: 185, height: 32))

    func testPhaseSizes() {
        XCTAssertEqual(m.hullSize(phase: .idle, tab: .media), CGSize(width: 185, height: 32),
                       "idle hull IS the notch")
        let minimal = m.hullSize(phase: .minimal, tab: .media)
        XCTAssertEqual(minimal.width, 185, "minimal grows down (glow lip), never sideways")
        XCTAssertGreaterThan(minimal.height, 32)
        let compact = m.hullSize(phase: .compact, tab: .media)
        XCTAssertGreaterThan(compact.width, 185, "compact wings flank the notch")
        XCTAssertLessThan(compact.width, 300, "compact hugs the notch, not a 360 slab")
    }

    func testMinimalOnSyntheticPillNeedsNoLip() {
        // The pill is fully visible — minimal activity renders INSIDE it.
        var synth = m
        synth.isSynthetic = true
        XCTAssertEqual(synth.hullSize(phase: .minimal, tab: .media), synth.notch)
    }

    func testExpandedSizeIsUniformAcrossTabs() {
        // Every tab shares ONE expanded size — the home (media) width and a single
        // height — so switching modules never resizes the island.
        let home = m.hullSize(phase: .expanded, tab: .media)
        XCTAssertEqual(home, CGSize(width: 460, height: IslandMetrics.expandedHeight))
        for tab in IslandTab.allCases {
            XCTAssertEqual(m.hullSize(phase: .expanded, tab: tab, shelfCount: 4, barItems: 6),
                           home, "\(tab) size matches home")
        }
        // …and never exceeds the pre-grown panel.
        XCTAssertLessThanOrEqual(m.hullSize(phase: .expanded, tab: .shelf, shelfCount: 40).width,
                                 IslandMetrics.maxHull.width)
        XCTAssertLessThanOrEqual(home.height, IslandMetrics.maxHull.height)
    }

    func testEveryHullFitsInsideTheMaxHull() {
        // The panel pre-grows ONCE to maxHull — every reachable hull must fit.
        for tab in IslandTab.allCases {
            for count in [0, 3, 50] {
                let s = m.hullSize(phase: .expanded, tab: tab, shelfCount: count, barItems: count)
                XCTAssertLessThanOrEqual(s.width, IslandMetrics.maxHull.width, "\(tab) w")
                XCTAssertLessThanOrEqual(s.height, IslandMetrics.maxHull.height, "\(tab) h")
            }
        }
    }

    func testExpandedHullsAreWideEnoughForTheRail() {
        // Model the REAL RailRow layout: the central dead zone is notch + 24pt
        // breathing room (contentDeadZoneWidth), plus outer padding and a
        // three-icon cluster (3×28 + 2×6 gaps) on each flank. The first version of
        // this test understated the dead zone by 24pt and waved through
        // overflowing hulls — derive from the layout's own constants, never inline
        // arithmetic.
        let geo = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                notchWidth: 185, notchHeight: 32, isSynthetic: false)
        let iconsPerFlank = CGFloat((AppSettings.railOrder.count + 1) / 2)
        let flank = iconsPerFlank * 28 + (iconsPerFlank - 1) * 6
        let railMinimum = geo.contentDeadZoneWidth + 2 * IslandMetrics.outerPadH + 2 * flank
        XCTAssertLessThanOrEqual(railMinimum, IslandMetrics.railFloor,
                                 "railFloor must cover the rail's true minimum")
        for tab in IslandTab.allCases {
            XCTAssertGreaterThanOrEqual(m.hullSize(phase: .expanded, tab: tab).width, railMinimum,
                                        "\(tab) hull can't fit the rail without invading the dead zone")
        }
    }

    func testBottomRadiusPerPhase() {
        XCTAssertEqual(IslandMetrics.bottomRadius(for: .idle), 10)
        XCTAssertEqual(IslandMetrics.bottomRadius(for: .minimal), 12)
        XCTAssertEqual(IslandMetrics.bottomRadius(for: .compact), 16)
        XCTAssertEqual(IslandMetrics.bottomRadius(for: .expanded), 20)
    }

    func testPanelRectIsTopAnchoredAndCentered() {
        let geo = NotchGeometry(screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                notchWidth: 185, notchHeight: 32, isSynthetic: false)
        let r = geo.panelRect(forHull: CGSize(width: 360, height: 124))
        XCTAssertEqual(r.midX, 756, accuracy: 0.5)
        XCTAssertEqual(r.maxY, 982, accuracy: 0.5)
        XCTAssertEqual(r.size, CGSize(width: 360, height: 124))
        // The pre-grow rect fits the biggest module plus the overshoot/shadow
        // gutter on the sides and bottom (top stays fused to the bezel).
        XCTAssertEqual(geo.maxPanelRect.width,
                       IslandMetrics.maxHull.width + 2 * NotchGeometry.panelGutter)
        XCTAssertEqual(geo.maxPanelRect.height,
                       IslandMetrics.maxHull.height + NotchGeometry.panelGutter)
        XCTAssertEqual(geo.maxPanelRect.maxY, 982, accuracy: 0.5, "top edge stays at the bezel")
    }

    func testRestingPhasePriority() {
        XCTAssertEqual(IslandState.resting(mediaPlaying: true, focusActive: true), .compact,
                       "now-playing wings outrank the focus glow (which yields to a dot)")
        XCTAssertEqual(IslandState.resting(mediaPlaying: false, focusActive: true), .minimal)
        XCTAssertEqual(IslandState.resting(mediaPlaying: false, focusActive: false), .idle)
        XCTAssertEqual(IslandState.resting(hudActive: true, mediaPlaying: false, focusActive: false),
                       .compact, "a volume pill wakes the compact hull even with no music")
    }

    func testRailExcludesBar() {
        XCTAssertFalse(AppSettings.railOrder.contains(.bar), "Bar is a right-click surface, not a rail tab")
        XCTAssertEqual(AppSettings.railOrder.count, 6)
        XCTAssertEqual(AppSettings.defaultTabs, [.media, .shelf, .clipboard, .today],
                       "default rail is decluttered — Cam and Do are opt-in")
    }

    func testRestingPhaseNewSignals() {
        XCTAssertEqual(IslandState.resting(chargeActive: true, mediaPlaying: false, focusActive: false),
                       .compact, "a charge pill wakes the compact hull")
        XCTAssertEqual(IslandState.resting(mediaPlaying: false, focusActive: true),
                       .minimal, "a focus session peeks out as a minimal glow")
        XCTAssertEqual(IslandState.resting(hudActive: true, mediaPlaying: false, focusActive: true),
                       .compact, "transient pills outrank background activity")
    }

    func testCompactHullHugsWithoutMedia() {
        let m = IslandMetrics(notch: CGSize(width: 185, height: 32))
        let withMedia = m.hullSize(phase: .compact, tab: .media, mediaActive: true)
        let pillOnly = m.hullSize(phase: .compact, tab: .media, mediaActive: false)
        XCTAssertLessThan(withMedia.width, 300, "compact hugs the notch + wings, not a 360 slab")
        XCTAssertGreaterThan(withMedia.width, m.notch.width, "the wings flank the notch")
        XCTAssertLessThan(pillOnly.width, 250, "a HUD-only wake must not be an empty slab")
        XCTAssertGreaterThanOrEqual(pillOnly.height, 48, "the pill (single-line) must never clip")
    }

    // MARK: - Media-tab "Home" dashboard

    func testMediaDashboardGrowsWithColumnsAndStaysWithinMaxHull() {
        let wide: CGFloat = 1512   // a notched MacBook
        // No side columns → the solo media hull (uniform expanded height).
        XCTAssertEqual(m.hullSize(phase: .expanded, tab: .media),
                       CGSize(width: 460, height: IslandMetrics.expandedHeight))

        let mirrorOnly = m.hullSize(phase: .expanded, tab: .media, dashMirror: true, screenWidth: wide)
        let calOnly = m.hullSize(phase: .expanded, tab: .media, dashCalendar: true, screenWidth: wide)
        let both = m.hullSize(phase: .expanded, tab: .media,
                              dashCalendar: true, dashMirror: true, screenWidth: wide)
        // Each added column makes the media tab WIDER than solo, and two beats one.
        XCTAssertGreaterThan(mirrorOnly.width, 460)
        XCTAssertGreaterThan(calOnly.width, 460)
        XCTAssertGreaterThan(both.width, calOnly.width)
        XCTAssertGreaterThan(both.width, mirrorOnly.width)
        // The shared height stays within the pre-grown panel.
        XCTAssertLessThanOrEqual(both.height, IslandMetrics.maxHull.height)
        // The pre-grown panel invariant: the widest dashboard still fits the max hull.
        XCTAssertLessThanOrEqual(both.width, IslandMetrics.maxHull.width)
        XCTAssertLessThanOrEqual(both.height, IslandMetrics.maxHull.height)
    }

    func testMediaDashboardDropsColumnsWhenTheScreenIsTooNarrow() {
        // A cramped width that fits media + calendar but not the mirror too: the
        // dashboard sheds the mirror (the cheaper-to-lose column) before the
        // calendar, and never grows past what the screen can host.
        let narrow: CGFloat = 760
        let both = m.hullSize(phase: .expanded, tab: .media,
                              dashCalendar: true, dashMirror: true, screenWidth: narrow)
        XCTAssertLessThanOrEqual(both.width, narrow - 48,
                                 "dashboard never grows past what the screen can host")
        let decision = IslandMetrics.mediaDashboard(screenWidth: narrow,
                                                    wantCalendar: true, wantMirror: true)
        XCTAssertTrue(decision.calendar, "calendar survives — it carries information")
        XCTAssertFalse(decision.mirror, "mirror drops first on a tight screen")

        // A truly tiny screen falls all the way back to solo media (430 floor).
        let tiny = m.hullSize(phase: .expanded, tab: .media,
                              dashCalendar: true, dashMirror: true, screenWidth: 300)
        XCTAssertEqual(tiny.width, IslandMetrics.railFloor)
    }
}

final class MediaRemoteStreamTests: XCTestCase {
    private func line(_ json: String) -> Data { Data(json.utf8) }

    func testParseLineAcceptsDataAndIgnoresOthers() {
        let p = MediaRemoteStream.parseLine(line(#"{"type":"data","diff":false,"payload":{"title":"A"}}"#))
        XCTAssertEqual(p?.diff, false)
        XCTAssertEqual(p?.payload["title"] as? String, "A")
        XCTAssertNil(MediaRemoteStream.parseLine(line(#"{"type":"log","payload":{}}"#)))
        XCTAssertNil(MediaRemoteStream.parseLine(line("garbage")))
    }

    func testMergeSemantics() {
        let full = MediaRemoteStream.merge(base: ["title": "Old"],
                                           update: ["title": "New", "playing": true], isDiff: false)
        XCTAssertEqual(full["title"] as? String, "New")
        let diffed = MediaRemoteStream.merge(base: full, update: ["playing": false], isDiff: true)
        XCTAssertEqual(diffed["title"] as? String, "New", "diffs overlay, they don't replace")
        XCTAssertEqual(diffed["playing"] as? Bool, false)
        let cleared = MediaRemoteStream.merge(base: diffed, update: [:], isDiff: false)
        XCTAssertTrue(cleared.isEmpty, "an empty FULL payload means nothing playing")
    }

    func testMergeTreatsNullAsKeyRemoval() {
        let base: [String: Any] = ["title": "Song", "artist": "Someone"]
        let merged = MediaRemoteStream.merge(base: base,
                                             update: ["artist": NSNull()], isDiff: true)
        XCTAssertEqual(merged["title"] as? String, "Song")
        XCTAssertNil(merged["artist"], "JSON null in a diff removes the key — it must not poison state")
    }

    func testSnapshotMapping() {
        let snap = MediaRemoteStream.snapshot(from: [
            "title": "Come Inside", "artist": "Paul McCartney", "playing": true,
            "elapsedTime": 86.9, "duration": 193.27,
            "timestamp": "2026-06-05T09:26:02Z",
            "bundleIdentifier": "com.spotify.client",
        ], artworkChanged: false)
        XCTAssertTrue(snap.hasItem)
        XCTAssertEqual(snap.title, "Come Inside")
        XCTAssertTrue(snap.playing)
        XCTAssertEqual(snap.duration, 193.27)
        XCTAssertEqual(snap.elapsed, 86.9)
        XCTAssertEqual(snap.appBundleID, "com.spotify.client")
        XCTAssertEqual(snap.elapsedAt, ISO8601DateFormatter().date(from: "2026-06-05T09:26:02Z"))

        let empty = MediaRemoteStream.snapshot(from: [:], artworkChanged: false)
        XCTAssertFalse(empty.hasItem, "no title → nothing playing")
    }
}

@MainActor
final class LockScreenTests: XCTestCase {
    func testLockedIslandIsDisplayOnly() {
        let s = IslandState()
        s.screenLocked(true)
        s.expand()
        XCTAssertNotEqual(s.phase, .expanded, "locked = display-only, never interactive")
        s.screenLocked(false)
        s.expand()
        XCTAssertEqual(s.phase, .expanded)
    }
}

final class SwipeAccumulatorTests: XCTestCase {
    func testCrossesThresholdAndResets() {
        var acc = SwipeAccumulator(threshold: 40)
        XCTAssertEqual(acc.add(25), 0)
        XCTAssertEqual(acc.add(20), 1, "45 total crosses +40")
        XCTAssertEqual(acc.accumulated, 0, "step consumes the accumulation")
        XCTAssertEqual(acc.add(-39), 0)
        XCTAssertEqual(acc.add(-2), -1)
    }

    func testOpposingDeltasCancel() {
        var acc = SwipeAccumulator(threshold: 40)
        XCTAssertEqual(acc.add(30), 0)
        XCTAssertEqual(acc.add(-30), 0)
        XCTAssertEqual(acc.add(35), 0, "back to +35, still under threshold")
    }

    func testResetDropsLeftovers() {
        var acc = SwipeAccumulator(threshold: 40)
        _ = acc.add(35)
        acc.reset()
        XCTAssertEqual(acc.add(10), 0, "old gesture's 35 must not leak into the new one")
    }
}

final class MediaParseTests: XCTestCase {
    func testSpotifyPayloadConvertsMilliseconds() {
        let np = MediaBridge.parseNowPlaying("1|Game Time|Future|42.5|302000", durationIsMilliseconds: true)
        XCTAssertEqual(np, MediaBridge.NowPlaying(playing: true, title: "Game Time", artist: "Future",
                                                  position: 42.5, duration: 302))
    }

    func testMusicPayloadKeepsSeconds() {
        let np = MediaBridge.parseNowPlaying("0|Song|Artist|10|200", durationIsMilliseconds: false)
        XCTAssertEqual(np?.duration, 200)
        XCTAssertEqual(np?.playing, false)
    }

    func testArtistWithPipesSurvives() {
        // Position/duration anchor from the END of the payload.
        let np = MediaBridge.parseNowPlaying("1|Song|A|B|C|10|200", durationIsMilliseconds: false)
        XCTAssertEqual(np?.artist, "A|B|C")
        XCTAssertEqual(np?.position, 10)
    }

    func testMalformedPayloadReturnsNil() {
        XCTAssertNil(MediaBridge.parseNowPlaying("garbage", durationIsMilliseconds: false))
        XCTAssertNil(MediaBridge.parseNowPlaying("1|t|a|x|y", durationIsMilliseconds: false))
    }

    func testTimeString() {
        XCTAssertEqual(MediaBridge.timeString(0), "0:00")
        XCTAssertEqual(MediaBridge.timeString(61), "1:01")
        XCTAssertEqual(MediaBridge.timeString(3599), "59:59")
    }

    // MARK: Track-change scrubber guard

    func testSameTrackTimingPassesThrough() {
        let at = Date(timeIntervalSince1970: 1000)
        let t = MediaBridge.resolveTiming(trackChanged: false, snapElapsed: 90, snapElapsedAt: at,
                                          snapDuration: 200, lastDuration: 200, now: at)
        XCTAssertEqual(t, MediaBridge.Timing(elapsed: 90, at: at, duration: 200))
    }

    func testTrackChangeWithStaleTimingRestartsAtZeroKeepingLastDuration() {
        // New title, but elapsed/timestamp still belong to the previous track (stamped
        // 30s ago) — must not drag the bar forward; keep the last good duration.
        let now = Date(timeIntervalSince1970: 1000)
        let stale = now.addingTimeInterval(-30)
        let t = MediaBridge.resolveTiming(trackChanged: true, snapElapsed: 180, snapElapsedAt: stale,
                                          snapDuration: 0, lastDuration: 200, now: now)
        XCTAssertEqual(t.elapsed, 0)
        XCTAssertEqual(t.at, now)
        XCTAssertEqual(t.duration, 200)   // never collapses to a 1-second stub
    }

    func testTrackChangeWithFreshConsistentTimingIsTrusted() {
        // A real new-track payload: freshly stamped, elapsed within the new duration.
        let now = Date(timeIntervalSince1970: 1000)
        let t = MediaBridge.resolveTiming(trackChanged: true, snapElapsed: 0, snapElapsedAt: now,
                                          snapDuration: 240, lastDuration: 200, now: now)
        XCTAssertEqual(t, MediaBridge.Timing(elapsed: 0, at: now, duration: 240))
    }
}

final class MenuBarItemClassifierTests: XCTestCase {
    // CG (top-left-origin) coords: built-in display row sits at y=0; a display whose
    // top is 98pt above the primary's top has its row at y=-98.
    let screenCG = CGRect(x: 0, y: 0, width: 1512, height: 982)
    let ownPID: Int32 = 42

    func rec(x: CGFloat, y: CGFloat = 0, w: CGFloat = 34, pid: Int32 = 99, on: Bool = true) -> MenuBarItemRecord {
        MenuBarItemRecord(windowID: 1, frame: CGRect(x: x, y: y, width: w, height: 33),
                          ownerPID: pid, ownerName: "Control Centre", name: nil, isOnscreen: on)
    }

    func testOnscreenItemClassifiesVisible() {
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: 1200), screenCG: screenCG, ownPID: ownPID), .visible)
    }

    func testParkedOffscreenItemClassifiesHidden() {
        // macOS parks overflow items (hidden behind the notch / chevron) at x ≈ -4000.
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: -4073, on: false), screenCG: screenCG, ownPID: ownPID), .hidden)
    }

    func testNotchOccludedItemClassifiesHidden() {
        // With the overflow expanded, macOS positions items it can't fit INSIDE the
        // notch span and suppresses them — in-bounds x, but not displayed.
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: 769, on: false), screenCG: screenCG, ownPID: ownPID), .hidden)
    }

    func testHostStripIsIgnored() {
        // The ~5000pt-wide menu bar host window is not an item.
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: -3924, w: 5016), screenCG: screenCG, ownPID: ownPID), .ignore)
    }

    func testOtherDisplayRowIsIgnored() {
        // Items belonging to another display's menu bar sit at that display's CG top.
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: -300, y: -98), screenCG: screenCG, ownPID: ownPID), .ignore)
    }

    func testOwnWindowsAreIgnored() {
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: 700, pid: 42), screenCG: screenCG, ownPID: ownPID), .ignore)
    }

    func testOwnCapsuleIsIgnoredByFrame() {
        // Status-item windows are ALL owned by Control Centre — our own capsule can
        // only be recognised by its frame.
        let capsule = CGRect(x: 769, y: 0, width: 38, height: 33)
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: 769, w: 38, on: false),
                                                      screenCG: screenCG, ownPID: ownPID,
                                                      ownFrames: [capsule]), .ignore)
        // …but a different item at another position is untouched.
        XCTAssertEqual(MenuBarItemClassifier.classify(rec(x: 839, on: false),
                                                      screenCG: screenCG, ownPID: ownPID,
                                                      ownFrames: [capsule]), .hidden)
    }
}

final class PomodoroModelTests: XCTestCase {
    func testStartTickAndCompletion() {
        var fakeNow = Date(timeIntervalSince1970: 1_000)
        let m = PomodoroModel(length: 60, now: { fakeNow })

        m.start()
        XCTAssertTrue(m.isRunning)

        fakeNow = fakeNow.addingTimeInterval(45)
        m.tick()
        XCTAssertEqual(m.remaining, 15, accuracy: 0.01)
        XCTAssertEqual(m.progress, 0.75, accuracy: 0.01)

        fakeNow = fakeNow.addingTimeInterval(30)   // past the end
        m.tick()
        XCTAssertFalse(m.isRunning, "completion stops the run")
        XCTAssertEqual(m.remaining, m.length,
                       "completion resets fully — isActive must go false or the island wedges in minimal")
        XCTAssertFalse(m.isActive)
    }

    func testPausePreservesRemainingAndResetRestoresLength() {
        var fakeNow = Date(timeIntervalSince1970: 0)
        let m = PomodoroModel(length: 120, now: { fakeNow })
        m.start()
        fakeNow = fakeNow.addingTimeInterval(20)
        m.pause()
        XCTAssertEqual(m.remaining, 100, accuracy: 0.01)
        XCTAssertFalse(m.isRunning)

        m.reset()
        XCTAssertEqual(m.remaining, 120)
        XCTAssertFalse(m.isActive)
    }

    func testClockTextFormats() {
        let m = PomodoroModel(length: 25 * 60)
        XCTAssertEqual(m.clockText, "25:00")
    }
}

@MainActor
final class ClipboardHistoryTests: XCTestCase {
    func testRecordDedupesAndCaps() {
        let h = ClipboardHistory(capacity: 3)
        h.record("a"); h.record("b"); h.record("c")
        XCTAssertEqual(h.items.map(\.text), ["c", "b", "a"])

        h.record("a")   // duplicate moves to front, no growth
        XCTAssertEqual(h.items.map(\.text), ["a", "c", "b"])

        h.record("d")   // capacity 3: oldest falls off
        XCTAssertEqual(h.items.map(\.text), ["d", "a", "c"])
    }

    func testPreviewFlattensAndTruncates() {
        let h = ClipboardHistory()
        h.record("line one\nline two")
        XCTAssertEqual(h.items.first?.preview, "line one ⏎ line two")
        h.record(String(repeating: "x", count: 200))
        XCTAssertEqual(h.items.first!.preview.count, 91)   // 90 + ellipsis
    }

    func testDeleteRemovesEntryForGood() {
        // The store is an on-disk container shared across the process — start clean so
        // leftovers from other tests don't pollute the projection.
        let h = ClipboardHistory(capacity: 5)
        h.clear()
        h.record("a"); h.record("b"); h.record("c")
        XCTAssertEqual(h.items.count, 3)

        guard let target = h.items.first(where: { $0.text == "b" }) else {
            return XCTFail("seed clip 'b' missing")
        }
        h.delete(target)
        XCTAssertEqual(h.items.map(\.text), ["c", "a"], "deleted clip is gone immediately")

        // Deleting via the by-id lookup must actually hit the store — re-record a fresh
        // clip and confirm 'b' never resurfaces (the projection rebuilds from the store).
        h.record("d")
        XCTAssertFalse(h.items.contains { $0.text == "b" }, "deleted clip stays gone on rebuild")
        XCTAssertEqual(h.items.map(\.text), ["d", "c", "a"])
        h.clear()
    }

    func testTogglePinFlipsAndPersists() {
        let h = ClipboardHistory(capacity: 5)
        h.clear()
        h.record("a")
        guard let clip = h.items.first else { return XCTFail("no clip recorded") }
        XCTAssertFalse(clip.pinned)

        h.togglePin(clip)
        XCTAssertTrue(h.items.first?.pinned == true, "pin flag flips and republishes")

        // A second toggle on the now-pinned projection unpins it (proves the by-id
        // lookup keeps resolving the same store entry).
        guard let pinned = h.items.first else { return XCTFail("clip vanished") }
        h.togglePin(pinned)
        XCTAssertFalse(h.items.first?.pinned == true, "second toggle unpins")
        h.clear()
    }

    func testPinnedItemsStayAboveUnpinnedAcrossRecords() {
        let h = ClipboardHistory(capacity: 5)
        h.clear()
        h.record("a"); h.record("b"); h.record("c")   // c, b, a (newest first)
        guard let a = h.items.first(where: { $0.text == "a" }) else { return XCTFail("no 'a'") }

        h.togglePin(a)
        XCTAssertEqual(h.items.first?.text, "a", "pinned 'a' floats to the top")

        // A NEW copy must not bury the pinned item — every path shares one ordering.
        h.record("d")
        XCTAssertEqual(h.items.map(\.text), ["a", "d", "c", "b"],
                       "pinned first, then newest-first; a fresh copy slots below the pin")
        h.clear()
    }
}

final class ClipboardPrivacyTests: XCTestCase {
    func testConcealedAndTransientTypesAreNeverRecorded() {
        XCTAssertFalse(ClipboardHistory.shouldRecord(
            types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]),
            "password-manager copies must not appear under the notch")
        XCTAssertFalse(ClipboardHistory.shouldRecord(
            types: ["public.utf8-plain-text", "org.nspasteboard.TransientType"]))
        XCTAssertTrue(ClipboardHistory.shouldRecord(types: ["public.utf8-plain-text"]))
        XCTAssertTrue(ClipboardHistory.shouldRecord(types: []))
    }
}

final class ClipboardProjectionTests: XCTestCase {
    func testTextTitleFlattensAndTruncates() {
        XCTAssertEqual(ClipboardHistory.title(forText: "line one\nline two"),
                       "line one ⏎ line two")
        XCTAssertEqual(ClipboardHistory.title(forText: String(repeating: "x", count: 200)).count,
                       91)   // 90 + ellipsis
    }

    func testProjectTextEntry() {
        let entry = ClipEntry(title: "hi")
        let content = ClipContent(type: "public.utf8-plain-text", value: "hi".data(using: .utf8))
        content.entry = entry
        entry.contents = [content]
        let item = ClipboardHistory.project(entry)
        XCTAssertEqual(item?.kind, .text("hi"))
        XCTAssertEqual(item?.title, "hi")
        XCTAssertEqual(item?.id, entry.id)
    }

    func testProjectFileEntryPrefersFileURLOverText() {
        let entry = ClipEntry(title: "report.pdf")
        let url = "file:///tmp/report.pdf"
        let fileContent = ClipContent(type: "public.file-url", value: url.data(using: .utf8))
        let textContent = ClipContent(type: "public.utf8-plain-text", value: url.data(using: .utf8))
        fileContent.entry = entry
        textContent.entry = entry
        entry.contents = [textContent, fileContent]
        let item = ClipboardHistory.project(entry)
        XCTAssertEqual(item?.kind, .file(URL(string: url)!))
    }

    func testProjectEmptyEntryIsNil() {
        XCTAssertNil(ClipboardHistory.project(ClipEntry(title: nil)))
    }

    func testItemEqualityIsByIdPinnedTitle() {
        let id = UUID()
        let a = ClipItem(id: id, date: .now, pinned: false, kind: .text("x"), title: "x")
        let b = ClipItem(id: id, date: .distantPast, pinned: false, kind: .text("x"), title: "x")
        XCTAssertEqual(a, b, "same id/pinned/title compare equal regardless of date")
        let c = ClipItem(id: id, date: .now, pinned: true, kind: .text("x"), title: "x")
        XCTAssertNotEqual(a, c, "pin change must republish")
    }
}

final class PomodoroCompletionTests: XCTestCase {
    func testNaturalCompletionFullyResets() {
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let p = PomodoroModel(length: 60) { now }
        p.start()
        XCTAssertTrue(p.isActive)

        now = now.addingTimeInterval(61)
        p.tick()
        XCTAssertFalse(p.isRunning)
        XCTAssertFalse(p.isActive, "a finished session must not wedge the island in minimal")
        XCTAssertEqual(p.remaining, p.length)
    }

    func testPauseKeepsSessionActive() {
        var now = Date(timeIntervalSinceReferenceDate: 0)
        let p = PomodoroModel(length: 60) { now }
        p.start()
        now = now.addingTimeInterval(10)
        p.pause()
        XCTAssertTrue(p.isActive, "a paused session is still a background activity")
        XCTAssertEqual(p.remaining, 50, accuracy: 0.5)
    }
}

final class DescriptorHexTests: XCTestCase {
    func testDecodesRawDataDescriptor() {
        let payload = "«data tdta48656C6C6F»"   // "Hello"
        XCTAssertEqual(MediaBridge.decodeDescriptorHex(payload),
                       Data("Hello".utf8))
    }

    func testRejectsMalformedDescriptors() {
        XCTAssertNil(MediaBridge.decodeDescriptorHex("no descriptor here"))
        XCTAssertNil(MediaBridge.decodeDescriptorHex("«data tdtaXYZ»"))
        XCTAssertNil(MediaBridge.decodeDescriptorHex("«data tdta»"))
    }
}

import CoreAudio

final class HUDDeviceIconTests: XCTestCase {
    func testBuiltInMapsToLaptop() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeBuiltIn,
                                       name: "MacBook Pro Speakers"), "laptopcomputer")
    }

    func testBluetoothAirPodsMapsToAirPods() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeBluetooth,
                                       name: "Bhawesh's AirPods Pro"), "airpods")
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeBluetoothLE,
                                       name: "AirPods Max"), "airpods")
    }

    func testBluetoothNonAirPodsMapsToHeadphones() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeBluetooth,
                                       name: "Sony WH-1000XM5"), "headphones")
    }

    func testUSBMapsToHeadphones() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeUSB,
                                       name: "Scarlett 2i2"), "headphones")
    }

    func testHDMIAndDisplayPortMapToTV() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeHDMI, name: "LG TV"), "tv")
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeDisplayPort, name: "Studio Display"), "tv")
    }

    func testAirPlayMapsToAirPlay() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeAirPlay,
                                       name: "Living Room"), "airplayaudio")
    }

    func testUnknownTransportFallsBack() {
        XCTAssertEqual(HUDMonitor.icon(forTransport: kAudioDeviceTransportTypeUnknown,
                                       name: "Some Device"), "speaker.wave.2")
    }
}

final class CameraInUseFilterTests: XCTestCase {
    func testBuiltInRunningCountsAsInUse() {
        XCTAssertTrue(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeBuiltIn, running: true),
        ]), "the FaceTime HD camera is real — green dot is correct here")
    }

    func testUSBRunningCountsAsInUse() {
        XCTAssertTrue(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeUSB, running: true),
        ]), "external USB webcams are real capture devices")
    }

    func testVirtualRunningDoesNotCount() {
        // OBS / Snap / DAL plug-in cameras advertise the 'virt' transport — the
        // original false-positive that lit the dot with no real camera on.
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeVirtual, running: true),
        ]), "virtual cameras must never light the in-use dot")
    }

    func testContinuityRunningDoesNotCount() {
        // iPhone Continuity Camera — wired and wireless variants both excluded.
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeContinuityCaptureWireless, running: true),
        ]))
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeContinuityCaptureWired, running: true),
        ]))
    }

    func testNothingRunningIsNotInUse() {
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeBuiltIn, running: false),
            (transportType: kAudioDeviceTransportTypeUSB, running: false),
        ]), "no device running → no dot, regardless of transport")
    }

    func testMixedRealOffVirtualOnIsNotInUse() {
        // The exact failing scenario: real camera idle, a virtual cam streaming.
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeBuiltIn, running: false),
            (transportType: kAudioDeviceTransportTypeVirtual, running: true),
        ]), "a running virtual cam alongside an idle real cam must NOT light the dot")
    }

    func testMixedRealOnVirtualOnIsInUse() {
        // If a real camera IS running, the dot is correct even with a virtual cam too.
        XCTAssertTrue(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeVirtual, running: true),
            (transportType: kAudioDeviceTransportTypeBuiltIn, running: true),
        ]))
    }

    func testUnknownTransportRunningDoesNotCount() {
        // Unreadable / unknown transport → err toward NOT counting (avoid false green).
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: [
            (transportType: kAudioDeviceTransportTypeUnknown, running: true),
        ]))
    }

    func testEmptyDeviceListIsNotInUse() {
        XCTAssertFalse(AVActivityMonitor.isRealCameraInUse(devices: []))
    }
}

final class AppVersionTests: XCTestCase {
    func testFirstRunNeverShowsWhatsNew() {
        // A fresh install has no lastSeen — onboarding owns that launch.
        XCTAssertFalse(AppVersion.shouldShowWhatsNew(current: "0.3.0", lastSeen: nil))
    }

    func testUpgradeShowsWhatsNew() {
        XCTAssertTrue(AppVersion.shouldShowWhatsNew(current: "0.3.0", lastSeen: "0.2.0"))
        XCTAssertTrue(AppVersion.shouldShowWhatsNew(current: "0.10.0", lastSeen: "0.9.0"),
                      "numeric compare: 0.10 beats 0.9, not lexical")
        XCTAssertTrue(AppVersion.shouldShowWhatsNew(current: "1.0.0", lastSeen: "0.9.9"))
    }

    func testSameVersionDoesNotShow() {
        XCTAssertFalse(AppVersion.shouldShowWhatsNew(current: "0.3.0", lastSeen: "0.3.0"))
        // Trailing-zero equivalence: 0.3 == 0.3.0.
        XCTAssertFalse(AppVersion.shouldShowWhatsNew(current: "0.3", lastSeen: "0.3.0"))
    }

    func testDowngradeDoesNotShow() {
        // A user on a newer build than the stamp shouldn't see an old note.
        XCTAssertFalse(AppVersion.shouldShowWhatsNew(current: "0.2.0", lastSeen: "0.3.0"))
    }

    func testPrereleaseSuffixOrdersBelowRelease() {
        // 1.0 (numeric) outranks 1.0-beta (text component) → upgrading shows.
        XCTAssertTrue(AppVersion.shouldShowWhatsNew(current: "1.0", lastSeen: "1.0-beta"))
        XCTAssertFalse(AppVersion.shouldShowWhatsNew(current: "1.0-beta", lastSeen: "1.0"))
    }

    func testCurrentFallsBackToConstantWhenBundleEmpty() {
        // In the test/bare-SPM context there's no populated bundle plist, so we land
        // on the tracked constant rather than an empty string.
        XCTAssertFalse(AppVersion.current.isEmpty)
    }
}

final class LyricsTests: XCTestCase {
    func testLRCParserTimesSortsKeepsBlanksAndOffset() {
        let lrc = """
        [offset:+500]
        [00:12.00]First
        [00:09.50]Earlier
        [00:15.00]
        [01:03.20]Late
        """
        let lines = LRCParser.parse(lrc)
        XCTAssertEqual(lines.count, 4)                               // 3 text + 1 blank gap
        XCTAssertEqual(lines[0].text, "Earlier")                    // sorted ascending
        XCTAssertEqual(lines[0].time, 9.5 - 0.5, accuracy: 0.001)   // offset applied
        XCTAssertEqual(lines[1].time, 12.0 - 0.5, accuracy: 0.001)
        XCTAssertEqual(lines[2].text, "")                           // blank kept
        XCTAssertEqual(lines[3].time, 63.2 - 0.5, accuracy: 0.001)  // mm:ss.cs parsed
    }

    func testLRCParserIgnoresUntaggedLines() {
        XCTAssertTrue(LRCParser.parse("just some plain text\nno timestamps here").isEmpty)
    }

    func testCleanStripsMatchBreakingSuffixes() {
        XCTAssertEqual(LyricsService.clean("Te Amo (Duet)"), "Te Amo")
        XCTAssertEqual(LyricsService.clean(#"Gazab Ka Hai Din (From "Dil Juunglee")"#), "Gazab Ka Hai Din")
        XCTAssertEqual(LyricsService.clean("Tum Hi Ho - Aashiqui 2"), "Tum Hi Ho")
        XCTAssertEqual(LyricsService.clean("Song feat. Someone"), "Song")
        XCTAssertEqual(LyricsService.clean("Sky is the Limit"), "Sky is the Limit")   // untouched
    }
}
