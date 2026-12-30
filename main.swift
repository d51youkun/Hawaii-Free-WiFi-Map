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

// Synthetic trip tests: order, valid/unknown coordinates, malformed payload
// rejection, bounds and nearest-first Wi-Fi. No personal itinerary in the repo.
let tripJSON = """
{"title":"Test","stops":[
  {"id":"z","day":"D1","time":"10:00","name":"First","note":"","island":0,"mode":2,"longitude":-157.85,"latitude":21.3},
  {"id":"a","day":"D1","time":"11:00","name":"Second","note":"","island":0,"mode":1,"longitude":null,"latitude":null}
]}
"""
let trip = try TripPlan.decode(Data(tripJSON.utf8))
precondition(trip.stops.map(\.id) == ["z", "a"])
precondition(trip.next(after: 0) == 1 && trip.next(after: 1) == 2 && trip.next(after: 2) == 2)
precondition(trip.stops[0].destination?.id == "trip/z")
precondition(trip.stops[1].point == nil && trip.stops[1].destination == nil)
for invalid in [
  tripJSON.replacingOccurrences(of: "\"a\"", with: "\"z\""),
  tripJSON.replacingOccurrences(of: "\"latitude\":21.3", with: "\"latitude\":80"),
  tripJSON.replacingOccurrences(of: "\"latitude\":21.3", with: "\"latitude\":null"),
  tripJSON.replacingOccurrences(of: "\"mode\":2", with: "\"mode\":5")
] {
  precondition((try? TripPlan.decode(Data(invalid.utf8))) == nil)
}
let oahu = try Atlas(Data(contentsOf: URL(fileURLWithPath: "App/Data/0.json")))
let p = oahu.data.spots[0].p
let near = oahu.nearby(p)
precondition(!near.isEmpty && near.count <= 5 && near.first!.p.d(p) == 0)
precondition(zip(near, near.dropFirst()).allSatisfy { pair in pair.0.p.d(p) <= pair.1.p.d(p) })
print("trip order, validation and nearby Wi-Fi tests passed")
