// Copyright (c) 2025-2026 Artem Bobkin.
// SPDX-License-Identifier: MIT

import CoreGraphics
import ImageIO
import Foundation

/// SVG path data (`M0 0H1V1H0Z`) as a `CGPath`, the way a style file states
/// a pin's shape: the commands of the SVG path grammar, absolute and
/// relative, the arcs drawn as Bézier curves. The coordinates are taken as
/// they are, in the unit square of a pin's shape, y down.
enum StyleFileSVGPath {
    /// The path, nil where the data does not parse or draws nothing.
    static func path(_ data: String) -> CGPath? {
        var scanner = Scanner(Array(data.utf8))
        let path = CGMutablePath()
        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        // The last curve's second control point, for the smooth curves.
        var lastCubicControl: CGPoint?
        var lastQuadraticControl: CGPoint?
        var command: UInt8?

        while true {
            scanner.skipSeparators()
            if scanner.isAtEnd { break }
            if let next = scanner.command() {
                command = next
            }
            guard let active = command else { return nil }
            let relative = active >= UInt8(ascii: "a")
            let origin = relative ? current : .zero
            func point() -> CGPoint? {
                guard let x = scanner.number(), let y = scanner.number() else { return nil }
                return CGPoint(x: origin.x + x, y: origin.y + y)
            }

            switch active | 0x20 {
            case UInt8(ascii: "m"):
                guard let target = point() else { return nil }
                path.move(to: target)
                current = target
                subpathStart = target
                lastCubicControl = nil
                lastQuadraticControl = nil
                // The pairs after a move are lines.
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let target = point() else { return nil }
                path.addLine(to: target)
                current = target
                lastCubicControl = nil
                lastQuadraticControl = nil
            case UInt8(ascii: "h"):
                guard let x = scanner.number() else { return nil }
                current = CGPoint(x: origin.x + x, y: current.y)
                path.addLine(to: current)
                lastCubicControl = nil
                lastQuadraticControl = nil
            case UInt8(ascii: "v"):
                guard let y = scanner.number() else { return nil }
                current = CGPoint(x: current.x, y: origin.y + y)
                path.addLine(to: current)
                lastCubicControl = nil
                lastQuadraticControl = nil
            case UInt8(ascii: "c"):
                guard let first = point(), let second = point(), let target = point() else { return nil }
                path.addCurve(to: target, control1: first, control2: second)
                current = target
                lastCubicControl = second
                lastQuadraticControl = nil
            case UInt8(ascii: "s"):
                guard let second = point(), let target = point() else { return nil }
                let first = lastCubicControl.map { reflect($0, about: current) } ?? current
                path.addCurve(to: target, control1: first, control2: second)
                current = target
                lastCubicControl = second
                lastQuadraticControl = nil
            case UInt8(ascii: "q"):
                guard let control = point(), let target = point() else { return nil }
                path.addQuadCurve(to: target, control: control)
                current = target
                lastQuadraticControl = control
                lastCubicControl = nil
            case UInt8(ascii: "t"):
                guard let target = point() else { return nil }
                let control = lastQuadraticControl.map { reflect($0, about: current) } ?? current
                path.addQuadCurve(to: target, control: control)
                current = target
                lastQuadraticControl = control
                lastCubicControl = nil
            case UInt8(ascii: "a"):
                guard let rx = scanner.number(), let ry = scanner.number(), let rotation = scanner.number(),
                      let largeArc = scanner.flag(), let sweep = scanner.flag(), let target = point() else { return nil }
                addArc(to: path, from: current, to: target,
                       radii: CGSize(width: abs(rx), height: abs(ry)),
                       rotationDegrees: rotation, largeArc: largeArc, sweep: sweep)
                current = target
                lastCubicControl = nil
                lastQuadraticControl = nil
            case UInt8(ascii: "z"):
                path.closeSubpath()
                current = subpathStart
                lastCubicControl = nil
                lastQuadraticControl = nil
                // A close takes no numbers: what follows names its command.
                command = nil
            default:
                return nil
            }
        }
        return path.isEmpty ? nil : path
    }

    private static func reflect(_ point: CGPoint, about center: CGPoint) -> CGPoint {
        CGPoint(x: 2 * center.x - point.x, y: 2 * center.y - point.y)
    }

