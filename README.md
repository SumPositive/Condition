# Condition / 体調メモ 開発メモ

この `README.md` は、開発者向けの設計メモです。

**最新バージョン**: 2.11.0（準備中）

**User Guide**  
[English](https://docs.azukid.com/en/sumpo/Condition/condition.html) / [日本語](https://docs.azukid.com/jp/sumpo/Condition/condition.html) / [한국어](https://docs.azukid.com/ko/sumpo/Condition/condition.html) / [繁體中文](https://docs.azukid.com/zh-Hant/sumpo/Condition/condition.html) / [Español](https://docs.azukid.com/es/sumpo/Condition/condition.html) / [Deutsch](https://docs.azukid.com/de/sumpo/Condition/condition.html) / [Français](https://docs.azukid.com/fr/sumpo/Condition/condition.html)

![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6-orange)
[![App Store](https://img.shields.io/badge/App%20Store-Download-blue)](https://apps.apple.com/app/id472914799)

## 概要

Condition は、血圧、心拍数、体温、体重、体脂肪率、骨格筋率などを記録して、日々の変化を確認するためのアプリです。2.9.0 からは、頭痛・肩こりなどの症状を、発症時の環境や直前の状況と一緒に記録して分析する「症状メモ」を備えます。

2012 年に公開した旧版を、2026 年に SwiftUI / SwiftData ベースで再構築しました。旧 Core Data 版の記録は、初回起動時に SwiftData へ自動移行します。

App Store の掲載名は日本語が「体調メモ」、ほかの6言語が「Vitalin」です。端末上では韓国語は「바이탈로그」、繁体字中国語は「體徵記錄」と表示します。開発コード・リポジトリ・データストア名は `Condition` を正とします。

## 機能

- 血圧（収縮期 / 拡張期）、心拍数、体温、体重、体脂肪率、骨格筋率の記録
- 複数回測定 — 1 件の記録に複数回の測定値を保存・編集し、平均値を保存
- 血圧の測定部位（左右の腕・手首）を「L・R」で指定 — 記録一覧に表示、統計に左右差パネル
- 測定タイミングの自動分類 — 起床時、安静時、就寝前。不調時と運動前は手動で選択
- 区分（測定タイミング）の並べ替え、アイコン・名称・色のカスタマイズ、記録一覧の区分フィルター
- 起動時に開く画面の選択 — 何もしない／測定を追加／症状を追加／記録一覧
- 測定の入力方式 — 「表形式」（テンキーで表に連続入力）と「ダイアル式」（[AZDial](https://github.com/SumPositive/AZDial) によるハプティック付きのスクロールホイール操作）。入力前に選び、次は最後に選んだ方式で開く
- Apple ヘルスケア連携 — 書き込みのみ、読み込みのみ、双方向を選択可能
- 睡眠 — 区分1（起床時）の記録に入眠時刻・睡眠時間を記録（ヘルスケアから取得可）、統計で血圧との相関を表示
- 測定時刻の通知 — 区分ごとに、記録から推定したいつもの測定時刻に通知（音なし）。タップで測定シートを開く
- 症状メモ — 症状・発症／終息日時・程度・直前の状況・対処・メモを記録（測定と同じ一覧に時系列で表示）
- 環境の記録 — 気温・湿度・気圧・24時間気圧差（国内は気象庁アメダスから取得）、室内の温度・湿度・気圧（気圧は端末の気圧計か手入力）。症状・測定の両方で記録可能
- 分析1〜3 — グラフ・統計・症状の図表を3ページへ自由に配置（新規の初期配置は「血圧」「体重」「症状」。期間は 1週間〜1年をページごとに切り替え）
- グラフ — 血圧・脈圧・心拍数・体温・体重・体重変化量・体脂肪率・骨格筋率・BMI、補助グラフ（平均血圧、体重移動平均など）
- 統計 — 血圧分布・区分の比率（端末のリージョンの基準：日本 JSH／韓国 KSH／台湾 TSOC・THS／米国 ACC/AHA／その他 ESH）・測定タイミング相関・血圧の左右差・体重×血圧相関散布図など
- 症状の分析 — 発症カレンダー・発症の周期性・発症と環境・発症と直前の状況
- 記録一覧の絞り込み — すべて／測定（区分）／症状（症状名）
- PDF、CSV、JSON での書き出し（記録一覧の絞り込みに従う。PDF はプレビューから共有・印刷）
- 全記録と設定のバックアップと復元（アプリ内に新しい5個まで保存して一覧から復元、フォルダを指定したコピー、別の保存先への同時保存、保存後に直近5年分だけ残す整理）
- 利用プラン — 広告なし（直近30日分を表示）／広告付き／プレミアム（買い切り・広告なしで全期間・通院用レポート・期間比較）
- 通院用レポート（プレミアム） — 血圧の朝・昼・夜の平均と目標達成率、体重・体温などの変化、症状をA4の1枚のPDFにまとめる
- 期間比較（プレミアム） — 直前の期間、前年の同じ時期、薬を変えた日などの前後で、平均・目標達成率・症状の日数を比べる
- 表示項目と並び順のカスタマイズ
- 外観モード — 自動、ライト、ダーク
- ダイアル設定 — デザイン、回しやすさ、反応を調整可能
- 文字サイズ対応 — iOS の Dynamic Type に連動し、記録一覧・測定・環境の画面では大きな文字に合わせて配置を調整
- 多言語対応 — 日本語、英語、韓国語、繁体字中国語、スペイン語、ドイツ語、フランス語

## 構成

```text
Condition/
├── Components/       — 共通 UI コンポーネント
├── Core/
│   ├── Models/       — BodyRecord、SymptomRecord、SymptomCatalog、EnvironmentSnapshot、AnalysisLayout、DateOpt
│   ├── DataStore/    — SwiftData 設定、旧 Core Data からの移行
│   ├── Services/     — HealthKitService、RecordsJSONIO、JMAWeatherService、DevicePressureService、PDFPanelExporter
│   └── Settings/     — AppSettings、設定キー、UsagePlanStore
├── Features/
│   ├── Report/       — 通院用レポート（紙面、入力シート）
│   ├── RecordList/   — 記録一覧、エクスポート
│   ├── RecordEdit/   — 記録入力、編集、ダイアル入力
│   ├── SymptomEdit/  — 症状の記録、症状・直前の状況・対処のタグ選択
│   ├── Environment/  — 環境（室内・気象）の入力シート
│   ├── Graph/        — 分析ページ（AnalysisPageView）、グラフ表示、PDF 出力
│   ├── Statistics/   — 統計表示、PDF 出力
│   └── Settings/     — 設定画面
└── Resources/        — アセット、ローカライズ、Info.plist
```

**主な依存関係**
- [AZDial](https://github.com/SumPositive/AZDial) — SwiftUI スクロールホイール型ダイアル
- Google Mobile Ads SDK

## 必要環境

- iOS 18.0+
- Xcode 27.1+
- Swift 6

## Xcodeプロジェクト管理方針

- 当面は `Condition.xcodeproj` を正としてXcodeで直接管理する
- ターゲット、Build Settings、Build Phases、Package Dependencies、ファイル追加はXcode上で変更する
- XcodeGenは現在の開発フローでは使用しない
- `xcodegen generate` などで `Condition.xcodeproj` を再生成しない
- `project.yml` は過去の生成設定を確認するための参照専用で、最新状態との一致を保証しない
- CodexやClaude Codeなどの開発支援ツールも、明示的な依頼がない限りXcodeGenを導入・実行しない

## リリース履歴

| バージョン | 公開日 | 内容 |
|---|---|---|
| 2.0.0 | 2026-04-01 | SwiftUI / SwiftData で全面再構築、HealthKit 連携を追加 |
| 2.1.0 | 2026-04-22 | 外観モード、ダイアル設定、グラフ表示設定、ローカライズ改善 |
| 2.2.0 | 2026-05-10 | 体重×血圧相関散布図、グラフ目標ラインラベル、文字サイズ対応、初心者ヘルプバナー、UI 細部改善 |
| 2.3.0 | 2026-05-19 | iOS 26.5 対応、記録をまとめる機能（連続追加時に〔両方／直前／新しい／平均〕を選択） |
| 2.4.0 | 2026-05-27 | 新しい記録に「測定を追加」（最大5回まで集計して平均表示）、「計測機器」を「測定場所・機器」に変更（プリセット：自宅／病院／ジム、履歴選択対応） |
| 2.5.0 | 2026-06-03 | 区分推定（曜日と時間帯）、区分のアイコン・名称・色をカスタマイズ可能に、区分7・区分8 を追加、測定を追加：最終回の取消、グラフ（血圧／心拍数／脈圧）と統計（血圧分布）に区分選択、初心者ヘルプ改善 |
| 2.6.0 | 2026-06-20 | Xcode 26.5、複数回測定シート（表形式の連続入力＋平均値保存）、グラフ／統計パネルのハンドルで高さ調整 |
| 2.7.0 | 2026-07-06 | 区分の並べ替え（選択一覧・グラフに反映）、グラフ（心拍数・脈圧）のヘルプ解説、記録一覧の区分フィルター（PDF 出力にも反映） |
| 2.7.1 | 2026-07-08 | 韓国語・繁体字中国語に対応、英語アプリ名を Vitalin に変更、fastlane によるメタデータ・スクリーンショットの配信を追加 |
| 2.7.2 | 2026-07-12 | テンキー入力の自動確定（値が確定すると次の項目へ自動遷移）、アプリアイコンを刷新（ハート＋水面の波紋） |
| 2.8.0 | 2026-07-19 | 複数回測定値の保存・編集、血圧の測定部位（左右）を「L・R」で指定（記録一覧・統計に左右差パネル）、設定「起動時に開く」で起動時の画面を選択、ダイアル／ステッパーの増減幅を最小単位に統一 |
| 2.8.1 | 2026-07-28 | 統計「左右差」を左右ペアの測定値だけで集計するよう修正、新しい記録シートを開いたまま終了した場合の日時・区分更新、Apple ヘルスケア双方向連携の削除同期を改善、潜在的な不具合を修正 |
| 2.8.2 | 2026-08-11 | 新しい記録（表形式）にメモセクション（測定場所・機器／メモ1／メモ2／注意フラグ）を追加、ばらつき（±SD）が赤いときの主因となる測定値を赤字表示、保存時に全列が空の行を詰める、`AZMemoEditor` のフォーカス解除を修正 |
| 2.8.3 | 2026-09-13 | 測定場所・機器の入力に候補一覧（プリセット＋入力履歴）を追加、記録タブの再タップで新しい記録の追加シートを表示、設定の選択肢を `AZPicker` のプルダウンリストに統一、iPad レイアウトを調整、広告をヘッダー部バナーのみに整理、`AZMemoEditor` 入力中のキーボード閉じを修正 |
| 2.9.0 | 2026-10-04 | 症状メモ（発症〜終息の日時、気温・気圧などの環境、直前の状況・対処を記録して分析）、測定にも環境を記録（国内は自動取得）、グラフと統計を3つの分析タブに統合（図表の自由配置・タブ名変更・期間の同期 ON/OFF、既存利用者は OFF で開始）、区分の既定を 起床時・安静時・就寝前・不調時・運動前 に見直し（既存利用者は旧既定を固定）、起動時に開く を 何もしない／測定を追加／症状を追加／記録一覧 に整理、起動の高速化（広告の初期化を起動シート表示後へ）、バックアップにアプリ設定を追加、起動画面にアイコン、iOS 18 以降に変更、メモ入力で改行すると確定してしまう不具合を修正 |
| 2.9.1 | 2026-10-06 | 端末の暦が和暦などでも日付が正しく表示されるよう、記録・集計・症状カレンダー・書き出しの暦を西暦に固定（`AppDateCalendar`、`DatePicker` にも西暦を指定）、症状カレンダーと日付入力の週開始曜日を端末の「週の始まりの曜日」に合わせる、日時表示を端末の言語・地域に従いつつ月/日を見やすく（`ValueFormatter`）。設計は `DESIGN.md` の「1.1 日付と端末の暦設定」 |
| 2.10.0 | 2026-11-26 | Xcode 27.2、iOS 27 対応、睡眠（区分1〈起床時〉に入眠時刻・睡眠時間を記録、ヘルスケアから取得・自動取得、統計「血圧 × 入眠時刻」「血圧 × 睡眠時間」）、区分ごとの測定時刻の通知（タップで測定シートを開く）、区分推定を過去3ヶ月の分布に変更してキャッシュ、複数回測定で新しい行のプレースホルダーに上の行の平均値を表示、複数回測定のメモ（測定場所・機器／メモ1／メモ2／注意フラグ）を1行の要約＋入力シート（`MeasurementMemoSheet`）に変更、環境の数値を「決定」で続けて入力（屋外: 気温→湿度→気圧、室内: 室温→湿度、`EnvNumpadItem`）、ばらつきの主因（赤字）の値を残したまま「次へ」でテンキー背景を赤フラッシュ、ヘルプシートの閉じるボタンを左上の下向き矢印に統一、設定「測定記録にダイアル式も利用する」を常時表示（既存利用者は ON・新規は OFF で開始）、アプリアイコンの背景をカルメモと共通の小豆グラデに変更 |
| 2.11.0 | 準備中 | 血圧・BMI の区分を端末のリージョンの基準で判定（`HealthStandards.swift`。血圧: 日本 JSH 2019／韓国 KSH 2022／台湾 TSOC/THS 2022／米国 ACC/AHA 2017／その他 ESH 2023、BMI: 日本 JASSO／韓国 KSSO／台湾 HPA／米国・その他 WHO。区分名はアプリの表示言語）、統計の血圧分布・散布図をこの基準で集計、BMI グラフに区分の帯、区分の (?) から基準一覧シート、複数回測定シートの改良（±SD の下に平均値が当てはまる血圧・BMI の区分を表示、参考値を小さく薄く・入力済みの枠に列の色、平均・±SD は2回目以降に表示、見出しと枠の色を「血圧」「その他」の2色に、「次へ」の左右切り替えアイコンを大きく、左端の列を詰める、「次へ」に行き先を表示、環境・睡眠・メモを横並びに）、血圧部位を L・R の2択にして再タップで未指定（旧「・」を廃止、ダイアル式の記録画面も同じ `BpSideToggle`）、新しい記録の日時が現在から30分以上ずれていればオレンジ表示（症状メモの発症日時も同様）、起動時に記録シートを開く設定で、開いたままのシートが未入力で日時・区分も直していなければ現在日時へ更新（スリープからの復帰でも行うよう、復帰の検知を `onForegroundReturn`〈UIApplication の通知〉に変更）、記録一覧のデザイン改良（症状の行を程度の色で示す・症状「なし」を青系に）、設定「分析」の「配置」の下に「詳細設定」を追加、「初期配置に戻す」を詳細設定から配置画面の末尾へ移動（「非表示」を選んだときだけ表示。配置のヘルプにも記載）、記録一覧の右上を「症状」「測定」の2ボタンに変更（メニューなしで直接開く。入力方式は、入力前だけ保存ボタンの位置に出すプルダウンで「表形式」「ダイアル式」から選び、次の追加は最後に選んだ方式で開く。設定「測定記録にダイアル式も利用する」と「記録をまとめる」は廃止し、続けて測るときは1件の記録の中で回数を足す）、ダイアル式の「測定を追加」を、表形式と同じ回数の数字と（＋）に変更（ダイアルは選んでいる回の値を示し、入力中の回も含めた平均を保存。以前は最後の値を追加せずに保存すると平均にならなかった）、設定「ユーザーレベル」（初心者／達人）を廃止し、ヘルプは画面名の横（記録一覧はアプリ名の下）と項目名の横の (?) から開く形に統一して内容を拡充、分析の初期配置を「血圧」「体重」「症状」の3ページに変更（`AnalysisLayout.initial`。新規の利用者と「初期配置に戻す」が対象で、既存の利用者の配置とページ名は変えない）、PDF 出力（分析ページ・記録一覧）をプレビュー表示にし、そこから共有・印刷、利用プラン（広告なし＝直近30日分を表示／広告付き／プレミアム＝買い切り）を追加（既存の利用者は「広告付き」で開始。投げ銭は廃止してプレミアムに一本化。`DESIGN.md` 15 章）、プレミアムに通院用レポートPDFと期間比較を追加（`DESIGN.md` 15.1・15.2）、設定の「共有」を「バックアップ」に変え、アプリ内の専用フォルダへの保存（新しい5個まで）・一覧からの復元・フォルダを指定したコピー・保存後に直近5年分だけ残して整理するスイッチを追加（以前の「古い記録を整理（3年）」は廃止）、別の保存先（選んだフォルダにもバックアップのたびに保存。どのプランでも使える）を追加（`DESIGN.md` 15.3）、JSON 形式の選択は廃止して常に空白を省く、環境シートは「室内（いま居るところ）」を先頭に置き、端末の気圧を室内の気圧として統合（シートを開いたときに自動で測る。手入力も可能に）、プレミアムに気象データの自動取得スイッチを追加、バナー広告を画面上部（ステータスバー側）に固定、起動画面のロゴを SVG にしてダークモードに対応。スペイン語・ドイツ語・フランス語を追加。測定項目の配色を統一し、表形式の数値と列幅、大きな文字での表示を改善。手動で変更した日時が復帰時に現在日時に戻る問題を修正 |

## ライセンス

本リポジトリのソースコードは参照目的で公開しています。
著作権は SumPositive に帰属します。
無断での複製、改変、再配布、商用利用を禁止します。

---

## 開発者メモ

### 2.11.0 の配信準備

- 対象は `ja`、`en-US`、`ko`、`zh-Hant`、`es-ES`、`de-DE`、`fr-FR` の7ロケール。スペイン語の掲載枠は `es-ES` のみ
- [ストア文面](fastlane/README_metadata.md)はアプリ名・サブタイトル・説明・キーワード・プロモーション・更新内容・サポートとマーケティングのURLを管理
- [画面写真](fastlane/README_screenshots.md)は各言語で3機種を5枚ずつ撮影し、ストア用には記録・血圧・体重・症状の4枚ずつ、合計84枚を生成
- Web取扱説明書は `azukid.com/tools/condition_shots.py` で iPhone 17 Pro Max の原画像を変換し、言語ごとに5枚のWebPを使用
- 測定方式は前回の選択に依存するため、区分ポップオーバーのUIテストでは `-UDEF_LastSwitchedToDial NO` を指定して表形式で起動

### StoreKit テスト

プレミアム（買い切り）の商品 ID は `com.azukid.AzBodyNote.plus`

**商品情報の管理**

通常の開発では `Configuration.storekit` をリポジトリに置かない。ローカル定義を有効にすると、StoreKit はそのファイルから商品情報を取得する。ローカルでの変更は App Store Connect に反映されず、国・地域別の価格や翻訳のずれを見落としやすいため、通常のテストには App Store Connect の登録情報を使う。

- 販売価格は App Store Connect で管理し、アプリには StoreKit の `product.displayPrice` をそのまま表示する
- 買い切り表記は商品名に含める。アプリの購入画面は `Localizable.xcstrings` を使うため、商品名や説明を変更したら App Store Connect の「表示名と説明」と全7言語で照合する

**購入・復元の確認**

- Xcode の共有スキームでは「Edit Scheme → Run → Options → StoreKit Configuration」を `None` にする
- 開発ビルドでは実機の Sandbox Apple アカウントで商品取得、現地通貨の価格表示、購入、復元を確認する
- リリース前は TestFlight でも購入と復元を確認する。Sandbox と TestFlight では実課金は発生しない
- オフラインでの確認や購入エラーの再現が必要なときだけ、個人用スキームで一時的にローカル定義を使う。確認後は `None` に戻し、設定ファイルはコミットしない

### 症状メモ設計（2.9.0）

**データ**
- `SymptomRecord`（SwiftData）は 1 レコード 1 症状。症状・直前の状況・対処は表示名ではなく ID で保存する（7 言語で集計キーが割れないように）
- 直前の状況・対処は複数持てるので、ID 配列を JSON 文字列（`sTriggerIDs` / `sMedicineIDs`）で持ち、`triggerIDs` / `medicineIDs` でアクセスする。1 件あたり各 10 個まで
- 症状の状態は3種類。継続中は `bOngoing = true`・`endAt = nil`、終息日時ありは `bOngoing = false`・`endAt` あり、終息日時不明は `bOngoing = false`・`endAt = nil` で表す
- 環境は `EnvironmentSnapshot` で測定記録と共通。0℃・0%・変化量 0 は有効値なので、値ではなく入力有無フラグ（`bTempSet` など）で判定する

**タグ（症状・直前の状況・対処）**
- 内蔵辞書 `SymptomCatalog` / `TriggerCatalog` / `MedicineCatalog`（症状・対処は10件、直前の状況は11件）は読み取り専用。利用者が選んだものだけがタグリスト（UserDefaults に JSON、`KVS_SettSymptomTags` / `KVS_SettTriggerTags` / `KVS_SettMedicineTags`）に入る
- ユーザー追加タグの ID は `u:<UUID>`。削除は非表示のみ（過去の記録が名前を参照するため）。並びは最終使用日時の降順（MRU）
- 種類ごとの分岐は `SymptomTagKind` の拡張（`tagList` / `displayName(of:)` / 辞書の引き先）に集約
- 辞書を変えたら `SymptomTagMigration.catalogVersion` を上げる。起動時に一度だけ、名前の引き先が無いタグの片付けと、辞書と同名の自作タグの統合を行う
- 直前の状況の「思い当たらない」は先頭の固定プリセットタグ。単独選択・名前変更不可・青色表示とし、空欄は未選択として扱う

**分析**
- 図表 ID は `AnalysisPanelID`（名前空間付き文字列で永続化）。追加した図表は `AnalysisLayout.normalize()` が既定ページの末尾へ補う
- 発症件数は発症日時で数える（`SymptomAnalysisRange.containsStart`）。日をまたいで終息しても 2 件にしない。数えるのは軽い以上（`1 < nSeverity`）で、程度「なし」と外部取り込みの「未指定」は数えない（発症カレンダーの円には最大程度として残す）
- 発症カレンダーは上部の期間に関係なく年・月・日でたどる
- 周期性は単一症状の発症間隔の中央値とばらつきから推定（4 件以上）

**書き出し・バックアップ**
- 記録一覧の書き出し（PDF・CSV・JSON）は一覧の絞り込み（種別・区分・症状）に従う。CSV は測定と症状を別の表にする
- 設定の「全記録をバックアップ」（`BackupFolder` に保存、`BackupPickerSheet` で復元するファイルを選ぶ。形式は `RecordsJSONIO`、schemaVersion 2）は症状・タグリストを含む。直前の状況は任意項目の追加なので版は上げていない

**スクリーンショット**
- `SnapshotSeed` が症状 22 件（直前の状況・対処・環境つき、環境は地名なしの手入力扱い）を投入する。分析3は上部と下へ送った位置の 2 カット

### 睡眠（起床時の補助データ）設計

**データ**
- `BodyRecord.dSleepStart`（nil = 未入力）と `nSleep_min`（0 = 未入力、-1 = 不眠、630 = 10時間超）。どちらも既定値付きの追加なので軽量マイグレーションで済む
- 入力・保存は区分 `cat01`（既定名「起床時」）に固定（`SleepEntry.dateOpt`）。保存時に区分が `cat01` 以外なら睡眠を消す
- `cat01` の名称は変更できる。設定の区分編集で、名称欄の下に「区分1（起床時）には、睡眠データを記録して分析ができます」と表示する
- 入力はプルダウンで30分刻み。入眠時刻は記録日時の18時間前〜記録日時（未入力時は8時間前を中央に表示）、睡眠時間は 10時間超・10時間〜30分・不眠（未入力時は6時間を中央に表示）
- ヘルスケアから取得した値は30分刻みにせず、そのまま保存する。プルダウンには取得値を選択肢として足して表示する（`SleepEntry.normalized` は範囲外を外すだけ）

**ヘルスケアから取得**
- 入力シート（`SleepEditSheet`）の「睡眠データを取得する」だけが読み取る。同期設定とは別に、押したときに `sleepAnalysis` の読み取り許可を求める。ヘルスケアへは書き込まない
- 範囲は記録日時の 18 時間前〜記録日時。範囲に重なるサンプルを取り、範囲外は切り詰める
- 自動取得（`AppSettings.sleepAutoFetch`、既定 OFF、端末ごとの設定でバックアップ対象外）が ON なら、区分1の新しい記録を開いたとき・区分1で日時を変えたとき・区分1に変えたときに取得する。見つからないときは何も出さず入力中の値を残す。スイッチは取得ボタンと1つのセルに置き、ON で値が入っていればボタンを隠す（空のときと取得できなかったときは出す）。説明はシートのヘルプ（`sleep.help`）にまとめる。取得だけの睡眠は新しい記録の「入力あり」に数えない
- 睡眠（段階不明・コア・深い・レム）の区間を合わせて二重計上を防ぎ、60 分以内の中断はまとめて 1 回の睡眠とする。最も長いものを採用（同じ長さなら新しい方）。`awake` は数えない
- 睡眠の区間が無いとき（iPhone のみなど）は `inBed` で代用
- 読み取り拒否と 0 件は区別できないので、見つからないときは許可の確認も促す
- 判定は `SleepSessionLogic`（HealthKit 非依存）にまとめ、`SleepSessionTests` で検証

**分析**
- 統計「血圧 × 入眠時刻」「血圧 × 睡眠時間」（`StatSection` 12・13）。`cat01` で睡眠と血圧の両方がある記録だけを使う。r は収縮期で計算
- 入眠時刻は正午より前を 24 時以降として扱い、日付をまたいでも横軸が連続するようにする

**書き出し**
- バックアップ JSON は `sleep: { start, minutes }`、無いときは null（キー無しの旧形式は既存値を保持）。schemaVersion は上げていない
- 記録一覧の CSV は、対象に睡眠の入力があるときだけ「入眠時刻」「睡眠時間」列を足す（睡眠時間は画面と同じ表記）。一覧の JSON は不眠を `sleepMinutes: 0`、10時間超を `sleepOver10Hours: true` で出す
- バックアップ JSON の minutes は保存値のまま（-1・630 も）書き、取り込みで元に戻す

### 測定時刻の通知

- 区分の編集画面で区分ごとに ON/OFF（`AppSettings.reminderDateOpts`、端末ごとの設定でバックアップ対象外）。ON にするとき通知の許可（表示のみ）を求め、拒否なら OFF に戻して設定アプリへ案内する
- 時刻は記録から推定した曜日×時の区分表（設定の分布表と同じ推定）で、その区分が曜日ごとに最初に現れる時刻に1回。推定が無い（未定）曜日は通知しない（時間帯指定で補わない）。毎週くり返しの `UNCalendarNotificationTrigger` を最大60件
- 表示だけで音・振動なし（`sound = nil`）。アプリを開いているときも音なしでバナー表示
- 起動・復帰時、記録の保存時、区分の設定画面を閉じたとき、通知を切り替えたときに作り直す（推定は記録で変わるため）
- 通知のタップは `AppDelegate`（`UNUserNotificationCenterDelegate`）で受け、`pendingReminderMeasurement` 経由で測定シート（複数回測定）を開く。起動時アクションより優先する
- 計算は `MeasurementReminder.firstSlots` にまとめ、`MeasurementReminderTests` で検証

### 区分推定アルゴリズム

新しい記録の区分は、すべて共通の区分判定 `AppSettings.resolvedDateOpt(for:)` で決める（測定シート・ダイアル式の初期値と日時変更・復帰時の取り直し・ヘルスケアからの取り込み）

- 過去3ヶ月の分布で、曜日・時刻（時）に該当する区分があればそれに決定する
- 無ければ（未定）時間帯指定（時間帯と区分の初期値）の区分に決定する
- 過去3ヶ月の分布は、直近90日の通常記録を同じ曜日・同じ時刻ごとに区分で数え、最も多い区分（同数なら最近使った区分）。未定義区分の記録は数えない（`DateOptEstimator.weeklyEstimates`）
- 分布は `AppSettings.dateOptDistribution` に保持し、区分を決めるたびに記録を読み直さない。作り直すのは、起動時・記録の保存時（`ModelContext.didSave`。追加・修正・削除・取り込みのすべて）・日付が変わった後の復帰時・区分の設定を変えたとき。直近3ヶ月の記録だけを読む
- 測定時刻の通知と「過去3ヶ月の分布」画面も、保持している分布をそのまま使う
- 以前あった「新しい記録の区分を推定する」スイッチは廃止（バックアップの値は読み込んでも使わない）

設定の「区分」画面では、同じ `DateOptEstimator` を使う「過去3ヶ月の分布」画面へ遷移できる（保持している分布を出すので計算待ちは無い）。横軸は曜日、縦軸は時刻、セルにはその曜日・時刻で選ばれる区分アイコンを表示する。時間帯指定（初期設定マトリックス）は同じ画面に常に表示する。分布表では未定のセルを空欄にする

区分の表示は `DateOptAppearance` として `UserDefaults` に保存する。日本語名は日本語だけを許可して4文字以内、英語名は英語だけを許可して8文字以内の省略名に制限する。アイコンは生活・睡眠・運動・測定を表すSF Symbols候補から選択し、色はグラフや一覧で識別しやすい固定パレットから選択する

### DataStore 設計

#### SwiftData ストアファイルの命名

SwiftData は `ModelConfiguration(name:)` に渡した名前で `<name>.store` というファイルを Application Support に作成する（`.sqlite` ではない）。

| 世代 | ストア名 | ファイル |
|---|---|---|
| v2.0（初代 SwiftData） | `"AzBodyNote"` | `AzBodyNote.store` |
| v2.1以降（現行） | `"Condition"` | `Condition.store` |

v2.0 で `ModelConfiguration("AzBodyNote")` を使っていたため、CoreData 時代の `AzBodyNote.sqlite` とは別に `AzBodyNote.store` が作成されていた。v2.1 でストア名を `"Condition"` に変更したことで、`AzBodyNote.store` → `Condition.store` へのリネームが必要になった。

#### ストア名決定ロジック（`ModelContainer+Setup.swift`）

起動時に Application Support の状態を見てストア名を決定する。`ModelContainer.shared` の初期化より前に `renameSwiftDataStoreIfNeeded()` を呼び、リネームできる場合は済ませておく。

```
(conditionExists, azBodyNoteExists, migrationDone) の組み合わせ

(true,  false, *)    → "Condition"（通常）
(false, false, *)    → "Condition"（新規インストール）
(false, true,  true) → AzBodyNote.store → Condition.store へリネーム試行
(true,  true,  true) → resolveConflict()：レコード有無で判定
default              → "Condition"（CoreData 移行前ユーザー等）
```

`resolveConflict()` では SQLite3 API で直接 `sqlite_master` を参照し、ユーザーデータテーブルにレコードがあるかを確認する。Condition が空で AzBodyNote にデータがある場合は Condition を `.empty` にアーカイブして AzBodyNote をリネームする。

---

### CoreData → SwiftData マイグレーション設計

#### 対象ユーザー

旧版（CoreData 時代、2012〜）から移行してきたユーザー。`AzBodyNote.sqlite` が Application Support または Documents に存在する。

#### フラグ

`UserDefaults` キー `"MigrationV2Done"`（`UDefKeys.migrationDone`）

- `false`（未設定）: 移行未実施または失敗
- `true`: 移行完了（`findOldStoreURL()` は検索をスキップする）

`migrationDone=true` のユーザーが持つ `AzBodyNote.sqlite` は SwiftData ストアではなくアーカイブ済みの CoreData ファイル（`.done` 拡張子）なので触らない。

#### 移行フロー（`MigrationService.swift`）

```
1. findOldStoreURL()
   └─ migrationDone=true → nil（スキップ）
   └─ migrationDone=false → AzBodyNote.sqlite を検索

2. repairWALIfNeeded()
   └─ -wal / -shm が存在しなければ空ファイルで補完（iCloud 復元対策）

3. fetchViaCoreData()  ← まず CoreData API で試みる
   └─ 失敗した場合 fetchViaSQLite() へフォールバック

4. insertRows()
   └─ 既存 SwiftData レコードの dateTime を Set で収集
   └─ 重複する dateTime はスキップ（再試行時・スキップ後入力分を保護）

5. 成功: archiveOldStore() → .sqlite を .done にリネーム
         migrationDone = true

6. 失敗: .sqlite はそのまま残す → 次回アップデートで自動再試行
```

#### SQLite 直接読み取りの列名規則

CoreData の SQLite 列名は `"Z" + attributeName.uppercased()`。

| CoreData 属性 | SQLite 列名 |
|---|---|
| `dateTime` | `ZDATETIME` |
| `nDateOpt` | `ZNDATEOPT` |
| `nBpHi_mmHg` | `ZNBPHI_MMHG` |
| `nSkMuscle_10p` | `ZNSKMUSCLE_10P` |

テーブル名: `ZE2RECORD`（entity 名 `E2record` → `"Z" + "E2RECORD"`）

#### ファイル変遷（CoreData 移行済みユーザーの典型例）

```
旧アプリ（CoreData）
  AzBodyNote.sqlite        ← CoreData 本体
  AzBodyNote.sqlite-shm
  AzBodyNote.sqlite-wal

v2.0（SwiftData 移行完了後）
  AzBodyNote.sqlite.done   ← CoreData アーカイブ（以後不変）
  AzBodyNote.store         ← SwiftData（ModelConfiguration("AzBodyNote")）
  AzBodyNote.store-shm
  AzBodyNote.store-wal
  migrationDone = true

v2.1（ストア名変更後、修正適用済み）
  AzBodyNote.sqlite.done   ← そのまま
  Condition.store          ← AzBodyNote.store をリネーム
  Condition.store-shm
  Condition.store-wal
  Condition.store.empty    ← 旧バージョンが作成した空ファイルのアーカイブ（あれば）
```

#### 「スキップして続行」の挙動

移行失敗時に「スキップして続行」を選択すると `phase = .done` になるが `migrationDone` は立てない。次回アップデートで `AzBodyNote.sqlite` が再検出され、自動的に移行が再試行される。スキップ後に入力したデータは `insertRows()` の重複チェックにより保護される。
