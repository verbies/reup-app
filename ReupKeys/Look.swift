import UIKit

extension UIColor {
    convenience init(hex: String) {
        var h = String(hex.dropFirst())
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        let n = UInt32(h, radix: 16) ?? 0
        self.init(red: CGFloat(n >> 16 & 255) / 255, green: CGFloat(n >> 8 & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
    }

    /// `t` of this color over `o`.
    func over(_ o: UIColor, _ t: CGFloat) -> UIColor {
        let t = min(max(t, 0), 1)
        var a = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0)), b = a
        getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        o.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        return UIColor(red: b.0 + (a.0 - b.0) * t, green: b.1 + (a.1 - b.1) * t, blue: b.2 + (a.2 - b.2) * t, alpha: 1)
    }
}

struct Pal {
    let bg, card, line, ink, mute, ac, btn, on: UIColor
    let light: Bool

    init(_ key: String) {
        let t = Themes.all.first { $0.key == key } ?? Themes.all[0], c = t.c.map(UIColor.init(hex:))
        bg = c[0]
        card = c[1]
        line = c[2]
        ink = c[3]
        mute = c[4]
        ac = c[5]
        btn = c[6]
        on = c[7]
        light = t.light
    }
}

/// Draws the same backgrounds and card shapes as Reup's page. Each picture is drawn once and reused by every bubble.
enum Draw {
    static let patterns = [("grid", "Grid"), ("dots", "Dots"), ("none", "Plain"), ("diag", "Diagonal"), ("plus", "Plus"), ("waves", "Waves"), ("hex", "Honeycomb"), ("tri", "Triangles")]
    static let styles = [("tag", "Sales tag"), ("ticket", "Ticket"), ("beam", "Beam"), ("neon", "Neon"), ("stack", "Stack"), ("stripe", "Stripes")]

    static func pattern(_ k: String, _ p: Pal, _ go: Double) -> UIColor {
        let g = CGFloat(go / 100)
        let size: CGSize
        switch k {
        case "grid": size = CGSize(width: 30, height: 30)
        case "dots": size = CGSize(width: 16, height: 16)
        case "diag": size = CGSize(width: 22, height: 22)
        case "plus": size = CGSize(width: 36, height: 36)
        case "waves": size = CGSize(width: 72, height: 26)
        case "hex": size = CGSize(width: 42, height: 73)
        case "tri": size = CGSize(width: 48, height: 42)
        default: return .clear
        }
        let img = UIGraphicsImageRenderer(size: size).image { x in
            let c = x.cgContext, w = size.width, h = size.height
            let color = p.ac.withAlphaComponent(min(1, k == "grid" || k == "diag" ? g : k == "dots" ? g * 2 : g * 1.7))
            c.setStrokeColor(color.cgColor)
            c.setFillColor(color.cgColor)
            c.setLineWidth(1)
            func line(_ pts: [(CGFloat, CGFloat)]) {
                c.move(to: CGPoint(x: pts[0].0, y: pts[0].1))
                for q in pts.dropFirst() { c.addLine(to: CGPoint(x: q.0, y: q.1)) }
                c.strokePath()
            }
            switch k {
            case "grid":
                c.fill([CGRect(x: 0, y: 0, width: w, height: 0.8), CGRect(x: 0, y: 0.8, width: 0.8, height: h - 0.8)])
            case "dots":
                c.fillEllipse(in: CGRect(x: w / 2 - 1.3, y: h / 2 - 1.3, width: 2.6, height: 2.6))
            case "diag":
                line([(0, h), (w, 0)])
                line([(-1, 1), (1, -1)])
                line([(w - 1, h + 1), (w + 1, h - 1)])
            case "plus":
                c.setLineCap(.round)
                line([(w / 2, h / 2 - 5), (w / 2, h / 2 + 5)])
                line([(w / 2 - 5, h / 2), (w / 2 + 5, h / 2)])
            case "waves":
                c.move(to: CGPoint(x: 0, y: 13))
                c.addQuadCurve(to: CGPoint(x: 36, y: 13), control: CGPoint(x: 18, y: -3))
                c.addQuadCurve(to: CGPoint(x: 72, y: 13), control: CGPoint(x: 54, y: 29))
                c.strokePath()
            case "hex":
                line([(21, 0), (21, 12), (0, 24.3), (0, 48.6), (21, 60.8), (21, 73)])
                line([(21, 12), (42, 24.3), (42, 48.6), (21, 60.8)])
            default:
                line([(0, 0), (48, 0)])
                line([(0, 42), (24, 0), (48, 42)])
            }
        }
        return UIColor(patternImage: img)
    }

