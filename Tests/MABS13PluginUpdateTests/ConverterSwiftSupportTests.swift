import Foundation
import XCTest
@testable import MABS13PluginUpdate

/// End-to-end cover for the add-swift-support bump: a run must leave plugin.xml pinned to the release
/// that builds on Cordova iOS 8, alongside the other plugin.xml changes, and must not invent the
/// dependency for a plugin that does not have it.
final class ConverterSwiftSupportTests: XCTestCase {
    private var tempDirectory: String!
    private var pluginXMLPath: String!

    override func setUp() {
        super.setUp()

        tempDirectory = NSTemporaryDirectory() + "mabs13-plugin-update-swift-support-tests-" + UUID().uuidString
        do {
            try Foundation.FileManager.default.createDirectory(
                atPath: tempDirectory,
                withIntermediateDirectories: true,
                attributes: nil
            )
        } catch {
            XCTFail("Failed to create temporary directory: \(error)")
        }

        pluginXMLPath = tempDirectory.appendingPathComponent("plugin.xml")
    }

    override func tearDown() {
        try? Foundation.FileManager.default.removeItem(atPath: tempDirectory)
        super.tearDown()
    }

    private func makeOptions(dryRun: Bool = false) -> ConversionOptions {
        ConversionOptions(
            force: true,
            dryRun: dryRun,
            verbose: false,
            noGitignore: true,
            backup: false,
            autoResolve: false,
            inputPath: pluginXMLPath
        )
    }

    private func pluginXML(dependency: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <plugin xmlns="http://apache.org/cordova/ns/plugins/1.0" id="com.example.analytics" version="1.0.0">
            <platform name="ios">
                <config-file target="config.xml" parent="/*">
                    <feature name="Analytics">
                        <param name="ios-package" value="AnalyticsPlugin" />
                    </feature>
                </config-file>
        
                \(dependency)
        
                <podspec>
                    <pods>
                        <pod name="FirebaseAnalytics" spec="10.29.0" />
                    </pods>
                </podspec>
                <source-file src="src/ios/AnalyticsPlugin.m" />
            </platform>
        </plugin>
        """
    }

    func testAStalePinIsBumpedAlongsideTheOtherPluginXMLChanges() async throws {
        // Arrange
        let stale = """
        <dependency id="cordova-plugin-add-swift-support" \
        url="https://github.com/OutSystems/cordova-plugin-add-swift-support.git#2.0.3-OS2"/>
        """
        try pluginXML(dependency: stale).write(toFile: pluginXMLPath, atomically: true, encoding: .utf8)

        // Act
        let success = await CordovaToSPMConverter(options: makeOptions()).convert()

        // Assert
        XCTAssertTrue(success)
        let written = try String(contentsOfFile: pluginXMLPath, encoding: .utf8)
        XCTAssertTrue(written.contains(
            #"url="https://github.com/OutSystems/cordova-plugin-add-swift-support.git#2.0.3-OS3""#
        ))
        XCTAssertFalse(written.contains("#2.0.3-OS2"))
        XCTAssertTrue(written.contains(#"<platform name="ios" package="swift">"#))
        XCTAssertTrue(written.contains(#"nospm="true""#))
    }

    func testAPluginWithoutTheDependencyDoesNotGainIt() async throws {
        // Arrange
        try pluginXML(dependency: "").write(toFile: pluginXMLPath, atomically: true, encoding: .utf8)

        // Act
        let success = await CordovaToSPMConverter(options: makeOptions()).convert()

        // Assert
        XCTAssertTrue(success)
        let written = try String(contentsOfFile: pluginXMLPath, encoding: .utf8)
        XCTAssertFalse(written.contains("cordova-plugin-add-swift-support"))
    }

    func testADryRunLeavesTheStalePinOnDisk() async throws {
        // Arrange
        let original = pluginXML(dependency: #"<dependency id="cordova-plugin-add-swift-support" version="2.0.2"/>"#)
        try original.write(toFile: pluginXMLPath, atomically: true, encoding: .utf8)

        // Act
        let success = await CordovaToSPMConverter(options: makeOptions(dryRun: true)).convert()

        // Assert
        XCTAssertTrue(success)
        XCTAssertEqual(try String(contentsOfFile: pluginXMLPath, encoding: .utf8), original)
    }
}
