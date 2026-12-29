// SettingsKeys.swift
// UserDefaults キー定数（旧 Global.h の KVS_* 定数群）
// 既存ユーザーの設定を引き継ぐためキー名は旧コードと完全一致させること

import Foundation

enum SettingsKeys {
    // MARK: - グラフ設定
    static let settGraphs       = "KVS_SettGraphs"      // グラフパネル順序 (Data: [Int])
    static let settFieldHidden  = "KVS_SettFieldHidden" // 非表示フィールド rawValue 配列 ([Int])
    static let settGraphOneWid  = "KVS_SettGraphOneWid" // 1レコード幅
    static let settGraphBpMean  = "KVS_SettGraphBpMean" // 平均血圧表示
    static let settGraphBpPress = "KVS_SettGraphBpPress"// 脈圧表示
    static let settGraphBMITall = "KVS_SettGraphBMITall"// 身長(cm) for BMI
    static let settGraphBMI          = "KVS_SettGraphBMI"           // BMIグラフ表示
    static let settGraphWeightMA     = "KVS_SettGraphWeightMA"       // 体重移動平均
    static let settGraphWeightChange = "KVS_SettGraphWeightChange"   // 体重変化量
    static let settGraphBpLineMode    = "KVS_SettGraphBpLineMode"     // 血圧グラフ線モード
    static let settGraphBpHiddenDateOpts = "KVS_SettGraphBpHiddenDateOpts" // 血圧グラフで非表示にする区分 ([Int])
    static let settDialStyle         = "KVS_SettDialStyle"           // ダイアルスタイル (DialStyle.rawValue)
    static let settDialStyleForcedVersion = "KVS_DialStyleForcedVersion" // ダイアルスタイル強制移行版
    static let settDialTuning        = "KVS_SettDialTuning"          // ダイアル操作感度 (JSONデータ)
    static let settDialTuningMildMigrationVersion = "KVS_DialTuningMildMigrationVersion" // ダイアル操作感度の控えめ移行版

    // MARK: - 統計設定
    static let settStatType            = "KVS_SettStatType"           // 統計タイプ (0=Hi-Lo, 1=24H)
    static let settStatDays            = "KVS_SettStatDays"           // 集計日数
    static let settStatAvgShow         = "KVS_SettStatAvgShow"        // 平均±標準偏差表示
    static let settStatTimeLine        = "KVS_SettStatTimeLine"       // 時系列線表示
    static let settStat24HLine         = "KVS_SettStat24H_Line"       // 24H線表示
    static let settStatSections        = "KVS_SettStatSections"       // 統計セクション順序 ([Int])
    static let settStatHiddenSections  = "KVS_SettStatHiddenSections" // 非表示統計セクション ([Int])
    static let settStatBpDistributionHiddenDateOpts = "KVS_SettStatBpDistributionHiddenDateOpts" // 血圧分布で非表示にする区分 ([Int])
    static let settGraphDisplayOrder   = "KVS_SettGraphDisplayOrder"  // グラフ専用パネル順序 ([Int])
    static let settGraphHiddenPanels   = "KVS_SettGraphHiddenPanels"  // グラフ専用非表示パネル ([Int])
    static let settGraphHeightOverrides = "KVS_SettGraphHeightOverrides" // グラフ別追加高さ (JSON {kindRaw: extraHeight CGFloat})
    static let settStatHeightOverrides  = "KVS_SettStatHeightOverrides"  // 統計図別追加高さ (JSON {sectionRaw: extraHeight CGFloat})
    static let settAnalysisLayout       = "KVS_SettAnalysisLayout"       // 3分析ページの配置・表示・期間 (JSONデータ)
    static let settAnalysisSymptomFilters = "KVS_SettAnalysisSymptomFilters" // 症状パネル別の絞り込み ([String: String])
    static let settAnalysisSymptomSelectionSync = "KVS_SettAnalysisSymptomSelectionSync" // 症状パネルの選択を同期する

    // MARK: - 機能切替
    static let bGoal            = "KVS_bGoal"           // 目標値機能
    // MARK: - 日付オプション時刻（前後2時間で自動判定）
    static let dateOptWakeHour  = "KVS_DateOptWake_HOUR"
    static let dateOptRestHour  = "KVS_DateOptRest_HOUR"
    static let dateOptDownHour  = "KVS_DateOptDown_HOUR"
    static let dateOptSleepHour = "KVS_DateOptSleep_HOUR"
    /// 時刻→区分マトリックス ([Int] 24要素, -1=未割当=.restにフォールバック)
    static let settDateOptHourMap = "KVS_SettDateOptHourMap"
    static let settDateOptAppearances = "KVS_SettDateOptAppearances" // 区分の名称・アイコン・色 (JSONデータ)
    static let settDateOptDisplayOrder = "KVS_SettDateOptDisplayOrder" // 区分の表示順序 ([Int] rawValue 配列、内部 index とは独立)

    // MARK: - 症状メモ
    static let settSymptomTags   = "KVS_SettSymptomTags"   // 症状タグリスト (JSONデータ)
    static let settMedicineTags  = "KVS_SettMedicineTags"  // 薬タグリスト (JSONデータ)
    static let settTriggerTags   = "KVS_SettTriggerTags"   // 直前の状況タグリスト (JSONデータ)
    static let settRecordDomain  = "KVS_SettRecordDomain"  // 記録一覧の絞り込み (RecordDomain.rawValue)

