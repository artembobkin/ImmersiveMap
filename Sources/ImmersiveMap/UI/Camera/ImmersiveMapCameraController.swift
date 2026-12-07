// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation

enum ImmersiveMapCameraCommand {
    case jump(ImmersiveMapCameraPosition, ImmersiveMapCameraPadding?)
    case fly(ImmersiveMapCameraPosition, ImmersiveMapCameraPadding?, CameraFlightOptions, ((Bool) -> Void)?)
    case cancelFlight
    case follow(ImmersiveMapGeoPath, TimeInterval, ImmersiveMapPathAnimationCurve,
                ImmersiveMapCameraFollowOptions, ((Bool) -> Void)?)
    case cancelFollow
    case setAngleTarget(bearing: Float, pitch: Float)
}

/// Public command/callback surface for app-driven camera control.
/// Accumulates commands until attached to a view and keeps the latest camera position for callers.
public final class ImmersiveMapCameraController {
    private let lock = NSLock()
    private var currentPosition: ImmersiveMapCameraPosition?
    private var currentSnapshot: ImmersiveMapCameraSnapshot?
    private var pendingCommands: [ImmersiveMapCameraCommand] = []
    private var commandHandler: ((ImmersiveMapCameraCommand) -> Void)?
    /// Owner of the current attachment (the camera runtime of a specific host view).
    /// Read and written only on main (see performOnMain).
    private weak var runtimeOwner: AnyObject?

    public var onMapBackgroundTap: (() -> Void)?
    public var onUserInteractionBegan: (() -> Void)?
    public var onCameraPositionChanged: ((ImmersiveMapCameraPosition) -> Void)?
    public var onCameraSnapshotChanged: ((ImmersiveMapCameraSnapshot) -> Void)?

    /// Internal subscribers to the start of a user gesture (e.g. the camera tour).
    /// A separate list so as not to conflict with the public `onUserInteractionBegan`.
    @MainActor private var userInteractionObservers: [UUID: () -> Void] = [:]

    public init() {}

    /// Sets the camera at `position` at once. `padding` sets the camera's
    /// padding with it (`ImmersiveMapCameraPadding`), and nil leaves the
    /// padding as it is.
    public func jump(to position: ImmersiveMapCameraPosition,
                     padding: ImmersiveMapCameraPadding? = nil) {
        updateCurrentCameraPosition(position)
        enqueue(.jump(position, padding))
    }

    /// Flies the camera to `position`. `padding` is the camera's padding
    /// at the end of the flight (`ImmersiveMapCameraPadding`), which the
    /// flight reaches together with the position, by the same easing: nil
    /// leaves the padding as it is. A flight to the position the camera
    /// already has, with another padding, moves the picture alone.
    ///
    ///     // The planet rising from the bottom edge becomes the whole globe.
    ///     camera.fly(to: ImmersiveMapCameraPosition(latitudeDegrees: 8, longitudeDegrees: 18, zoom: 0.8),
    ///                padding: .zero)
    ///
    /// `completion` is called once: `true` when the flight landed, `false`
    /// when another camera command, a cancel or the user's gesture ended
    /// it, in which case the padding stays where the flight left it.
    public func fly(to position: ImmersiveMapCameraPosition,
                    padding: ImmersiveMapCameraPadding? = nil,
                    options: CameraFlightOptions = .default,
                    completion: ((Bool) -> Void)? = nil) {
        enqueue(.fly(position, padding, options, completion))
    }

    public func cancelFlight() {
        enqueue(.cancelFlight)
    }

    /// Travels the camera along `path` over `duration` seconds, the same
    /// traversal a scene model gets from
    /// `ImmersiveMapSceneModelsController.animate(id:along:duration:)`. Start
    /// both with the same duration and curve and the camera stays on the model.
    ///
    /// The camera keeps whatever zoom and pitch it has unless `options` names
    /// them, so the app can keep zooming while the camera travels. `completion`
    /// is called exactly once: `true` when the traversal ran out, `false` when
    /// it was superseded by another camera command, cancelled, or interrupted
    /// by the user taking the camera.
    public func follow(path: ImmersiveMapGeoPath,
                       duration: TimeInterval,
                       curve: ImmersiveMapPathAnimationCurve = .easeOut,
                       options: ImmersiveMapCameraFollowOptions = .default,
                       completion: ((Bool) -> Void)? = nil) {
        enqueue(.follow(path, duration, curve, options, completion))
    }

    public func cancelFollow() {
        enqueue(.cancelFollow)
    }

    /// Smoothly steers the camera angles (bearing/pitch, in radians) toward the target, for interactive controls.
    /// Unlike `jump`, the actual angles approach the target frame by frame (smoothing).
    func setCameraAngleTarget(bearingRadians: Float, pitchRadians: Float) {
        enqueue(.setAngleTarget(bearing: bearingRadians, pitch: pitchRadians))
    }

