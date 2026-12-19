// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

/// The app's handle on how dark it is on the map, one number from 0 for the
/// day to 1 for the night, the evening about 0.4. Attach it with
/// `ImmersiveMapView.darkness(_:)` and set the number at any time:
///
///     @State private var darkness = ImmersiveMapDarknessController()
///
///     ImmersiveMapView()
///         .darkness(darkness)
///
///     darkness.setDarkness(0.4)      // the evening
///     darkness.useStyleDarkness()    // back to the style file's
///
/// The 3D models of the model archive follow it: their walls darken evenly,
/// and their windows and signs light up and go out at the thresholds of the
/// style's table (`ImmersiveMapSettings.ModelLightingSettings`). The
/// extruded buildings, the ground and the roads take the style's colours
/// and do not, so an app that brings the night changes its style file as
/// well.
///
/// Until the app sets a darkness, the style's holds
/// (`ModelLightingSettings.darkness`). The app's own holds over the
/// style's, through a change of the style too, until `useStyleDarkness()`.
/// It can be set on every frame: it is a uniform of the next frame, which
/// the map draws by itself, and nothing is loaded or prepared again. To
/// keep a still capture at the same hour, hand the number to its settings
/// (`ImmersiveMapSettings.modelLighting(darkness:)`). A tour's video is
/// recorded at the darkness the map has when the recording starts.
///
/// Thread-safe (`@unchecked Sendable`): all mutable state is serialized by
/// `lock`, so the darkness can be read and set from any thread.
public final class ImmersiveMapDarknessController: @unchecked Sendable {
    private let lock = NSLock()
    private var appValue: Double?
    private var styleValue: Double?
    private var changeHandler: (() -> Void)?
    private weak var changeHandlerOwner: AnyObject?

    /// A controller that leaves the darkness to the style.
    public init() {}

    /// The darkness the map draws by: the app's, or the style's while the
    /// app has set none. Nil while the app has set none and the controller
    /// is attached to no map.
    public var darkness: Double? {
        lock.withLock { appValue ?? styleValue }
    }

    /// Whether the darkness is the app's (`setDarkness(_:)`) and not the
    /// style's.
    public var isSetByApp: Bool {
        lock.withLock { appValue != nil }
    }

    /// Sets the darkness over the style's. A value outside `0...1` is held
    /// to it. One that is not a finite number is refused, and the darkness
    /// stays as it was.
    public func setDarkness(_ darkness: Double) {
        guard let darkness = ImmersiveMapSettings.ModelLightingSettings.clampedDarkness(darkness) else { return }
        setAppValue(darkness)
    }

    /// Gives the darkness back to the style file.
    public func useStyleDarkness() {
        setAppValue(nil)
    }

    // MARK: - The map view's side

    /// The darkness the app set, nil while the style's holds.
    var appDarkness: Double? {
        lock.withLock { appValue }
    }

    /// The style's darkness as the attached map has it, nil with no map.
    func setStyleDarkness(_ darkness: Double?, owner: AnyObject) {
        lock.withLock {
            if changeHandlerOwner === owner {
                styleValue = darkness
            }
        }
    }

    func setChangeHandler(_ handler: (() -> Void)?, owner: AnyObject) {
        lock.withLock {
            changeHandler = handler
            changeHandlerOwner = owner
        }
    }

    /// Lets go of the map only if `owner` still owns the handler: tearing
    /// down an old host view must not detach the controller from a new view
    /// that has already rebound it to itself.
    func clearChangeHandler(ownedBy owner: AnyObject) {
        lock.withLock {
            if changeHandlerOwner === owner {
                changeHandler = nil
                changeHandlerOwner = nil
                styleValue = nil
            }
        }
    }

    /// Takes the value, and asks the map for a frame when it is another.
    private func setAppValue(_ darkness: Double?) {
        lock.lock()
        let isChanged = appValue != darkness
        appValue = darkness
        let changeHandler = changeHandler
        lock.unlock()
        if isChanged {
            changeHandler?()
        }
    }
}
