import Foundation

/// `cordova-plugin-add-swift-support` generates the fixed `OutSystems-Swift.h` header that some
/// plugins' Objective-C code imports to see their own Swift code (Firebase Analytics and SSL
/// Pinning, for example). Cordova iOS 8 still needs it, because its own Swift support does not set
/// that header up.
///
/// Releases before 2.0.3-OS3 fail on Cordova iOS 8, the version MABS 13 builds with: they look for
/// the Xcode project under the application's name instead of the fixed `App/App.xcodeproj`, and they
/// corrupt `LD_RUNPATH_SEARCH_PATHS`, which Cordova iOS 8 returns as an array rather than a string.
/// The fix only exists in the OutSystems fork; upstream (`akofman`, published to npm) stopped at
/// 2.0.2. So a plugin that pins an earlier release is moved to the fork's fixed release.
public enum SwiftSupportDependency {
    public static let pluginId = "cordova-plugin-add-swift-support"

    /// The first release that builds on Cordova iOS 8.
    public static let minimumRelease = SwiftSupportRelease(major: 2, minor: 0, patch: 3, outSystemsRevision: 3)

    /// The repository holding the fix.
    public static let repositoryURL = "https://github.com/OutSystems/cordova-plugin-add-swift-support.git"

    /// The `url` a plugin should declare: the fork, pinned to the fixed release.
    public static var pinnedURL: String {
        "\(repositoryURL)#\(minimumRelease)"
    }
}

// MARK: - Release

/// A release tag of `cordova-plugin-add-swift-support`: an upstream `2.0.2`, or an OutSystems patch
/// on top of one, `2.0.3-OS`, `2.0.3-OS1`, ...
///
/// The `-OS` suffix is ordered as a patch on top of the upstream release, not as a SemVer
/// pre-release, so `2.0.3 < 2.0.3-OS < 2.0.3-OS1 < 2.0.4`.
public struct SwiftSupportRelease: Comparable, CustomStringConvertible {
    public let major: Int
    public let minor: Int
    public let patch: Int
    /// `nil` for an upstream release, 0 for `-OS`, n for `-OSn`.
    public let outSystemsRevision: Int?

    public init(major: Int, minor: Int, patch: Int, outSystemsRevision: Int? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.outSystemsRevision = outSystemsRevision
    }

    /// Parse an exact release tag such as `2.0.2`, `v2.0.2` or `2.0.3-OS3`. Anything else (a branch,
    /// a commit, an npm range like `^2.0.0`) is not a release and returns nil.
    public init?(_ tag: String) {
        let pattern = #"^v?(\d+)\.(\d+)\.(\d+)(?:-OS(\d*))?$"#
        let trimmed = tag.trimmingCharacters(in: .whitespaces)
        let range = NSRange(trimmed.startIndex..., in: trimmed)
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: trimmed, range: range) else { return nil }

        func group(_ index: Int) -> String? {
            Range(match.range(at: index), in: trimmed).map { String(trimmed[$0]) }
        }

        guard let major = group(1).flatMap(Int.init),
              let minor = group(2).flatMap(Int.init),
              let patch = group(3).flatMap(Int.init) else { return nil }

        let revision: Int?
        if let suffix = group(4) {
            // `-OS` with no number is the first OutSystems patch, ordered below `-OS1`
            guard let parsed = suffix.isEmpty ? 0 : Int(suffix) else { return nil }
            revision = parsed
        } else {
            revision = nil
        }

        self.init(major: major, minor: minor, patch: patch, outSystemsRevision: revision)
    }

    public static func < (lhs: SwiftSupportRelease, rhs: SwiftSupportRelease) -> Bool {
        let lhsKey = [lhs.major, lhs.minor, lhs.patch, lhs.outSystemsRevision ?? -1]
        let rhsKey = [rhs.major, rhs.minor, rhs.patch, rhs.outSystemsRevision ?? -1]
        return lhsKey.lexicographicallyPrecedes(rhsKey)
    }

    public var description: String {
        let base = "\(major).\(minor).\(patch)"
        switch outSystemsRevision {
        case nil: return base
        case 0: return base + "-OS"
        case let revision?: return base + "-OS\(revision)"
        }
    }
}

// MARK: - plugin.xml Rewriting

/// The result of checking a plugin.xml for `cordova-plugin-add-swift-support` pins.
public struct SwiftSupportDependencyUpdate: Equatable {
    public enum Outcome: Equatable {
        /// Pinned below the fixed release, and rewritten to it.
        case bumped
        /// Already at or above the fixed release, or tracking the fork's default branch.
        case current
        /// The declaration names no release this tool can order against the fix (a branch, a
        /// commit, an npm range, or no pin at all), so it is left as it was.
        case unverifiable
    }

    public struct Finding: Equatable {
        /// What plugin.xml declares, as `url="..."`, `path="..."` or `version="..."`; nil when the
        /// dependency carries none of them.
        public let declaration: String?
        public let outcome: Outcome
    }

    /// The plugin.xml content, with every outdated pin rewritten.
    public let content: String
    /// One finding per `<dependency>` on the plugin, in document order.
    public let findings: [Finding]
}

