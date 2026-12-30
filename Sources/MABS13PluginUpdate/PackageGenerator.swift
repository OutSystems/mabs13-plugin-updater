import Foundation

/// Handles generation of Swift Package Manager Package.swift files
public class PackageGenerator {
    /// Generate Package.swift content based on plugin metadata
    /// - Parameters:
    ///   - metadata: Plugin metadata containing dependencies
    ///   - sourcePath: Fallback path when no native sources are declared (defaults to "src/ios")
    ///   - fileManager: FileSystemManager for filesystem-based header detection (fallback)
    ///   - resolvedDependencies: Optional array of resolved dependencies (for auto-resolution)
    ///   - minimumIOSVersion: Minimum iOS version for the `platforms:` block
    /// - Returns: Complete Package.swift content as string
    public static func generatePackageSwift(
        from metadata: PluginMetadata,
        sourcePath: String = "src/ios",
        fileManager: FileSystemManager? = nil,
        resolvedDependencies: [ResolvedDependency]? = nil,
        resolvedPluginDependencies: [ResolvedPluginDependency]? = nil,
        minimumIOSVersion: IOSPlatformVersion = .toolchainMinimum
    )
        -> String {
        let packageName = metadata.packageName
        let (packageDepsString, targetDepsString) = buildDependencyStrings(
            from: metadata,
            resolvedDependencies: resolvedDependencies,
            resolvedPluginDependencies: resolvedPluginDependencies
        )
        let layout = computeNativeSourceLayout(from: metadata, defaultSourcePath: sourcePath)
        let metadataHeadersPath = computePublicHeadersPath(from: metadata.headerPaths, targetPath: layout.path)
        let publicHeadersPath = metadataHeadersPath.isEmpty
            ? (fileManager?.findPublicHeadersPath(in: layout.path) ?? "")
            : metadataHeadersPath
        let targetName = metadata.targetName
        let targetsContent = buildTargets(
            metadata: metadata,
            layout: layout,
            targetDependenciesString: targetDepsString,
            publicHeadersPath: publicHeadersPath
        )
        return """
        // swift-tools-version:5.9
        import PackageDescription
        
        let package = Package(
            name: "\(packageName)",
            platforms: [\(minimumIOSVersion.spmCode)],
            products: [
                .library(
                    name: "\(packageName)",
                    targets: ["\(targetName)"])
            ],
            dependencies: [
        \(packageDepsString)
            ],
            targets: [
        \(targetsContent)
            ]
        )
        """
    }

    private static func buildDependencyStrings(
        from metadata: PluginMetadata,
        resolvedDependencies: [ResolvedDependency]?,
        resolvedPluginDependencies: [ResolvedPluginDependency]?
    )
        -> (packageDeps: String, targetDeps: String) {
        // cordova-ios is tracked by branch on purpose: this is the dependency Apache's own plugin
        // documentation prescribes for a Cordova iOS 8 plugin manifest, and a generated manifest
        // should match the reference one. Pinning is not an option in the usual sense either, since
        // the repository's tags (rel/8.1.1) are not semantic versions, so a version requirement
        // cannot resolve them and only `.revision("rel/…")` would work.
        // https://cordova.apache.org/docs/en/latest/guide/platforms/ios/plugin.html
        var packageDependencies = [
            "        .package(url: \"https://github.com/apache/cordova-ios.git\", branch: \"master\")"
        ]
        var targetDependencies = [
            "                .product(name: \"Cordova\", package: \"cordova-ios\")"
        ]
        if let resolvedDeps = resolvedDependencies {
            addResolvedDependencies(
                resolvedDeps: resolvedDeps,
                packageDependencies: &packageDependencies,
                targetDependencies: &targetDependencies
            )
        } else {
            addUnresolvedDependencyComments(
                dependencies: metadata.dependencies,
                packageDependencies: &packageDependencies,
                targetDependencies: &targetDependencies
            )
        }
        if let resolvedPluginDeps = resolvedPluginDependencies {
            addResolvedPluginDependencies(
                resolvedPluginDeps: resolvedPluginDeps,
                packageDependencies: &packageDependencies,
                targetDependencies: &targetDependencies
            )
        } else {
            addUnresolvedPluginDependencyComments(
                dependencies: metadata.pluginDependencies,
                packageDependencies: &packageDependencies,
                targetDependencies: &targetDependencies
            )
        }
        for framework in metadata.localFrameworks {
            targetDependencies.append("                .target(name: \"\(framework.name)\")")
        }
        return (packageDependencies.joined(separator: ",\n"), targetDependencies.joined(separator: ",\n"))
    }

    /// Build SPM resource entries (`.copy(...)` / `.process(...)`) from parsed <resource-file> elements.
    /// Paths inside `sourcePath` are normalized to be relative to the target's path, because SPM
    /// requires resource paths to be inside the target. Resources outside the target path are skipped.
    /// `.bundle` directories use `.copy` to preserve structure; everything else uses `.process`.
    private static func buildResourceEntries(resources: [ResourceFile], sourcePath: String) -> [String] {
        let prefix = sourcePath + "/"
        return resources.compactMap { resource -> String? in
            let relativePath: String
            if resource.path.hasPrefix(prefix) {
                relativePath = String(resource.path.dropFirst(prefix.count))
            } else if resource.path == sourcePath {
                return nil
            } else {
                // SPM requires resources to be inside the target path. Skip silently.
                return nil
            }
            let rule = resource.path.hasSuffix(".bundle") ? "copy" : "process"
            return ".\(rule)(\"\(relativePath)\")"
        }
    }

