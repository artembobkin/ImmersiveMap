// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

#if canImport(UIKit)

import UIKit

/// Owns the main map canvas gestures and translates UIKit events into camera,
/// selection, and render-loop commands for `ImmersiveMapUIView`.
/// Does not manage control-zone gestures, but exposes `panGesture` so zones can
/// set up recognition priority via `require(toFail:)`.
final class MapGestureController: NSObject, UIGestureRecognizerDelegate {
    private enum InteractionGestureKind {
        case pan
        case pinch
        case rotation
        case tilt

        var interactionSource: ImmersiveMapInteractionRuntime.Source {
            switch self {
            case .pan:
                return .mapPan
            case .pinch:
                return .mapPinch
            case .rotation:
                return .mapRotation
            case .tilt:
                return .mapTilt
            }
        }
    }

    private weak var mapView: ImmersiveMapUIView?
    let panGesture: UIPanGestureRecognizer
    private let tapGesture: UITapGestureRecognizer
    private let doubleTapGesture: UITapGestureRecognizer
    /// The touch screen's secondary tap: a long press, for a feature that
    /// picks by it.
    private let longPressGesture: UILongPressGestureRecognizer
    private let rotationGesture: UIRotationGestureRecognizer
    private let pinchGesture: UIPinchGestureRecognizer
    private let tiltGesture: UIPanGestureRecognizer
    /// Which one meaning the two fingers on the map have: zoom and rotation,
    /// or tilt, never both (`TwoFingerGestureArbiter`).
    private var twoFingers = TwoFingerGestureArbiter()
    /// The two-finger gestures that have told the interaction runtime they
    /// are under way, so that each ends only what it began.
    private var activeTwoFingerKinds: Set<InteractionGestureKind> = []
    /// Whether a finger of the touch lifted while it tilted: the tilt is
    /// over until all the fingers are up.
    private var isTiltSpent = false
    /// The touch under way stopped a glide: lifted in place it is no tap,
    /// since it was meant for the glide and not for what lay under it.
    private var touchStoppedGlide = false
    /// Where the pinch last was and how far apart its fingers were, in
    /// points: what the zoom glides on from as they lift.
    private var lastPinch: (anchorPoint: CGPoint, fingerDistance: Double)?

    init(mapView: ImmersiveMapUIView) {
        self.mapView = mapView
        self.panGesture = UIPanGestureRecognizer()
        self.tapGesture = UITapGestureRecognizer()
        self.doubleTapGesture = UITapGestureRecognizer()
        self.longPressGesture = UILongPressGestureRecognizer()
        self.rotationGesture = UIRotationGestureRecognizer()
        self.pinchGesture = UIPinchGestureRecognizer()
        self.tiltGesture = UIPanGestureRecognizer()
        super.init()

        configureGestures(in: mapView)
    }

    func setPanInteractionActiveForTesting(_ isActive: Bool) {
        setInteractionActive(isActive,
                             gestureKind: .pan)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if (gestureRecognizer is UIRotationGestureRecognizer && otherGestureRecognizer is UIPinchGestureRecognizer) ||
            (gestureRecognizer is UIPinchGestureRecognizer && otherGestureRecognizer is UIRotationGestureRecognizer) {
            return true
        }
        // The two-finger tilt must run alongside pinch and rotation: all three
        // recognize the same pair of touches, and without this the first one
        // to begin would lock the other two out for the whole touch sequence.
        // `TwoFingerGestureArbiter` then lets only one meaning move the camera.
        if gestureRecognizer === tiltGesture || otherGestureRecognizer === tiltGesture {
            return otherGestureRecognizer is UIPinchGestureRecognizer ||
                otherGestureRecognizer is UIRotationGestureRecognizer ||
                gestureRecognizer is UIPinchGestureRecognizer ||
                gestureRecognizer is UIRotationGestureRecognizer
        }
        return false
    }

