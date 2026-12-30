import Foundation

for i in 0...5 {
  let map = try Atlas(Data(contentsOf: URL(fileURLWithPath: "App/Data/\(i).json")))
  let s = map.data.spots[0]
  print(i, s.name, map.adj.count)
  for mode in [1, 2, 4] {
    let result = map.data.spots.compactMap { spot in Optional(spot.p) }.lazy.compactMap { p in
      map.route(P(m: p.x + 400, n: p.y + 300), p, mode)
    }.first
    guard let r = result else { fatalError("no route \(i) \(mode)") }
    precondition(abs(r.progress(r.pts.last!).along - r.length) < 1)
    precondition(r.guideIndex(along: 0) == 0)
    precondition(r.guideIndex(along: r.length + 20) == r.turns.count - 1)
    for t in r.turns {
      precondition(r.turns.indices.contains(r.guideIndex(along: t.at)))
    }
    print(mode, r.length, r.turns.count)
  }
}
