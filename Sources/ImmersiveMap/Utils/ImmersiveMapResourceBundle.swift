// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The engine's resource bundle, `ImmersiveMap_ImmersiveMap.bundle`: the
/// shader library (`default.metallib`), the pin, the overview archive and
/// the tree model. Every read of an engine resource
/// goes through `bundle()`, never through `Bundle.module` directly.
///
/// The resources always travel with the engine in this one bundle, and in an
/// app the bundle is always inside the app. So the lookup has one rule:
///
/// - In an app (the main bundle is an `.app`): the bundle in the app's
///   resources, `Contents/Resources` on macOS, and nowhere else. An app
///   without it gets `NotFound`.
/// - In a program that is no app (the engine's tests, a command-line tool),
///   where SwiftPM puts the bundle beside the executable: `Bundle.module`.
///
/// `Bundle.module` is never asked in an app. SwiftPM's command line
/// generates it to look beside the app's `Contents`, where code signing
/// allows nothing, and then at the absolute path of the build folder it
/// compiles into the binary. An app built with `swift build` and wrapped by
/// a script would read the engine's resources from the developer's disk,
/// and stop on any other Mac when `Bundle.module` finds nothing.
enum ImmersiveMapResourceBundle {
    /// The bundle's folder name, the one SwiftPM and Xcode both give it.
    static let bundleName = "ImmersiveMap_ImmersiveMap.bundle"

    /// The app holds no engine resource bundle in its resources.
    struct NotFound: Error, Equatable, CustomStringConvertible, LocalizedError {
        /// The folder the bundle was looked for in: the app's resources.
        let searchedDirectory: URL

        var description: String {
            "The map's resource bundle \(ImmersiveMapResourceBundle.bundleName) is not in the app's resources at \(searchedDirectory.path)."
        }

        var errorDescription: String? { description }
    }

    /// The engine's resource bundle, located once per process.
    static func bundle() throws -> Bundle {
        try located.get()
    }

    private static let located: Result<Bundle, NotFound> = locate(mainBundle: .main,
                                                                  moduleBundle: { Bundle.module })

    /// The rule of the type's comment, for a main bundle. `moduleBundle` is
    /// asked only when the main bundle is no app.
    static func locate(mainBundle: Bundle, moduleBundle: () -> Bundle) -> Result<Bundle, NotFound> {
        guard let bundle = PackageResourceBundle.locate(named: bundleName,
                                                        mainBundle: mainBundle,
                                                        moduleBundle: moduleBundle) else {
            return .failure(NotFound(searchedDirectory: mainBundle.resourceURL ?? mainBundle.bundleURL))
        }
        return .success(bundle)
    }

    /// Whether the bundle is an application's, on macOS or on iOS.
    static func isApp(_ bundle: Bundle) -> Bool {
        PackageResourceBundle.isApp(bundle)
    }
}

/// The rule of `ImmersiveMapResourceBundle` for any target of the package
/// that ships resources of its own: in an app the target's bundle is in
/// the app's resources and nowhere else, and only a program that is no
/// app takes the target's `Bundle.module`.
package enum PackageResourceBundle {
    /// - Parameter name: the bundle's file name, `<package>_<target>.bundle`.
    /// - Returns: nil for an app that does not hold the bundle.
    package static func locate(named name: String,
                               mainBundle: Bundle = .main,
                               moduleBundle: () -> Bundle) -> Bundle? {
        guard isApp(mainBundle) else {
            return moduleBundle()
        }
        let resources = mainBundle.resourceURL ?? mainBundle.bundleURL
        let url = resources.appendingPathComponent(name, isDirectory: true)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              isDirectory.boolValue else {
            return nil
        }
        return Bundle(url: url)
    }

    package static func isApp(_ bundle: Bundle) -> Bool {
        bundle.bundleURL.pathExtension == "app"
    }
}