    /// Where the words go inside each shape.
    static func inset(_ style: String) -> UIEdgeInsets {
        switch style {
        case "ticket": UIEdgeInsets(top: 6, left: 10, bottom: 6, right: 22)
        case "beam": UIEdgeInsets(top: 6, left: 14, bottom: 6, right: 8)
        case "neon": UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 12)
        case "stack": UIEdgeInsets(top: 5, left: 10, bottom: 12, right: 8)
        case "stripe": UIEdgeInsets(top: 6, left: 20, bottom: 6, right: 8)
        default: UIEdgeInsets(top: 6, left: 24, bottom: 6, right: 8)
        }
    }

    static func bubble(_ style: String, _ p: Pal, _ hl: Double, _ size: CGSize) -> UIImage {
        let k = CGFloat(hl / 100), r = CGRect(origin: .zero, size: size)
        return UIGraphicsImageRenderer(size: size).image { x in
            let c = x.cgContext
            func fill(_ path: UIBezierPath, _ from: UIColor, _ to: UIColor) {
                c.saveGState()
                path.addClip()
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [from.cgColor, to.cgColor] as CFArray, locations: [0, 1])!
                c.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width, y: size.height * 0.25), options: [.drawsAfterEndLocation])
                c.restoreGState()
            }
            func edge(_ path: UIBezierPath, _ color: UIColor, _ w: CGFloat) {
                color.setStroke()
                path.lineWidth = w
                path.stroke()
            }
            let soft = p.ink.over(p.card, 0.15)
            switch style {
            case "ticket":
                let cut = size.width - 17
                fill(UIBezierPath(roundedRect: r, cornerRadius: 12), p.ac.over(p.card, k * 0.62), p.ac.over(p.card, k * 0.28))
                c.setBlendMode(.clear)
                c.fillEllipse(in: CGRect(x: cut - 5, y: -5, width: 10, height: 10))
                c.fillEllipse(in: CGRect(x: cut - 5, y: size.height - 5, width: 10, height: 10))
                c.setBlendMode(.normal)
                let d = UIBezierPath()
                d.move(to: CGPoint(x: cut, y: 9))
                d.addLine(to: CGPoint(x: cut, y: size.height - 7))
                d.setLineDash([3, 3], count: 2, phase: 0)
                edge(d, p.ink.withAlphaComponent(0.35), 1.2)
            case "beam":
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 12)
                c.saveGState()
                path.addClip()
                p.card.setFill()
                c.fill(r)
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [p.ac.withAlphaComponent(k * 0.75).cgColor, p.ac.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
                let mid = CGPoint(x: 0, y: size.height / 2)
                c.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: size.width * 0.78, options: [])
                p.ac.setFill()
                c.fill(CGRect(x: 0, y: 0, width: 4, height: size.height))
                c.restoreGState()
                edge(path, soft, 1)
            case "neon":
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 5, dy: 5), cornerRadius: 17), color = p.ac.over(p.card, 0.3 + k * 0.7)
                p.ac.over(p.bg, k * 0.12).setFill()
                path.fill()
                c.saveGState()
                c.setShadow(offset: .zero, blur: 9 * k, color: p.ac.withAlphaComponent(k).cgColor)
                edge(path, color, 1.8)
                c.restoreGState()
                edge(path, color, 1.8)
            case "stack":
                func card(_ dx: CGFloat, _ dy: CGFloat, _ t: CGFloat) {
                    let b = UIBezierPath(roundedRect: CGRect(x: dx + 0.5, y: dy + 0.5, width: size.width - dx * 2 - 1, height: size.height - 9), cornerRadius: 12)
                    p.bg.setFill()
                    b.fill()
                    edge(b, p.ac.over(p.card, t), 1)
                }
                card(12, 8, 0.1 + k * 0.32)
                card(6, 4, 0.14 + k * 0.5)
                let top = UIBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: size.width - 1, height: size.height - 9), cornerRadius: 12)
                p.ac.over(p.card, k * 0.3).setFill()
                top.fill()
                edge(top, p.ac.over(p.card, 0.15 + k * 0.6), 1)
            case "stripe":
                let path = UIBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 9)
                fill(path, p.ac.over(p.card, k * 0.34), p.card)
                c.saveGState()
                path.addClip()
                c.clip(to: CGRect(x: 0, y: 0, width: 13, height: size.height))
                p.ac.over(p.card, 0.1).setFill()
                c.fill(r)
                c.setStrokeColor(p.ac.over(p.card, 0.25 + k * 0.75).cgColor)
                c.setLineWidth(5)
                var y: CGFloat = -8
                while y < size.height + 20 {
                    c.move(to: CGPoint(x: -4, y: y + 17))
                    c.addLine(to: CGPoint(x: 17, y: y - 4))
                    y += 14
                }
                c.strokePath()
                c.restoreGState()
                edge(path, soft, 1)
            default:
                let w = size.width - 0.5, h = size.height - 0.5, n: CGFloat = 13, b = UIBezierPath()
                b.move(to: CGPoint(x: n, y: 0.5))
                b.addLine(to: CGPoint(x: w - 12, y: 0.5))
                b.addQuadCurve(to: CGPoint(x: w, y: 12.5), controlPoint: CGPoint(x: w, y: 0.5))
                b.addLine(to: CGPoint(x: w, y: h - 12))
                b.addQuadCurve(to: CGPoint(x: w - 12, y: h), controlPoint: CGPoint(x: w, y: h))
                b.addLine(to: CGPoint(x: n, y: h))
                b.addLine(to: CGPoint(x: 0.5, y: h - n))
                b.addLine(to: CGPoint(x: 0.5, y: n + 0.5))
                b.close()
                fill(b, p.ac.over(p.card, k * 0.6), p.ac.over(p.card, k * 0.14))
                edge(b, p.ac.over(p.card, 0.25 + k * 0.75), 1.3)
                let hole = UIBezierPath(ovalIn: CGRect(x: 9, y: size.height / 2 - 3.5, width: 7, height: 7))
                p.bg.setFill()
                hole.fill()
                edge(hole, p.ac.over(p.card, 0.25 + k * 0.75), 1)
            }
        }
    }
}