public extension SwiftSupportDependency {
    /// Rewrite every `<dependency id="cordova-plugin-add-swift-support">` in plugin.xml content that
    /// pins a release below `minimumRelease` so it points at `pinnedURL`. The dependency is matched
    /// wherever it is declared, at the top level or inside a platform, but not inside comments.
    /// Everything other than the outdated attribute is left byte for byte as it was.
    static func update(_ content: String) -> SwiftSupportDependencyUpdate {
        let fullRange = NSRange(content.startIndex..., in: content)
        guard let tagRegex = try? NSRegularExpression(pattern: dependencyTagPattern),
              let commentRegex = try? NSRegularExpression(pattern: #"<!--[\s\S]*?-->"#) else {
            return SwiftSupportDependencyUpdate(content: content, findings: [])
        }

        let comments = commentRegex.matches(in: content, range: fullRange).map(\.range)
        let nsContent = content as NSString
        var findings: [SwiftSupportDependencyUpdate.Finding] = []
        var replacements: [(range: NSRange, text: String)] = []

        for match in tagRegex.matches(in: content, range: fullRange)
            where !comments.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
            let tag = nsContent.substring(with: match.range)
            let attributes = parseAttributes(in: tag)
            guard attributes.first(where: { $0.name == "id" })?.value == pluginId else { continue }

            let evaluation = evaluate(tag: tag, attributes: attributes)
            findings.append(evaluation.finding)
            if let rewritten = evaluation.rewrittenTag {
                replacements.append((match.range, rewritten))
            }
        }

        var updated = content
        for replacement in replacements.reversed() {
            updated = (updated as NSString).replacingCharacters(in: replacement.range, with: replacement.text)
        }
        return SwiftSupportDependencyUpdate(content: updated, findings: findings)
    }
}

// MARK: - Private Helpers

extension SwiftSupportDependency {
    /// A `<dependency>` start tag whose attribute values are quoted, so a `>` inside a value is
    /// never taken for the end of the tag.
    private static let dependencyTagPattern = #"<dependency(?:\s+[^\s=/>]+\s*=\s*(?:"[^"]*"|'[^']*'))*\s*/?>"#

    private struct Attribute {
        let name: String
        let value: String
        let quote: Character
        /// Range of the whole `name="value"` text within its tag.
        let range: NSRange

        var declaration: String {
            "\(name)=\"\(value)\""
        }
    }

    private struct Evaluation {
        let finding: SwiftSupportDependencyUpdate.Finding
        let rewrittenTag: String?

        /// The dependency is reported and left as it was.
        static func kept(_ declaration: String?, _ outcome: SwiftSupportDependencyUpdate.Outcome) -> Evaluation {
            Evaluation(finding: .init(declaration: declaration, outcome: outcome), rewrittenTag: nil)
        }
    }

    private static func parseAttributes(in tag: String) -> [Attribute] {
        let pattern = #"([^\s=/<>]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsTag = tag as NSString
        return regex.matches(in: tag, range: NSRange(location: 0, length: nsTag.length)).compactMap { match in
            let isDoubleQuoted = match.range(at: 2).location != NSNotFound
            let valueRange = isDoubleQuoted ? match.range(at: 2) : match.range(at: 3)
            guard valueRange.location != NSNotFound else { return nil }
            return Attribute(
                name: nsTag.substring(with: match.range(at: 1)),
                value: nsTag.substring(with: valueRange),
                quote: isDoubleQuoted ? "\"" : "'",
                range: match.range
            )
        }
    }

    /// Decide what to do with one dependency. A `url` or `path` takes precedence over `version`,
    /// as it does for Cordova: with one present, the plugin is fetched from Git, not npm.
    private static func evaluate(tag: String, attributes: [Attribute]) -> Evaluation {
        if let location = attributes.first(where: { $0.name == "url" || $0.name == "path" }) {
            let parts = location.value.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            let reference = parts.count > 1 ? String(parts[1]) : ""
            guard !reference.isEmpty else {
                // No ref means the default branch: the fork's carries the fix, other sources' cannot
                // be told from here.
                return .kept(location.declaration, isFork(String(parts[0])) ? .current : .unverifiable)
            }
            return evaluate(pin: reference, declaredBy: location, in: tag, rewritingAs: location.name)
        }

        if let version = attributes.first(where: { $0.name == "version" }) {
            // An npm pin can only be fixed by moving to the fork, so the attribute becomes a `url`.
            return evaluate(pin: version.value, declaredBy: version, in: tag, rewritingAs: "url")
        }

        // No pin at all: npm's latest upstream release, which this tool does not look up.
        return .kept(nil, .unverifiable)
    }

    private static func evaluate(
        pin: String,
        declaredBy attribute: Attribute,
        in tag: String,
        rewritingAs name: String
    )
        -> Evaluation {
        guard let release = SwiftSupportRelease(pin) else {
            return .kept(attribute.declaration, .unverifiable)
        }
        guard release < minimumRelease else {
            return .kept(attribute.declaration, .current)
        }
        let replacement = "\(name)=\(attribute.quote)\(pinnedURL)\(attribute.quote)"
        let rewritten = (tag as NSString).replacingCharacters(in: attribute.range, with: replacement)
        return Evaluation(finding: .init(declaration: attribute.declaration, outcome: .bumped), rewrittenTag: rewritten)
    }

    /// Whether a Git URL points at the OutSystems fork, in any of the forms Cordova accepts.
    private static func isFork(_ url: String) -> Bool {
        var normalized = url.lowercased().trimmingCharacters(in: .whitespaces)
        while normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        if normalized.hasSuffix(".git") {
            normalized.removeLast(".git".count)
        }
        let path = "outsystems/cordova-plugin-add-swift-support"
        return normalized.hasSuffix("github.com/" + path) || normalized.hasSuffix("github.com:" + path)
    }
}
