import CoreLocation
import CoreMotion
import SwiftUI
import UIKit
import Network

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

// High-frequency sensor notifications are separate from map/list/navigation
// drawing. A heading sample must never invalidate the full road canvas.
final class LocationPulse: ObservableObject {
  @Published private(set) var revision: UInt64 = 0
  func signal() { revision &+= 1 }
}

final class Model: NSObject, ObservableObject, CLLocationManagerDelegate {
  let locationPulse = LocationPulse()
  private var freshnessTimer: Timer?
  private var routeWorkID: UUID?
  private var lastRouteProgress = Date.distantPast
  private(set) var lastFixInterval: Double?
  private(set) var lastDeliveryLag: Double?

  let gps = CLLocationManager(), steps = CMPedometer()
  @Published var island = 0
  @Published var mode = 1
  @Published var center = centers[0]
  @Published var scale = 0.14
  @Published var map: Atlas?
  @Published var selected: Spot?
  var fix: CLLocation?
  var heading: Double?
  var headingTime = Date.distantPast
  var headingAccuracy: Double = -1
  var headingIsMagnetic = false
  var locationStatus = "位置情報を準備中"
  @Published var permission: CLAuthorizationStatus = .notDetermined
  @Published var precision: CLAccuracyAuthorization = .reducedAccuracy
  private var wantsLocation = false
  private var requestedPermission = false
  private var tracking = false
  private var hasStarted = false
  private var motionRequested = true
  private var lastReliableFix: CLLocation?
  private let wifiMonitor = NWPathMonitor(requiredInterfaceType: .wifi)
  @Published var wifiAvailable: Bool?
  var wifiText: String {
    wifiAvailable.map { $0 ? "Wi-Fi経路あり" : "Wi-Fi経路なし" } ?? "Wi-Fi経路を確認中"
  }
  var motionText: String {
    guard CMPedometer.isStepCountingAvailable() else { return "歩数センサー非対応" }
    switch CMPedometer.authorizationStatus() {
    case .authorized: return "歩数利用許可済み"
    case .denied, .restricted: return "歩数利用未許可（iPad設定を確認）"
    case .notDetermined: return "歩数利用の許可待ち"
    @unknown default: return "歩数利用の許可状態不明"
    }
  }
  var activeEstimate: P? {
    guard weakFix, let anchor = lastReliableFix, -anchor.timestamp.timeIntervalSinceNow <= 120 else { return nil }
    return estimate
  }
  var positionSource: String {
    if manual != nil { return "手動指定（自動追跡なし）" }
    if activeEstimate != nil { return "歩数・方位で補完中（推定位置）" }
    if fix != nil && !weakFix { return "iPadOSの標準測位（Wi-Fi・GPS等）" }
    if fix != nil { return "おおよそ・古い測位結果（案内保留）" }
    return "現在地未取得"
  }
  var permissionText: String {
    switch permission {
    case .notDetermined: return "未許可"
    case .denied: return "拒否"
    case .restricted: return "制限あり"
    case .authorizedAlways, .authorizedWhenInUse: return "許可済み"
    @unknown default: return "不明"
    }
  }
  var direction: DirectionReading? {
    directionReading(compass: heading.map { $0 * 180 / Double.pi },
      compassAccuracy: headingAccuracy, compassAge: -headingTime.timeIntervalSinceNow,
      isMagnetic: headingIsMagnetic,
      course: fix?.course ?? -1, courseAccuracy: fix?.courseAccuracy ?? -1,
      speed: fix?.speed ?? -1, fixAge: fix.map { -$0.timestamp.timeIntervalSinceNow } ?? .infinity)
  }
  @Published var manual: P?
  var estimate: P?
  @Published var route: Route?
  @Published var message = ""
  @Published var next = 0
  var along = 0.0
  @Published var offRoute = false
  @Published var picking = false
  @Published var busy = false
  @Published var download: Int?
  @Published var progress = 0.0
  @Published var status = ""
  @Published var favorites = UserDefaults.standard.stringArray(forKey: "stars") ?? [] {
    didSet { UserDefaults.standard.set(favorites, forKey: "stars") }
  }
  @Published var trip: TripPlan? {
    didSet {
      if let trip, let data = try? JSONEncoder().encode(trip) {
        UserDefaults.standard.set(data, forKey: "tripPlan")
      } else { UserDefaults.standard.removeObject(forKey: "tripPlan") }
    }
  }
  @Published var tripIndex = 0 {
    didSet { UserDefaults.standard.set(tripIndex, forKey: "tripIndex") }
  }
  var currentStop: TripStop? {
    guard let trip, trip.stops.indices.contains(tripIndex) else { return nil }
    return trip.stops[tripIndex]
  }
  func importTrip(_ data: Data) throws {
    let plan = try TripPlan.decode(data)
    clear()
    selected = nil
    manual = nil
    estimate = nil
    trip = plan
    tripIndex = 0
  }
  var selectedStop: TripStop? { trip?.stops.first { $0.destination?.id == selected?.id && selected != nil } }
  func chooseStop(_ i: Int, previousOrigin: Bool = false, startNavigation: Bool = false, preview: Bool = false, recenter: Bool = true) {
    guard let trip, trip.stops.indices.contains(i) else { return }
    if !preview {
      if i != tripIndex { manual = nil; estimate = nil }
      tripIndex = i
    }
    let stop = trip.stops[i]
    guard let destination = stop.destination else {
      clear()
      selected = nil
      message = "集合場所の座標は未確定です。予約確認書を優先してください。"
      return
    }
    let show = { [weak self] in
      guard let self, (preview || self.tripIndex == i), self.trip?.stops.indices.contains(i) == true else { return }
      if self.selected?.id == destination.id && !previousOrigin && !startNavigation { return }
      self.clear()
      self.selected = destination
      self.mode = stop.mode
      if recenter { self.center = destination.p; self.scale = 0.35 }
      if previousOrigin, i > 0, trip.stops[i-1].island == stop.island,
         let p = trip.stops[i-1].point {
        self.manual = p
        self.estimate = nil
      }
      if startNavigation { self.calculate() }
    }
    if island != stop.island || map == nil { load(stop.island, then: show) } else { show() }
  }
  func advanceTrip() {
    guard let trip, trip.stops.indices.contains(tripIndex) else { return }
    let i = trip.next(after: tripIndex)
    manual = nil
    estimate = nil
    if i == trip.stops.count {
      tripIndex = i
      clear()
      selected = nil
      message = "予定の行き先をすべて完了しました"
    } else { chooseStop(i) }
  }
  @Published var recent = UserDefaults.standard.stringArray(forKey: "recent") ?? [] {
    didSet { UserDefaults.standard.set(recent, forKey: "recent") }
  }
  var generation = UUID(), loadID = UUID(), lastRun = Date.distantPast, lastStep = 0, drift = 0.0
  var measured: P? { fix.map { P($0.coordinate.longitude, $0.coordinate.latitude) } }
  var origin: P? { manual ?? activeEstimate ?? measured }
  var weakFix: Bool {
    guard let f = fix else { return true }
    let age = -f.timestamp.timeIntervalSinceNow
    return !f.horizontalAccuracy.isFinite || f.horizontalAccuracy < 0 || f.horizontalAccuracy > 65 || age > 20 || age < -2
  }
  override init() {
    super.init()
    gps.delegate = self
    gps.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    gps.headingFilter = kCLHeadingFilterNone
    gps.distanceFilter = kCLDistanceFilterNone
    gps.activityType = .otherNavigation
    gps.pausesLocationUpdatesAutomatically = false
    permission = gps.authorizationStatus
    precision = gps.accuracyAuthorization
    wifiMonitor.pathUpdateHandler = { [weak self] path in
      let available = path.status == .satisfied && path.usesInterfaceType(.wifi)
      DispatchQueue.main.async { self?.wifiAvailable = available }
    }
    wifiMonitor.start(queue: DispatchQueue(label: "org.islandatlas.wifi-path"))
    let bundled = Bundle.main.url(forResource: "InitialTrip", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? TripPlan.decode($0) }
    if let data = UserDefaults.standard.data(forKey: "tripPlan"),
       let saved = try? TripPlan.decode(data) {
      if let bundled, saved.sameSchedule(as: bundled), saved.stops.contains(where: { $0.address == nil }) {
        trip = bundled
      } else { trip = saved }
      tripIndex = min(saved.stops.count, max(0, UserDefaults.standard.integer(forKey: "tripIndex")))
    } else if let bundled {
      // Only a personalized, locally packaged IPA contains this optional resource.
      trip = bundled
      tripIndex = 0
    }
    load(currentStop?.island ?? 0)
  }
  deinit { wifiMonitor.cancel(); freshnessTimer?.invalidate() }
  var awaitingCenter = false
  var navAfterPicking = false
  // The foreground permission belongs to the installed host (AppNext when
  // hosted). Use only public Core Location APIs and the user's OS permission.
  func resumeLocation() {
    let first = !hasStarted
    hasStarted = true
    wantsLocation = true
    if freshnessTimer == nil {
      let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
        self?.locationPulse.signal()
      }
      RunLoop.main.add(timer, forMode: .common)
      freshnessTimer = timer
    }
    if first {
      UIDevice.current.beginGeneratingDeviceOrientationNotifications()
      if selected == nil { awaitingCenter = true }
    }
    updateHeadingOrientation()
    synchronizeLocation()
  }
  func pauseLocation() {
    wantsLocation = false
    freshnessTimer?.invalidate()
    freshnessTimer = nil
    stopTracking()
  }
  func locate(recenter: Bool = true) {
    wantsLocation = true
    if recenter { awaitingCenter = true; motionRequested = true }
    stopTracking()
    requestedPermission = false
    updateHeadingOrientation()
    synchronizeLocation()
    if recenter, !weakFix, let p = measured, p.d(centers[island]) < 180_000 {
      center = p
      scale = max(scale, 0.6)
      awaitingCenter = false
    }
  }
  func updateHeadingOrientation() {
    switch UIDevice.current.orientation {
    case .portrait: gps.headingOrientation = .portrait
    case .portraitUpsideDown: gps.headingOrientation = .portraitUpsideDown
    case .landscapeLeft: gps.headingOrientation = .landscapeLeft
    case .landscapeRight: gps.headingOrientation = .landscapeRight
    default:
      // iPad may be lying flat or mounted. Fall back to the visible interface
      // orientation; interface and physical landscape names are opposite.
      if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
        .first(where: { $0.activationState == .foregroundActive || $0.activationState == .foregroundInactive }) {
        switch scene.interfaceOrientation {
        case .portrait: gps.headingOrientation = .portrait
        case .portraitUpsideDown: gps.headingOrientation = .portraitUpsideDown
        case .landscapeLeft: gps.headingOrientation = .landscapeRight
        case .landscapeRight: gps.headingOrientation = .landscapeLeft
        default: break
        }
      }
    }
  }
  private func stopTracking() {
    if tracking {
      gps.stopUpdatingLocation()
      gps.stopUpdatingHeading()
      steps.stopUpdates()
      tracking = false
    }
  }
  private func synchronizeLocation() {
    if permission != gps.authorizationStatus { permission = gps.authorizationStatus }
    if precision != gps.accuracyAuthorization { precision = gps.accuracyAuthorization }
    guard wantsLocation else { return }
    defer { locationPulse.signal() }
    switch permission {
    case .authorizedAlways, .authorizedWhenInUse:
      locationStatus = precision == .fullAccuracy ? "現在地を取得中…" : "おおよその位置情報のみ許可。正確な位置情報をオンにできます。"
      if !tracking {
        tracking = true
        gps.startUpdatingLocation()
        if CLLocationManager.headingAvailable() { gps.startUpdatingHeading() }
        if motionRequested && CMPedometer.isStepCountingAvailable() {
          lastStep = 0
          steps.startUpdates(from: Date()) { [weak self] data, _ in
            guard let n = data?.numberOfSteps.intValue else { return }
            DispatchQueue.main.async { self?.walk(n) }
          }
        }
      }
    case .notDetermined:
      locationStatus = "位置情報の使用を許可してください"
      if !requestedPermission {
        requestedPermission = true
        gps.requestWhenInUseAuthorization()
      }
    case .denied, .restricted:
      stopTracking()
      fix = nil
      lastReliableFix = nil
      heading = nil
      estimate = nil
      locationStatus = "位置情報を許可できません。iPad設定でAppNext（または地図アプリ）の位置情報を確認してください。"
    @unknown default:
      stopTracking()
      locationStatus = "位置情報の許可状態が不明です"
    }
  }
  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    synchronizeLocation()
  }
  func walk(_ n: Int) {
    let d = Double(max(0, n - lastStep)) * 0.72
    lastStep = n
    // A valid system fix always wins, including satellite fixes without Wi-Fi.
    // Do not reset the anchor on an imprecise Wi-Fi/cellular result.
    guard weakFix, manual == nil, mode == 1, let anchor = lastReliableFix, let h = heading, headingAccuracy >= 0, headingAccuracy <= 30,
      canEstimate(anchorAge: -anchor.timestamp.timeIntervalSinceNow, drift: drift, step: d,
        compassAge: -headingTime.timeIntervalSinceNow)
    else { return }
    let p = activeEstimate ?? P(anchor.coordinate.longitude, anchor.coordinate.latitude)
    drift += d
    estimate = P(m: p.x + d * sin(h), n: p.y + d * cos(h))
    locationStatus = "測位中断：歩数と方位で短距離補完中（推定）"
    locationPulse.signal()
  }
  func locationManager(_ manager: CLLocationManager, didUpdateHeading h: CLHeading) {
    guard wantsLocation else { return }
    defer { locationPulse.signal() }
    if h.headingAccuracy >= 0 && h.headingAccuracy <= 45 {
      let degrees = h.trueHeading >= 0 ? h.trueHeading : h.magneticHeading
      if degrees >= 0 && degrees < 360 {
        heading = degrees * Double.pi / 180
        headingTime = h.timestamp
        headingAccuracy = h.headingAccuracy
        headingIsMagnetic = h.trueHeading < 0
      }
    } else {
      heading = nil
      headingAccuracy = -1
    }
  }
  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    guard wantsLocation else { return }
    defer { locationPulse.signal() }
    if (error as? CLError)?.code == .denied {
      synchronizeLocation()
      locationStatus = "位置情報が拒否されています。iPad設定のAppNext（または地図アプリ）を確認してください。"
    } else {
      locationStatus = "測位待機中。電波・位置情報設定を確認、または地図で出発地を指定してください。"
    }
  }
  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard wantsLocation, let f = locations.reversed().first(where: {
      $0.horizontalAccuracy.isFinite && $0.horizontalAccuracy >= 0 &&
      -$0.timestamp.timeIntervalSinceNow >= -2 && CLLocationCoordinate2DIsValid($0.coordinate)
    }) else { return }
    if let previous = fix {
      if previous.timestamp > f.timestamp { return }
      guard shouldAcceptPosition(oldAccuracy: previous.horizontalAccuracy,
          oldAge: -previous.timestamp.timeIntervalSinceNow, newAccuracy: f.horizontalAccuracy,
          newAge: -f.timestamp.timeIntervalSinceNow) else { return }
      lastFixInterval = f.timestamp.timeIntervalSince(previous.timestamp)
    }
    lastDeliveryLag = max(0, -f.timestamp.timeIntervalSinceNow)
    defer { locationPulse.signal() }
    fix = f
    locationStatus = weakFix ? "測位結果あり（精度不足または古い結果）" : "現在地を取得しました"
    if awaitingCenter, !weakFix, let p = measured, p.d(centers[island]) < 180_000 {
      center = p
      scale = max(scale, 0.6)
      awaitingCenter = false
    }
    if !weakFix {
      lastReliableFix = f
      estimate = nil
      drift = 0
    }
    guard manual == nil, !weakFix, let p = measured, let r = route else { return }
    // Projection onto a long route can be expensive. Coalesce progress work and
    // keep it off the main thread so the sensor marker never waits on navigation.
    guard routeWorkID == nil, Date().timeIntervalSince(lastRouteProgress) >= 0.25 else { return }
    let workID = UUID(), token = generation
    routeWorkID = workID
    lastRouteProgress = Date()
    let accuracy = f.horizontalAccuracy
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let v = r.progress(p)
      let isOffRoute = v.offset > max(45, accuracy * 1.6)
      let newAlong = max(0, min(r.length, v.along))
      let newGuide = r.guideIndex(along: newAlong)
      DispatchQueue.main.async {
        guard let self, self.routeWorkID == workID else { return }
        self.routeWorkID = nil
        guard self.generation == token, self.manual == nil, !self.weakFix,
              let latest = self.fix, latest.timestamp.timeIntervalSince(f.timestamp) < 2 else { return }
        if self.offRoute != isOffRoute { self.offRoute = isOffRoute }
        if isOffRoute {
          if Date().timeIntervalSince(self.lastRun) > 20 && !self.busy { self.calculate() }
          return
        }
        self.along = newAlong
        if self.next != newGuide { self.next = newGuide }
        self.locationPulse.signal()
      }
    }
  }
  func clear() {
    routeWorkID = nil
    lastRouteProgress = .distantPast
    generation = UUID()
    busy = false
    route = nil
    message = ""
    next = 0
    along = 0
    offRoute = false
    navAfterPicking = false
  }
  func select(_ s: Spot, recenter: Bool = true) {
    if selected?.id == s.id { return }
    clear()
    selected = s
    if recenter { center = s.p; scale = 0.55 }
    recent = Array(([s.id] + recent.filter { $0 != s.id }).prefix(30))
  }
  func calculate() {
    // A stale/off-island GPS fix must not be interpreted as a valid trip start.
    if let s = selected, s.id.hasPrefix("trip/"), manual == nil,
       (weakFix || measured.map { $0.d(s.p) > 180_000 } != false) {
      clear()
      picking = true
      navAfterPicking = true
      center = s.p
      message = "現在地が未確認です。地図で出発地点を指定するか、現在地を取得してください。"
      return
    }
    guard let p = origin, let map, let s = selected else {
      picking = true
      navAfterPicking = selected != nil && map != nil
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
        self.next = 0
        self.along = 0
      }
    }
  }
  func load(_ i: Int, then: (() -> Void)? = nil) {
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
      let atlas = (try? Atlas(Data(contentsOf: file(i), options: .mappedIfSafe))) ?? (try? Atlas(Data(contentsOf: base(i), options: .mappedIfSafe)))
      DispatchQueue.main.async {
        if id == self.loadID {
          self.map = atlas
          if atlas == nil { self.message = "読込エラー" } else { then?() }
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
