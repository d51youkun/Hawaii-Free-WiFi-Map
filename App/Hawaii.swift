import CoreLocation
import SwiftUI
import UniformTypeIdentifiers
import UIKit

@main struct Hawaii: App {
  var body: some Scene { WindowGroup { Home() } }
}
struct Home: View {
  @StateObject var m = Model()
  @Environment(\.scenePhase) private var scenePhase
  @State var query = ""
  @State var cat = "すべて"
  @State var filter = 0
  @State var storage = false
  @State var settings = false
  @State var tripPanel = false
  @State var onlyFree = false
  @State var collapsed = false
  @State var taxi: TaxiCard?
  var matches: [Spot] {
    let a = (m.map?.data.spots ?? []).filter { s in
      (query.isEmpty
        || [s.name, s.address, s.ssid, s.cat].joined().localizedCaseInsensitiveContains(query))
        && (cat == "すべて" || s.cat == cat) && (!onlyFree || s.rule == "完全無料")
        && (filter == 0 || (filter == 1 ? m.favorites : m.recent).contains(s.id))
    }
    return a
  }
  func sortedSpots(_ spots: [Spot]) -> [Spot] {
    if filter == 2 {
      return spots.sorted {
        (m.recent.firstIndex(of: $0.id) ?? 99) < (m.recent.firstIndex(of: $1.id) ?? 99)
      }
    }
    guard let p = m.origin else { return spots.sorted { $0.name < $1.name } }
    return spots.sorted { p.d($0.p) < p.d($1.p) }
  }
  var body: some View {
    let spots = matches
    HStack(spacing: 0) {
      if !collapsed {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Image(systemName: "wifi.circle.fill").foregroundStyle(.teal).font(.largeTitle)
            Text("ハワイマップ").font(.title2.bold())
            Spacer()
            Button("設定", systemImage: "gearshape.fill") { settings = true }.labelStyle(.iconOnly).font(.title2)
            Button("保存と出典", systemImage: "arrow.down.circle") { storage = true }.labelStyle(
              .iconOnly
            ).font(.title2)
          }
          Picker(
            "エリア",
            selection: Binding(
              get: { m.island },
              set: {
                m.load($0)
                cat = "すべて"
                query = ""
              })
          ) {
            ForEach(islands.indices, id: \.self) { i in Text(islands[i]).tag(i) }
          }.pickerStyle(.menu)
          location
          Button {
            tripPanel = true
          } label: {
            HStack {
              Label("旅行の行き先", systemImage: "list.number")
              Spacer()
              if let stop = m.currentStop { Text(stop.name).font(.caption).lineLimit(1) }
            }
          }.buttonStyle(.borderedProminent)
          if !m.message.isEmpty { Text(m.message).foregroundStyle(.orange) }
          Divider()
          if let s = m.selected { details(s) } else { search(spots) }
        }.padding().frame(width: 345).atlasGlass(RoundedRectangle(cornerRadius: 26)).padding(8)
      }
      Chart(m: m, spots: spots, revealDetails: { collapsed = false })
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(alignment: .bottomTrailing) {
          Button { collapsed.toggle() } label: {
            Label("一覧", systemImage: "sidebar.left").font(.headline).padding(12)
          }.buttonStyle(.plain).atlasGlass(Capsule()).padding()
        }
        .overlay(alignment: .bottom) {
          if let r = m.route {
            NavigationCard(m: m, route: r)
              .padding(.horizontal, 16).padding(.bottom, 65)
          }
        }
        .padding(8)
    }
    .background {
      LinearGradient(colors: [Color.teal.opacity(0.20), Color.blue.opacity(0.17), Color.clear],
                     startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
    }
    .sheet(isPresented: $storage) { downloads }
    .sheet(isPresented: $settings) { SettingsView(m: m) }
    .onChange(of: scenePhase, initial: true) { _, phase in
      if phase == .active { m.resumeLocation() }
      else if phase == .background { m.pauseLocation() }
    }
    .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
      m.updateHeadingOrientation()
    }
    .sheet(isPresented: $tripPanel) { TripPanel(m: m) }
    .fullScreenCover(item: $taxi) { card in TaxiAddressView(card: card) }
  }
  var location: some View {
    VStack(alignment: .leading, spacing: 7) {
      LivePositionSummary(m: m, pulse: m.locationPulse)
      HStack {
        Button("現在地を使う") {
          m.clear()
          m.manual = nil
          m.picking = false
          m.locate()
        }
        Button(m.picking ? "キャンセル" : "地図で補正") {
          m.navAfterPicking = false
          m.picking.toggle()
        }
      }.buttonStyle(.bordered).font(.subheadline)
    }
  }
  func search(_ spots: [Spot]) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      TextField("名前・住所・SSID", text: $query).textFieldStyle(.roundedBorder)
      Picker("表示", selection: $filter) {
        Text("周辺").tag(0)
        Text("お気に入り").tag(1)
        Text("履歴").tag(2)
      }.pickerStyle(.segmented)
      HStack {
        Picker("分類", selection: $cat) {
          ForEach(
            ["すべて", "カフェ", "図書館", "モール", "空港", "ホテル", "公共施設", "公園", "飲食店", "その他"], id: \.self
          ) { Text($0) }
        }
        Toggle("完全無料のみ", isOn: $onlyFree).font(.caption)
      }
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        let ordered = sortedSpots(spots)
      Text("\(spots.count)件 ・ \(filter==2 ? "閲覧順":m.origin==nil ? "名前順":"近い順") ・ 条件未確認を含む").font(
        .caption
      ).foregroundStyle(.secondary)
      ScrollView {
        LazyVStack(alignment: .leading) {
          ForEach(ordered) { s in
            Button {
              m.select(s)
            } label: {
              HStack {
                Image(systemName: "wifi").foregroundStyle(.teal).padding(9).background(
                  .teal.opacity(0.12), in: Circle())
                VStack(alignment: .leading) {
                  Text(s.name).font(.headline)
                  Text(s.cat + " ・ " + s.rule).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let p = m.origin { Text(meters(s.p.d(p))).font(.caption) }
              }.padding(.vertical, 6).contentShape(Rectangle())
            }.buttonStyle(.plain)
            Divider()
          }
        }
      }
      }
    }
  }
  func details(_ s: Spot) -> some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Button("一覧に戻る") {
            m.clear()
            m.selected = nil
          }
          Spacer()
          Button(
            m.favorites.contains(s.id) ? "お気に入り解除" : "お気に入り",
            systemImage: m.favorites.contains(s.id) ? "star.fill" : "star"
          ) {
            if m.favorites.contains(s.id) {
              m.favorites.removeAll { $0 == s.id }
            } else {
              m.favorites.append(s.id)
            }
          }.labelStyle(.iconOnly)
        }
        Text(s.name).font(.title2.bold())
        Text(s.cat + " ・ " + s.rule).foregroundStyle(.teal)
        if let stop = m.selectedStop {
          Text("予定（ハワイ時間）  " + stop.day + " " + stop.time).font(.headline)
          TimelineView(.periodic(from: .now, by: 1)) { _ in
          if let r = m.route {
            Text("経路 残り " + meters(max(0,r.length-m.along)) +
                 " / 最終道路端から " + meters(r.gap)).font(.headline)
          } else if let p = m.manual ?? (m.weakFix ? nil : m.measured), p.d(s.p) < 180_000 {
            Text("直線距離 " + meters(p.d(s.p))).font(.headline)
          } else { Text("現在地未取得・距離不明").font(.caption).foregroundStyle(.secondary) }
          }
        }
        Button {
          taxi = TaxiCard(id:s.id,name:m.selectedStop?.englishName ?? s.name,
                          address:m.selectedStop?.address ?? s.address,point:s.p)
        } label: {
          Label("住所・タクシー用（全画面）",systemImage:"car.fill")
            .frame(maxWidth:.infinity)
        }.buttonStyle(.borderedProminent)
        if !s.address.isEmpty { Text(s.address).font(.subheadline).textSelection(.enabled) }
        if let source = m.selectedStop?.addressSource, let url = URL(string:source),
           url.scheme == "https" { Link("住所の確認元",destination:url).font(.caption) }
        if s.id.hasPrefix("trip/") {
          HStack {
            Button("行き先一覧") { tripPanel = true }
            Spacer()
            if m.currentStop?.destination?.id == s.id {
              Button("到着・次へ") { m.advanceTrip() }.buttonStyle(.borderedProminent)
            }
          }
          if m.currentStop?.destination?.id == s.id, m.tripIndex > 0, let plan = m.trip,
             plan.stops.indices.contains(m.tripIndex - 1),
             plan.stops[m.tripIndex - 1].point != nil,
             plan.stops[m.tripIndex - 1].island == m.island {
            Button("前の行き先を出発地点にする") {
              m.chooseStop(m.tripIndex, previousOrigin: true, startNavigation: true)
            }.buttonStyle(.bordered)
          }
        }
        Text(s.note.isEmpty ? "追加条件は不明" : s.note)
        Picker("移動方法", selection: $m.mode) {
          Text("徒歩").tag(1)
          Text("車").tag(2)
          Text("自転車").tag(4)
        }
        .pickerStyle(.segmented).onChange(of: m.mode) { _, _ in m.clear() }
        TimelineView(.periodic(from: .now, by: 1)) { _ in
          Button(m.busy ? "計算中…" : m.origin == nil ? "地図で出発地を指定" : "ナビ開始（文字のみ）") { m.calculate() }
            .buttonStyle(.borderedProminent).disabled(m.busy)
        }
        if let r = m.route {
          Text(
            "\(meters(r.length)) ・ 約\(Int(ceil(r.length/(m.mode==1 ? 80.0:m.mode==2 ? 500.0:240.0))))分"
          ).font(.title3.bold())
          Text("道路まで出発側 \(meters(r.startGap))、到着側 \(meters(r.gap)) は案内外。規制・現地標識を優先してください。").font(
            .caption)
          Button("案内を終了") { m.clear() }
          ForEach(r.turns.indices, id: \.self) { i in
            let t = r.turns[i]
            HStack(alignment: .top) {
              Image(systemName: i == m.next ? "arrow.right.circle.fill" : "circle")
                .foregroundStyle(i == m.next ? Color.blue : Color.secondary)
              Text(meters(t.at) + "　" + t.text)
              Spacer(minLength: 0)
            }.fontWeight(i == m.next ? .bold : .regular)
          }
        }
        Divider()
        if s.id.hasPrefix("trip/") {
          Text("目的地付近のWi-Fi候補（直線距離）").font(.headline)
          ForEach(m.map?.nearby(s.p) ?? []) { wifi in
            Button {
              m.select(wifi)
            } label: {
              HStack {
                Text(wifi.name)
                Spacer()
                Text(meters(wifi.p.d(s.p))).font(.caption)
              }
            }.buttonStyle(.bordered)
          }
          Text("Wi-Fiの利用可否・営業時間や施設への立ち入りは現地で確認。旅行の順番はそのままです。").font(.caption)
        } else {
        Group {
          Text("住所　" + value(s.address))
          Text("営業時間　" + value(s.hours))
          Text("SSID　" + value(s.ssid))
          Text("Wi-Fi 最終確認　" + value(s.check))
          if let url = URL(
            string: "https://www.openstreetmap.org/"
              + s.id.replacingOccurrences(of: "n/", with: "node/").replacingOccurrences(
                of: "w/", with: "way/"))
          {
            Link("情報源　OpenStreetMap ↗", destination: url)
          }
        }.font(.subheadline).textSelection(.enabled)
        }
      }.frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  func value(_ s: String) -> String { s.isEmpty ? "不明" : s }
  var downloads: some View {
    NavigationStack {
      List {
        Section("全島同梱 ・ 更新版のみ削除できます") {
          ForEach(islands.indices, id: \.self) { i in
            VStack(alignment: .leading) {
              Text(islands[i] + "　同梱 " + size(base(i)))
              HStack {
                Button("ダウンロード・更新") { Task { await m.update(i) } }.disabled(m.download != nil)
                if FileManager.default.fileExists(atPath: file(i).path) {
                  Button("削除 " + size(file(i)), role: .destructive) {
                    do {
                      try FileManager.default.removeItem(at: file(i))
                      m.status = "削除しました"
                      if i == m.island { m.load(i) }
                    } catch { m.status = "削除できません" }
                  }.disabled(m.download != nil)
                }
              }.buttonStyle(.bordered)
              if m.download == i { ProgressView(value: m.progress) }
            }
          }
          Text(m.status)
        }
        Section("地図・経路・Wi-Fi 情報") {
          Text("選択中の島のOSM抽出元日時　" + (m.map?.data.date ?? "不明"))
          Link(
            "© OpenStreetMap contributors • ODbL 1.0",
            destination: URL(string: "https://www.openstreetmap.org/copyright")!)
          Link(
            "配布元 Geofabrik Hawaii",
            destination: URL(string: "https://download.geofabrik.de/north-america/us/hawaii.html")!)
          Text("道路網・施設情報は不完全です。完全無料はOSM登録情報に基づき、現地での利用を保証しません。Wi-Fiモデルでは位置を取得できない場合があります。")
        }
      }.navigationTitle("オフライン地図").toolbar { Button("閉じる") { storage = false } }
    }
  }
}

