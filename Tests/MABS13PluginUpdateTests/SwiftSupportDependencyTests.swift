import XCTest
@testable import MABS13PluginUpdate

final class SwiftSupportDependencyTests: XCTestCase {
    private let fork = "https://github.com/OutSystems/cordova-plugin-add-swift-support.git"
    private let pinnedURL = "https://github.com/OutSystems/cordova-plugin-add-swift-support.git#2.0.3-OS3"

    /// `<dependency id="cordova-plugin-add-swift-support" .../>` with the given attributes.
    private func swiftSupport(_ attributes: String) -> String {
        #"<dependency id="cordova-plugin-add-swift-support" \#(attributes)/>"#
    }

    /// A plugin.xml shaped like Firebase Analytics and SSL Pinning: the dependency sits inside the iOS
    /// platform, next to the sources that need the generated header.
    private func pluginXML(dependency: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <plugin xmlns="http://apache.org/cordova/ns/plugins/1.0" id="com.example.swiftsupport" version="1.0.0">
            <platform name="ios" package="swift">
                <config-file target="config.xml" parent="/*">
                    <feature name="Example">
                        <param name="ios-package" value="ExamplePlugin" />
                    </feature>
                </config-file>
        
                \(dependency)
        
                <source-file src="src/ios/ExamplePlugin.m" />
                <source-file src="src/ios/ExampleHelper.swift" />
            </platform>
        </plugin>
        """
    }

    // MARK: - Untouched

    func testLeavesAPluginWithoutTheDependencyUnchanged() {
        // Arrange
        let xml = pluginXML(dependency: "")

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertTrue(update.findings.isEmpty)
    }

    func testLeavesOtherDependenciesUnchanged() {
        // Arrange
        let xml = pluginXML(dependency: """
        <dependency id="outsystems-plugin-disable-backup" \
        url="https://github.com/OutSystems/outsystems-plugin-disable-backup.git#1.0.2" />
        """)

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertTrue(update.findings.isEmpty)
    }

    func testLeavesAPinAtTheFixedReleaseUnchanged() {
        // Arrange
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(pinnedURL)""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertEqual(update.findings.map(\.outcome), [.current])
    }

    func testLeavesAPinAboveTheFixedReleaseUnchanged() {
        // Arrange
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(fork)#2.0.3-OS4""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertEqual(update.findings.map(\.outcome), [.current])
    }

    func testTreatsTheForksDefaultBranchAsCurrent() {
        // Arrange: no ref means the default branch, which carries the fix
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(fork)""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertEqual(update.findings.map(\.outcome), [.current])
    }

    func testIgnoresACommentedOutDependency() {
        // Arrange
        let xml = pluginXML(dependency: "<!-- \(swiftSupport(#"version="2.0.2""#)) -->")

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, xml)
        XCTAssertTrue(update.findings.isEmpty)
    }

    // MARK: - Bumped

    func testBumpsAForkPinBelowTheFixedRelease() {
        // Arrange: Firebase Analytics shipped with 2.0.3-OS2 before the fix
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(fork)#2.0.3-OS2""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert: only the dependency changed
        XCTAssertEqual(update.content, pluginXML(dependency: swiftSupport(#"url="\#(pinnedURL)""#)))
        XCTAssertEqual(update.findings, [.init(declaration: #"url="\#(fork)#2.0.3-OS2""#, outcome: .bumped)])
    }

    func testBumpsEveryForkTagBeforeTheFix() {
        // Arrange
        let staleTags = ["1.7.2", "2.0.0", "2.0.1", "2.0.2", "2.0.3-OS", "2.0.3-OS1", "2.0.3-OS2"]

        for tag in staleTags {
            let xml = pluginXML(dependency: swiftSupport(#"url="\#(fork)#\#(tag)""#))

            // Act
            let update = SwiftSupportDependency.update(xml)

            // Assert
            XCTAssertEqual(update.content, pluginXML(dependency: swiftSupport(#"url="\#(pinnedURL)""#)), tag)
            XCTAssertEqual(update.findings.map(\.outcome), [.bumped], tag)
        }
    }

    func testMovesAnNpmVersionPinToTheFork() {
        // Arrange: upstream's npm package stopped at 2.0.2, so only the fork has the fix
        let xml = pluginXML(dependency: swiftSupport(#"version="2.0.2""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, pluginXML(dependency: swiftSupport(#"url="\#(pinnedURL)""#)))
        XCTAssertEqual(update.findings, [.init(declaration: #"version="2.0.2""#, outcome: .bumped)])
    }

    func testMovesAnUpstreamGitPinToTheFork() {
        // Arrange
        let upstream = "https://github.com/akofman/cordova-plugin-add-swift-support.git#2.0.2"
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(upstream)""#))

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.content, pluginXML(dependency: swiftSupport(#"url="\#(pinnedURL)""#)))
        XCTAssertEqual(update.findings.map(\.outcome), [.bumped])
    }

    func testKeepsThePathAttributeAndSingleQuotesWhenBumping() {
        // Arrange
        let xml = pluginXML(dependency: "<dependency id='cordova-plugin-add-swift-support' path='\(fork)#2.0.3-OS1' />")

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        let expected = pluginXML(dependency: "<dependency id='cordova-plugin-add-swift-support' path='\(pinnedURL)' />")
        XCTAssertEqual(update.content, expected)
    }

    func testBumpsADependencySpreadOverSeveralLines() {
        // Arrange
        let xml = pluginXML(dependency: """
        <dependency
                    id="cordova-plugin-add-swift-support"
                    url="\(fork)#2.0.3-OS1"
                />
        """)

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertTrue(update.content.contains(#"url="\#(pinnedURL)""#))
        XCTAssertFalse(update.content.contains("#2.0.3-OS1"))
        XCTAssertEqual(update.findings.map(\.outcome), [.bumped])
    }

    func testBumpsEveryDeclarationInTheFile() {
        // Arrange: one at the top level and one inside the iOS platform
        let topLevel = swiftSupport(#"version="1.7.2""#)
        let xml = pluginXML(dependency: swiftSupport(#"url="\#(fork)#2.0.3-OS2""#))
            .replacingOccurrences(of: #"<platform name="ios""#, with: "\(topLevel)\n    <platform name=\"ios\"")

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.findings.map(\.outcome), [.bumped, .bumped])
        XCTAssertEqual(update.content.components(separatedBy: pinnedURL).count - 1, 2)
        XCTAssertFalse(update.content.contains(#"version="1.7.2""#))
    }

    // MARK: - Unverifiable

    func testLeavesReferencesThatNameNoReleaseUnchanged() {
        // Arrange: a branch, a commit, an npm range, npm's latest and an unknown fork's default branch
        let dependencies = [
            swiftSupport(#"url="\#(fork)#master""#),
            swiftSupport(#"url="\#(fork)#7493982""#),
            swiftSupport(#"version="^2.0.0""#),
            swiftSupport(""),
            swiftSupport(#"url="https://github.com/someone/cordova-plugin-add-swift-support.git""#)
        ]

        for dependency in dependencies {
            let xml = pluginXML(dependency: dependency)

            // Act
            let update = SwiftSupportDependency.update(xml)

            // Assert
            XCTAssertEqual(update.content, xml, dependency)
            XCTAssertEqual(update.findings.map(\.outcome), [.unverifiable], dependency)
        }
    }

    func testReportsADependencyWithNoPinWithoutADeclaration() {
        // Arrange
        let xml = pluginXML(dependency: #"<dependency id="cordova-plugin-add-swift-support"/>"#)

        // Act
        let update = SwiftSupportDependency.update(xml)

        // Assert
        XCTAssertEqual(update.findings, [.init(declaration: nil, outcome: .unverifiable)])
    }
}
