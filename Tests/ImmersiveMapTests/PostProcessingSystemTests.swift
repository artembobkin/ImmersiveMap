// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import Metal
import XCTest

/// The plan the post-processing makes for a frame: when it is off, what the
/// world is drawn into, and which passes of its own run between the world
/// and the overlay. The effects here are stand-ins, so the cases hold for
/// any effect added later.
final class PostProcessingSystemTests: XCTestCase {
    private final class StandInEffect: PostProcessingEffect {
        enum Kind {
            case rewrite
            case addition(passTargets: [MTLTexture])
        }

        let name: String
        private let kind: Kind
        var isOn = true
        private(set) var releaseCount = 0

        init(name: String, kind: Kind) {
            self.name = name
            self.kind = kind
        }

        func isEnabled(in _: ImmersiveMapSettings.PostProcessingSettings) -> Bool {
            isOn
        }

        func plan(frame _: PostProcessingFrame) -> PostProcessingEffectPlan? {
            switch kind {
            case .rewrite:
                return .rewrite { _, _, _ in }
            case .addition(let passTargets):
                let passes = passTargets.enumerated().map { index, target in
                    PostProcessingPass(label: "\(name) \(index)", target: target) { _ in }
                }
                return .addition(passes: passes) { _ in }
            }
        }

        func releaseResources() {
            releaseCount += 1
        }
    }

    private let drawSize = CGSize(width: 64, height: 32)
    private let pixelFormat = MTLPixelFormat.bgra8Unorm

    @MainActor
    private func makeSystem(_ effects: [any PostProcessingEffect]) throws -> PostProcessingSystem {
        let device = try MetalTestEnvironment.requireDevice()
        let shared = try SharedRenderResources.shared()
        return PostProcessingSystem(metalDevice: device,
                                    effects: effects,
                                    carryPipeline: shared.get(PostProcessingCarryPipeline.self))
    }

    private func settings(isEnabled: Bool = true) -> ImmersiveMapSettings.PostProcessingSettings {
        var settings = ImmersiveMapSettings.day.postProcessing
        settings.isEnabled = isEnabled
        return settings
    }

    @MainActor
    func testTheMasterSwitchTurnsEveryEffectOff() throws {
        let effect = StandInEffect(name: "Rewrite", kind: .rewrite)
        let system = try makeSystem([effect])

        let plan = system.plan(settings: settings(isEnabled: false), drawSize: drawSize, pixelFormat: pixelFormat)

        XCTAssertNil(plan, "With the master switch off the world goes straight into the frame's target")
        XCTAssertEqual(effect.releaseCount, 1, "An effect that does not run holds nothing")
    }

    @MainActor
    func testWithNoEffectOnTheSystemIsOff() throws {
        let effect = StandInEffect(name: "Rewrite", kind: .rewrite)
        effect.isOn = false
        let system = try makeSystem([effect])

        XCTAssertNil(system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat))
    }

    @MainActor
    func testOneRewriteReadsTheInputAndNeedsNoPassOfItsOwn() throws {
        let system = try makeSystem([StandInEffect(name: "Rewrite", kind: .rewrite)])

        let plan = try XCTUnwrap(system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat))

        XCTAssertEqual(plan.input.width, 64)
        XCTAssertEqual(plan.input.height, 32)
        XCTAssertEqual(plan.input.pixelFormat, pixelFormat)
        XCTAssertTrue(plan.passes.isEmpty, "The one rewrite writes the frame's target in the overlay pass")
    }

    @MainActor
    func testEveryRewriteButTheLastHasAPassIntoATextureOfTheInputsSize() throws {
        let system = try makeSystem([StandInEffect(name: "First", kind: .rewrite),
                                     StandInEffect(name: "Second", kind: .rewrite),
                                     StandInEffect(name: "Third", kind: .rewrite)])

        let plan = try XCTUnwrap(system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat))

        XCTAssertEqual(plan.passes.map(\.label), ["First", "Second"])
        XCTAssertFalse(plan.passes[0].target === plan.input)
        XCTAssertFalse(plan.passes[0].target === plan.passes[1].target,
                       "A rewrite never draws into the texture it reads")
        for pass in plan.passes {
            XCTAssertEqual(pass.target.width, plan.input.width)
            XCTAssertEqual(pass.target.height, plan.input.height)
            XCTAssertEqual(pass.target.pixelFormat, plan.input.pixelFormat)
        }
    }

    @MainActor
    func testAnAdditionsPassesComeBeforeTheRewrites() throws {
        let device = try MetalTestEnvironment.requireDevice()
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                                                                  width: 16,
                                                                  height: 8,
                                                                  mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        let target = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
        let system = try makeSystem([StandInEffect(name: "First", kind: .rewrite),
                                     StandInEffect(name: "Second", kind: .rewrite),
                                     StandInEffect(name: "Glow", kind: .addition(passTargets: [target, target]))])

        let plan = try XCTUnwrap(system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat))

        XCTAssertEqual(plan.passes.map(\.label), ["Glow 0", "Glow 1", "First"],
                       "An addition is made of the world as it came in")
    }

    @MainActor
    func testAnAdditionAloneStillHasTheSystemOn() throws {
        let system = try makeSystem([StandInEffect(name: "Glow", kind: .addition(passTargets: []))])

        let plan = system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat)

        XCTAssertNotNil(plan, "The system carries the world across for the addition to lie on")
    }

    @MainActor
    func testAnEffectTurnedOffIsToldToLetItsTexturesGo() throws {
        let rewrite = StandInEffect(name: "Rewrite", kind: .rewrite)
        let glow = StandInEffect(name: "Glow", kind: .addition(passTargets: []))
        let system = try makeSystem([rewrite, glow])
        _ = system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat)
        XCTAssertEqual(glow.releaseCount, 0)

        glow.isOn = false
        _ = system.plan(settings: settings(), drawSize: drawSize, pixelFormat: pixelFormat)

        XCTAssertEqual(glow.releaseCount, 1)
        XCTAssertEqual(rewrite.releaseCount, 0)
    }
}
