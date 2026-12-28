import TVPlayerKit
import XCTest

final class PlaybackLoudnessTests: XCTestCase {
    func testLoudVideosAreTurnedDownAndQuietOnesLeftAlone() {
        XCTAssertEqual(PlaybackLoudness.gain(for: -14), -9)
        XCTAssertEqual(PlaybackLoudness.gain(for: -23), 0)
        XCTAssertEqual(PlaybackLoudness.gain(for: -31), 0)
        // Silence has no loudness.
        XCTAssertEqual(PlaybackLoudness.gain(for: -.infinity), 0)
    }
}
