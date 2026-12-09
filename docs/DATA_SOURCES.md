# データの出典と利用条件

Atmorel はデータを自前で予報しません。表示する値は、取得した応答のそのままか、単位換算と欠測の扱いだけを加えたものです。気象庁の文章は改変、翻訳、要約をしません。

ソースコードの MIT ライセンスは、ここに書くデータへ及びません。条件は変わるので、使う前に公式ページを確認してください。以下は 2026-12-08 に確認した内容です。

## Open-Meteo

- サイト: https://open-meteo.com/
- 利用条件: https://open-meteo.com/en/terms
- 使う API
  - 予報: `https://api.open-meteo.com/v1/forecast`
  - 空気質: `https://air-quality-api.open-meteo.com/v1/air-quality`
  - 前日ラン: `https://previous-runs-api.open-meteo.com/v1/forecast`
- 2026-12-08 の公開条件では、非商用の利用は無償、商用は有償プラン、データセットは CC BY 4.0 と案内されていました。このアプリの無償利用は、その非商用枠を想定しています。商用で再配布したり、このアプリ経由で API を事業に使ったりする場合は、Open-Meteo の条件に従ってください。
- 帰属は画面の出典行に「Open-Meteo」とモデル名を出します。
- 2026-12-08 に東京付近で確認したこと
  - 現在値、時間別、日別の要求セットは 200。日別 15 日、時間別 360 時間、タイムゾーン `Asia/Tokyo`。
  - 単位は °C、m/s、mm、hPa、視程 m、積雪深 m、降雪 cm。
  - `models=jma_seamless,ecmwf_ifs025,gfs_seamless` は、時間別キーにモデル接尾辞が付く。`jma_seamless` 単独は接尾辞なしで 15 日。
  - `jma_seamless` の `precipitation_probability` は全時刻 null。同じ地点の `ecmwf_ifs025` と `gfs_seamless` には 0–100 の値がある。降水確率のグラフは、JMA に値がないときだけ ECMWF を出典付きで使う。
  - 空気質の `pm2_5`、`pm10`、`us_aqi`、`european_aqi` は値がある。花粉 6 項目は日本で null。
  - 前日ランは `hourly=temperature_2m_previous_day1` を指定したときだけ、その系列が返る。`previous_dayN` は対象時刻の N×24 時間前の予報で、モデルの初期時刻ではない。
  - 比較に使えたモデルは `jma_msm`、`jma_gsm`、`jma_seamless`、`ecmwf_ifs025`、`gfs_seamless`、`icon_global`。`icon_eu` と `icon_d2` は日本で 400。JMA の `wind_gusts_10m` と `precipitation_probability` は全時刻 null。

User-Agent は `Atmorel/0.1 (iOS)` です。座標は小数第 3 位に丸めて送ります。

## 気象庁

- ポータル: https://www.jma.go.jp/bosai/
- ホームページのコンテンツの利用: https://www.jma.go.jp/jma/kishou/info/coment.html
- 画面から開く公式ページ
  - 雨雲: https://www.jma.go.jp/bosai/nowc/
  - 警報・注意報: https://www.jma.go.jp/bosai/warning/
  - 予報: https://www.jma.go.jp/bosai/forecast/
  - 天気図: https://www.jma.go.jp/bosai/weather_map/

出典は「気象庁」と表示します。概況と警報の本文は、配信された文字列を改行ごと残します。

bosai の JSON は、気象庁サイト向けの配信であり、第三者向けの安定 API ではありません。アクセスは表示に必要な分だけにし、キャッシュします。連続して叩き直すような使い方はしないでください。配信が止まった場合、アプリは失敗として扱い、公式ページへのリンクを残します。

2026-12-08 に存在を確認した配信:

