import CoreGraphics
import Foundation

public enum LoomSelectionShape {
    public static func radius(lineHeight: CGFloat) -> CGFloat {
        guard lineHeight.isFinite, lineHeight > 0 else { return 0 }
        return min(lineHeight * 0.25, lineHeight / 2)
    }

    public static func groups(_ rects: [CGRect], minWidth: CGFloat = 2) -> [[CGRect]] {
        let sorted = rects.compactMap { r -> CGRect? in
            var s = r.standardized
            guard !s.isNull, s.minX.isFinite, s.minY.isFinite, s.height > 0 else { return nil }
            if s.width < minWidth { s.size.width = minWidth }
            return s
        }.sorted { $0.midY < $1.midY }
        var groups: [[CGRect]] = []
        for r in sorted {
            var r = r
            if var g = groups.last, var a = g.last, r.minY - a.maxY <= min(a.height, r.height) * 0.5,
               r.minX < a.maxX, r.maxX > a.minX, r.midY > a.midY {
                let m = min(max((a.maxY + r.minY) / 2, a.midY), r.midY)
                a.size.height = m - a.minY
                r.size.height = r.maxY - m
                r.origin.y = m
                g[g.count - 1] = a
                g.append(r)
                groups[groups.count - 1] = g
            } else {
                groups.append([r])
            }
        }
        return groups
    }

    static func outline(_ group: [CGRect]) -> [CGPoint] {
        var raw: [CGPoint] = []
        raw.reserveCapacity(group.count * 4)
        for r in group {
            raw.append(CGPoint(x: r.maxX, y: r.minY))
            raw.append(CGPoint(x: r.maxX, y: r.maxY))
        }
        for r in group.reversed() {
            raw.append(CGPoint(x: r.minX, y: r.maxY))
            raw.append(CGPoint(x: r.minX, y: r.minY))
        }
        var points: [CGPoint] = []
        for p in raw where points.last.map({ abs($0.x - p.x) > 0.001 || abs($0.y - p.y) > 0.001 }) ?? true {
            points.append(p)
        }
        if points.count > 1, let f = points.first, let l = points.last, abs(f.x - l.x) <= 0.001, abs(f.y - l.y) <= 0.001 {
            points.removeLast()
        }
        var changed = true
        while changed, points.count > 3 {
            changed = false
            var i = 0
            while i < points.count, points.count > 3 {
                let a = points[(i + points.count - 1) % points.count], b = points[i], c = points[(i + 1) % points.count]
                let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                if abs(cross) <= 0.0001 {
                    points.remove(at: i)
                    changed = true
                } else {
                    i += 1
                }
            }
        }
        return points
    }

    public static func path(_ rects: [CGRect], radius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        for group in groups(rects) {
            append(outline(group), radius: max(0, radius), to: path)
        }
        return path
    }

    static func append(_ points: [CGPoint], radius: CGFloat, to path: CGMutablePath) {
        let n = points.count
        guard n >= 3 else { return }
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }
        let last = points[n - 1], first = points[0]
        path.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for i in 0..<n {
            let prev = points[(i + n - 1) % n], p = points[i], next = points[(i + 1) % n]
            let r = min(radius, distance(prev, p) / 2, distance(p, next) / 2)
            if r > 0.01 {
                path.addArc(tangent1End: p, tangent2End: next, radius: r)
            } else {
                path.addLine(to: p)
            }
        }
        path.closeSubpath()
    }

    public static func svg(_ path: CGPath, offset: CGPoint = .zero) -> String {
        var out = ""
        func f(_ v: CGFloat) -> String {
            let r = (v * 100).rounded() / 100
            return r == r.rounded() ? String(Int(r)) : String(format: "%.2f", Double(r))
        }
        func p(_ pt: CGPoint) -> String { f(pt.x + offset.x) + " " + f(pt.y + offset.y) }
        path.applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: out += "M" + p(e.points[0]) + " "
            case .addLineToPoint: out += "L" + p(e.points[0]) + " "
            case .addQuadCurveToPoint: out += "Q" + p(e.points[0]) + " " + p(e.points[1]) + " "
            case .addCurveToPoint: out += "C" + p(e.points[0]) + " " + p(e.points[1]) + " " + p(e.points[2]) + " "
            case .closeSubpath: out += "Z "
            @unknown default: break
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}
