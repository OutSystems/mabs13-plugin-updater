import XCTest
@testable import MABS13PluginUpdate

final class SwiftSupportReleaseTests: XCTestCase {
    // MARK: - Parsing

    func testParsesAnOutSystemsPatchTag() throws {
        // Arrange
        let tag = "2.0.3-OS3"

        // Act
        let release = try XCTUnwrap(SwiftSupportRelease(tag))

        // Assert
        XCTAssertEqual(release, SwiftSupportRelease(major: 2, minor: 0, patch: 3, outSystemsRevision: 3))
        XCTAssertEqual(release.description, "2.0.3-OS3")
    }

    func testParsesAnUpstreamTagWithAndWithoutALeadingV() {
        // Arrange
        let expected = SwiftSupportRelease(major: 2, minor: 0, patch: 2)

        // Act
        let plain = SwiftSupportRelease("2.0.2")
        let prefixed = SwiftSupportRelease("v2.0.2")

        // Assert
        XCTAssertEqual(plain, expected)
        XCTAssertEqual(prefixed, expected)
        XCTAssertNil(plain?.outSystemsRevision)
    }

    func testParsesTheUnnumberedOutSystemsTagAsTheFirstRevision() {
        // Arrange
        let tag = "2.0.3-OS"

        // Act
        let release = SwiftSupportRelease(tag)

        // Assert
        XCTAssertEqual(release?.outSystemsRevision, 0)
        XCTAssertEqual(release?.description, "2.0.3-OS")
    }

    func testRejectsReferencesThatAreNotAnExactRelease() {
        // Arrange: a branch, a commit, npm ranges and partial versions
        let references = ["master", "main", "28b8e84", "^2.0.0", "~2.0.2", ">=2.0.0", "2.0", "2", "2.0.3-beta", ""]

        // Act
        let parsed = references.map { SwiftSupportRelease($0) }

        // Assert
        for (reference, release) in zip(references, parsed) {
            XCTAssertNil(release, "'\(reference)' should not be read as a release")
        }
    }

    // MARK: - Ordering

    func testOrdersAnOutSystemsPatchAboveTheUpstreamReleaseItPatches() throws {
        // Arrange: in SemVer a suffix would be a pre-release, ordered below; here it is a patch on top
        let upstream = try XCTUnwrap(SwiftSupportRelease("2.0.3"))
        let patched = try XCTUnwrap(SwiftSupportRelease("2.0.3-OS"))

        // Act
        let isOrderedAbove = patched > upstream

        // Assert
        XCTAssertTrue(isOrderedAbove)
    }

    func testOrdersEveryPublishedTagBelowTheFixedRelease() {
        // Arrange: every tag in the fork before the Cordova iOS 8 fix, plus upstream's last npm release
        let earlier = ["1.7.2", "2.0.0", "2.0.1", "2.0.2", "2.0.3-OS", "2.0.3-OS1", "2.0.3-OS2"]

        // Act
        let releases = earlier.compactMap { SwiftSupportRelease($0) }

        // Assert
        XCTAssertEqual(releases.count, earlier.count)
        for release in releases {
            XCTAssertLessThan(release, SwiftSupportDependency.minimumRelease, "\(release)")
        }
    }

    func testOrdersLaterReleasesAtOrAboveTheFixedRelease() {
        // Arrange
        let laterOrEqual = ["2.0.3-OS3", "2.0.3-OS4", "2.0.3-OS10", "2.0.4", "2.1.0", "3.0.0"]

        // Act
        let releases = laterOrEqual.compactMap { SwiftSupportRelease($0) }

        // Assert
        XCTAssertEqual(releases.count, laterOrEqual.count)
        for release in releases {
            XCTAssertGreaterThanOrEqual(release, SwiftSupportDependency.minimumRelease, "\(release)")
        }
    }

    func testPinnedURLPointsAtTheForkAndTheFixedRelease() {
        // Arrange
        let expected = "https://github.com/OutSystems/cordova-plugin-add-swift-support.git#2.0.3-OS3"

        // Act
        let pinnedURL = SwiftSupportDependency.pinnedURL

        // Assert
        XCTAssertEqual(pinnedURL, expected)
    }
}
