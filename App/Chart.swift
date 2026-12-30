import CoreLocation
import SwiftUI

struct Chart: View {
  @ObservedObject var m: Model
  let spots: [Spot]
  var revealDetails: () -> Void = {}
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
        RoadLayer(atlas: m.map, routePoints: m.route?.pts, center: c, scale: z,
          anchor: CGPoint(x: w, y: h), bounds: bounds, dark: dark).equatable()
        if let p = m.manual {
          Image(systemName: "location.circle.fill").font(.largeTitle).foregroundStyle(.orange)
            .position(screen(p))
        }
        if !m.picking {
          ForEach(pins) { s in
            Button {
              m.select(s, recenter: false)
              revealDetails()
            } label: {
              Image(systemName: "wifi").font(.headline).foregroundStyle(.white).frame(
                width: 34, height: 34
              )
              .background(m.selected?.id == s.id ? Color.orange : Color.teal, in: Circle())
              .overlay(Circle().stroke(.white, lineWidth: 2)).shadow(radius: 3).padding(5)
            }.accessibilityLabel(s.name).position(screen(s.p))
          }
        }
        // Destination pins are rendered above Wi-Fi badges. Only the selected
        // or next stop is shown at duplicate coordinates.
        if !m.picking, let plan = m.trip {
          let visible = plan.stops.indices.filter { i in
            let stop = plan.stops[i]
            guard stop.island == m.island, let p = stop.point else { return false }
            return bounds.contains(CGPoint(x:p.x,y:p.y))
          }
          let priority = visible.sorted { a,b in
            let pa = a == m.tripIndex ? -2 : (plan.stops[a].destination?.id == m.selected?.id ? -1 : a)
            let pb = b == m.tripIndex ? -2 : (plan.stops[b].destination?.id == m.selected?.id ? -1 : b)
            return pa < pb
          }
          let distinct = priority.reduce(into: [Int]()) { result, i in
            guard let point = plan.stops[i].point else { return }
            if !result.contains(where: { j in
              guard let other = plan.stops[j].point else { return false }
              return point.d(other) * z < 34
            }) { result.append(i) }
          }
          ForEach(distinct, id: \.self) { i in
            let stop = plan.stops[i]
            if let point = stop.point {
              Button {
                m.chooseStop(i, preview: true, recenter: false)
                revealDetails()
              } label: {
                VStack(spacing: 0) {
                  Text("\(i+1)").font(.system(size: 15, weight: .heavy))
                    .foregroundStyle(.white).frame(width: 33,height: 33)
                    .background(i == m.tripIndex ? Color.orange : Color.blue, in: Circle())
                    .overlay(Circle().stroke(.white,lineWidth: 2))
                  Image(systemName:"triangle.fill").font(.system(size:12)).rotationEffect(.degrees(180))
                    .foregroundStyle(i == m.tripIndex ? Color.orange : Color.blue).offset(y:-3)
                }.frame(width:44,height:48).contentShape(Rectangle()).shadow(radius:2)
              }.buttonStyle(.plain)
              .accessibilityLabel("\(i+1) \(stop.name)")
              .position(CGPoint(x:screen(point).x,y:screen(point).y-20))
              .zIndex(5)
            }
          }
        }
        // Separate marker above roads and pins; non-interactive so pin taps still
        // work. A blue dot is honest when the heading/course is unknown.
        LiveLocationLayer(m: m, pulse: m.locationPulse, scale: z, screen: screen)
          .zIndex(10).allowsHitTesting(false)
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
        .overlay {
          if m.picking {
            Color.clear.contentShape(Rectangle()).onTapGesture { p in
              let start = m.navAfterPicking
              m.clear()
              m.awaitingCenter = false
              m.manual = world(p)
              m.picking = false
              if start { m.calculate() }
            }
          }
        }
        .overlay(alignment: .topTrailing) {
          VStack(alignment: .trailing, spacing: 12) {
            DualClock().padding(12).atlasGlass(RoundedRectangle(cornerRadius: 22))
            VStack(spacing: 16) {
            LiveDirectionReadout(m: m, pulse: m.locationPulse)
            Button("拡大", systemImage: "plus") { m.scale = min(6, m.scale * 2) }
            Button("縮小", systemImage: "minus") { m.scale = max(0.001, m.scale / 2) }
            Button("現在地", systemImage: "location.fill") {
              if m.manual != nil {
                m.clear()
                m.manual = nil
              }
              m.locate()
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


// Up-facing sector, expressed in screen points rather than fabricated meters.
// Only the sensed heading and its reported uncertainty rotate/widen it.
struct DirectionCone: Shape {
  let halfAngle: Double
  func path(in rect: CGRect) -> Path {
    let c = CGPoint(x: rect.midX, y: rect.midY)
    let r = min(rect.width, rect.height) * 0.48
    var p = Path()
    p.move(to: c)
    for step in 0...32 {
      let angle = (-90 - halfAngle + 2 * halfAngle * Double(step) / 32) * Double.pi / 180
      p.addLine(to: CGPoint(x: c.x + r * cos(angle), y: c.y + r * sin(angle)))
    }
    p.closeSubpath()
    return p
  }
}


// The immutable viewport and route geometry are the only road redraw inputs.
// Sensor pulses update LiveLocationLayer and LiveDirectionReadout instead.
struct RoadLayer: View, Equatable {
  let atlas: Atlas?
  let routePoints: [P]?
  let center: P
  let scale: Double
  let anchor: CGPoint
  let bounds: CGRect
  let dark: Bool
  static func == (lhs: RoadLayer, rhs: RoadLayer) -> Bool {
    lhs.atlas === rhs.atlas && lhs.routePoints == rhs.routePoints &&
      lhs.center == rhs.center && lhs.scale == rhs.scale &&
      lhs.anchor == rhs.anchor && lhs.bounds == rhs.bounds && lhs.dark == rhs.dark
  }
  var body: some View {
    let z = scale
    let screen: (P) -> CGPoint = { p in
      CGPoint(x: anchor.x + (p.x - center.x) * scale,
              y: anchor.y - (p.y - center.y) * scale)
    }
        Canvas(rendersAsynchronously: true) { ctx, _ in
          func line(_ pts: [P]) -> Path {
            var path = Path()
            path.addLines(pts.map(screen))
            return path
          }
          var labels = [String: CGPoint]()
          for l in atlas?.visibleLines(bounds) ?? [] {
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
          if let routePoints {
            let path = line(routePoints)
            ctx.stroke(path, with: .color(.white), lineWidth: 10)
            ctx.stroke(path, with: .color(.blue), lineWidth: 6)
          }
        }
  }
}

struct LiveLocationLayer: View {
  let m: Model
  @ObservedObject var pulse: LocationPulse
  let scale: Double
  let screen: (P) -> CGPoint
  var body: some View {
      let _ = pulse.revision
      ZStack {
          if m.activeEstimate == nil, let p = m.measured, let fix = m.fix {
            let r = min(1_000_000, max(0, fix.horizontalAccuracy * scale))
            let t = screen(p)
            Canvas { ctx, _ in
              let circle = Path(ellipseIn: CGRect(x: t.x - r, y: t.y - r, width: 2*r, height: 2*r))
              ctx.fill(circle, with: .color(.blue.opacity(0.13)))
              ctx.stroke(circle, with: .color(.blue.opacity(0.55)), lineWidth: 1)
            }
          }
          if let p = m.activeEstimate ?? m.measured {
            let estimated = m.activeEstimate != nil
            let reading = m.direction
            ZStack {
              if let reading {
                DirectionCone(halfAngle: reading.coneHalfAngle)
                  .fill(RadialGradient(colors: [Color.blue.opacity(0.85), Color.blue.opacity(0.20)],
                    center: .center, startRadius: 9, endRadius: 88))
                  .overlay(DirectionCone(halfAngle: reading.coneHalfAngle)
                    .stroke(Color.blue.opacity(0.78), lineWidth: 1.6))
                  .frame(width: 180, height: 180)
                  .rotationEffect(.degrees(reading.degrees))
              }
              Circle().fill(Color.blue.opacity(0.18)).frame(width: 54, height: 54)
              Circle().fill(.blue).frame(width: 35, height: 35)
                .overlay(Circle().stroke(.white, lineWidth: 3))
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
              if let reading {
                Image(systemName: "location.north.fill")
                  .font(.system(size: 21, weight: .bold))
                  .foregroundStyle(.white)
                  .rotationEffect(.degrees(reading.degrees))
              }
              if m.weakFix {
                Circle().stroke(.orange, style: StrokeStyle(lineWidth: 3, dash: [5, 4]))
                  .frame(width: 47, height: 47)
              }
              Text(estimated ? "推定現在地" : (m.weakFix ? "現在地（低精度）" : "現在地"))
                .font(.system(size: 14, weight: .heavy))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(m.weakFix ? Color.orange : Color.blue, in: Capsule())
                .overlay(Capsule().stroke(.white, lineWidth: 1.5))
                .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
                .fixedSize().offset(y: 34)
            }.frame(width: 180, height: 180)
            .accessibilityLabel(estimated ? "推定現在地" : (m.weakFix ? "現在地（精度不足）" : "現在地"))
            .position(screen(p))
          }
        }.allowsHitTesting(false)
  }
}

struct LiveDirectionReadout: View {
  let m: Model
  @ObservedObject var pulse: LocationPulse
  var body: some View {
    let _ = pulse.revision
              VStack(spacing: 4) {
                Text("地図は北が上").font(.caption2).foregroundStyle(.secondary)
                if let reading = m.direction {
                  Image(systemName: "location.north.fill")
                    .rotationEffect(.degrees(reading.degrees))
                    .foregroundStyle(.blue).font(.title2)
                  Text("\(reading.cardinal) \(reading.roundedDegrees)°").font(.headline.monospacedDigit())
                  Text(reading.source).font(.caption2)
                  Text("方角 ±\(Int(reading.accuracy.rounded()))°").font(.caption2.monospacedDigit())
                } else {
                  Image(systemName: "location.north.circle").foregroundStyle(.secondary)
                  Text("方角未取得").font(.caption)
                }
                if let fix = m.fix {
                  Text(m.activeEstimate != nil ? "推定位置" : "位置 ±" + meters(fix.horizontalAccuracy))
                    .font(.caption2.monospacedDigit()).foregroundStyle(m.weakFix ? .orange : .secondary)
                }
              }.accessibilityElement(children: .combine)
  }
}