// Native Liquid Glass where supported, with a material fallback on earlier iPadOS.
extension View {
  @ViewBuilder func atlasGlass<S: Shape>(_ shape: S) -> some View {
    if #available(iOS 26.0, *) {
      self.glassEffect(.regular, in: shape)
    } else {
      self.background(.regularMaterial, in: shape)
    }
  }
}

struct DualClock: View {
  static func time(_ date: Date, _ zone: String) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "ja_JP")
    formatter.timeZone = TimeZone(identifier: zone)!
    formatter.dateFormat = "M/d HH:mm"
    return formatter.string(from: date)
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(alignment: .leading, spacing: 5) {
        clockRow("ハワイ", Self.time(context.date, "Pacific/Honolulu"))
        clockRow("日本", Self.time(context.date, "Asia/Tokyo"))
      }
      .font(.caption.weight(.semibold)).monospacedDigit()
      .accessibilityElement(children: .combine)
    }
  }
  func clockRow(_ name: String, _ value: String) -> some View {
    HStack(spacing: 7) {
      Text(name).foregroundStyle(.secondary)
      Text(value).foregroundStyle(.primary)
    }
  }
}

struct NavigationCard: View {
  @ObservedObject var m: Model
  let route: Route
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { _ in
      VStack(alignment: .leading, spacing: 5) {
        HStack {
          Label("文字ナビ", systemImage: "location.north.line")
            .font(.caption.bold()).foregroundStyle(.blue)
          Spacer()
          Text("残り " + meters(max(0, route.length - m.along))).font(.caption.bold())
        }
        if m.manual != nil {
          Text("指定した出発地からの経路・自動追跡なし").font(.caption).foregroundStyle(.orange)
        } else if m.weakFix {
          Text("位置の精度不足・自動案内を保留").font(.caption).foregroundStyle(.orange)
        } else if m.offRoute {
          Text("経路から外れました。再探索を待っています").font(.caption).foregroundStyle(.orange)
        }
        if !route.turns.isEmpty {
          let t = route.turns[min(m.next, route.turns.count - 1)]
          Text(t.text).font(.headline)
          if t.at > m.along + 10 {
            Text(meters(t.at - m.along) + " 先").font(.subheadline)
          }
        }
        Text("道路端から目的地まで " + meters(route.gap) + " は案内外。現地標識を優先。")
          .font(.caption2).foregroundStyle(.secondary)
      }.padding(14).frame(maxWidth: 420, alignment: .leading)
        .atlasGlass(RoundedRectangle(cornerRadius: 24))
    }
  }
}

