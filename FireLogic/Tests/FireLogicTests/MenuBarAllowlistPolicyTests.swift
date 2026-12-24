//
//  MenuBarAllowlistPolicyTests.swift
//  FireLogicTests
//

import XCTest
@testable import FireLogic

final class MenuBarAllowlistPolicyTests: XCTestCase {
    private typealias Policy = MenuBarAllowlistPolicy

    private let own = "com.jordanbaird.Ice"

    private let dividers = Policy.Dividers(hidden: 500, alwaysHidden: 200)

    private func items(_ observed: [(String, Double)]) -> [Policy.ObservedItem] {
        observed.map { Policy.ObservedItem(bundleID: $0.0, midX: $0.1) }
    }

    private func sections(
        known: [String: Policy.Section] = [:],
        _ observed: [(String, Double)],
        dividers: Policy.Dividers? = nil
    ) -> [String: Policy.Section] {
        Policy.sectionsAddingNewApps(
            to: known,
            observed: items(observed),
            dividers: dividers ?? self.dividers,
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
        XCTAssertEqual(
            sections([("a", 100), ("b", 300)], dividers: .init(hidden: 500, alwaysHidden: nil)),
            ["a": .hidden, "b": .hidden]
        )
    }

    func testAppWithItemsInSeveralSectionsUsesTheMostVisibleOne() {
        XCTAssertEqual(sections([("a", 100), ("a", 700), ("a", 300)]), ["a": .visible])
        XCTAssertEqual(sections([("a", 300), ("a", 100)]), ["a": .hidden])
    }

    func testOnlyNewAppsGetASectionFromTheirPosition() {
        XCTAssertEqual(
            sections(known: ["drifted": .hidden, "gone": .hidden], [("drifted", 700), ("new", 300)]),
            ["drifted": .hidden, "gone": .hidden, "new": .hidden]
        )
    }

    func testFailedEnumerationChangesNothing() {
        XCTAssertEqual(sections(known: ["a": .hidden], []), ["a": .hidden])
    }

    // MARK: Dragging

    func testReorderingWithinASectionKeepsTheChosenSection() {
        XCTAssertNil(Policy.sectionAfterDrag(from: .visible, itemPositions: [900], dividers: dividers))
        XCTAssertNil(Policy.sectionAfterDrag(from: .hidden, itemPositions: [250], dividers: dividers))
    }

    func testDraggingAcrossADividerChangesTheSection() {
        XCTAssertEqual(Policy.sectionAfterDrag(from: .visible, itemPositions: [300], dividers: dividers), .hidden)
        XCTAssertEqual(Policy.sectionAfterDrag(from: .hidden, itemPositions: [700], dividers: dividers), .visible)
        XCTAssertEqual(Policy.sectionAfterDrag(from: .hidden, itemPositions: [100], dividers: dividers), .alwaysHidden)
    }

    func testDraggedAppStaysVisibleWhileAnotherOfItsItemsIs() {
        XCTAssertNil(Policy.sectionAfterDrag(from: .visible, itemPositions: [300, 700], dividers: dividers))
    }

    func testDragOutOfSightChangesNothing() {
        XCTAssertNil(Policy.sectionAfterDrag(from: .visible, itemPositions: [], dividers: dividers))
    }

    func testDraggingADividerMovesOnlyTheAppsItPassed() {
        XCTAssertEqual(
            Policy.sectionsAfterDividerDrag(
                ["passed": .hidden, "chosen": .hidden, "left": .visible],
                observed: items([("passed", 450), ("chosen", 900), ("left", 250), (own, 450)]),
                from: dividers,
                to: .init(hidden: 400, alwaysHidden: 200),
                ownBundleID: own
            ),
            ["passed": .visible, "chosen": .hidden, "left": .visible]
        )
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

    func testOnlyThirdPartyAppsInApplicationsCanBeAssigned() {
        func canChoose(_ bundleID: String, _ path: String) -> Bool {
            Policy.canChooseSection(bundleID: bundleID, bundlePath: path, ownBundleID: own)
        }
        XCTAssertTrue(canChoose("com.example.app", "/Applications/Example.app"))
        XCTAssertTrue(canChoose("com.example.helper", "/Applications/Example.app/Contents/Helper.app"))
        XCTAssertFalse(canChoose("com.example.app", "/Users/me/Applications/Example.app"))
        XCTAssertFalse(canChoose("com.apple.Preview", "/Applications/Preview.app"))
        XCTAssertFalse(canChoose(own, "/Applications/Ice.app"))
    }

    func testHelpersBelongToTheAppThatContainsThem() {
        XCTAssertEqual(
            Policy.applicationPath(containing: "/Applications/Example.app/Contents/Library/LoginItems/Helper.app"),
            "/Applications/Example.app"
        )
        XCTAssertEqual(Policy.applicationPath(containing: "/Applications/Tools/Example.app"), "/Applications/Tools/Example.app")
        XCTAssertEqual(Policy.applicationPath(containing: "/usr/local/bin/example"), "/usr/local/bin/example")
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
