# CLAUDE.md

Condition（体調メモ）iOS アプリのリポジトリで作業するときの手引き。
機能一覧・リリース履歴・データストア／移行の設計は `README.md`、症状メモ・環境・分析の設計は `DESIGN.md` を正とする（ここでは繰り返さない）。

## アプリの概要

- 血圧・心拍数・体温・体重などの測定と、症状メモ（発症〜終息・環境・直前の状況・対処）を記録して分析する iOS アプリ
- 2012 年公開の旧 Core Data 版（ストア名 `AzBodyNote`）を 2026 年に SwiftUI / SwiftData で再構築した
- App Store の公開名は言語ごとに違う（日本語: 体調メモ、英語: Vitalin、韓国語: 바이탈로그、繁体字中国語: 體徵記錄）。コード・データストア名は `Condition` を正とする
- iOS 18.0+、Swift 6、`MARKETING_VERSION` は Xcode プロジェクトで管理
- 依存（SPM）: [AZDial](https://github.com/SumPositive/AZDial)、Firebase（Analytics / Crashlytics）、Google Mobile Ads

## 守ること

- **Xcode プロジェクトは `Condition.xcodeproj` を正とする**。XcodeGen は使わない。`xcodegen generate` を実行しない（`AGENTS.md`）。ファイル追加・ターゲット・Build Settings・パッケージは `project.pbxproj` に直接反映する
- **ビルド・テストはユーザーが行う**。`xcodebuild` や `fastlane` は依頼がない限り走らせない
- **コミットはユーザーが行う**
- 機能を変えたら `README.md`（機能・リリース履歴の行）や `DESIGN.md` の該当節も更新する
- 秘密情報: `fastlane/*.p8`・`fastlane/.env` は `.gitignore` 済み。中身を出力・共有しない

## 構成

```text
Condition/
├── ConditionApp.swift   — エントリ。Firebase 初期化 → ストア名リネーム → 移行 → ContentView。
│                          新規記録・複数回測定・症状の3シートはここ（ルート）で呈示する
├── ContentView.swift    — ルートの TabView（記録一覧＋分析1〜3）、起動時アクション
├── Components/Common/   — 共通 UI（AZPicker, AZMemoEditor, EnvNumpadField, ValueFormatter など）
├── Core/
│   ├── Models/          — SwiftData @Model（BodyRecord, SymptomRecord）、SymptomCatalog、
│   │                      EnvironmentSnapshot、AnalysisLayout、HealthStandards、AppConstants（AppDateCalendar）
│   ├── DataStore/       — ModelContainer+Setup（ストア名決定）、MigrationService（Core Data→SwiftData）、
│   │                      SymptomTagMigration、SnapshotSeed（スクショ用サンプル）
│   ├── Services/        — HealthKitService, RecordsJSONIO, JMAWeatherService（気象庁アメダス）,
│   │                      WeatherLocationService, DevicePressureService, PDFPanelExporter, AppAnalytics
│   └── Settings/        — AppSettings（@Observable シングルトン。UserDefaults を集約）、SettingsKeys、
│                          SymptomTagStore、UsagePlanStore
├── Features/            — RecordList / RecordEdit / SymptomEdit / Environment / Graph（AnalysisPageView）/
│                          Statistics / Settings（AdMob・同意管理を含む）
└── Resources/           — Localizable.xcstrings / InfoPlist.xcstrings、Info.plist、entitlements、Assets
ConditionTests/          — Swift Testing（@Suite / @Test / #expect）
ConditionUITests/        — fastlane snapshot 用の撮影テスト（testTakeScreenshots）
Scripts/                 — AppIcon-source.svg、StoreScreenshots/compose.swift（App Store 用の合成）
fastlane/                — メタデータ（ja / en-US / ko / zh-Hant）・スクショ撮影と配信
Condition_Note.txt       — 作業依頼のメモ・レビューへの返信の下書き（ユーザーのメモ。コードの仕様書ではない）
```

大きいファイル（2,000 行超）: `SettingsView`、`AnalysisPageView`、`StatisticsView`、`RecordListView`、`GraphView`。編集前に該当箇所を検索して読む。

## 設計上の要点

- **状態**: 画面をまたぐ状態（シートの表示フラグ・設定値）は `AppSettings.shared` に置く。シートの表示は `settings.showNewRecordSheet` / `showMeasurementAvgSheet` / `showSymptomSheet` で行い、どのタブからでも開ける
- **データストア**: ストアのファイル名決定・旧 `AzBodyNote` からのリネーム・移行失敗時の「スキップして続行」の挙動は `README.md` の「DataStore 設計」「CoreData → SwiftData マイグレーション設計」を読んでから触る。既存ユーザーのデータを消す変更は特に慎重に
- **暦**: 記録・集計・書き出しの暦は西暦に固定（`AppDateCalendar.gregorian` / `.locale`）。`Calendar.current` を直接使わない。週の開始曜日だけ端末設定に従う（`DESIGN.md` 1.1）
- **SwiftData の #Predicate** は @Model の static を参照できないので、定数は `AppConstants.swift` 側に置く
- **既存ユーザーへの配慮**: 新しい既定値を入れるときは「既存利用者は旧挙動のまま・新規は新既定」とすることが多い（例: 区分の既定、ダイアル式の表示）。リリース履歴に前例がある
- **広告**: 利用プランが「広告付き」のときだけ出す（`UsagePlanStore.showsAds`、`DESIGN.md` 15 章）。起動時のシート表示を待ってから同意確認 → `MobileAds.start()`。広告はヘッダー部のバナーのみ。バナーの上下の余白は広めにとる（誤タップ対策）
- **ローカライズ**: 文字列は String Catalog（ソース言語 ja）のキー（例 `"tab.records"`）で参照する。4言語（ja / en / ko / zh-Hant）すべてに訳を入れる
- **ヘルプ文の文体**: 1文1段落・段落末に句点なし・空行で区切る。多言語でも同じ形
- **シートの閉じるボタン**: 左上に `chevron.down`（共有シート・Safari は除く）
- **プルダウン**（`AZPicker` など）に下向きの chevron を付けない

## テスト

- `ConditionTests` は Swift Testing。`@testable import Condition`
- `ConditionUITests` はスクショ撮影用。スキームでは `skipped = "NO"` にしておく（Xcode 27 ではスキップにすると `-only-testing` で撮影が始まらない）

## スクリーンショット（fastlane）と DEBUG フック

- `-FASTLANE_SNAPSHOT YES` のとき（DEBUG のみ）: in-memory ストアに切り替え、`SnapshotSeed` でサンプル（測定60日分＋症状）を入れ、移行をスキップし、広告を出さない。`-SNAPSHOT_FONT_SCALE` で文字サイズを固定できる（iPad は `large`）
- タブは `.accessibilityIdentifier("tab.records" / "tab.graph" / "tab.statistics" …)` で UITest から操作する。タブの作りを変えるときはこの識別子を残す
- レーン: `fastlane screenshots`（撮影＋合成。約25分）→ `fastlane upload_screenshots`（`screenshots_store` の48枚を送る。審査提出はしない）。メタデータは `preview_metadata` / `upload_metadata`
- `Snapfile` は `derived_data_path` なし・`concurrent_simulators(false)` のまま（変えるとシミュレータのクローン起動が拒否されて失敗する）
- 撮り直したら azukid.com 側の取扱説明の画像も作り直す（`tools/condition_shots.py`）

## 関連

- 取扱説明: `../azukid.com/docs/{jp,en,ko,zh-Hant}/sumpo/Condition/`
- アプリアイコン: `Scripts/AppIcon-source.svg` を正とし、`rsvg-convert -w 1024 -h 1024` で `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon1024.png` に書き出す（アルファなし）
