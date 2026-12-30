import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// North-up map bearing: travel course while moving, otherwise a recent compass
// reading. Never invent a pointing direction when sensors are unavailable.
func markerBearing(course: Double, courseAccuracy: Double, speed: Double, fixAge: Double,
                   compass: Double?, compassAge: Double) -> Double? {
  func valid(_ n: Double) -> Bool { n.isFinite && n >= 0 && n < 360 }
  if fixAge >= -2 && fixAge <= 20 && speed.isFinite && speed >= 1.5 &&
      courseAccuracy >= 0 && courseAccuracy <= 45 && valid(course) { return course }
  if compassAge >= -2 && compassAge <= 10, let compass, valid(compass) { return compass }
  return nil
}

// The cone represents device orientation, not the route direction. If a
// recent valid compass sample is absent, show travel bearing as a distinct mode.
struct DirectionReading: Equatable {
  let degrees: Double
  let accuracy: Double
  let isCourse: Bool
  let isMagnetic: Bool
  var cardinal: String {
    ["北", "北東", "東", "南東", "南", "南西", "西", "北西"][Int((degrees + 22.5) / 45) % 8]
  }
  var roundedDegrees: Int { Int(degrees.rounded()) % 360 }
  var coneHalfAngle: Double { max(12, min(45, accuracy)) }
  var source: String { isCourse ? "進行方向" : (isMagnetic ? "端末の方角（磁北）" : "端末の方角") }
}
func directionReading(compass: Double?, compassAccuracy: Double, compassAge: Double,
                      isMagnetic: Bool, course: Double, courseAccuracy: Double,
                      speed: Double, fixAge: Double) -> DirectionReading? {
  func valid(_ n: Double) -> Bool { n.isFinite && n >= 0 && n < 360 }
  if let compass, valid(compass), compassAge >= -2 && compassAge <= 10,
     compassAccuracy >= 0 && compassAccuracy <= 45 {
    return DirectionReading(degrees: compass, accuracy: compassAccuracy, isCourse: false, isMagnetic: isMagnetic)
  }
  if valid(course), fixAge >= -2 && fixAge <= 20, speed.isFinite && speed >= 1.5,
      courseAccuracy >= 0 && courseAccuracy <= 45 {
    return DirectionReading(degrees: course, accuracy: courseAccuracy, isCourse: true, isMagnetic: false)
  }
  return nil
}

// Reject a very coarse replacement only for a few seconds after a recent
// accurate fix, and only for a grossly degraded fix. Beyond that, display the
// latest reported accuracy honestly rather than holding a stale dot.
func shouldAcceptPosition(oldAccuracy: Double, oldAge: Double, newAccuracy: Double, newAge: Double) -> Bool {
  guard newAccuracy.isFinite && newAccuracy >= 0 && newAge.isFinite && newAge >= -2 else { return false }
  if oldAge >= -2 && oldAge <= 1.25 && oldAccuracy >= 0 && oldAccuracy <= 25 &&
      newAccuracy > max(100, oldAccuracy * 4) { return false }
  return true
}

// Bound dead reckoning to a recent real anchor and short total drift; never
// promote an estimate to a measured position or use it indefinitely.
func canEstimate(anchorAge: Double, drift: Double, step: Double, compassAge: Double) -> Bool {
  anchorAge.isFinite && anchorAge >= 0 && anchorAge <= 120 &&
  drift.isFinite && drift >= 0 && step.isFinite && step > 0 && drift + step <= 90 &&
  compassAge.isFinite && compassAge >= -2 && compassAge <= 10
}

