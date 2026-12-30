import XCTest
@testable import MABS13PluginUpdate

/// SwiftPM cannot compile Swift and C-family sources in one target, so a plugin with both gets one target per
/// language. The layouts mirror the plugins the team converted by hand: cordova-outsystems-sociallogins (Swift
/// class, one Objective-C helper) and cordova-plugin-firebase-analytics (Objective-C class, Swift helper).
final class MixedLanguageTargetsTests: XCTestCase {
    /// Two `<config-file>` elements, as real plugins have, with the iOS class in the second one.
    private func manifest(_ iosPackage: String, sources: String) throws -> String {
        let metadata = try XMLParser.parsePluginXML(content: """
        <?xml version="1.0" encoding="UTF-8"?>
        <plugin id="com.example.plugin" version="1.0.0">
            <platform name="ios">
                <config-file target="*-Info.plist" parent="LSApplicationQueriesSchemes"><string>a</string></config-file>
                <config-file parent="/*" target="config.xml">
                    <feature name="Plugin"><param name="ios-package" value="\(iosPackage)"/></feature>
                </config-file>
        \(sources)
            </platform>
        </plugin>
        """)
        return PackageGenerator.generatePackageSwift(from: metadata)
    }

    private func targetNames(in manifest: String) -> [String] {
        manifest.components(separatedBy: "\n        .target(\n            name: \"").dropFirst()
            .map { String($0.prefix { $0 != "\"" }) }
    }

    func testSwiftOnlyPluginStaysOneTarget() throws {
        let package = try manifest("Plugin", sources: """
                <source-file src="src/ios/Plugin.swift"/>
                <source-file src="src/ios/Helper.swift"/>
        """)

        XCTAssertEqual(targetNames(in: package), ["Plugin"])
        XCTAssertFalse(package.contains("sources: ["))
    }

    func testObjectiveCOnlyPluginStaysOneTarget() throws {
        let package = try manifest("Plugin", sources: """
                <source-file src="src/ios/Plugin.m"/>
                <source-file src="src/ios/util.cpp"/>
        """)

        // Not named after the class: SwiftPM would take Plugin.h for the target's umbrella header
        XCTAssertEqual(targetNames(in: package), ["com.example.plugin"])
        XCTAssertFalse(package.contains("sources: ["))
        // SwiftPM needs a public headers path even when the plugin declares no headers
        XCTAssertTrue(package.contains("publicHeadersPath: \".\""))
    }

    func testSwiftClassGetsAnObjectiveCHelper() throws {
        let package = try manifest("Plugin", sources: """
                <source-file src="src/ios/Plugin.swift"/>
                <header-file src="src/ios/Plugin+Delegate.h"/>
                <source-file src="src/ios/Plugin+Delegate.m" compiler-flags="-DDELEGATE"/>
                <framework src="src/ios/Lib.xcframework" custom="true"/>
                <framework src="AuthenticationServices.framework"/>
                <resource-file src="src/ios/Plugin.bundle"/>
        """)

        XCTAssertEqual(targetNames(in: package), ["PluginObjectiveC", "Plugin"])
        XCTAssertTrue(package.contains("""
                .target(
                    name: "PluginObjectiveC",
                    dependencies: [
                        .product(name: "Cordova", package: "cordova-ios"),
                        .target(name: "Lib")
                    ],
                    path: "src/ios",
                    sources: [
                        "Plugin+Delegate.m"
                    ],
                    publicHeadersPath: ".",
                    cSettings: [
                        .define("DELEGATE")
                    ]),
                .target(
                    name: "Plugin",
                    dependencies: [
                        .product(name: "Cordova", package: "cordova-ios"),
                        .target(name: "Lib"),
                        .target(name: "PluginObjectiveC")
                    ],
                    path: "src/ios",
                    sources: [
                        "Plugin.swift"
                    ],
                    resources: [
                        .copy("Plugin.bundle")
                    ],
                    linkerSettings: [
                        .linkedFramework("AuthenticationServices")
                    ])
        """))
        // The product lists only the main target, and the xcframework is declared once
        XCTAssertTrue(package.contains("targets: [\"Plugin\"]"))
        XCTAssertEqual(package.components(separatedBy: ".binaryTarget(").count, 2)
    }

    func testObjectiveCClassGetsASwiftHelperAcrossDirectories() throws {
        let package = try manifest("Plugin", sources: """
                <header-file src="src/ios/Plugin.h"/>
                <source-file src="src/ios/Plugin.m"/>
                <source-file src="src/ios/Common/Model.swift"/>
                <source-file src="src/ios/Manager/Manager.swift"/>
        """)

        XCTAssertEqual(targetNames(in: package), ["PluginSwift", "com.example.plugin"])
        XCTAssertTrue(package.contains("""
                .target(
                    name: "PluginSwift",
                    dependencies: [
                        .product(name: "Cordova", package: "cordova-ios")
                    ],
                    path: "src/ios",
                    sources: [
                        "Common/Model.swift",
                        "Manager/Manager.swift"
                    ]),
                .target(
                    name: "com.example.plugin",
                    dependencies: [
                        .product(name: "Cordova", package: "cordova-ios"),
                        .target(name: "PluginSwift")
                    ],
                    path: "src/ios",
                    sources: [
                        "Plugin.m"
                    ],
                    publicHeadersPath: ".")
        """))
    }

    func testSwiftIsTheMainTargetWhenNoSourceIsNamedAfterTheClass() throws {
        let package = try manifest("Other", sources: """
                <source-file src="src/ios/Plugin.m"/>
                <source-file src="src/ios/Plugin.swift"/>
        """)

        XCTAssertEqual(targetNames(in: package), ["OtherObjectiveC", "Other"])
    }
}