    /// Extract package name from Git URL for use in target dependencies
    /// - Parameter url: Git repository URL
    /// - Returns: Package name (typically repository name)
    private static func extractPackageName(from url: String) -> String {
        // Extract repository name from URL (handles github.com/owner/repo.git format)
        let components = url.components(separatedBy: "/")
        if let lastComponent = components.last {
            // Remove .git extension if present
            return lastComponent.hasSuffix(".git")
                ? String(lastComponent.dropLast(4))
                : lastComponent
        }
        return "UnknownPackage"
    }

    // MARK: - Native Source Layout Helpers

    /// Check that generated Package.swift contains all required top-level elements.
    /// This is a structural presence check, not a Swift syntax validator.
    /// - Parameter content: Package.swift content to check
    /// - Returns: true if all required elements are present
    public static func hasRequiredPackageElements(_ content: String) -> Bool {
        let requiredElements = [
            "swift-tools-version",
            "import PackageDescription",
            "let package = Package(",
            "name:",
            "targets:"
        ]

        return requiredElements.allSatisfy { content.contains($0) }
    }
}

// MARK: - Target Content Building

extension PackageGenerator {
    /// Build the content inside `targets: [...]`: the plugin's target or, when its sources mix Swift with
    /// C-family files, one target per language, since SwiftPM cannot compile both in one before tools version
    /// 6.5. The two share `path` and list their own files. The one with the plugin's iOS class is the main
    /// target: it keeps the plugin's target name, is the one in the product, and depends on the other.
    fileprivate static func buildTargets(
        metadata: PluginMetadata,
        layout: NativeSourceLayout,
        targetDependenciesString: String,
        publicHeadersPath: String
    )
        -> String {
        let linkerSettings = metadata.systemFrameworks.map { LinkerSetting.linkedFramework($0.name) }
            + metadata.systemLibraries.map { LinkerSetting.linkedLibrary($0.name) }
        let resources = buildResourceEntries(resources: metadata.resources, sourcePath: layout.path)
        // SwiftPM requires the directory even when a C-family target has no headers
        let headersPath = publicHeadersPath.isEmpty && metadata.nativeSources.contains(where: \.isCFamily)
            ? "." : publicHeadersPath
        guard metadata.isMixedLanguage else {
            return buildTargetsContent(
                targetName: metadata.targetName,
                localFrameworks: metadata.localFrameworks,
                targetDependenciesString: targetDependenciesString,
                sourcePath: layout.path,
                publicHeadersPath: headersPath,
                explicitSources: layout.sources,
                cSettings: layout.cSettings,
                linkerSettings: linkerSettings,
                resources: resources
            )
        }

        let helperName = (metadata.iosPackageClass?.sanitizedSwiftIdentifier ?? metadata.targetName)
            + (metadata.hasSwiftClass ? "ObjectiveC" : "Swift")
        func target(isSwift: Bool) -> String {
            let isMain = isSwift == metadata.hasSwiftClass
            let sources = metadata.nativeSources.filter { isSwift ? $0.isSwift : $0.isCFamily }
            return buildTargetsContent(
                targetName: isMain ? metadata.targetName : helperName,
                localFrameworks: isMain ? [] : metadata.localFrameworks,
                targetDependenciesString: targetDependenciesString
                    + (isMain ? ",\n                .target(name: \"\(helperName)\")" : ""),
                sourcePath: layout.path,
                publicHeadersPath: isSwift ? "" : headersPath,
                explicitSources: sources.map { relativePath($0.path, to: layout.path) },
                cSettings: isSwift ? [] : layout.cSettings,
                linkerSettings: isMain ? linkerSettings : [],
                resources: isMain ? resources : []
            )
        }
        return target(isSwift: !metadata.hasSwiftClass) + ",\n" + target(isSwift: metadata.hasSwiftClass)
    }

    /// Build the content inside `targets: [...]`, including `.binaryTarget` entries
    /// for local xcframeworks followed by the main source target.
    fileprivate static func buildTargetsContent(
        targetName: String,
        localFrameworks: [LocalXCFramework],
        targetDependenciesString: String,
        sourcePath: String,
        publicHeadersPath: String,
        explicitSources: [String] = [],
        cSettings: [CCompilerSetting] = [],
        linkerSettings: [LinkerSetting] = [],
        resources: [String] = []
    )
        -> String {
        var result = localFrameworks.map(renderBinaryTarget).joined()
        let excludePaths = computeExcludePaths(
            localFrameworks: localFrameworks,
            sourcePath: sourcePath,
            explicitSources: explicitSources
        )
        result += "        .target(\n"
        result += "            name: \"\(targetName)\",\n"
        result += "            dependencies: [\n\(targetDependenciesString)\n            ],\n"
        result += "            path: \"\(sourcePath)\""
        result += renderStringArrayBlock(label: "sources", values: explicitSources)
        result += renderStringArrayBlock(label: "exclude", values: excludePaths)
        result += renderRawArrayBlock(label: "resources", values: resources)
        if !publicHeadersPath.isEmpty {
            result += ",\n            publicHeadersPath: \"\(publicHeadersPath)\""
        }
        result += renderRawArrayBlock(label: "cSettings", values: cSettings.map(\.spmCode))
        result += renderRawArrayBlock(label: "linkerSettings", values: linkerSettings.map(\.spmCode))
        result += ")"
        return result
    }