// Share the map's manager: a successful diagnostic is immediately visible
// on the map and does not replace or reset the travel plan.
struct SettingsView: View {
  @Environment(\.dismiss) private var dismiss
  @ObservedObject var m: Model
  var body: some View {
    NavigationStack {
      Form {
        Section("位置情報の検証") {
          LiveLocationDiagnostics(m: m, pulse: m.locationPulse)
          Button("iPadの位置情報設定を開く", systemImage: "gear") {
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
          }
          Text("AppNext内ではAppNextの位置情報権限を使用します。iPadの設定 → プライバシーとセキュリティ → 位置情報サービス → AppNext（または地図アプリ）で使用中のみ許可し、正確な位置情報をオンにしてください。")
            .font(.footnote)
          Text("位置データは端末内でのみ使用します。Wi-Fiモデルや通信圏外では取得できない場合があります。測位できなければ地図で出発地を指定できます。")
            .font(.footnote)
        }
        Section("ナビ") {
          LabeledContent("案内", value: "文字のみ（音声なし）")
          Text("全6島の同梱道路データで経路を検索。地図の出発地指定にも対応。道路規制・現地標識を優先してください。")
        }
        Section("時刻") {
          Text("地図右上にハワイと日本の時刻を表示します。端末の時刻設定が変更されても、各地域のタイムゾーンで表示します。")
        }
      }
      .navigationTitle("設定")
      .toolbar { Button("閉じる") { dismiss() } }
    }
  }
}

