// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import Foundation
import QuartzCore

/// Drives the camera flight state machine: starting the `CameraFlightAnimator`,
/// the target position, the completion callback and the stepwise application of animated camera state.
@MainActor
final class ImmersiveMapCameraFlightController {
    private let cameraRuntime: ImmersiveMapCameraRuntime
    private let interactionRuntime: ImmersiveMapInteractionRuntime
    private let renderRuntime: ImmersiveMapRenderRuntime
    private weak var cameraAnimationRuntime: ImmersiveMapCameraAnimationRuntime?
    private let animator = CameraFlightAnimator()
    private var targetPosition: ImmersiveMapCameraPosition?
    private var targetPadding: ImmersiveMapCameraPadding?
    private var completion: ((Bool) -> Void)?

    init(cameraRuntime: ImmersiveMapCameraRuntime,
         interactionRuntime: ImmersiveMapInteractionRuntime,
         cameraAnimationRuntime: ImmersiveMapCameraAnimationRuntime,
         renderRuntime: ImmersiveMapRenderRuntime) {
        self.cameraRuntime = cameraRuntime
        self.interactionRuntime = interactionRuntime
        self.cameraAnimationRuntime = cameraAnimationRuntime
        self.renderRuntime = renderRuntime
    }

    var isActive: Bool {
        animator.isActive
    }

    /// `padding` is the camera padding the flight ends with, nil to keep
    /// the one the camera has.
    func start(to cameraPosition: ImmersiveMapCameraPosition,
               padding: ImmersiveMapCameraPadding? = nil,
               options: CameraFlightOptions,
               completion: ((Bool) -> Void)?,
               currentTime: CFTimeInterval) {
        guard let startState = cameraRuntime.currentCameraState() else {
            completion?(false)
            return
        }

        cameraAnimationRuntime?.cancelAnimations()
        let targetState = ImmersiveMapCameraState(cameraPosition: cameraPosition,
                                                  cameraSettings: cameraRuntime.currentSettings.camera)
        let startPadding = cameraRuntime.cameraPadding
        let endPadding = padding ?? startPadding
        if options.duration <= 0 {
            cameraRuntime.setCameraPadding(endPadding)
            applyFinalCameraPosition(cameraPosition)
            completion?(true)
            return
        }

        let resolvedRouteStyle = resolveRouteStyle(options.routeStyle,
                                                   startState: startState,
                                                   targetState: targetState)
        let spline = CameraFlightSpline(from: startState, to: targetState, options: options,
                                        settings: cameraRuntime.currentSettings.camera)
        let didStart = animator.start(from: startState,
                                      to: targetState,
                                      startPadding: startPadding,
                                      targetPadding: endPadding,
                                      duration: options.duration,
                                      routeStyle: resolvedRouteStyle,
                                      altitudeStyle: options.altitudeStyle,
                                      spline: spline,
                                      currentTime: currentTime)
        guard didStart else {
            cameraRuntime.setCameraPadding(endPadding)
            applyFinalCameraPosition(cameraPosition)
            completion?(true)
            return
        }

        targetPosition = cameraPosition
        targetPadding = endPadding
        self.completion = completion
        refreshCameraAnimationRenderingState()
        renderRuntime.requestFrame()
    }

    func cancel(notifyCompletion: Bool = true) {
        guard animator.isActive || completion != nil else {
            refreshCameraAnimationRenderingState()
            return
        }

        animator.cancel()
        if notifyCompletion {
            finish(success: false)
        } else {
            completion = nil
            targetPosition = nil
            targetPadding = nil
            refreshCameraAnimationRenderingState()
        }
    }

    func advanceIfNeeded(currentTime: CFTimeInterval) {
        guard animator.isActive else {
            refreshCameraAnimationRenderingState()
            return
        }

        guard interactionRuntime.hasActiveUserInteraction == false,
              cameraRuntime.currentCameraState() != nil else {
            cancel()
            return
        }

        guard let step = animator.advance(currentTime: currentTime) else {
            refreshCameraAnimationRenderingState()
            return
        }

        cameraRuntime.setCameraPadding(step.padding)
        cameraRuntime.setCameraState(step.cameraState)

        guard step.didFinish else {
            refreshCameraAnimationRenderingState()
            return
        }

        if let targetPadding {
            cameraRuntime.setCameraPadding(targetPadding)
        }
        if let targetPosition {
            applyFinalCameraPosition(targetPosition)
        }
        finish(success: true)
    }

    func reset() {
        animator.cancel()
        completion = nil
        targetPosition = nil
        targetPadding = nil
        refreshCameraAnimationRenderingState()
    }

    private func resolveRouteStyle(_ routeStyle: CameraFlightRouteStyle,
                                   startState: ImmersiveMapCameraState,
                                   targetState: ImmersiveMapCameraState) -> CameraFlightAnimator.ResolvedRouteStyle {
        switch routeStyle {
        case .mercatorShortestPath:
            return .mercatorShortestPath
        case .greatCircle:
            return .greatCircle
        case .automatic:
            let automaticTransitionStartZoom = cameraRuntime.currentSettings.presentation.automaticTransitionStartZoom
            let useGreatCircle = cameraRuntime.isSphericalRenderSurfaceActive()
                || min(startState.zoom, targetState.zoom) < automaticTransitionStartZoom
            return useGreatCircle ? .greatCircle : .mercatorShortestPath
        }
    }

    private func applyFinalCameraPosition(_ cameraPosition: ImmersiveMapCameraPosition) {
        cameraRuntime.setCameraPosition(cameraPosition)
    }

    private func finish(success: Bool) {
        let completion = completion
        self.completion = nil
        targetPosition = nil
        targetPadding = nil
        refreshCameraAnimationRenderingState()
        completion?(success)
    }

    private func refreshCameraAnimationRenderingState() {
        cameraAnimationRuntime?.refreshRenderingState()
    }
}
