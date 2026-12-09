# Atmorel

アトモレル

**Beyond the forecast. / 予報の、その先へ。**

日本のアメダス観測と気象庁の原文を、Open-Meteo の数値予報と並べて見る iPhone / iPad アプリです。予報と観測は一つの数値に混ぜません。欠測は 0 にせず「—」のままにします。

このアプリは気象庁の公式アプリではありません。緊急時は公式情報を確認してください。このアプリだけで安全の判断をしないでください。

## できること

- 現在地、地名検索、お気に入り。起動時は最後に選んだ地点を開きます。位置情報を拒否しても検索で使えます。
- Open-Meteo の現在値、48 時間、供給された範囲の日別予報（最大 15 日）。気温、体感、湿度、露点、海面気圧と現地気圧、風、突風、降水確率、降水量、積雪、視程、UV、日の出日の入り。
- 最寄りの総合アメダス 3 地点と雨量観測所 3 地点。地図、24 / 72 時間と 7 日のグラフ。
- 府県概況の原文（改行と発表時刻を保持。翻訳しません）。週間の構造化予報（気温、降水確率、信頼度）。地上の実況天気図と、24時間・48時間の予想天気図。黄砂の図。季節予報は全国の原文です。２週間気温予報は、全国の原文と、選んだ官署の平均気温の区分です。℃は出していません。警報級の可能性は、配信された文言と発表時刻のままです。
- 警報・注意報の地域別表示。発表が 24 時間より古いときは、その旨を出して公式ページへ案内します。取得できないときは「警報なし」にしません。明日までの見通しは、地点の二次細分が一つに定まったときだけ、注意以上の時間帯を公式の区分で出します。雨量などの数値は出していません。台風は、いまの対象の番号と、過去の経路です。経路の点に時刻と階級はありません。
- 地図で、雨雲（hrpns）、雷活動度（thns）、竜巻発生確度（trns）、降水短時間予報（rasrf）、線状降水帯予測マップ（sjfcstmap）、積雪の深さ（snowd）を切り替えます。雨雲は実況と予測、時刻の移動、再生、凡例です。雷と竜巻は雨の強さではありません。線状降水帯の赤は、今後3時間以内に大雨のおそれのある大まかな領域です。キキクルは土砂、大雨、浸水の危険度です。同じ画面で、ひまわりの赤外・可視・カラー（日本域、ズーム 6）、天気分布予報（天気、気温、3時間の降水と降雪、日中の最高、朝の最低）、推計気象分布（天気、気温、日照時間）も切り替えます。それぞれの公式ページも開けます。
- 警報・概況・天気図の公式ページをアプリ内ブラウザで開きます。
- MSM / GSM / JMA / ECMWF / GFS / ICON の比較と、同じ時刻に対する予報の動き。答え合わせは、利用者が指示したときだけ、前日ランの気温とアメダスを照合します。
- バイク表示（降水、突風、体感、視程を先に出す）。キャッシュ、Wi-Fi 時のみ更新、単位、テーマ。

## まだないもの

台風の予報円と階級、高層天気図、ホーム画面ウィジェット、Apple Watch、英語の文言カタログ、週間概況の原文です。詳細は [KNOWN_LIMITATIONS.md](KNOWN_LIMITATIONS.md) と [docs/CHECKLIST.md](docs/CHECKLIST.md) にあります。

## 必要環境

- Xcode 27.2（このリポジトリを確認した版）
- iOS / iPadOS 18 以降。iPhone Duo のカバー画面でも動きます。ヒンジが全開で窓が広いときは、天気と専門の画面を並べます（iOS 27.1 以降のヒンジ通知）。閉じたカバーと、ヒンジの無い iPhone / iPad は今までと同じ並びです。
- ネットワーク（Open-Meteo と気象庁のサイト）

外部パッケージはありません。サーバー、アカウント、API キーは要りません。

## ビルド

Xcode で `Atmorel.xcodeproj` を開き、署名チームを自分の Apple ID（Personal Team で足ります）に設定して実行します。基本ターゲットに App Groups、Push、有料の Capability は使っていません。

コマンドラインでシミュレータへビルドする例です。署名は Xcode の設定を変えないよう、このコマンドの中だけ外しています。実機用のビルドでは外さないでください。

リポジトリのルートで実行します。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
xcodebuild -project Atmorel.xcodeproj -scheme Atmorel \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath /tmp/atmorel-dd \
  CODE_SIGNING_ALLOWED=NO \
  test
```

`xcode-select` が Command Line Tools を指している環境では、上の `DEVELOPER_DIR` が必要です。開発者ディレクトリの切替は行っていません。

無料の Personal Team で実機に入れる場合、署名はおおよそ 7 日で切れます。そのときは Xcode から入れ直してください。

## データとライセンス

ソースコードとこのリポジトリの文書は [MIT License](LICENSE) です。著作権表示は `Atmorel contributors` です。

気象データ、警報文、概況文はこのライセンスの対象ではありません。出典と利用条件は [docs/DATA_SOURCES.md](docs/DATA_SOURCES.md) を見てください。Open-Meteo の無償枠は非商用向けです。商用で API を叩く場合は Open-Meteo の条件に従ってください。

## English

Atmorel is a native iOS and iPadOS app. It shows Open-Meteo model forecasts beside Japan Meteorological Agency observations and original Japanese text. It is not an official JMA app. Do not rely on it alone for safety decisions.

The app source is MIT. Weather data is not. Build with Xcode 27.2 for iOS 18 or later. A free Personal Team can run the base target; re-sign about every 7 days. No backend, account, or API key.

The interface strings are Japanese. An English string catalog is not included yet. JMA prose is never machine-translated.

## 確認したこと（2026-12-08）

- ユニットテスト 20 件、UI テスト 1 件が、iPhone 18 Pro シミュレータで成功。
- 同じシミュレータで位置情報を許可し、東京付近の座標を渡すと、地点が千代田区になり、モデル推計の気温と、24 時間より古い警報である旨が表示された。これはライブデータであり、作り物の数値ではない。
- 実機では起動を確認していない。iPad の分割表示、ダークモード、Dynamic Type 最大、VoiceOver の目視も未実施。
