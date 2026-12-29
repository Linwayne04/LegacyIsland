#if os(macOS)
import SwiftUI
import IslandCore

// 圓角採緩和曲線：曲率由零等速增加至圓弧，再等速降回零，沒有突然轉彎或曲率過衝。
struct SmoothCorner {
    // 入彎、圓弧、出彎各佔 30 度。
    private static let fullEase = Double.pi / 6
    private struct Step { let x: Double; let y: Double; let heading: Double }

    // 單位半徑的轉角，由水平方向起步轉過 90 度。間隔相等，足以精確表示形狀。
    private static func unit(_ enter: Double, _ leave: Double) -> (steps: [Step], length: Double) {
        let total = Double.pi / 2 + enter + leave, count = 24
        func heading(_ s: Double) -> Double {
            if enter > 0, s < 2 * enter { return s * s / (4 * enter) }
            let rest = total - s
            if leave > 0, rest < 2 * leave { return Double.pi / 2 - rest * rest / (4 * leave) }
            return s - enter
        }
        var x = 0.0, y = 0.0, steps = [Step(x: 0, y: 0, heading: 0)]
        let h = total / Double(count)
        for i in 0..<count {
            let s = Double(i) * h, a = heading(s), m = heading(s + h / 2), b = heading(s + h)
            x += h / 6 * (cos(a) + 4 * cos(m) + cos(b)); y += h / 6 * (sin(a) + 4 * sin(m) + sin(b))
            steps.append(Step(x: x, y: y, heading: b))
        }
        return (steps, h)
    }
    // 完整緩和的圓角沿邊佔用的長度與半徑之比。
    static let reach: CGFloat = CGFloat(unit(fullEase, fullEase).steps.last?.x ?? 1)

    // corner 為兩邊交點；u、v 為由交點沿兩邊離開的單位向量，曲線由 u 邊畫到 v 邊。
    // 邊長不足時逐步減少緩和量；膠囊端部因而接近半圓，且整體不超出邊界。
    static func add(to path: inout Path, corner: CGPoint, u: CGVector, v: CGVector,
                    radius: CGFloat, roomU: CGFloat, roomV: CGFloat) {
        guard radius > 0.01, roomU > 0.01, roomV > 0.01 else { path.addLine(to: corner); return }
        func ease(_ room: CGFloat) -> Double {
            fullEase * min(1, max(0, Double((room / radius - 1) / (reach - 1))))
        }
        let curve = unit(ease(roomU), ease(roomV))
        guard let last = curve.steps.last else { return }
        let r = Double(min(radius, roomU / CGFloat(last.x), roomV / CGFloat(last.y)))
        func at(_ x: Double, _ y: Double) -> CGPoint {
            let a = CGFloat((last.x - x) * r), b = CGFloat(y * r)
            return CGPoint(x: corner.x + a * u.dx + b * v.dx, y: corner.y + a * u.dy + b * v.dy)
        }
        path.addLine(to: at(0, 0))
        let k = curve.length / 3
        for (p, q) in zip(curve.steps, curve.steps.dropFirst()) {
            path.addCurve(to: at(q.x, q.y),
                          control1: at(p.x + k * cos(p.heading), p.y + k * sin(p.heading)),
                          control2: at(q.x - k * cos(q.heading), q.y - k * sin(q.heading)))
        }
    }
}

// 形狀只由目前尺寸決定，不依賴展開狀態，因此視窗動畫的每一格都是連續過渡。
// 收合為膠囊。有瀏海時，展開後頂邊向外延伸，並以頸部與瀏海相連。
struct IslandShape: Shape {
    var notchWidth: CGFloat?

    func path(in rect: CGRect) -> Path {
        var body = rect
        var neck: CGFloat = 0
        if let notch = notchWidth {
            // 由瀏海內的閒置尺寸長出來時，頸部隨寬度逐漸出現。
            neck = IslandPlacement.neckHeight * min(1, max(0, (rect.width - notch) / 60))
            body.origin.y += neck; body.size.height -= neck
        }
        guard body.width > 0, body.height > 0 else { return Path() }
        let progress = min(1, max(0, (body.height - 32) / 58))
        // 展開卡片依高度放大連續圓角半徑（貼近 iPhone 靈動島展開圓潤比例），收合時自動成為完整半圓膠囊。
        let maxRadius: CGFloat = notchWidth == nil ? max(22, min(34, body.height * 0.34)) : 22
        let bottom = min(maxRadius, body.height / 2, body.width / 2)
        // 頂角先由外凸收為直角，再轉為向外的反向弧。
        let flare = notchWidth == nil ? 0 : max(0, progress * 2 - 1)
        let top = notchWidth == nil ? bottom : bottom * max(0, 1 - progress * 2)
        let inset = IslandPlacement.flareWidth * flare
        let flareRadius = inset / SmoothCorner.reach
        let left = body.minX + inset, right = body.maxX - inset
        let y = body.minY, end = body.maxY
        let up = CGVector(dx: 0, dy: -1), down = CGVector(dx: 0, dy: 1)
        let west = CGVector(dx: -1, dy: 0), east = CGVector(dx: 1, dy: 0)
        // 頂邊與底邊各角可用的長度；短邊由上下兩角依半徑分配。
        let half = (right - left) / 2
        let sideBottom = flare > 0 ? body.height - inset : body.height * bottom / (bottom + top)
        let sideTop = body.height - sideBottom

        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: y))
        if let notch = notchWidth, neck > 0 {
            // 頸部填補瀏海下緣圓角旁的空隙，兩側以小圓弧接到頂邊。
            let n0 = rect.midX - notch / 2, n1 = rect.midX + notch / 2
            let shoulder = max(0, min(neck * 0.8, n0 - left - top * SmoothCorner.reach))
            let r = shoulder / SmoothCorner.reach
            p = Path()
            p.move(to: CGPoint(x: n0, y: rect.minY))
            p.addLine(to: CGPoint(x: n1, y: rect.minY))
            SmoothCorner.add(to: &p, corner: CGPoint(x: n1, y: y), u: up, v: east, radius: r, roomU: shoulder, roomV: shoulder)
        }
        if flare > 0 {
            SmoothCorner.add(to: &p, corner: CGPoint(x: right, y: y), u: east, v: down, radius: flareRadius, roomU: inset, roomV: inset)
        } else {
            SmoothCorner.add(to: &p, corner: CGPoint(x: right, y: y), u: west, v: down, radius: top, roomU: half, roomV: sideTop)
        }
        SmoothCorner.add(to: &p, corner: CGPoint(x: right, y: end), u: up, v: west, radius: bottom, roomU: sideBottom, roomV: half)
        SmoothCorner.add(to: &p, corner: CGPoint(x: left, y: end), u: east, v: up, radius: bottom, roomU: half, roomV: sideBottom)
        if flare > 0 {
            SmoothCorner.add(to: &p, corner: CGPoint(x: left, y: y), u: down, v: west, radius: flareRadius, roomU: inset, roomV: inset)
        } else {
            SmoothCorner.add(to: &p, corner: CGPoint(x: left, y: y), u: down, v: east, radius: top, roomU: sideTop, roomV: half)
        }
        if let notch = notchWidth, neck > 0 {
            let n0 = rect.midX - notch / 2
            let shoulder = max(0, min(neck * 0.8, n0 - left - top * SmoothCorner.reach))
            SmoothCorner.add(to: &p, corner: CGPoint(x: n0, y: y), u: west, v: up,
                             radius: shoulder / SmoothCorner.reach, roomU: shoulder, roomV: shoulder)
        }
        p.closeSubpath()
        return p
    }
}
#endif
