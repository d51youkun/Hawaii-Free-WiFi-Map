import CoreLocation
import SwiftUI

struct Chart: View {
  @ObservedObject var m: Model
  let spots: [Spot]
  @GestureState var drag = CGSize.zero
  @GestureState var zoom: CGFloat = 1
  @Environment(\.colorScheme) var scheme
  var body: some View {
    GeometryReader { g in
      let z = m.scale * Double(zoom)
      let c = m.center
      let w = g.size.width / 2 + drag.width
      let h = g.size.height / 2 + drag.height
      let screen: (P) -> CGPoint = { p in CGPoint(x: w + (p.x - c.x) * z, y: h - (p.y - c.y) * z) }
      let world: (CGPoint) -> P = { p in P(m: c.x + (p.x - w) / z, n: c.y - (p.y - h) / z) }
      let dark = scheme == .dark
      let r = world(.zero)
      let bounds = CGRect(
        x: r.x, y: r.y - g.size.height / z, width: g.size.width / z, height: g.size.height / z)
      let pins = spots.filter {
        bounds.contains(CGPoint(x: $0.x * 104000 + 158 * 104000, y: ($0.y - 21) * 111000))
      }
      ZStack {
        Color(red: dark ? 0.07 : 0.65, green: dark ? 0.19 : 0.85, blue: dark ? 0.27 : 0.96)
        Canvas { ctx, sz in
          func line(_ pts: [P]) -> Path {
            var path = Path()
            path.addLines(pts.map(screen))
            return path
          }
          var labels = [String: CGPoint]()
          for l in m.map?.lines ?? [] where l.box.intersects(bounds) {
            if l.k == 0 {
              ctx.fill(
                line(l.pts),
                with: .color(dark ? Color(white: 0.21) : Color(red: 0.93, green: 0.94, blue: 0.90)))
              continue
            }
            if z < 0.045 && l.k > 1 || z < 0.24 && l.k == 3 { continue }
            let color: Color = l.k == 1 ? (dark ? .orange : .yellow) : (dark ? .gray : .white)
            ctx.stroke(
              line(l.pts), with: .color(color),
              lineWidth: max(0.6, min(12, z * 7)) * (l.k == 1 ? 1.7 : 1))
            if z > 0.12 && !l.name.isEmpty && labels.count < 200 {
              labels[l.name] = screen(l.pts[l.pts.count / 2])
            }
          }
          var boxes = [CGRect]()
          for name in labels.keys.sorted() {
            guard let p = labels[name] else { continue }
            let box = CGRect(x: p.x - 64, y: p.y - 15, width: 128, height: 30)
            if !boxes.contains(where: { $0.intersects(box) }) {
              ctx.draw(Text(name).font(.caption2).foregroundColor(.secondary), at: p)
              boxes.append(box)
            }
          }
          if let route = m.route {
            let path = line(route.pts)
            ctx.stroke(path, with: .color(.white), lineWidth: 10)
            ctx.stroke(path, with: .color(.blue), lineWidth: 6)
          }
          if let p = m.measured, let f = m.fix {
            let t = screen(p)
            let a = f.horizontalAccuracy * z
            let circle = Path(
              ellipseIn: CGRect(x: t.x - a, y: t.y - a, width: 2 * a, height: 2 * a))
            ctx.fill(circle, with: .color(.blue.opacity(0.18)))
            ctx.stroke(circle, with: .color(.blue.opacity(0.6)))
            ctx.fill(
              Path(ellipseIn: CGRect(x: t.x - 8, y: t.y - 8, width: 16, height: 16)),
              with: .color(m.weakFix ? .orange : .blue))
          }
        }
        if let p = m.manual ?? m.estimate {
          Image(systemName: "location.circle.fill").font(.largeTitle).foregroundStyle(.orange)
            .position(screen(p))
        }
        if !m.picking, let stop = m.currentStop, stop.island == m.island, let p = stop.point {
          Button { m.chooseStop(m.tripIndex) } label: {
            Image(systemName: "mappin.circle.fill").font(.system(size: 36)).foregroundStyle(.white, .orange)
              .shadow(radius: 3)
          }.accessibilityLabel(stop.name).position(screen(p))
        }
        if !m.picking {
          ForEach(pins) { s in
            Button {
              m.select(s)
            } label: {
              Image(systemName: "wifi").font(.headline).foregroundStyle(.white).frame(
                width: 34, height: 34
              )
              .background(m.selected?.id == s.id ? Color.orange : Color.teal, in: Circle())
              .overlay(Circle().stroke(.white, lineWidth: 2)).shadow(radius: 3).padding(5)
            }.accessibilityLabel(s.name).position(screen(s.p))
          }
        }
      }.clipped().contentShape(Rectangle())
        .simultaneousGesture(
          DragGesture(minimumDistance: 6).updating($drag) { v, state, _ in state = v.translation }
            .onEnded { v in
              m.center = P(m: c.x - v.translation.width / z, n: c.y + v.translation.height / z)
            }
        )
        .simultaneousGesture(
          MagnificationGesture().updating($zoom) { v, state, _ in state = v }.onEnded { v in
            m.scale = max(0.001, min(6, m.scale * v))
          }
        )
        .onTapGesture { p in
          if m.picking {
            let start = m.navAfterPicking
            m.clear()
            m.awaitingCenter = false
            m.manual = world(p)
            m.picking = false
            if start { m.calculate() }
          }
        }
        .overlay(alignment: .topTrailing) {
          VStack(alignment: .trailing, spacing: 12) {
            DualClock().padding(12).atlasGlass(RoundedRectangle(cornerRadius: 22))
            VStack(spacing: 16) {
            Image(systemName: "location.north.fill").rotationEffect(.radians(m.heading ?? 0))
              .foregroundStyle(.red)
            Text(m.heading.map { "\(Int($0*180/Double.pi))°" } ?? "方位不明").font(.caption)
            Button("拡大", systemImage: "plus") { m.scale = min(6, m.scale * 2) }
            Button("縮小", systemImage: "minus") { m.scale = max(0.001, m.scale / 2) }
            Button("現在地", systemImage: "location.fill") {
              if m.manual != nil {
                m.clear()
                m.manual = nil
              }
              m.locate()
              if let p = m.origin {
                m.center = p
                m.scale = 0.6
              }
            }
            Button("島全体", systemImage: "globe.asia.australia") {
              m.center = m.map?.lines.first.map { P(m: $0.box.midX, n: $0.box.midY) } ?? c
              if let box = m.map?.lines.first?.box {
                m.scale = 0.84 * min(g.size.width / box.width, g.size.height / box.height)
              }
            }
            }.labelStyle(.iconOnly).font(.title3).padding()
              .atlasGlass(RoundedRectangle(cornerRadius: 22))
          }.padding()
        }
        .overlay(alignment: .bottomLeading) {
          Text("© OpenStreetMap contributors · ODbL 1.0").font(.caption).padding(8)
            .atlasGlass(Capsule()).padding()
        }
        .overlay(alignment: .topLeading) {
          if m.picking {
            Text("地図をタップして出発地を指定").padding().atlasGlass(Capsule()).padding()
          } else if m.map == nil {
            ProgressView().padding()
          }
        }
    }
  }
}