    // MARK: - 目標値
    static let goalBpHi      = "Goal_nBpHi_mmHg"
    static let goalBpLo      = "Goal_nBpLo_mmHg"
    static let goalPulse     = "Goal_nPulse_bpm"
    static let goalWeight    = "Goal_nWeight_10Kg"
    static let goalTemp      = "Goal_nTemp_10c"
    static let goalBodyFat   = "Goal_nBodyFat_10p"
    static let goalSkMuscle  = "Goal_nSkMuscle_10p"
    static let goalBpPp      = "Goal_nBpPp_mmHg"
    static let goalBMI       = "Goal_nBMI_10"

    // MARK: - 購入状態
    static let unlockProductID = "com.azukid.AzBodyNote.Unlock"

    static let migratableKeys: [String] = [
        settGraphs,
        settFieldHidden,
        settGraphOneWid,
        settGraphBpMean,
        settGraphBpPress,
        settGraphBMITall,
        settGraphBMI,
        settGraphWeightMA,
        settGraphWeightChange,
        settGraphBpLineMode,
        settGraphBpHiddenDateOpts,
        settDialStyle,
        settDialStyleForcedVersion,
        settDialTuning,
        settDialTuningMildMigrationVersion,
        settStatType,
        settStatDays,
        settStatAvgShow,
        settStatTimeLine,
        settStat24HLine,
        settStatSections,
        settStatHiddenSections,
        settStatBpDistributionHiddenDateOpts,
        settGraphDisplayOrder,
        settGraphHiddenPanels,
        settAnalysisLayout,
        settAnalysisSymptomFilters,
        settAnalysisSymptomSelectionSync,
        bGoal,
        dateOptWakeHour,
        dateOptRestHour,
        dateOptDownHour,
        dateOptSleepHour,
        settDateOptHourMap,
        settDateOptAppearances,
        settDateOptDisplayOrder,
        goalBpHi,
        goalBpLo,
        goalPulse,
        goalWeight,
        goalTemp,
        goalBodyFat,
        goalSkMuscle,
        goalBpPp,
        goalBMI,
        unlockProductID,
    ]
}

enum UDefKeys {
    // MARK: - UserDefaults（デバイス個別設定）
    static let migrationDone = "MigrationV2Done"    // CoreData→SwiftData移行完了フラグ

    // MARK: - HealthKit（デバイス個別設定）
    static let hkEnabled        = "UDEF_HKEnabled"
    static let hkDirection      = "UDEF_HKDirection"       // HKSyncDirection.rawValue
    static let hkDisabledByDemo = "UDEF_HKDisabledByDemo"  // Demo生成後は再有効化不可
    static let hkLastAutoImportAt = "UDEF_HKLastAutoImportAt" // 自動同期の最終実行日時
    static let hkPendingDeletionDates = "UDEF_HKPendingDeletionDates" // HealthKit 削除待ちの日時（秒）一覧。成功まで再試行する

    // MARK: - 表示と入力の設定
    static let appearanceMode   = "UDEF_AppearanceMode"    // 外観モード rawValue
    static let fontScale        = "UDEF_FontScale"          // 文字サイズ rawValue
    static let settingsMigratedFromKVS = "UDEF_SettingsMigratedFromKVS" // 旧KVS設定の移行済みフラグ
    static let openNewRecordOnForeground = "UDEF_OpenNewRecordOnForeground" // 旧：フォアグランド復帰時に新しい記録を開く（launchActionへ移行済み）
    static let launchAction              = "UDEF_LaunchAction"              // 起動時に開く画面 LaunchAction.rawValue
    static let mergeWindowMinutes        = "UDEF_MergeWindowMinutes"        // 記録をまとめる時間（分）0=しない
    static let mergeDefaultAction        = "UDEF_MergeDefaultAction"        // 衝突解決の初期選択 ConflictAction.rawValue
    static let useDialRecordEntry        = "UDEF_UseDialRecordEntry"        // 新しい記録（ダイアル式）を使う（新規は OFF・既存の利用者は ON）
    static let usagePlanChoice           = "UDEF_UsagePlanChoice"           // 無料の利用プラン UsagePlan.rawValue（購入状態は保存しない）
    static let visitReportName           = "UDEF_VisitReportName"           // 通院用レポートの氏名
    static let visitReportMemo           = "UDEF_VisitReportMemo"           // 通院用レポートの「医師に伝えたいこと」
    static let comparisonBasis           = "UDEF_ComparisonBasis"           // 期間比較の相手 ComparisonBasis.rawValue
    static let comparisonSplitDate       = "UDEF_ComparisonSplitDate"       // 期間比較の区切りの日（1970年からの秒数）
    static let prunesAfterBackup         = "UDEF_PrunesAfterBackup"         // バックアップ後に直近5年分へ整理する
    static let externalBackupFolder      = "UDEF_ExternalBackupFolder"      // 外の保存先 ExternalBackupFolder.Selection（端末ごと）
    static let debugPremium              = "UDEF_DebugPremium"              // DEBUG 専用：プレミアム扱いにする
    static let lastSwitchedToDial        = "UDEF_LastSwitchedToDial"        // 新しい測定で最後に切り替えた方式がダイアル式か（未切り替えなら値なし・端末ごと）
    static let sleepAutoFetch            = "UDEF_SleepAutoFetch"            // 起床時の睡眠をヘルスケアから自動取得する（既定 OFF）
    static let reminderDateOpts          = "UDEF_ReminderDateOpts"          // 測定時刻を通知する区分 DateOpt.rawValue の一覧
}