| 用途 | パス |
|---|---|
| 観測所表 | `amedastable.json`（約 1286 地点。緯度経度は度と分） |
| 実況時刻 | `latest_time.txt` |
| 全国実況 | `map/{yyyyMMddHHmmss}.json`（日本時間）。404 のときは 10 分前を 1 回だけ試す |
| 地点時系列 | `point/{id}/{yyyyMMdd}_{HH}.json`（時は 00, 03, 06, 09, 12, 15, 18, 21） |
| 府県概況 | `overview_forecast/{office}.json` |
| 構造化予報 | `forecast/{office}.json`（短期と週間の 2 要素） |
| 官署・地域名 | `area.json`（58 官署。北海道は複数、鹿児島は 460100 と 460040、沖縄は 471000–474000） |
| 警報 | `warning/{office}.json` |
| 時系列情報 | `warning_timeline/data/{office}.json`。二次細分は `common/const/class20relm.json` の範囲に入る境界を `geojson/class20s/{code}.json` で一つに決める。官署は `area.json` の親。注意以上の危険度だけ。雨量などの数値は使わない |
| 雨雲の時刻 | `jmatile/data/nowc/targetTimes_N1.json` と `targetTimes_N2.json`。時刻は UTC |
| 雨雲タイル | `jmatile/data/nowc/{basetime}/none/{validtime}/surf/hrpns/{z}/{x}/{y}.png`。画素があるのは偶数ズーム 4、6、8、10。奇数と 11–14 は親タイルを拡大 |
| 雷・竜巻の時刻 | `jmatile/data/nowc/targetTimes_N3.json`。`thns`（雷活動度）と `trns`（竜巻発生確度）の行だけ |
| 雷・竜巻タイル | 雨雲と同じパスで要素が `thns` または `trns`。実タイルは偶数ズームで、ネイティブ最大は 9。`liden` は使わない |
| 降水短時間 | `jmatile/data/rasrf/targetTimes.json` と `jmatile/data/rasrf/{basetime}/none/{validtime}/surf/rasrf/{z}/{x}/{y}.png`。偶数ズーム 4–10。表示は 14 まで親タイルを拡大 |
| 線状降水帯予測マップ | 同じ `targetTimes.json` の `sjfcstmap` 行と `rasrf/{basetime}/none/{validtime}/surf/sjfcstmap/{z}/{x}/{y}.png`。同じ時刻の重複は除く。偶数ズーム 4–10。表示は 14 まで親タイルを拡大 |
| キキクル | `jmatile/data/risk/targetTimes.json` と `risk/{basetime}/{member}/{validtime}/surf/{要素}/{z}/{x}/{y}.png`。要素は `land` `rain_mesh` `inund`。`member` は時刻一覧の値。偶数ズームで、実タイルは 11 まで、表示は 14 まで親タイルを拡大。洪水と災害警戒区域は使わない |
| 積雪の深さ | `jmatile/data/snow/targetTimes.json` と `jmatile/data/snow/{basetime}/none/{validtime}/surf/snowd/{z}/{x}/{y}.png`。偶数ズーム 4–10。表示は 14 まで親タイルを拡大。`snowf03h` は使わない |
| 推計気象分布 | `jmatile/data/suikeikishou/targetTimes.json` と `suikeikishou/{basetime}/none/{validtime}/surf/{要素}/{z}/{x}/{y}.png`。要素は `wthr` `temp` `suns1h`。タイルは 512px。URL の x y は偶数ズームの 256px 格子を半分にしたもの |
| 天気分布予報 | `jmatile/data/wdist/targetTimes.json` と `jmatile/data/wdist/{basetime}/none/{validtime}/surf/{要素}/{z}/{x}/{y}.png`。要素は `wm` `temp` `r3` `s3` `max_temp` `min_temp`。偶数ズーム 4–10。表示は 11 まで親タイルを拡大。`*_nd` と `*_point` は使わない |
| ひまわり | `himawari/data/satimg/targetTimes_jp.json` と `satimg/{time}/jp/{time}/<band>/6/{x}/{y}.jpg`。band は `B13/TBB`、`B03/ALBD`、`REP/ETC`。ズーム 6 のみ |
| 天気図 | `weather_map/data/list.json` の `near.now`、`near.ft24`、`near.ft48` の各末尾と `weather_map/data/png/{filename}`。基準時刻は `_MET` 直前の UTC。予想の表示時刻はその UTC に 24 時間または 48 時間を足す。アジア、白黒、高層は使わない |
| 警報級の可能性 | `probability/data/probability/{office}.json`。「警報級」を含む区分だけ |
| 季節予報 | `season/data/P1M/010000.json`、`P3M/010000.json`、`P6M/010000.json`。全国の原文だけ |
| ２週間気温予報 | `https://www.data.jma.go.jp/cpd/twoweek/data/Latest/overview.json` の原文と、`data/Latest/data_{地方番号}.json` の `elem` 1（平均気温）。区分は凡例の色。平年差の数値と平年値は出さない |
| 黄砂 | `https://www.data.jma.go.jp/env/kosa/fcst/list_js/s_jpjp_list.js` と `img/surf/jp/{YYYYMMDDHHNN}_kosafcst-s_jp_jp.png` |
| 台風の対象 | `typhoon/data/targetTc.json`。空配列は対象なし |
| 台風の過去経路 | `typhoon/data/pastTracks.json`。`track1` からの `preTyphoon` と `typhoon`。緯度、経度。時刻と階級は無い |

確認して 404 だったもの: いくつかの概況コード（`014030`、`470000`、`460000`）、週間概況として試した複数 URL、警報コード定数ファイル、テロップ定数。これらは推測で埋めず、公式ページへのリンクにしています。`010000`、`460000`、`470000` は `area.json` にありません。

警報の地域名は `area.json` の class10 / class20 を使います。状態文字列は「発表警報・注意報はなし」「継続」「解除」などを、配信されたまま数えます。

## 地図と位置

地点検索は MapKit の `MKLocalSearch`、逆ジオコードは `CLGeocoder` です。位置情報は使用中のみです。気象 API と地名検索以外へ座標は送りません。

## このアプリが作らないもの

独自の予報、警報文の書き換え、欠測の 0 埋め、未知の天気コードの言葉への置き換え、です。雨雲は確認した `hrpns`、雷は `thns`、竜巻は `trns`、降水短時間は `rasrf`、線状降水帯予測マップは `sjfcstmap`、キキクルは `land` `rain_mesh` `inund`、積雪深は `snowd` です。ひまわりは確認した3バンドです。天気分布予報は、凡例とタイルの色が一致した `wm` `temp` `r3` `s3` `max_temp` `min_temp` だけです。線状降水帯の発生を示す楕円は出していません。
