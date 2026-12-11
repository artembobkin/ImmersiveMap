// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

@testable import ImmersiveMap
import XCTest

/// A pin's shape as a style file states it, SVG path data, in the unit
/// square of the shape.
final class StyleFileSVGPathTests: XCTestCase {
    func testTheAbsoluteAndRelativeLinesDrawTheSameSquare() throws {
        let absolute = try XCTUnwrap(StyleFileSVGPath.path("M0 0H1V1H0Z"))
        let relative = try XCTUnwrap(StyleFileSVGPath.path("m0,0 h1 v1 h-1 z"))
        let implicit = try XCTUnwrap(StyleFileSVGPath.path("M0 0 1 0 1 1 0 1z"))
        for path in [absolute, relative, implicit] {
            XCTAssertEqual(path.boundingBoxOfPath, CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertTrue(path.contains(CGPoint(x: 0.5, y: 0.5)))
        }
    }

    /// An arc's flags may stand without a separator, and a circle of two
    /// half arcs fills its square.
    func testArcsDrawTheirEllipse() throws {
        let circle = try XCTUnwrap(StyleFileSVGPath.path("M0 0.5a0.5 0.5 0 1 0 1 0A0.5 0.5 0 1 0 0 0.5z"))
        let compact = try XCTUnwrap(StyleFileSVGPath.path("M0 .5a.5.5 0 101 0a.5.5 0 10-1 0z"))
        for path in [circle, compact] {
            let box = path.boundingBoxOfPath
            XCTAssertEqual(box.minX, 0, accuracy: 1e-6)
            XCTAssertEqual(box.maxX, 1, accuracy: 1e-6)
            XCTAssertEqual(box.minY, 0, accuracy: 1e-3)
            XCTAssertEqual(box.maxY, 1, accuracy: 1e-3)
            XCTAssertTrue(path.contains(CGPoint(x: 0.5, y: 0.5)))
            XCTAssertFalse(path.contains(CGPoint(x: 0.05, y: 0.05)), "The corner lies outside the circle")
        }
    }

    func testCurvesAndTheirSmoothFollowers() throws {
        let path = try XCTUnwrap(StyleFileSVGPath.path("M0 1C0 0 1 0 1 1S2 2 2 1Q2.5 0 3 1T4 1"))
        XCTAssertEqual(path.boundingBoxOfPath.maxX, 4, accuracy: 1e-6)
    }

    func testDataThatDoesNotParseIsNoPath() {
        XCTAssertNil(StyleFileSVGPath.path(""))
        XCTAssertNil(StyleFileSVGPath.path("0 0 1 1"), "Numbers before any command")
        XCTAssertNil(StyleFileSVGPath.path("M0"), "A move needs two numbers")
        XCTAssertNil(StyleFileSVGPath.path("M0 0 X1 1"), "Not a command")
    }
}
