//
//  MenuBarAllowlistPolicyTests.swift
//  FireLogicTests
//

import XCTest
@testable import FireLogic

final class MenuBarAllowlistPolicyTests: XCTestCase {
    private typealias Policy = MenuBarAllowlistPolicy

    private let own = "com.jordanbaird.Ice"

    private func sections(
        previous: [String: Policy.Section] = [:],
        _ observed: [(String, Double)],
        hidden: Double? = 500,
        alwaysHidden: Double? = 200,
        afterUserDrag: Bool = false
    ) -> [String: Policy.Section] {
        Policy.updatedSections(
            previous: previous,
            observed: observed.map { Policy.ObservedItem(bundleID: $0.0, midX: $0.1) },
            hiddenDividerX: hidden,
            alwaysHiddenDividerX: alwaysHidden,
            afterUserDrag: afterUserDrag,
            ownBundleID: own
        )
    }

    private func concealed(_ sections: [String: Policy.Section], hidden: Bool, alwaysHidden: Bool) -> Set<String> {
        Policy.concealedBundleIDs(
            sections: sections,
            isHiddenSectionHidden: hidden,
            isAlwaysHiddenSectionHidden: alwaysHidden,
            ownBundleID: own
        )
    }

    // MARK: Sections

    func testDividersSplitItemsIntoThreeSections() {
        XCTAssertEqual(
            sections([("a", 100), ("b", 300), ("c", 700)]),
            ["a": .alwaysHidden, "b": .hidden, "c": .visible]
        )
    }

    func testWithoutAlwaysHiddenDividerEverythingLeftIsHidden() {
        XCTAssertEqual(sections([("a", 100), ("b", 300)], alwaysHidden: nil), ["a": .hidden, "b": .hidden])
    }

    func testAppWithItemsInSeveralSectionsUsesTheMostVisibleOne() {
        XCTAssertEqual(sections([("a", 100), ("a", 700), ("a", 300)]), ["a": .visible])
        XCTAssertEqual(sections([("a", 300), ("a", 100)]), ["a": .hidden])
    }

    func testUserDragMovesAnAppAndLeavesUnobservedOnesAlone() {
        XCTAssertEqual(
            sections(previous: ["gone": .hidden, "moved": .hidden], [("moved", 700)], afterUserDrag: true),
            ["gone": .hidden, "moved": .visible]
        )
    }

    func testWithoutAUserDragOnlyNewAppsGetASection() {
        XCTAssertEqual(
            sections(previous: ["drifted": .hidden], [("drifted", 700), ("new", 300)]),
            ["drifted": .hidden, "new": .hidden]
        )
    }

    func testMissingHiddenDividerChangesNothing() {
        XCTAssertEqual(sections(previous: ["a": .hidden], [("a", 700)], hidden: nil, afterUserDrag: true), ["a": .hidden])
    }

    func testFailedEnumerationChangesNothing() {
        XCTAssertEqual(sections(previous: ["a": .hidden], [], afterUserDrag: true), ["a": .hidden])
    }

    // MARK: Concealing

    func testHiddenAndAlwaysHiddenConcealIndependently() {
        let sections: [String: Policy.Section] = ["a": .alwaysHidden, "b": .hidden, "c": .visible]
        XCTAssertEqual(concealed(sections, hidden: true, alwaysHidden: true), ["a", "b"])
        XCTAssertEqual(concealed(sections, hidden: false, alwaysHidden: true), ["a"])
        XCTAssertEqual(concealed(sections, hidden: false, alwaysHidden: false), [])
    }

    func testFireItsHelpersAndAppleAreNeverConcealed() {
        let protected = [own, own + ".MenuBarItemService", "com.apple.campo", "com.apple.MenuBarAgent"]
        XCTAssertEqual(sections(protected.map { ($0, 300) }), [:])

        // Even a stale or hand-edited preference must not hide them.
        let stored = Dictionary(uniqueKeysWithValues: protected.map { ($0, Policy.Section.hidden) })
        XCTAssertEqual(concealed(stored, hidden: true, alwaysHidden: true), [])
    }

    func testSimilarlyNamedAppsAreNotProtected() {
        XCTAssertFalse(Policy.isAlwaysAllowed("com.jordanbaird.IceCream", ownBundleID: own))
        XCTAssertFalse(Policy.isAlwaysAllowed("com.applesauce.app", ownBundleID: own))
    }

    // MARK: Allowlist

    func testAllowlistKeepsEveryKnownAppExceptTheConcealedOnes() {
        XCTAssertEqual(
            Policy.allowlist(knownBundleIDs: ["a", "b", "no.accessibility.item"], concealed: ["b"], ownBundleID: own),
            ["a", "no.accessibility.item", own]
        )
    }

    func testEmptyKnownAppsNeverProduceAnAllowlist() {
        XCTAssertNil(Policy.allowlist(knownBundleIDs: [], concealed: [], ownBundleID: own))
        XCTAssertNil(Policy.allowlist(knownBundleIDs: [], concealed: ["a"], ownBundleID: own))
    }

    func testAllNineSystemItemsAreAllowed() {
        XCTAssertEqual(Policy.allSystemItems, [0, 1, 2, 3, 4, 5, 6, 7, 8])
    }

    // MARK: Install Location

    func testOnlyAnAppInApplicationsKeepsItsOwnIcon() {
        XCTAssertTrue(Policy.canKeepOwnIcon(bundlePath: "/Applications/Ice.app"))
        XCTAssertTrue(Policy.canKeepOwnIcon(bundlePath: "/Applications/Utilities/Ice.app"))
        XCTAssertFalse(Policy.canKeepOwnIcon(bundlePath: "/Users/me/Applications/Ice.app"))
        XCTAssertFalse(Policy.canKeepOwnIcon(bundlePath: "/ApplicationsOld/Ice.app"))
        XCTAssertFalse(Policy.canKeepOwnIcon(bundlePath: "/private/var/folders/x/AppTranslocation/y/d/Ice.app"))
    }

    // MARK: Activation

    func testUnchangedAllowlistIsNotActivatedAgain() {
        XCTAssertFalse(Policy.shouldActivate(desired: ["a"], active: ["a"], lastFailure: nil, now: .now))
        XCTAssertTrue(Policy.shouldActivate(desired: ["a"], active: ["a", "b"], lastFailure: nil, now: .now))
        XCTAssertTrue(Policy.shouldActivate(desired: ["a"], active: nil, lastFailure: nil, now: .now))
    }

    func testFailedAllowlistWaitsBeforeRetrying() {
        let failure = (allowlist: Set(["a"]), date: Date(timeIntervalSinceReferenceDate: 100))
        func shouldActivate(_ desired: Set<String>, after seconds: TimeInterval) -> Bool {
            Policy.shouldActivate(
                desired: desired,
                active: nil,
                lastFailure: failure,
                now: failure.date.addingTimeInterval(seconds)
            )
        }
        XCTAssertFalse(shouldActivate(["a"], after: 1))
        XCTAssertTrue(shouldActivate(["a"], after: Policy.failureRetryInterval))
        XCTAssertTrue(shouldActivate(["a", "b"], after: 1))
    }
}