struct P: Hashable {
  let x, y: Double
  init(_ lon: Double, _ lat: Double) {
    x = (lon + 158) * 104000
    y = (lat - 21) * 111000
  }
  init(m: Double, n: Double) {
    x = m
    y = n
  }
  func d(_ q: P) -> Double { hypot(x - q.x, y - q.y) }
  func project(_ a: P, _ b: P) -> P {
    let u = b.x - a.x
    let v = b.y - a.y
    let t = max(0, min(1, ((x - a.x) * u + (y - a.y) * v) / max(0.0001, u * u + v * v)))
    return P(m: a.x + t * u, n: a.y + t * v)
  }
}
struct Spot: Codable, Identifiable {
  let id, name, cat, address, ssid, hours, check, rule, note: String
  let x, y: Double
  var p: P { P(x, y) }
}
struct Road: Decodable {
  let name: String
  let f, b, k: Int
  let a: [Int]
  var points: [P] {
    stride(from: 0, to: a.count - 1, by: 2).map { P(Double(a[$0]) / 1e6, Double(a[$0 + 1]) / 1e6) }
  }
}
struct Pack: Decodable {
  let date: String
  let spots: [Spot]
  let roads: [Road]
}
struct Edge {
  let to: P
  let mask: Int
  let name: String
}
struct Line {
  let pts: [P]
  let box: CGRect
  let name: String
  let k, forward, backward: Int
}
struct Turn {
  let at: Double
  let text: String
}
struct Route {
  let pts: [P], turns: [Turn], length: Double, gap: Double, startGap: Double
  // Keep the upcoming instruction visible until the turn is passed.
  func guideIndex(along: Double) -> Int {
    guard !turns.isEmpty else { return 0 }
    if along <= 8 { return 0 }
    return turns.firstIndex(where: { $0.at >= along - 8 && $0.at > 0 }) ?? turns.count - 1
  }
  func progress(_ p: P) -> (offset: Double, along: Double) {
    var best = Double.infinity
    var total = 0.0
    var along = 0.0
    for (a, b) in zip(pts, pts.dropFirst()) {
      let q = p.project(a, b)
      if p.d(q) < best {
        best = p.d(q)
        along = total + a.d(q)
      }
      total += a.d(b)
    }
    return (best, along)
  }
}
struct AtlasMetadata {
  let date: String
  let spots: [Spot]
}
private struct GridCell: Hashable { let x, y: Int }
final class Atlas {
  let data: AtlasMetadata
  let lines: [Line]
  private let cellSize = 1600.0
  private var cells = [GridCell: [Int]]()
  private var wide = [Int]()
  private let graphLock = NSLock()
  private var graph: [P: [Edge]]?
  var graphReady: Bool {
    graphLock.lock(); defer { graphLock.unlock() }
    return graph != nil
  }
  var adj: [P: [Edge]] {
    graphLock.lock(); defer { graphLock.unlock() }
    if let graph { return graph }
    var result = [P: [Edge]]()
    for line in lines where line.forward != 0 {
      for (u, v) in zip(line.pts, line.pts.dropFirst()) where u != v {
        result[u, default: []].append(Edge(to: v, mask: line.forward, name: line.name))
        result[v, default: []].append(Edge(to: u, mask: line.backward, name: line.name))
      }
    }
    graph = result
    return result
  }
  init(_ raw: Data) throws {
    let pack = try JSONDecoder().decode(Pack.self, from: raw)
    data = AtlasMetadata(date: pack.date, spots: pack.spots)
    var prepared = [Line]()
    prepared.reserveCapacity(pack.roads.count)
    for r in pack.roads {
      let a = r.points
      guard let first = a.first else { continue }
      var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
      for p in a {
        minX = min(minX, p.x); maxX = max(maxX, p.x)
        minY = min(minY, p.y); maxY = max(maxY, p.y)
      }
      let box = CGRect(x: minX, y: minY, width: maxX-minX+1, height: maxY-minY+1)
      prepared.append(Line(pts: a, box: box, name: r.name, k: r.k, forward: r.f, backward: r.b))
    }
    lines = prepared
    for (i, line) in lines.enumerated() {
      let (x0, x1, y0, y1) = gridBounds(line.box)
      if (x1-x0+1) * (y1-y0+1) > 64 { wide.append(i); continue }
      for x in x0...x1 { for y in y0...y1 {
        cells[GridCell(x:x,y:y), default:[]].append(i)
      }}
    }
  }
  private func gridBounds(_ box: CGRect) -> (Int,Int,Int,Int) {
    (Int(floor(box.minX/cellSize)), Int(floor(box.maxX/cellSize)),
     Int(floor(box.minY/cellSize)), Int(floor(box.maxY/cellSize)))
  }
  func visibleLines(_ box: CGRect) -> [Line] {
    guard !box.isNull, !box.isEmpty, box.minX.isFinite, box.maxX.isFinite,
          box.minY.isFinite, box.maxY.isFinite else { return [] }
    let (x0, x1, y0, y1) = gridBounds(box)
    if (x1-x0+1) * (y1-y0+1) > 512 {
      return lines.filter { $0.box.intersects(box) }
    }
    var indices = Set(wide)
    for x in x0...x1 { for y in y0...y1 {
      if let values = cells[GridCell(x:x,y:y)] { indices.formUnion(values) }
    }}
    return indices.sorted().compactMap { i in
      let line = lines[i]
      return line.box.intersects(box) ? line : nil
    }
  }
  func snap(_ p: P) -> P {
    var q = p
    let area = CGRect(x:p.x-18,y:p.y-18,width:36,height:36)
    for l in visibleLines(area)
    where l.k > 0 && l.box.insetBy(dx: -18, dy: -18).contains(CGPoint(x: p.x, y: p.y)) {
      for (a, b) in zip(l.pts, l.pts.dropFirst()) {
        let t = p.project(a, b)
        if p.d(t) < (q == p ? 18 : p.d(q)) { q = t }
      }
    }
    return q
  }
  func route(_ from: P, _ end: P, _ mode: Int) -> Route? {
    let adj = self.adj
    var start = from
    var goal = end
    var ds = 1500.0
    var dg = 1500.0
    for (p, edges) in adj {
      if p.d(from) < ds && edges.contains(where: { $0.mask & mode != 0 }) {
        ds = p.d(from)
        start = p
      }
      if p.d(end) < dg && edges.contains(where: { $0.mask & mode != 0 }) {
        dg = p.d(end)
        goal = p
      }
    }
    guard ds < 1500, dg < 1500, start != goal else { return nil }
    var cost = [start: 0.0]
    var prev = [P: (P, String)]()
    var heap = [(0.0, start)]
    while !heap.isEmpty {
      let (score, p) = heap[0]
      heap.swapAt(0, heap.count - 1)
      heap.removeLast()
      var i = 0
      while i * 2 + 1 < heap.count {
        var j = i * 2 + 1
        if j + 1 < heap.count && heap[j + 1].0 < heap[j].0 { j += 1 }
        if heap[i].0 <= heap[j].0 { break }
        heap.swapAt(i, j)
        i = j
      }
      guard let c = cost[p], score <= c + p.d(goal) + 0.001 else { continue }
      if p == goal { break }
      for e in adj[p] ?? [] where e.mask & mode != 0 {
        let q = e.to
        let n = c + p.d(q)
        if n >= cost[q, default: .infinity] { continue }
        cost[q] = n
        prev[q] = (p, e.name)
        i = heap.count
        heap.append((n + q.d(goal), q))
        while i > 0 && heap[(i - 1) / 2].0 > heap[i].0 {
          heap.swapAt(i, (i - 1) / 2)
          i = (i - 1) / 2
        }
      }
    }
    guard let length = cost[goal] else { return nil }
    var pts = [goal]
    var names = [String]()
    var cur = goal
    while let (p, name) = prev[cur] {
      pts.append(p)
      names.append(name)
      cur = p
    }
    pts.reverse()
    names.reverse()
    var total = 0.0
    var turns = [Turn(at: 0, text: names[0] + " を進みます")]
    for i in 1..<names.count {
      let a = pts[i - 1]
      let b = pts[i]
      let c = pts[i + 1]
      total += a.d(b)
      let angle = atan2(c.y - b.y, c.x - b.x) - atan2(b.y - a.y, b.x - a.x)
      if cos(angle) < 0.8 && (names[i] != names[i - 1] || cos(angle) < 0.35) {
        turns.append(Turn(at: total, text: (sin(angle) > 0 ? "左折 " : "右折 ") + names[i]))
      }
    }
    turns.append(Turn(at: length, text: "目的地付近の道路終点です"))
    return Route(pts: pts, turns: turns, length: length, gap: dg, startGap: ds)
  }
}

