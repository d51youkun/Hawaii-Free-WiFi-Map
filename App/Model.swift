import AVFoundation
import CoreLocation
import CoreMotion
import SwiftUI

let islands = ["オアフ島", "マウイ島", "ハワイ島", "カウアイ島", "モロカイ島", "ラナイ島"]
let centers = [
  P(-157.86, 21.31), P(-156.46, 20.89), P(-155.09, 19.72), P(-159.37, 21.98), P(-157.02, 21.09),
  P(-156.92, 20.83),
]
func meters(_ d: Double) -> String {
  d < 1000 ? "\(Int(d)) m" : String(format: "%.1f km", d / 1000)
}
func file(_ i: Int) -> URL {
  FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("\(i).json")
}
func base(_ i: Int) -> URL { Bundle.main.url(forResource: String(i), withExtension: "json")! }
func size(_ url: URL) -> String {
  ByteCountFormatter.string(
    fromByteCount: Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0),
    countStyle: .file)
}

final class Model: NSObject, ObservableObject, CLLocationManagerDelegate {
  let gps = CLLocationManager(), steps = CMPedometer(), voice = AVSpeechSynthesizer()
  @Published var island = 0
  @Published var mode = 1
  @Published var center = centers[0]
  @Published var scale = 0.14
  @Published var map: Atlas?
  @Published var selected: Spot?
  @Published var fix: CLLocation?
  @Published var heading: Double?
  @Published var manual: P?
  @Published var estimate: P?
  @Published var route: Route?
  @Published var message = ""
  @Published var next = 0
  @Published var picking = false
  @Published var busy = false
  @Published var download: Int?
  @Published var progress = 0.0
  @Published var status = ""
  @Published var favorites = UserDefaults.standard.stringArray(forKey: "stars") ?? [] {
    didSet { UserDefaults.standard.set(favorites, forKey: "stars") }
  }
  @Published var recent = UserDefaults.standard.stringArray(forKey: "recent") ?? [] {
    didSet { UserDefaults.standard.set(recent, forKey: "recent") }
  }
  var generation = UUID(), loadID = UUID(), lastRun = Date.distantPast, lastStep = 0, drift = 0.0
  var measured: P? { fix.map { P($0.coordinate.longitude, $0.coordinate.latitude) } }
  var origin: P? { manual ?? estimate ?? measured }
  var weakFix: Bool {
    guard let f = fix else { return true }
    return f.horizontalAccuracy > 65 || -f.timestamp.timeIntervalSinceNow > 20
  }
  override init() {
    super.init()
    gps.delegate = self
    gps.desiredAccuracy = kCLLocationAccuracyBest
    gps.headingFilter = 4
    load(0)
  }
  var awaitingCenter = false
  func locate() {
    awaitingCenter = true
    gps.requestWhenInUseAuthorization()
    gps.startUpdatingLocation()
    gps.startUpdatingHeading()
    if CMPedometer.isStepCountingAvailable() {
      lastStep = 0
      steps.stopUpdates()
      steps.startUpdates(from: Date()) { [weak self] data, _ in
        guard let n = data?.numberOfSteps.intValue else { return }
        DispatchQueue.main.async { self?.walk(n) }
      }
    }
  }
  func walk(_ n: Int) {
    let d = Double(max(0, n - lastStep)) * 0.72
    lastStep = n
    guard d > 0, manual == nil, mode == 1, let f = fix, -f.timestamp.timeIntervalSinceNow > 8,
      -f.timestamp.timeIntervalSinceNow < 120, drift + d < 90, let p = origin, let h = heading,
      let map
    else { return }
    drift += d
    estimate = map.snap(P(m: p.x + d * sin(h), n: p.y + d * cos(h)))
  }
  func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
    if h.headingAccuracy >= 0 {
      heading = (h.trueHeading < 0 ? h.magneticHeading : h.trueHeading) * Double.pi / 180
    }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    message = "位置を取得できません。出発地を指定できます。"
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let f = locations.last, f.horizontalAccuracy >= 0 else { return }
    if let previous = fix, previous.timestamp > f.timestamp { return }
    fix = f
    if awaitingCenter, let p = measured {
      center = p
      awaitingCenter = weakFix
    }
    estimate = nil
    drift = 0
    guard manual == nil, !weakFix, let p = measured, let r = route else { return }
    let v = r.progress(p)
    if v.offset > max(45, f.horizontalAccuracy * 1.6) {
      if Date().timeIntervalSince(lastRun) > 20 && !busy { calculate() }
      return
    }
    if next < r.turns.count && r.turns[next].at - v.along < 25 {
      while next + 1 < r.turns.count && r.turns[next].at < v.along - 25 { next += 1 }
      guard r.turns[next].at - v.along < 25 else { return }
      speak(r.turns[next].text)
      next += 1
    }
  }
  func speak(_ s: String) {
    let u = AVSpeechUtterance(string: s)
    u.voice = AVSpeechSynthesisVoice(language: "ja-JP")
    voice.speak(u)
  }
  func clear() {
    generation = UUID()
    busy = false
    route = nil
    message = ""
    next = 0
    voice.stopSpeaking(at: .immediate)
  }
  func select(_ s: Spot) {
    clear()
    selected = s
    center = s.p
    scale = 0.55
    recent = Array(([s.id] + recent.filter { $0 != s.id }).prefix(30))
  }
  func calculate() {
    guard let p = origin, let map, let s = selected else {
      picking = true
      return
    }
    clear()
    busy = true
    lastRun = Date()
    let token = generation
    let m = mode
    DispatchQueue.global(qos: .userInitiated).async {
      let r = map.route(p, s.p, m)
      DispatchQueue.main.async {
        guard self.generation == token else { return }
        self.busy = false
        self.route = r
        guard let r else {
          self.message = "経路なし・同一地点・道路から遠すぎる可能性があります"
          return
        }
        self.center = P(m: (p.x + s.p.x) / 2, n: (p.y + s.p.y) / 2)
        self.scale = max(0.002, min(1, 390 / max(1, r.length)))
        self.speak(r.turns[0].text)
        self.next = 1
      }
    }
  }
  func load(_ i: Int) {
    clear()
    selected = nil
    map = nil
    awaitingCenter = false
    picking = false
    manual = nil
    island = i
    center = centers[i]
    scale = 0.14
    loadID = UUID()
    let id = loadID
    DispatchQueue.global(qos: .userInitiated).async {
      let atlas = (try? Atlas(Data(contentsOf: file(i)))) ?? (try? Atlas(Data(contentsOf: base(i))))
      DispatchQueue.main.async {
        if id == self.loadID {
          self.map = atlas
          if atlas == nil { self.message = "読込エラー" }
        }
      }
    }
  }
  @MainActor func update(_ i: Int) async {
    guard download == nil else { return }
    download = i
    progress = 0
    status = "取得中"
    defer { download = nil }
    do {
      let repo = Bundle.main.object(forInfoDictionaryKey: "Repository") as? String ?? ""
      guard
        let url = URL(string: "https://raw.githubusercontent.com/\(repo)/main/App/Data/\(i).json")
      else { throw URLError(.badURL) }
      let (stream, res) = try await URLSession.shared.bytes(from: url)
      guard (res as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
      let bytes = try await Task.detached {
        var buf = Data()
        for try await b in stream {
          buf.append(b)
          if buf.count > 50_000_000 { throw URLError(.dataLengthExceedsMaximum) }
          if buf.count % 131072 == 0 {
            let n = buf.count
            await MainActor.run {
              self.progress = min(0.99, Double(n) / Double(max(1, res.expectedContentLength)))
            }
          }
        }
        let p = try JSONDecoder().decode(Pack.self, from: buf)
        guard !p.roads.isEmpty, !p.spots.isEmpty else { throw URLError(.cannotDecodeContentData) }
        return buf
      }.value
      try FileManager.default.createDirectory(
        at: file(i).deletingLastPathComponent(), withIntermediateDirectories: true)
      try bytes.write(to: file(i), options: .atomic)
      status = "保存しました"
      if island == i { load(i) }
    } catch { status = "更新できません。保存済みの地図を使います。" }
  }
}
