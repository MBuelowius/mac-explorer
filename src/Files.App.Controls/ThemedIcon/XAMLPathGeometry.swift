// Copyright (c) Files Community
// Licensed under the MIT License.

import CoreGraphics
import Foundation
import QuartzCore

public struct XAMLPathGeometry {
    public let path: CGPath
    public let fillRule: CAShapeLayerFillRule

    private static let token = try! NSRegularExpression(
        pattern: #"[A-Za-z]|[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?"#
    )

    public init?(_ data: String) {
        let input = data as NSString
        let matches = Self.token.matches(in: data, range: NSRange(location: 0, length: input.length))
        var previousEnd = 0
        var tokens: [String] = []
        for match in matches {
            let gap = input.substring(with: NSRange(
                location: previousEnd, length: match.range.location - previousEnd
            ))
            guard gap.allSatisfy({ $0.isWhitespace || $0 == "," }) else { return nil }
            tokens.append(input.substring(with: match.range))
            previousEnd = NSMaxRange(match.range)
        }
        guard input.substring(from: previousEnd).allSatisfy({ $0.isWhitespace || $0 == "," }) else {
            return nil
        }

        let result = CGMutablePath()
        var index = 0
        var rule = CAShapeLayerFillRule.evenOdd
        if tokens.first == "F" {
            guard tokens.count > 1, tokens[1] == "0" || tokens[1] == "1" else { return nil }
            rule = tokens[1] == "1" ? .nonZero : .evenOdd
            index = 2
        }
        var command = ""
        var current = CGPoint.zero
        var start = CGPoint.zero
        var cubicControl: CGPoint?
        var quadraticControl: CGPoint?
        var hasFigure = false

        func readNumber() -> CGFloat? {
            guard index < tokens.count, let number = Double(tokens[index]), number.isFinite else { return nil }
            index += 1
            return CGFloat(number)
        }

        while index < tokens.count {
            if tokens[index].first?.isLetter == true {
                command = tokens[index]
                index += 1
            }
            let relative = command == command.lowercased()
            let origin = relative ? current : .zero
            func readPoint() -> CGPoint? {
                guard let x = readNumber(), let y = readNumber() else { return nil }
                return .init(x: origin.x + x, y: origin.y + y)
            }

            let previousCubic = cubicControl
            let previousQuadratic = quadraticControl
            cubicControl = nil
            quadraticControl = nil
            let operation = command.uppercased()
            guard hasFigure || operation == "M" else { return nil }
            switch operation {
            case "M":
                guard let point = readPoint() else { return nil }
                result.move(to: point)
                current = point
                start = point
                hasFigure = true
                command = relative ? "l" : "L"
            case "L":
                guard let point = readPoint() else { return nil }
                result.addLine(to: point)
                current = point
            case "H":
                guard let x = readNumber() else { return nil }
                current.x = origin.x + x
                result.addLine(to: current)
            case "V":
                guard let y = readNumber() else { return nil }
                current.y = origin.y + y
                result.addLine(to: current)
            case "C", "S":
                let reflected = Self.reflect(previousCubic, around: current)
                guard let first = operation == "C" ? readPoint() : reflected,
                      let second = readPoint(), let point = readPoint() else { return nil }
                result.addCurve(to: point, control1: first, control2: second)
                current = point
                cubicControl = second
            case "Q", "T":
                let reflected = Self.reflect(previousQuadratic, around: current)
                guard let control = operation == "Q" ? readPoint() : reflected,
                      let point = readPoint() else { return nil }
                result.addQuadCurve(to: point, control: control)
                current = point
                quadraticControl = control
            case "A":
                guard let rx = readNumber(), let ry = readNumber(), let rotation = readNumber(),
                      let largeArc = readNumber(), largeArc == 0 || largeArc == 1,
                      let sweep = readNumber(), sweep == 0 || sweep == 1,
                      let point = readPoint(),
                      Self.appendArc(
                        to: result, from: current, end: point, radiusX: abs(rx), radiusY: abs(ry),
                        rotation: rotation, largeArc: largeArc == 1, sweep: sweep == 1
                      ) else { return nil }
                current = point
            case "Z":
                result.closeSubpath()
                current = start
                command = ""
            default:
                return nil
            }
        }
        guard let immutable = result.copy(), !immutable.isEmpty else { return nil }
        path = immutable
        fillRule = rule
    }

    private static func appendArc(
        to path: CGMutablePath, from start: CGPoint, end: CGPoint, radiusX: CGFloat, radiusY: CGFloat,
        rotation: CGFloat, largeArc: Bool, sweep: Bool
    ) -> Bool {
        if start == end { return true }
        if radiusX == 0 || radiusY == 0 {
            path.addLine(to: end)
            return true
        }

        // Resolve the endpoint form in unit-circle space before transforming the curve back to the ellipse.
        let angle = rotation.truncatingRemainder(dividingBy: 360) * .pi / 180
        let cosine = cos(angle)
        let sine = sin(angle)
        let dx = (start.x - end.x) / 2
        let dy = (start.y - end.y) / 2
        let x = cosine * dx + sine * dy
        let y = -sine * dx + cosine * dy
        let expansion = max(1, hypot(x / radiusX, y / radiusY))
        let rx = radiusX * expansion
        let ry = radiusY * expansion
        let nx = x / rx
        let ny = y / ry
        let length = hypot(nx, ny)
        guard rx.isFinite, ry.isFinite, length > 0 else { return false }
        let sign: CGFloat = largeArc == sweep ? -1 : 1
        let offset = sign * sqrt(max(0, 1 - length * length)) / length
        let centerX = offset * ny
        let centerY = -offset * nx
        let first = atan2(ny - centerY, nx - centerX)
        let last = atan2(-ny - centerY, -nx - centerX)
        var delta = last - first
        if sweep && delta < 0 { delta += 2 * .pi }
        if !sweep && delta > 0 { delta -= 2 * .pi }

        let center = CGPoint(
            x: cosine * rx * centerX - sine * ry * centerY + (start.x + end.x) / 2,
            y: sine * rx * centerX + cosine * ry * centerY + (start.y + end.y) / 2
        )
        guard center.x.isFinite, center.y.isFinite, delta.isFinite else { return false }
        path.addRelativeArc(
            center: .zero, radius: 1, startAngle: first, delta: delta,
            transform: CGAffineTransform(
                a: cosine * rx, b: sine * rx, c: -sine * ry, d: cosine * ry, tx: center.x, ty: center.y
            )
        )
        return true
    }

    private static func reflect(_ control: CGPoint?, around point: CGPoint) -> CGPoint {
        guard let control else { return point }
        return .init(x: 2 * point.x - control.x, y: 2 * point.y - control.y)
    }
}
