import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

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
  let k: Int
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
final class Atlas {
  let data: Pack
  var lines = [Line]()
  var adj = [P: [Edge]]()
  init(_ raw: Data) throws {
    data = try JSONDecoder().decode(Pack.self, from: raw)
    for r in data.roads {
      let a = r.points
      guard let first = a.first else { continue }
      var box = CGRect(x: first.x, y: first.y, width: 1, height: 1)
      for p in a { box = box.union(CGRect(x: p.x, y: p.y, width: 1, height: 1)) }
      lines.append(Line(pts: a, box: box, name: r.name, k: r.k))
      if r.f == 0 { continue }
      for (u, v) in zip(a, a.dropFirst()) where u != v {
        adj[u, default: []].append(Edge(to: v, mask: r.f, name: r.name))
        adj[v, default: []].append(Edge(to: u, mask: r.b, name: r.name))
      }
    }
  }
  func snap(_ p: P) -> P {
    var q = p
    for l in lines
    where l.k > 0 && l.box.insetBy(dx: -18, dy: -18).contains(CGPoint(x: p.x, y: p.y)) {
      for (a, b) in zip(l.pts, l.pts.dropFirst()) {
        let t = p.project(a, b)
        if p.d(t) < (q == p ? 18 : p.d(q)) { q = t }
      }
    }
    return q
  }
  func route(_ from: P, _ end: P, _ mode: Int) -> Route? {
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
  var point: P? {
    guard let longitude, let latitude else { return nil }
    return P(longitude, latitude)
  }
  var destination: Spot? {
    guard let longitude, let latitude else { return nil }
    return Spot(id: "trip/" + id, name: name, cat: "行き先", address: "", ssid: "",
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
            (0...5).contains(s.island) && [1, 2, 4].contains(s.mode) &&
            ((s.longitude == nil && s.latitude == nil) ||
              (s.longitude.map { (-160.5 ... -154.5).contains($0) } == true &&
               s.latitude.map { (18.8 ... 22.5).contains($0) } == true))
          }) else { throw CocoaError(.fileReadCorruptFile) }
    return plan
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
