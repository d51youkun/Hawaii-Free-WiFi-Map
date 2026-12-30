import CoreLocation
import SwiftUI

@main struct Hawaii: App {
  var body: some Scene { WindowGroup { Home() } }
}
struct Home: View {
  @StateObject var m = Model()
  @State var query = ""
  @State var cat = "すべて"
  @State var filter = 0
  @State var storage = false
  @State var onlyFree = false
  @State var collapsed = false
  var matches: [Spot] {
    let a = (m.map?.data.spots ?? []).filter { s in
      (query.isEmpty
        || [s.name, s.address, s.ssid, s.cat].joined().localizedCaseInsensitiveContains(query))
        && (cat == "すべて" || s.cat == cat) && (!onlyFree || s.rule == "完全無料")
        && (filter == 0 || (filter == 1 ? m.favorites : m.recent).contains(s.id))
    }
    if filter == 2 {
      return a.sorted {
        (m.recent.firstIndex(of: $0.id) ?? 99) < (m.recent.firstIndex(of: $1.id) ?? 99)
      }
    }
    guard let p = m.origin else { return a.sorted { $0.name < $1.name } }
    return a.sorted { p.d($0.p) < p.d($1.p) }
  }
  var body: some View {
    let spots = matches
    HStack(spacing: 0) {
      if !collapsed {
        VStack(alignment: .leading, spacing: 12) {
          HStack {
            Image(systemName: "wifi.circle.fill").foregroundStyle(.teal).font(.largeTitle)
            Text("Hawaii Wi-Fi").font(.title2.bold())
            Spacer()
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
          if !m.message.isEmpty { Text(m.message).foregroundStyle(.orange) }
          Divider()
          if let s = m.selected { details(s) } else { search(spots) }
        }.padding().frame(width: 345).background(.regularMaterial)
      }
      Chart(m: m, spots: spots).overlay(alignment: .bottomTrailing) {
        Button("一覧", systemImage: "sidebar.left") { collapsed.toggle() }.buttonStyle(
          .borderedProminent
        ).padding()
      }
    }.sheet(isPresented: $storage) { downloads }
  }
  var location: some View {
    VStack(alignment: .leading, spacing: 7) {
      TimelineView(.periodic(from: .now, by: 1)) { _ in
        VStack(alignment: .leading) {
          if let f = m.fix {
            Text(
              "±\(meters(f.horizontalAccuracy)) ・ \(f.timestamp.formatted(date:.omitted,time:.standard)) ・ \(max(0,Int(-f.timestamp.timeIntervalSinceNow)))秒前"
            )
            if m.weakFix { Text("精度不足または古い位置です。自動案内を保留中").foregroundStyle(.orange) }
          } else {
            Text("Wi-Fi測位は圏外で取得できない場合があります")
          }
          if m.manual != nil {
            Text("指定地点を使用中・自動追跡なし").foregroundStyle(.orange)
          } else if m.estimate != nil {
            Text("歩数と方位からの推定・誤差あり").foregroundStyle(.orange)
          }
        }
      }.font(.caption)
      HStack {
        Button("現在地を使う") {
          m.clear()
          m.manual = nil
          m.picking = false
          m.locate()
          if let p = m.measured { m.center = p }
        }
        Button(m.picking ? "キャンセル" : "地図で補正") { m.picking.toggle() }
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
      Text("\(spots.count)件 ・ \(filter==2 ? "閲覧順":m.origin==nil ? "名前順":"近い順") ・ 条件未確認を含む").font(
        .caption
      ).foregroundStyle(.secondary)
      ScrollView {
        LazyVStack(alignment: .leading) {
          ForEach(spots) { s in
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
        Text(s.note.isEmpty ? "追加条件は不明" : s.note)
        Picker("移動方法", selection: $m.mode) {
          Text("徒歩").tag(1)
          Text("車").tag(2)
          Text("自転車").tag(4)
        }
        .pickerStyle(.segmented).onChange(of: m.mode) { _, _ in m.clear() }
        Button(m.busy ? "計算中…" : m.origin == nil ? "出発地を指定" : "経路を検索・音声案内") { m.calculate() }
          .buttonStyle(.borderedProminent).disabled(m.busy)
        if let r = m.route {
          Text(
            "\(meters(r.length)) ・ 約\(Int(ceil(r.length/(m.mode==1 ? 80.0:m.mode==2 ? 500.0:240.0))))分"
          ).font(.title3.bold())
          Text("道路まで出発側 \(meters(r.startGap))、到着側 \(meters(r.gap)) は案内外。規制・現地標識を優先してください。").font(
            .caption)
          Button("案内を終了") { m.clear() }
          ForEach(r.turns.indices, id: \.self) { i in
            let t = r.turns[i]
            Button {
              m.speak(t.text)
            } label: {
              Text(meters(t.at) + "　" + t.text)
            }.fontWeight(i == m.next ? .bold : .regular)
          }
        }
        Divider()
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
