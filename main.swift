import Foundation

for i in 0...5 {
  let started = Date()
  let map = try Atlas(Data(contentsOf: URL(fileURLWithPath: "App/Data/\(i).json")))
  precondition(!map.graphReady)
  let s = map.data.spots[0]
  let ready = Date()
  let rect = CGRect(x:s.p.x-800,y:s.p.y-800,width:1600,height:1600)
  precondition(map.visibleLines(rect).count == map.lines.filter { $0.box.intersects(rect) }.count)
  print("map ready ms", Int(ready.timeIntervalSince(started)*1000), "visible",map.visibleLines(rect).count,"total",map.lines.count)
  print(i, s.name, map.adj.count)
  precondition(map.graphReady)
  print("graph lazy ms", Int(Date().timeIntervalSince(ready)*1000))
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

let enriched = try TripPlan.decode(Data(tripJSON.replacingOccurrences(of: "\"name\":\"First\"", with: "\"name\":\"First\",\"englishName\":\"First place\",\"address\":\"123 Test Street\"").utf8))
precondition(trip.sameSchedule(as: enriched))
precondition(enriched.stops[0].destination?.address == "123 Test Street")
print("address enrichment and plan compatibility passed")

// Direction follows course only for a usable, recent moving fix; otherwise
// use the compass or display a non-directional blue location dot.
precondition(markerBearing(course: 90, courseAccuracy: 5, speed: 3, fixAge: 2, compass: 180, compassAge: 1) == 90)
precondition(markerBearing(course: 90, courseAccuracy: 5, speed: 0, fixAge: 2, compass: 180, compassAge: 1) == 180)
precondition(markerBearing(course: 90, courseAccuracy: -1, speed: 3, fixAge: 2, compass: nil, compassAge: 1) == nil)
precondition(markerBearing(course: 90, courseAccuracy: 5, speed: 3, fixAge: 40, compass: 180, compassAge: 12) == nil)
precondition(markerBearing(course: 360, courseAccuracy: 5, speed: 3, fixAge: 2, compass: 0, compassAge: 1) == 0)
print("location bearing selection passed")

precondition(canEstimate(anchorAge: 25, drift: 0, step: 0.72, compassAge: 1))
precondition(canEstimate(anchorAge: 120, drift: 89, step: 1, compassAge: 10))
precondition(!canEstimate(anchorAge: 121, drift: 0, step: 0.72, compassAge: 1))
precondition(!canEstimate(anchorAge: 25, drift: 89.5, step: 0.72, compassAge: 1))
precondition(!canEstimate(anchorAge: 25, drift: 0, step: 0.72, compassAge: 11))
precondition(!canEstimate(anchorAge: 25, drift: 0, step: 0, compassAge: 1))
print("dead reckoning limit tests passed")

let face = directionReading(compass: 45, compassAccuracy: 8, compassAge: 1, isMagnetic: false,
    course: 180, courseAccuracy: 5, speed: 4, fixAge: 1)!
precondition(face.cardinal == "北東" && face.roundedDegrees == 45 && !face.isCourse)
precondition(face.coneHalfAngle == 12)
let course = directionReading(compass: 45, compassAccuracy: 8, compassAge: 11, isMagnetic: false,
    course: 180, courseAccuracy: 5, speed: 4, fixAge: 1)!
precondition(course.cardinal == "南" && course.isCourse)
precondition(directionReading(compass: nil, compassAccuracy: -1, compassAge: 20, isMagnetic: false,
    course: -1, courseAccuracy: -1, speed: 0, fixAge: 99) == nil)
let north = directionReading(compass: 359.8, compassAccuracy: 44, compassAge: 0, isMagnetic: true,
    course: 0, courseAccuracy: -1, speed: 0, fixAge: 1)!
precondition(north.cardinal == "北" && north.roundedDegrees == 0 && north.coneHalfAngle == 44 && north.isMagnetic)
precondition(!shouldAcceptPosition(oldAccuracy: 10, oldAge: 1, newAccuracy: 500, newAge: 0))
precondition(shouldAcceptPosition(oldAccuracy: 10, oldAge: 5, newAccuracy: 500, newAge: 0))
precondition(shouldAcceptPosition(oldAccuracy: 10, oldAge: 2, newAccuracy: 15, newAge: 0))
precondition(!shouldAcceptPosition(oldAccuracy: 10, oldAge: 2, newAccuracy: -1, newAge: 0))
print("orientation/uncertainty and position stability tests passed")

precondition(shouldAcceptPosition(oldAccuracy: 10, oldAge: 1, newAccuracy: 60, newAge: 0))
precondition(shouldAcceptPosition(oldAccuracy: 10, oldAge: 1.5, newAccuracy: 500, newAge: 0))
print("low latency position acceptance tests passed")
