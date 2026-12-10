import XCTest
@testable import DuoCore

final class TextScaleTests: XCTestCase {

    func testDefaultIsOnTheLadder() {
        XCTAssertTrue(TextScale.steps.contains(TextScale.default))
    }

    func testStepsAreSortedAndSpanTheDefault() {
        XCTAssertEqual(TextScale.steps, TextScale.steps.sorted())
        XCTAssertLessThan(TextScale.minimum, TextScale.default)
        XCTAssertGreaterThan(TextScale.maximum, TextScale.default)
    }

    func testZoomInThenOutReturnsToWhereItStarted() {
        for step in TextScale.steps {
            let roundTrip = TextScale.zoomedOut(from: TextScale.zoomedIn(from: step))
            // The top step has nowhere to go up, so it stays put rather than
            // coming back one lower.
            let expected = step == TextScale.maximum ? TextScale.zoomedOut(from: step) : step
            XCTAssertEqual(roundTrip, expected, "step \(step)")
        }
    }

    func testZoomStopsAtTheEnds() {
        XCTAssertEqual(TextScale.zoomedIn(from: TextScale.maximum), TextScale.maximum)
        XCTAssertEqual(TextScale.zoomedOut(from: TextScale.minimum), TextScale.minimum)
    }

    func testZoomWalksOneStepAtATime() {
        var value = TextScale.minimum
        var visited = [value]
        for _ in TextScale.steps {
            value = TextScale.zoomedIn(from: value)
            if visited.last != value { visited.append(value) }
        }
        XCTAssertEqual(visited, TextScale.steps)
    }

    func testNormalizePullsOffLadderValuesOntoTheNearestStep() {
        XCTAssertEqual(TextScale.normalize(1.02), 1.0)
        XCTAssertEqual(TextScale.normalize(1.2), 1.15)
        XCTAssertEqual(TextScale.normalize(99), TextScale.maximum)
        XCTAssertEqual(TextScale.normalize(0.01), TextScale.minimum)
    }

    func testNormalizeSurvivesNonsense() {
        XCTAssertEqual(TextScale.normalize(.nan), TextScale.default)
        XCTAssertEqual(TextScale.normalize(.infinity), TextScale.default)
        XCTAssertEqual(TextScale.normalize(-5), TextScale.minimum)
    }

    func testLabelIsAWholePercentage() {
        XCTAssertEqual(TextScale.label(1.0), "100%")
        XCTAssertEqual(TextScale.label(1.15), "115%")
        XCTAssertEqual(TextScale.label(0.75), "75%")
    }
}