    private static func renderBinaryTarget(_ framework: LocalXCFramework) -> String {
        """
                .binaryTarget(
                    name: "\(framework.name)",
                    path: "\(framework.path)"
                ),
        
        """
    }

    /// When explicit sources are provided (multi-dir case) xcframeworks are not included
    /// in explicitSources, so no exclude: block is needed.
    private static func computeExcludePaths(
        localFrameworks: [LocalXCFramework],
        sourcePath: String,
        explicitSources: [String]
    )
        -> [String] {
        guard explicitSources.isEmpty else { return [] }
        let prefix = sourcePath + "/"
        return localFrameworks.compactMap { fw in
            guard fw.path.hasPrefix(prefix) else { return nil }
            return String(fw.path.dropFirst(prefix.count))
        }
    }

    private static func renderStringArrayBlock(label: String, values: [String]) -> String {
        guard !values.isEmpty else { return "" }
        let lines = values.map { "                \"\($0)\"" }.joined(separator: ",\n")
        return ",\n            \(label): [\n\(lines)\n            ]"
    }

    private static func renderRawArrayBlock(label: String, values: [String]) -> String {
        guard !values.isEmpty else { return "" }
        let lines = values.map { "                \($0)" }.joined(separator: ",\n")
        return ",\n            \(label): [\n\(lines)\n            ]"
    }
}

// MARK: - Dependency Generation Helpers

private extension PackageGenerator {
    static func addResolvedDependencies(
        resolvedDeps: [ResolvedDependency],
        packageDependencies: inout [String],
        targetDependencies: inout [String]
    ) {
        for resolvedDep in resolvedDeps {
            if let spmDep = resolvedDep.spmDependency {
                let packageEntry = "        .package(url: \"\(spmDep.url)\", \(spmDep.requirement.description))"
                packageDependencies.append(packageEntry)
                let productName = spmDep.productName ?? resolvedDep.originalPod.name
                let pkgName = spmDep.packageName ?? extractPackageName(from: spmDep.url)
                let targetEntry = "                .product(name: \"\(productName)\", package: \"\(pkgName)\")"
                targetDependencies.append(targetEntry)
            } else {
                let todoPackage = "        // TODO: Convert CocoaPods dependency: " +
                    "\(resolvedDep.originalPod.description) (\(resolvedDep.status.description))"
                packageDependencies.append(todoPackage)
                let todoTarget = "                // TODO: Add Swift Package equivalent for: " +
                    "\(resolvedDep.originalPod.description)"
                targetDependencies.append(todoTarget)
            }
        }
    }

    static func addUnresolvedDependencyComments(
        dependencies: [PodDependency],
        packageDependencies: inout [String],
        targetDependencies: inout [String]
    ) {
        for dependency in dependencies {
            packageDependencies.append("        // TODO: Convert CocoaPods dependency: \(dependency.description)")
            targetDependencies
                .append("                // TODO: Add Swift Package equivalent for: \(dependency.description)")
        }
    }

    static func addResolvedPluginDependencies(
        resolvedPluginDeps: [ResolvedPluginDependency],
        packageDependencies: inout [String],
        targetDependencies: inout [String]
    ) {
        for resolved in resolvedPluginDeps {
            if let spmDep = resolved.spmDependency {
                packageDependencies.append(
                    "        .package(url: \"\(spmDep.url)\", \(spmDep.requirement.description))"
                )
                let productName = spmDep.productName ?? resolved.original.id
                let pkgName = spmDep.packageName ?? extractPackageName(from: spmDep.url)
                targetDependencies.append(
                    "                .product(name: \"\(productName)\", package: \"\(pkgName)\")"
                )
            } else {
                let reason = resolved.status.description
                packageDependencies.append(
                    "        // TODO: Cordova plugin dependency (\(reason)): \(resolved.original.description)"
                )
                targetDependencies.append(
                    "                // TODO: Add SPM equivalent for Cordova plugin: \(resolved.original.id)"
                )
            }
        }
    }

    static func addUnresolvedPluginDependencyComments(
        dependencies: [CordovaPluginDependency],
        packageDependencies: inout [String],
        targetDependencies: inout [String]
    ) {
        for dep in dependencies {
            packageDependencies.append(
                "        // TODO: Cordova plugin dependency (run --auto-resolve to check): \(dep.description)"
            )
            targetDependencies.append(
                "                // TODO: Add SPM equivalent for Cordova plugin: \(dep.id)"
            )
        }
    }
}