    public func currentCameraPosition() -> ImmersiveMapCameraPosition? {
        lock.lock()
        defer { lock.unlock() }
        return currentPosition
    }

    public func currentCameraSnapshot() -> ImmersiveMapCameraSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return currentSnapshot
    }

    /// The coordinate under a point of the map view, in the view's own
    /// points with the origin at its top left corner, the space a tap and
    /// `ImmersiveMapSelectionController.onMapBackgroundTap` hand a point
    /// in. It answers for any point, tapped or not: the centre of the
    /// view, where a reticle stands, as well as a tap.
    ///
    ///     selection.onMapBackgroundTap = { point in
    ///         if let coordinate = camera.coordinate(at: point) {
    ///             dropPin(at: coordinate)
    ///         }
    ///     }
    ///
    /// Nil where the point is not on the map: outside the globe's disc,
    /// above the horizon of a tilted map. Nil too while the controller is
    /// attached to no map view, and before the map has drawn its first
    /// frame.
    ///
    /// The answer is by the frame last drawn, on the globe, the flat map
    /// and the transition between them alike: a jump made in the same
    /// turn of the run loop shows in it only after the next frame. With
    /// the ground relief on, the place is the one on the ground's base
    /// plane and not on the risen ground, so under a tilted camera it is
    /// off by the parallax of the height there.
    @MainActor
    public func coordinate(at point: CGPoint) -> GeoCoordinate? {
        (runtimeOwner as? ImmersiveMapCameraRuntime)?.coordinate(at: point)
    }

    /// The point of the map view a coordinate is drawn at, in the view's
    /// own points with the origin at its top left corner: the inverse of
    /// `coordinate(at:)`, by the same frame and with the same limits. Nil
    /// where the map does not show the coordinate (the far side of the
    /// globe, behind the camera). A point outside the view's bounds is
    /// still a point: the place is on the map and off the screen.
    @MainActor
    public func point(for coordinate: GeoCoordinate) -> CGPoint? {
        (runtimeOwner as? ImmersiveMapCameraRuntime)?.point(for: coordinate)
    }

    /// Attaches the controller to the map runtime and replays the accumulated commands.
    /// `owner` is remembered so detaching is strictly owner-scoped.
    func attachRuntime(owner: AnyObject,
                       commandHandler: @escaping (ImmersiveMapCameraCommand) -> Void) {
        performOnMain {
            self.runtimeOwner = owner
            self.commandHandler = commandHandler
            let commands = self.pendingCommands
            self.pendingCommands.removeAll(keepingCapacity: true)
            commands.forEach(commandHandler)
        }
    }

    /// Detaches the controller only if `owner` still owns it.
    /// SwiftUI first creates the new host view and then dismantles the old one:
    /// dismantling the old view must not wipe the attachment and caches that
    /// the new view has already installed for the same controller.
    func detachRuntime(owner: AnyObject) {
        performOnMain {
            guard self.runtimeOwner === owner else {
                return
            }

            self.runtimeOwner = nil
            self.commandHandler = nil
            self.updateCurrentCameraPosition(nil)
            self.updateCurrentCameraSnapshot(nil)
        }
    }

    func updateCurrentCameraPosition(_ position: ImmersiveMapCameraPosition?) {
        lock.lock()
        currentPosition = position
        lock.unlock()
    }

    func updateCurrentCameraSnapshot(_ snapshot: ImmersiveMapCameraSnapshot?) {
        lock.lock()
        currentSnapshot = snapshot
        lock.unlock()
    }

    private func enqueue(_ command: ImmersiveMapCameraCommand) {
        performOnMain {
            guard let commandHandler = self.commandHandler else {
                self.pendingCommands.append(command)
                return
            }

            commandHandler(command)
        }
    }

    func notifyMapBackgroundTap() {
        onMapBackgroundTap?()
    }

    @MainActor func addUserInteractionObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        userInteractionObservers[token] = observer
        return token
    }

    @MainActor func removeUserInteractionObserver(_ token: UUID) {
        userInteractionObservers[token] = nil
    }

    @MainActor func notifyUserInteractionBegan() {
        onUserInteractionBegan?()
        userInteractionObservers.values.forEach { $0() }
    }

    func notifyCameraPositionChanged(_ position: ImmersiveMapCameraPosition) {
        updateCurrentCameraPosition(position)
        onCameraPositionChanged?(position)
    }

    func notifyCameraSnapshotChanged(_ snapshot: ImmersiveMapCameraSnapshot) {
        updateCurrentCameraSnapshot(snapshot)
        onCameraSnapshotChanged?(snapshot)
    }
}
