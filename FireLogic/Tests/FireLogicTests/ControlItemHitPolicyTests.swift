import CoreGraphics
import XCTest
@testable import FireLogic

final class ControlItemHitPolicyTests: XCTestCase {
    private let frame = CGRect(x: 100, y: 0, width: 30, height: 24)
    private let inside = CGPoint(x: 110, y: 10)

    func testClickOnVisibleItemIsAHit() {
        XCTAssertTrue(ControlItemHitPolicy.isHit(
            location: inside, frame: frame, isAddedToMenuBar: true, isExpanded: false
        ))
    }

    func testClickBesideItemIsNotAHit() {
        XCTAssertFalse(ControlItemHitPolicy.isHit(
            location: CGPoint(x: 90, y: 10), frame: frame, isAddedToMenuBar: true, isExpanded: false
        ))
    }

    func testStaleFrameOfRemovedItemIsNotAHit() {
        XCTAssertFalse(ControlItemHitPolicy.isHit(
            location: inside, frame: frame, isAddedToMenuBar: false, isExpanded: false
        ))
    }

    func testExpandedDividerDoesNotBlockEmptySpace() {
        let expanded = CGRect(x: -9_000, y: 0, width: 10_000, height: 24)
        XCTAssertFalse(ControlItemHitPolicy.isHit(
            location: inside, frame: expanded, isAddedToMenuBar: true, isExpanded: true
        ))
    }

    func testMissingFrameIsNotAHit() {
        XCTAssertFalse(ControlItemHitPolicy.isHit(
            location: inside, frame: nil, isAddedToMenuBar: true, isExpanded: false
        ))
    }
}