// Public builds have no personal itinerary; private packages can carry InitialTrip.json.
struct TripPanel: View {
  @ObservedObject var m: Model
  @Environment(\.dismiss) private var dismiss
  @State private var importing = false
  @State private var showPaste = false
  @State private var pastedJSON = ""
  @State private var error = ""
  var body: some View {
    NavigationStack {
      List {
        Section {
          Button("旅行のJSONを読み込む", systemImage: "square.and.arrow.down") { importing = true }
          Button("JSONを貼り付けて読み込む", systemImage: "doc.on.clipboard") { showPaste.toggle() }
          if showPaste {
            TextEditor(text: $pastedJSON).font(.system(.caption, design: .monospaced)).frame(minHeight: 100)
            Button("貼り付けたJSONを登録") {
              do {
                try m.importTrip(Data(pastedJSON.utf8))
                pastedJSON = ""
                showPaste = false
                error = ""
              } catch { self.error = "JSONの形式が正しくありません。" }
            }.disabled(pastedJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
          Text("予定と進捗は端末内のみ。ファイルを選べない場合はJSONを貼り付けて登録できます。").font(.caption)
          if !error.isEmpty { Text(error).foregroundStyle(.red) }
        }
        if let plan = m.trip {
          Section(plan.title) {
            Text("進捗 \(min(m.tripIndex, plan.stops.count))/\(plan.stops.count)")
            if let stop = m.currentStop {
              Text("次の行き先：\(stop.name)").font(.headline)
              if stop.point != nil {
                Button("次の行き先を地図に表示") {
                  m.chooseStop(m.tripIndex)
                  dismiss()
                }.buttonStyle(.borderedProminent)
              } else {
                Text("集合場所は未確定。予約確認書を確認してください。").font(.caption).foregroundStyle(.orange)
                Button("確認済み・次へ") { m.advanceTrip() }
              }
            } else { Text("すべての行き先を完了！") }
          }
          Section("訪問順（現地時刻の目安）") {
            ForEach(plan.stops.indices, id: \.self) { i in
              let s = plan.stops[i]
              Button {
                if s.point != nil {
                  m.chooseStop(i, preview: true)
                  dismiss()
                }
              } label: {
                HStack(alignment: .top) {
                  Image(systemName: i < m.tripIndex ? "checkmark.circle.fill" : i == m.tripIndex ? "location.circle.fill" : "circle")
                    .foregroundStyle(i < m.tripIndex ? Color.green : Color.blue)
                  VStack(alignment: .leading, spacing: 4) {
                    Text("\(i+1). \(s.name)").font(.headline)
                    Text(s.day + " " + s.time).font(.caption)
                    if s.point == nil { Text("集合場所未確定").font(.caption).foregroundStyle(.orange) }
                    if !s.note.isEmpty { Text(s.note).font(.caption).foregroundStyle(.secondary) }
                  }
                }
              }.buttonStyle(.plain).disabled(s.point == nil)
            }
          }
          Section {
            Button("最初からやり直す") { m.chooseStop(0) }
          }
        } else {
          Section { Text("旅行プランがまだ読み込まれていません。") }
        }
      }
      .navigationTitle("旅行の行き先")
      .toolbar { Button("閉じる") { dismiss() } }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
        do {
          let url = try result.get()
          let scoped = url.startAccessingSecurityScopedResource()
          defer { if scoped { url.stopAccessingSecurityScopedResource() } }
          let length = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
          guard length <= 1_000_000 else { throw CocoaError(.fileReadTooLarge) }
          try m.importTrip(Data(contentsOf: url))
          error = ""
        } catch { self.error = "読み込みに失敗しました。対応する旅行JSONを選択してください。" }
      }
    }
  }
}


// High contrast, driver-facing card, completely offline.
struct TaxiCard: Identifiable {
  let id, name, address: String
  let point: P
}
struct TaxiAddressView: View {
  let card: TaxiCard
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    Button { dismiss() } label: {
      VStack(spacing: 20) {
        Spacer(minLength: 12)
        Text(card.address.isEmpty ? "Destination / Please confirm with me" : "Please take me to:")
          .font(.system(size:30,weight:.semibold)).minimumScaleFactor(0.45)
        Text(card.name).font(.system(size:64,weight:.heavy)).minimumScaleFactor(0.30)
          .multilineTextAlignment(.center)
        if !card.address.isEmpty {
          Text(card.address).font(.system(size:44,weight:.bold)).minimumScaleFactor(0.30)
            .multilineTextAlignment(.center)
        } else {
          Text("Street address not confirmed. Please check the map pin.")
            .font(.system(size:30,weight:.medium)).multilineTextAlignment(.center)
        }
        Text(String(format:"Map pin: %.5f, %.5f", card.point.y/111000+21, card.point.x/104000-158))
          .font(.title2.monospacedDigit()).foregroundStyle(Color.black.opacity(0.7))
        Spacer(minLength: 12)
        Text("Tap anywhere to close / タップで閉じる").font(.headline)
      }.padding(30).frame(maxWidth:.infinity,maxHeight:.infinity)
        .foregroundStyle(Color.black).background(Color.white).contentShape(Rectangle())
    }.buttonStyle(.plain).ignoresSafeArea().preferredColorScheme(.light)
      .accessibilityHint("Tap to close")
  }
}