    /// An elliptical arc as SVG states it, by its end points, converted to
    /// its center (SVG 1.1, appendix F.6) and drawn as cubic curves of at
    /// most a quarter turn each.
    private static func addArc(to path: CGMutablePath,
                               from start: CGPoint,
                               to end: CGPoint,
                               radii: CGSize,
                               rotationDegrees: CGFloat,
                               largeArc: Bool,
                               sweep: Bool) {
        var rx = radii.width
        var ry = radii.height
        guard rx > 0, ry > 0, start != end else {
            path.addLine(to: end)
            return
        }
        let phi = rotationDegrees * .pi / 180
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)
        let dx = (start.x - end.x) / 2
        let dy = (start.y - end.y) / 2
        let x1 = cosPhi * dx + sinPhi * dy
        let y1 = -sinPhi * dx + cosPhi * dy
        // Radii too small to reach are scaled up until they do.
        let lambda = (x1 * x1) / (rx * rx) + (y1 * y1) / (ry * ry)
        if lambda > 1 {
            rx *= lambda.squareRoot()
            ry *= lambda.squareRoot()
        }
        let numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1
        let denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1
        var factor = (max(numerator, 0) / denominator).squareRoot()
        if largeArc == sweep { factor = -factor }
        let cx1 = factor * rx * y1 / ry
        let cy1 = -factor * ry * x1 / rx
        let center = CGPoint(x: cosPhi * cx1 - sinPhi * cy1 + (start.x + end.x) / 2,
                             y: sinPhi * cx1 + cosPhi * cy1 + (start.y + end.y) / 2)
        func angle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            atan2(ux * vy - uy * vx, ux * vx + uy * vy)
        }
        let startAngle = angle(1, 0, (x1 - cx1) / rx, (y1 - cy1) / ry)
        var delta = angle((x1 - cx1) / rx, (y1 - cy1) / ry, (-x1 - cx1) / rx, (-y1 - cy1) / ry)
        if !sweep, delta > 0 { delta -= 2 * .pi }
        if sweep, delta < 0 { delta += 2 * .pi }

        let segments = max(1, Int((abs(delta) / (.pi / 2)).rounded(.up)))
        let step = delta / CGFloat(segments)
        let handle = 4.0 / 3.0 * tan(step / 4)
        func pointOnEllipse(_ theta: CGFloat) -> CGPoint {
            let x = rx * cos(theta)
            let y = ry * sin(theta)
            return CGPoint(x: center.x + cosPhi * x - sinPhi * y, y: center.y + sinPhi * x + cosPhi * y)
        }
        func derivative(_ theta: CGFloat) -> CGPoint {
            let x = -rx * sin(theta)
            let y = ry * cos(theta)
            return CGPoint(x: cosPhi * x - sinPhi * y, y: sinPhi * x + cosPhi * y)
        }
        var theta = startAngle
        for index in 0..<segments {
            let next = theta + step
            let from = pointOnEllipse(theta)
            let to = index == segments - 1 ? end : pointOnEllipse(next)
            let d0 = derivative(theta)
            let d1 = derivative(next)
            path.addCurve(to: to,
                          control1: CGPoint(x: from.x + handle * d0.x, y: from.y + handle * d0.y),
                          control2: CGPoint(x: to.x - handle * d1.x, y: to.y - handle * d1.y))
            theta = next
        }
    }

    /// The tokens of path data: command letters, numbers, and an arc's
    /// flags, which may stand unseparated (`a1 1 0 01 1 1`).
    private struct Scanner {
        let bytes: [UInt8]
        var index = 0

        init(_ bytes: [UInt8]) {
            self.bytes = bytes
        }

        var isAtEnd: Bool { index >= bytes.count }

        mutating func skipSeparators() {
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: " "), UInt8(ascii: ","), UInt8(ascii: "\t"), UInt8(ascii: "\n"), UInt8(ascii: "\r"), 0x0C:
                    index += 1
                default:
                    return
                }
            }
        }

        /// A command letter, nil where a number stands.
        mutating func command() -> UInt8? {
            skipSeparators()
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            guard "MmLlHhVvCcSsQqTtAaZz".utf8.contains(byte) else { return nil }
            index += 1
            return byte
        }

        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < bytes.count else { return nil }
            switch bytes[index] {
            case UInt8(ascii: "0"):
                index += 1
                return false
            case UInt8(ascii: "1"):
                index += 1
                return true
            default:
                return nil
            }
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let start = index
            if index < bytes.count, bytes[index] == UInt8(ascii: "+") || bytes[index] == UInt8(ascii: "-") {
                index += 1
            }
            var digits = 0
            while index < bytes.count, isDigit(bytes[index]) {
                index += 1
                digits += 1
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: ".") {
                index += 1
                while index < bytes.count, isDigit(bytes[index]) {
                    index += 1
                    digits += 1
                }
            }
            guard digits > 0 else {
                index = start
                return nil
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "e") || bytes[index] == UInt8(ascii: "E") {
                var exponent = index + 1
                if exponent < bytes.count, bytes[exponent] == UInt8(ascii: "+") || bytes[exponent] == UInt8(ascii: "-") {
                    exponent += 1
                }
                if exponent < bytes.count, isDigit(bytes[exponent]) {
                    index = exponent
                    while index < bytes.count, isDigit(bytes[index]) {
                        index += 1
                    }
                }
            }
            guard let value = Double(String(decoding: bytes[start..<index], as: UTF8.self)) else {
                index = start
                return nil
            }
            return CGFloat(value)
        }

        private func isDigit(_ byte: UInt8) -> Bool {
            byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9")
        }
    }
}

/// The picture a style file names by URL (a pin's mask): a `data:` URL or
/// a file, read when the file is, since a style file is read whole and at
/// once.
enum StyleFilePicture {
    static func image(at url: URL) -> CGImage? {
        guard let data = bytes(at: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func bytes(at url: URL) -> Data? {
        if url.isFileURL {
            return try? Data(contentsOf: url)
        }
        guard url.scheme?.lowercased() == "data" else { return nil }
        // data:[<media type>][;base64],<data>
        let text = url.absoluteString
        guard let comma = text.firstIndex(of: ",") else { return nil }
        let header = text[text.index(text.startIndex, offsetBy: 5)..<comma]
        let payload = String(text[text.index(after: comma)...])
        if header.hasSuffix(";base64") {
            return Data(base64Encoded: payload.removingPercentEncoding ?? payload)
        }
        return (payload.removingPercentEncoding ?? payload).data(using: .utf8)
    }
}