// Private, locally imported itinerary. Coordinates are optional for stops
// whose meeting point is not confirmed; these are never routed blindly.
struct TripStop: Codable, Identifiable {
  let id, day, time, name, note: String
  let island, mode: Int
  let longitude, latitude: Double?
  let englishName, address, addressSource: String?
  var point: P? {
    guard let longitude, let latitude else { return nil }
    return P(longitude, latitude)
  }
  var destination: Spot? {
    guard let longitude, let latitude else { return nil }
    return Spot(id: "trip/" + id, name: name, cat: "行き先", address: address ?? "", ssid: "",
                hours: "", check: "", rule: "旅行予定", note: note, x: longitude, y: latitude)
  }
}
struct TripPlan: Codable {
  let title: String
  let stops: [TripStop]
  static func decode(_ data: Data) throws -> TripPlan {
    guard data.count <= 1_000_000 else { throw CocoaError(.fileReadTooLarge) }
    let plan = try JSONDecoder().decode(TripPlan.self, from: data)
    guard !plan.title.isEmpty, plan.title.count <= 200, (1...200).contains(plan.stops.count),
          Set(plan.stops.map(\.id)).count == plan.stops.count,
          plan.stops.allSatisfy({ s in
            !s.id.isEmpty && s.id.count <= 100 && !s.name.isEmpty && s.name.count <= 200 &&
            s.day.count <= 100 && s.time.count <= 100 && s.note.count <= 1000 &&
            (s.englishName?.count ?? 0) <= 300 && (s.address?.count ?? 0) <= 500 &&
            (s.addressSource?.count ?? 0) <= 500 &&
            (0...5).contains(s.island) && [1, 2, 4].contains(s.mode) &&
            ((s.longitude == nil && s.latitude == nil) ||
              (s.longitude.map { (-160.5 ... -154.5).contains($0) } == true &&
               s.latitude.map { (18.8 ... 22.5).contains($0) } == true))
          }) else { throw CocoaError(.fileReadCorruptFile) }
    return plan
  }
  // Keep existing progress when enriching an identical bundled itinerary.
  func sameSchedule(as other: TripPlan) -> Bool {
    title == other.title && stops.count == other.stops.count &&
      zip(stops, other.stops).allSatisfy { a,b in
        a.id == b.id && a.name == b.name && a.day == b.day && a.time == b.time &&
        a.note == b.note && a.mode == b.mode && a.island == b.island &&
        a.longitude == b.longitude && a.latitude == b.latitude
      }
  }
  func next(after i: Int) -> Int { min(stops.count, max(0, i + 1)) }
}
extension Atlas {
  func nearby(_ p: P, limit: Int = 5) -> [Spot] {
    Array(data.spots.sorted { a,b in
      let da = a.p.d(p), db = b.p.d(p)
      return da == db ? a.id < b.id : da < db
    }.prefix(max(0, limit)))
  }
}
