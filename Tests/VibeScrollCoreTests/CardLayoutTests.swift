import XCTest
@testable import VibeScrollCore

final class CardLayoutTests: XCTestCase {

    // MARK: - Card height

    func testACardIsAsTallAsItsText() {
        XCTAssertEqual(CardLayout.cardHeight(fitting: 143), 143)
    }

    func testAFractionalMeasurementRoundsUpNotDown() {
        // Down would shave the bottom of the last line.
        XCTAssertEqual(CardLayout.cardHeight(fitting: 136.2), 137)
    }

    func testAShortCardStopsAtTheFloor() {
        XCTAssertEqual(CardLayout.cardHeight(fitting: 60), CardLayout.minCardHeight)
    }

    func testATallCardStopsAtTheCeiling() {
        // The line limits make this unreachable today; the clamp is what keeps
        // a future layout change from growing the page without bound.
        XCTAssertEqual(CardLayout.cardHeight(fitting: 900), CardLayout.maxCardHeight)
    }

    func testAFailedMeasurementFallsBackToTheCeiling() {
        // Too tall is a gap; too short is text cut off.
        for bad in [0, -10, .nan, .infinity] as [Double] {
            XCTAssertEqual(CardLayout.cardHeight(fitting: bad), CardLayout.maxCardHeight,
                           "\(bad)")
        }
    }
}
