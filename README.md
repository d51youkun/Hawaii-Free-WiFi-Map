# Hawaii Free Wi-Fi Map

iPadOS 17 以上、SwiftUI。Hawaii.xcodeproj を開き、Hawaii ターゲットで実行します。実機では Signing の Team と使用可能な Bundle ID を設定します。ローカルビルドでは REPOSITORY を公開先の owner/repo に合わせます。

## ビルドと配布

公開 GitHub リポジトリの main に配置すると .github/workflows/release.yml が xcode-27 で実データの経路テストと iphoneos ビルドを実行します。iPad 専用の端末指定と ZIP の整合性を検査し、未署名の Hawaii-unsigned.ipa を gh release create で直接添付します。Actions artifact は使用しません。署名とプロビジョニングなしでは通常の実機に直接インストールできません。

## 地図とデータ

© [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)。
App/Data の派生データベースは [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) で提供します。[Geofabrik Hawaii](https://download.geofabrik.de/north-america/us/hawaii.html) の PBF から生成します。再生成には python -m pip install osmium shapely の後、python extract.py hawaii.osm.pbf と python islands.py を順に実行します。data.yml は毎月および手動で再生成します。main への書き込み権限が必要です。アプリの保存画面では島別に更新します。更新を削除すると同梱版に戻ります。

初期データはオアフ161、マウイ29、ハワイ65、カウアイ25、モロカイ1、ラナイ1件。internet_access=wlan で名称のあるノードとウェイから明示的な通信有料を除外しています。施設の利用条件はOSMのタグに基づく推定です。無料が未確認の候補も含みます。OSM抽出日時と現地確認日は異なります。住所が一部しか登録されていない場合は登録部分だけを表示します。ウェイの位置には中間の頂点を使います。

## 動作と限界

地図の内容は海岸線・道路・道路名・Wi-Fi地点です。島内で検索します。固定縮尺の平面近似で A* 探索し、距離を徒歩80、車500、自転車240 m/分で割った概算時間を表示します。道路の方向やアクセス属性の一部を反映します。立体交差、右左折禁止、全ての私道や車種規制、交通状況は扱えません。経路の端は最寄りの道路頂点で、施設入口とは限りません。案内を安全判断に使わないでください。

測位の水平精度が65 mを超えるか20秒以上経過すると自動案内を保留します。測位間隔が8秒を超えたときの歩行推定は歩幅72 cm、端末上端の向き、近傍18 mの道路線を使い、約90 mまたは最終測位から120秒で更新を停止します。推定値は自動再探索には使用しません。コンパス、歩数の可用性は実機依存です。音声案内は使用せず、地図上に次の案内と残り距離を文字表示します。出発地を指定したときは自動追跡しません。フォアグラウンド専用です。

## 検証

swiftc -O App/Core.swift main.swift -o /tmp/check && /tmp/check で各島、各移動手段について少なくとも1経路が成立し終点の進捗が一致することを確認します。全施設の到達性や経路の合法性を保証する試験ではありません。

実機では機内モードでの再起動、6島の描画・検索、地図での出発地指定、文字案内、設定の位置情報診断、位置権限拒否、測位の時刻・誤差、端末回転と方位、再探索、更新中断からの復旧、VoiceOver と文字サイズを確認してください。

## 1.1.0

- iPadOS 26以降はSwiftUIのネイティブLiquid Glassを使用（旧OSではマテリアル表示）。
- Wi-Fi候補を選択、現在地または地図で出発地を指定し、徒歩・車・自転車の文字ナビを開始。
- 設定の位置情報診断は、Core Locationの許可・精度・緯度経度・測定時刻を端末内で確認。位置情報の送信はありません。
- ハワイ（Pacific/Honolulu）と日本（Asia/Tokyo）の時計と日付を地図右上に表示。
- Codemagic の iPad unsigned workflow は Xcode 27.3／M2 で同じ経路テストを実施し、IPA を出力します。


## 1.2.0 旅行の行き先

旅行プランJSONを「旅行の行き先」から読み込みます。訪問順はインポート順を維持し、到着・次へで次の地点を選択します。任意の地点も選べます。現在地または地図で指定した出発地から文字ナビを行い、前の訪問先を明示的に出発地として設定できます。行き先周辺のWi-Fi候補を直線距離順で最大5件提示します。集合場所未確定の地点は座標なしで保存し、経路を捏造しません。プランと進捗は端末内のみで保存。個人の予定は公開リポジトリ・IPA・サーバーに含めません。

JSON形式例（mode: 1 徒歩、2 車、4 自転車、island: 0〜5）:
```json
{"title":"旅行プラン","stops":[{"id":"first","day":"1日目","time":"10:00","name":"目的地","note":"入口を現地で確認","island":0,"mode":1,"longitude":-157.85,"latitude":21.3}]}
```
座標未確定時はlongitude/latitudeを両方nullにしてください。行程と営業時間の確認、道路標識と予約確認書を優先してください。