struct LivePositionSummary: View {
  let m: Model
  @ObservedObject var pulse: LocationPulse
  var body: some View {
    let _ = pulse.revision
        VStack(alignment: .leading) {
          Text(m.wifiText + " ・ " + m.positionSource)
          if let f = m.fix {
            Text(
              "±\(meters(f.horizontalAccuracy)) ・ \(f.timestamp.formatted(date:.omitted,time:.standard)) ・ \(max(0,Int(-f.timestamp.timeIntervalSinceNow)))秒前"
            )
            if m.weakFix { Text("精度不足または古い位置です。自動案内を保留中").foregroundStyle(.orange) }
          } else {
            Text(m.locationStatus).foregroundStyle(.secondary)
          }
          if m.manual != nil {
            Text("指定地点を使用中・自動追跡なし").foregroundStyle(.orange)
          } else if m.activeEstimate != nil {
            Text("歩数と方位からの推定・誤差あり").foregroundStyle(.orange)
          }
        }
.font(.caption)
  }
}

struct LiveLocationDiagnostics: View {
  let m: Model
  @ObservedObject var pulse: LocationPulse
  var body: some View {
    let _ = pulse.revision
    Group {
          LabeledContent("Wi-Fi経路", value: m.wifiText)
          LabeledContent("権限", value: m.permissionText)
          LabeledContent("歩数補完", value: m.motionText)
          TimelineView(.periodic(from: .now, by: 1)) { _ in
            if let reading = m.direction {
              LabeledContent(reading.source, value: "\(reading.cardinal) \(reading.roundedDegrees)° ±\(Int(reading.accuracy.rounded()))°")
            } else {
              LabeledContent("方角", value: "未取得")
            }
          }
          TimelineView(.periodic(from: .now, by: 1)) { _ in
            LabeledContent("位置の種類", value: m.positionSource)
          }
          Text("標準測位を常に優先し、途切れた場合は最後の有効な位置から最大120秒・90mまで歩数/方位で補完します。推定中は自動経路案内を保留します。Wi-Fiに接続しても位置が必ず取得できるわけではありません。")
            .font(.footnote)
          LabeledContent("精度の許可", value: m.precision == .fullAccuracy ? "正確な位置情報" : "おおよその位置情報")
          Button("現在地を検証", systemImage: "location.viewfinder") { m.locate(recenter: false) }
          Text(m.locationStatus).foregroundStyle(.secondary)
          if let interval = m.lastFixInterval {
            LabeledContent("測位の更新間隔", value: String(format: "%.2f秒", interval))
          }
          if let lag = m.lastDeliveryLag {
            LabeledContent("測位から受信", value: String(format: "%.0fms", lag * 1000))
          }
          Text("測位・方位はOSから届いた瞬間に現在地レイヤーへ反映します。道路の再描画とは独立しています。")
            .font(.footnote)
          if let f = m.fix {
            LabeledContent("緯度", value: String(format: "%.6f", f.coordinate.latitude))
            LabeledContent("経度", value: String(format: "%.6f", f.coordinate.longitude))
            LabeledContent("水平精度", value: String(format: "±%.0f m", f.horizontalAccuracy))
            TimelineView(.periodic(from: .now, by: 1)) { _ in
              LabeledContent("取得時刻", value: f.timestamp.formatted(date: .omitted, time: .standard) + " / " + String(max(0, Int(-f.timestamp.timeIntervalSinceNow))) + "秒前")
            }
          }
    }
  }
}