    /// A touch that starts on an interactive SwiftUI annotation goes entirely to
    /// its content: the map gestures (pan/pinch/rotation/tap/doubleTap) never
    /// receive such a touch. The recognizers are attached to the host view and
    /// without this filter would see touches on all subviews.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === doubleTapGesture, isDoubleTapWanted == false {
            return false
        }
        // The long press exists only while a feature picks by it.
        if gestureRecognizer === longPressGesture, mapView?.tapHandler.isClaimed(.secondary) != true {
            return false
        }
        guard let mapView,
              let annotationContainer = mapView.annotationRuntime.annotationContainerViewIfLoaded,
              let touchView = touch.view else {
            return true
        }
        return touchView.isDescendant(of: annotationContainer) == false
    }

    /// A single tap (selection) waits for the double tap (anchored zoom)
    /// to fail, while the double tap zooms. Asked for every tap, so the
    /// setting applies live.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer === tapGesture && otherGestureRecognizer === doubleTapGesture && isDoubleTapWanted
    }

    /// Whether the double tap does anything: it zooms
    /// (`CameraSettings.isDoubleTapZoomEnabled`), or a feature of the map
    /// takes it as its own (the tile grid selecting by it). When it does
    /// nothing it receives no touch, and the single tap waits for
    /// nothing: it acts as the finger lifts.
    private var isDoubleTapWanted: Bool {
        guard let mapView else { return true }
        return mapView.cameraRuntime.currentSettings.camera.isDoubleTapZoomEnabled
            || mapView.tapHandler.isClaimed(.double)
    }

    private func configureGestures(in mapView: ImmersiveMapUIView) {
        panGesture.addTarget(self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        panGesture.maximumNumberOfTouches = 1
        mapView.addGestureRecognizer(panGesture)

        doubleTapGesture.addTarget(self, action: #selector(handleDoubleTap(_:)))
        doubleTapGesture.delegate = self
        doubleTapGesture.numberOfTapsRequired = 2
        mapView.addGestureRecognizer(doubleTapGesture)

        tapGesture.addTarget(self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        tapGesture.numberOfTapsRequired = 1
        mapView.addGestureRecognizer(tapGesture)

        longPressGesture.addTarget(self, action: #selector(handleLongPress(_:)))
        longPressGesture.delegate = self
        mapView.addGestureRecognizer(longPressGesture)

        rotationGesture.addTarget(self, action: #selector(handleRotation(_:)))
        rotationGesture.delegate = self
        mapView.addGestureRecognizer(rotationGesture)

        pinchGesture.addTarget(self, action: #selector(handlePinch(_:)))
        pinchGesture.delegate = self
        mapView.addGestureRecognizer(pinchGesture)

        tiltGesture.addTarget(self, action: #selector(handleTilt(_:)))
        tiltGesture.delegate = self
        tiltGesture.minimumNumberOfTouches = 2
        tiltGesture.maximumNumberOfTouches = 2
        mapView.addGestureRecognizer(tiltGesture)
    }

    /// A finger came down on the map (`ImmersiveMapUIView.touchesBegan`).
    func touchCameDown() {
        touchStoppedGlide = mapView?.cameraAnimationRuntime.stopGlides() ?? false
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard let mapView, touchStoppedGlide == false else { return }

        mapView.tapHandler.handleMapTap(at: gesture.location(in: mapView))
    }

    /// A long press picks for a feature that picks by the secondary tap
    /// (the tile grid, by its settings), as the press is recognized.
    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard let mapView, gesture.state == .began else { return }

        mapView.tapHandler.handleClaimedTap(.secondary, at: gesture.location(in: mapView))
    }

    /// Double tap zooms the map in by one zoom level toward the tap point:
    /// the world point under the finger stays put (see `zoomAnchorFactor`).
    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard let mapView,
              mapView.cameraRuntime.currentCameraState() != nil else {
            return
        }
        // A feature that picks by the double tap has it, and the map does
        // not zoom.
        if mapView.tapHandler.isClaimed(.double) {
            mapView.tapHandler.handleClaimedTap(.double, at: gesture.location(in: mapView))
            return
        }

        let anchorPoint = gesture.location(in: mapView)
        guard let targetPosition = mapView.cameraRuntime.anchoredZoomTargetPosition(zoomDelta: 1.0,
                                                                                    anchorPoint: anchorPoint) else {
            return
        }

        mapView.cameraRuntime.notifyUserInteractionBegan()
        mapView.cameraAnimationRuntime.startCameraFlight(to: targetPosition,
                                                         options: CameraFlightOptions(duration: 0.35),
                                                         completion: nil,
                                                         currentTime: CACurrentMediaTime())
    }

    @objc private func handleRotation(_ gesture: UIRotationGestureRecognizer) {
        defer { mapView?.updateTouchDownRendering() }
        guard let mapView,
              mapView.cameraRuntime.currentCameraState() != nil else {
            return
        }

        switch gesture.state {
        case .began, .changed:
            observeTwoFingers(gesture, in: mapView)
            switch twoFingers.mode {
            case .rotate, .idle:
                activateTwoFingerGesture(.rotation)
                let settings = mapView.cameraRuntime.currentSettings.camera
                mapView.cameraRuntime.rotateCameraYaw(delta: Float(gesture.rotation) * settings.rotationGestureSensitivity)
                gesture.rotation = 0
            case .zoom, .tilt:
                gesture.rotation = 0
            case .undecided:
                // Held: the turn so far is applied if the touch turns out a turn.
                break
            }
        case .possible:
            break
        default:
            endTwoFingerGesture(.rotation)
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let mapView,
              mapView.cameraRuntime.currentCameraState() != nil else {
            return
        }

        updateInteractionState(for: gesture.state,
                               gestureKind: .pan)

        let translation = gesture.translation(in: mapView)
        let settings = mapView.cameraRuntime.currentSettings.camera
        mapView.cameraRuntime.panCamera(deltaX: Double(translation.x) * settings.gesturePanTranslationScale,
                                        deltaY: Double(translation.y) * settings.gesturePanTranslationScale)
        gesture.setTranslation(.zero, in: mapView)

        switch gesture.state {
        case .ended:
            mapView.cameraRuntime.endPan()
            mapView.cameraAnimationRuntime.startGlobeCameraPanInertiaIfNeeded(initialVelocity: gesture.velocity(in: mapView))
        case .cancelled, .failed:
            mapView.cameraRuntime.endPan()
            mapView.cameraAnimationRuntime.cancelGlobeCameraPanInertia()
        case .began, .changed, .possible:
            break
        @unknown default:
            mapView.cameraRuntime.endPan()
            mapView.cameraAnimationRuntime.cancelGlobeCameraPanInertia()
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        defer { mapView?.updateTouchDownRendering() }
        guard let mapView,
              mapView.cameraRuntime.currentCameraState() != nil else {
            return
        }

        switch gesture.state {
        case .began, .changed:
            observeTwoFingers(gesture, in: mapView)
            switch twoFingers.mode {
            case .zoom, .idle:
                activateTwoFingerGesture(.pinch)
                let anchorPoint = gesture.location(in: mapView)
                mapView.cameraRuntime.zoomCamera(scale: gesture.scale,
                                                 velocity: gesture.velocity,
                                                 anchorPoint: anchorPoint)
                gesture.scale = 1.0
                if gesture.numberOfTouches >= 2 {
                    let first = gesture.location(ofTouch: 0, in: mapView)
                    let second = gesture.location(ofTouch: 1, in: mapView)
                    lastPinch = (anchorPoint, hypot(Double(second.x - first.x), Double(second.y - first.y)))
                }
            case .rotate, .tilt:
                gesture.scale = 1.0
            case .undecided:
                // Held: the spread so far is applied if the touch turns out a pinch.
                break
            }
        case .possible:
            break
        default:
            let lifted = gesture.state == .ended && activeTwoFingerKinds.contains(.pinch) ? lastPinch : nil
            lastPinch = nil
            endTwoFingerGesture(.pinch)
            // The scale starts over at 1 with every change, so its velocity
            // is the fingers' parting speed over how far apart they are.
            if let lifted {
                mapView.cameraAnimationRuntime.startPinchZoomInertiaIfNeeded(spreadVelocity: Double(gesture.velocity) * lifted.fingerDistance,
                                                                             fingerDistance: lifted.fingerDistance,
                                                                             anchorPoint: lifted.anchorPoint)
            }
        }
    }

    /// Two-finger vertical drag tilts the camera (down for more tilt), the touch
    /// counterpart of the macOS right-button drag. The drag tilts only when the
    /// fingers sit roughly side by side and move together mostly vertically
    /// before they spread or turn, and then it neither zooms nor rotates until
    /// the fingers lift (`TwoFingerGestureArbiter`).
    @objc private func handleTilt(_ gesture: UIPanGestureRecognizer) {
        defer { mapView?.updateTouchDownRendering() }
        guard let mapView,
              mapView.cameraRuntime.currentCameraState() != nil else {
            return
        }

        switch gesture.state {
        case .began:
            gesture.setTranslation(.zero, in: mapView)
            observeTwoFingers(gesture, in: mapView)
        case .changed:
            // The recognizer only requires two touches to begin: after one
            // finger lifts it keeps delivering .changed from the remaining
            // touch, so a lone finger neither tilts nor decides the touch.
            // The tilt that was under way ends for good.
            guard gesture.numberOfTouches >= 2 else {
                if twoFingers.mode == .tilt {
                    isTiltSpent = true
                }
                endTwoFingerInteraction(.tilt)
                return
            }
            // Translation keeps accumulating until the fingers reveal what
            // they do. Only then does the tilt engage, applying the whole
            // accumulated movement so nothing is lost to the wait.
            observeTwoFingers(gesture, in: mapView)
            guard twoFingers.mode == .tilt, isTiltSpent == false else {
                return
            }
            if activeTwoFingerKinds.contains(.tilt) == false {
                activateTwoFingerGesture(.tilt)
            }
            applyTiltTranslation(gesture, in: mapView)
        case .possible:
            break
        default:
            endTwoFingerGesture(.tilt)
        }
    }

    private func applyTiltTranslation(_ gesture: UIPanGestureRecognizer,
                                      in mapView: ImmersiveMapUIView) {
        let translation = gesture.translation(in: mapView)
        gesture.setTranslation(.zero, in: mapView)
        let settings = mapView.cameraRuntime.currentSettings.camera
        let pitchDelta = TwoFingerTiltGestureMath.pitchDelta(forVerticalTranslation: translation.y,
                                                             viewHeight: mapView.bounds.height,
                                                             maximumPitch: mapView.cameraRuntime.currentMaximumPitch(),
                                                             sensitivity: settings.tiltGestureSensitivity)
        mapView.cameraAnimationRuntime.tilt(by: pitchDelta)
    }

    /// Tells the arbiter where the two fingers are: the first of the three
    /// gestures to report opens the touch's arbitration, and every report
    /// after it may settle it.
    private func observeTwoFingers(_ gesture: UIGestureRecognizer,
                                   in mapView: ImmersiveMapUIView) {
        guard gesture.numberOfTouches >= 2 else { return }
        let first = gesture.location(ofTouch: 0, in: mapView)
        let second = gesture.location(ofTouch: 1, in: mapView)
        if twoFingers.mode == .idle {
            twoFingers.begin(first: first, second: second)
        } else {
            twoFingers.observe(first: first, second: second)
        }
    }

    private func activateTwoFingerGesture(_ kind: InteractionGestureKind) {
        activeTwoFingerKinds.insert(kind)
        setInteractionActive(true,
                             gestureKind: kind)
    }

    private func endTwoFingerInteraction(_ kind: InteractionGestureKind) {
        guard activeTwoFingerKinds.remove(kind) != nil else { return }
        setInteractionActive(false,
                             gestureKind: kind)
    }

    /// Whether a two-finger recognizer has taken the touch, its meaning
    /// settled or not (`TwoFingerGestureArbiter.Mode.undecided`). The
    /// recognizer cancels the view's touches as it begins, and the fingers
    /// still lie on the map.
    var isTwoFingerTouchUnderWay: Bool {
        [pinchGesture, rotationGesture, tiltGesture as UIGestureRecognizer].contains {
            $0.state == .began || $0.state == .changed
        }
    }

    /// A two-finger gesture ended. The touch's meaning is kept until none of
    /// the three is under way, that is until the fingers lift.
    private func endTwoFingerGesture(_ kind: InteractionGestureKind) {
        endTwoFingerInteraction(kind)
        if isTwoFingerTouchUnderWay == false {
            twoFingers.end()
            isTiltSpent = false
        }
    }

    private func updateInteractionState(for state: UIGestureRecognizer.State,
                                        gestureKind: InteractionGestureKind) {
        switch state {
        case .began, .changed:
            setInteractionActive(true,
                                 gestureKind: gestureKind)
        case .ended, .cancelled, .failed:
            setInteractionActive(false,
                                 gestureKind: gestureKind)
        case .possible:
            return
        @unknown default:
            setInteractionActive(false,
                                 gestureKind: gestureKind)
        }
    }

    private func setInteractionActive(_ isActive: Bool,
                                      gestureKind: InteractionGestureKind) {
        guard let mapView else { return }

        if isActive {
            mapView.cameraAnimationRuntime.cancelAnimations()
        }

        mapView.interactionRuntime.setActive(isActive,
                                             source: gestureKind.interactionSource,
                                             notifiesUserInteractionBegan: true)
    }
}

#endif
