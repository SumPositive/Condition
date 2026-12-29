// EnvironmentEditViewModel.swift
// 環境シート（天候・室内・端末気圧）の入力状態。測定・症状で共用する

import Foundation
import SwiftUI

@Observable
@MainActor
final class EnvironmentEditViewModel {

    /// 環境を記録する対象の日時。自動取得を許可する時間帯の判定に使う
    let recordDate: Date

    /// 現在との差がこの時間未満なら環境データを自動取得できる
    private static let automaticFetchRange: TimeInterval = 3 * 60 * 60

    // MARK: - 屋外（取得値。手で直すこともできる）
    var tempText: String      { didSet { markEdited(&tempEdited, oldValue, tempText) } }
    var humidityText: String  { didSet { markEdited(&humidityEdited, oldValue, humidityText) } }
    var pressureText: String  { didSet { markEdited(&pressureEdited, oldValue, pressureText) } }
    var place: String

    // MARK: - 室内（外気を上書きしない）
    var indoorTempText: String
    var indoorHumidityText: String

    // MARK: - 端末の気圧計
    private(set) var devicePressure_10hpa: Int

    // MARK: - 取得元・観測所
    private(set) var source: SymptomWeatherSource
    private(set) var stationID: String
    private(set) var stationName: String = ""
    private(set) var pressureStationID: String
    private(set) var pressureStationName: String = ""
    private(set) var pressureDistanceKm: Double?
    private(set) var pressureDelta24h_10hpa: Int?
    private(set) var weatherSymbol: String
    private(set) var sourceURL: String = ""
    /// 観測値の時刻。取得したときだけ入る
    private(set) var observedAt: Date? = nil

    private(set) var tempEdited: Bool
    private(set) var humidityEdited: Bool
    private(set) var pressureEdited: Bool

    // MARK: - 表示状態
    var isFetching = false
    private(set) var isFetchingDevicePressure = false
    var errorMessage: String?

    /// 取得結果を流し込んでいる間は「手で触った」と見なさない
    private var isApplyingFetched = false
    private var isLoading = true

    /// 利用プランの取得元。テストでは端末の購入状態や検証用の切り替えに左右されないものを渡す
    private let planStore: UsagePlanStore

    init(snapshot: EnvironmentSnapshot, recordDate: Date, planStore: UsagePlanStore = .shared) {
        self.recordDate = recordDate
        self.planStore = planStore
        // 0℃・0% も有効値なので、値ではなく入力有無フラグで空欄かを決める
        tempText = Self.decimalText(snapshot.temp_10c, scale: 1, isSet: snapshot.isTempSet)
        humidityText = snapshot.isHumiditySet ? "\(snapshot.humidity_p)" : ""
        // 気圧は物理的に0にならないので値で判定してよい
        pressureText = Self.decimalText(snapshot.pressure_10hpa, scale: 1, isSet: snapshot.pressure_10hpa > 0)
        place = snapshot.place
        indoorTempText = snapshot.isIndoorTempSet
            ? Self.decimalText(snapshot.indoorTemp_10c, scale: 1, isSet: true) : ""
        indoorHumidityText = snapshot.isIndoorHumiditySet ? "\(snapshot.indoorHumidity_p)" : ""
        devicePressure_10hpa = snapshot.devicePressure_10hpa
        source = snapshot.source
        stationID = snapshot.stationID
        pressureStationID = snapshot.pressureStationID
        pressureDistanceKm = snapshot.pressureStationDistance_10km > 0
            ? Double(snapshot.pressureStationDistance_10km) / 10 : nil
        // 変化量0（気圧が動かなかった）と計算不可を取り違えない
        pressureDelta24h_10hpa = snapshot.isPressureDelta24hSet
            ? snapshot.pressureDelta24h_10hpa : nil
        sourceURL = snapshot.sourceURL
        observedAt = snapshot.observedAt
        weatherSymbol = snapshot.weatherSymbol
        tempEdited = snapshot.isTempEdited
        humidityEdited = snapshot.isHumidityEdited
        pressureEdited = snapshot.isPressureEdited
        isLoading = false
    }

    private func markEdited(_ flag: inout Bool, _ oldValue: String, _ newValue: String) {
        guard !isLoading, !isApplyingFetched, oldValue != newValue else { return }
        flag = true
    }

    // MARK: - 取得

    /// 記録日時と現在の差が3時間未満かを返す
    static func isWithinAutomaticFetchRange(
        _ recordDate: Date,
        now: Date = Date()
    ) -> Bool {
        abs(now.timeIntervalSince(recordDate)) < automaticFetchRange
    }

    /// 気象と端末気圧を自動取得できる時間帯か
    var canAutomaticallyFetch: Bool {
        Self.isWithinAutomaticFetchRange(recordDate)
    }

    /// 日本国内らしいか。気象庁アメダスは国内だけなので、押す前に端末の地域とタイムゾーンで推定する。
    /// 旅行中などで外れても、取得時の「国外のようです」の案内に落ちるだけで困らない
    static var isLikelyInJapan: Bool {
        Locale.current.region?.identifier == "JP" || TimeZone.current.identifier == "Asia/Tokyo"
    }

    /// 気象データの自動取得を出すか（国外では出さず、端末気圧と手入力にする）
    var offersWeatherFetch: Bool { Self.isLikelyInJapan }

    var canFetchJMA: Bool {
        offersWeatherFetch && canAutomaticallyFetch && JMAWeatherService.isWithinAvailableRange(recordDate)
    }

    /// 対応端末かつ自動取得できる時間帯なら端末気圧を測れる
    var canFetchDevicePressure: Bool {
        canAutomaticallyFetch && DevicePressureService.isAvailable
    }

    /// - Returns: 気象データを取得できたか。広告視聴ぶんを使い切るかの判定に使う
    @discardableResult
    func fetchFromJMA() async -> Bool {
        guard !isFetching else { return false }
        isFetching = true
        errorMessage = nil
        defer { isFetching = false }

        // 時間外は気象庁の公開期間エラーと区別して手入力を案内する
        guard canAutomaticallyFetch else {
            errorMessage = String(localized: "environment.help.manualOnly")
            return false
        }
        guard JMAWeatherService.isWithinAvailableRange(recordDate) else {
            errorMessage = JMAWeatherError.outOfRange.errorDescription
            return false
        }
        do {
            let location = try await WeatherLocationService.shared.currentLocation()
            let observation = try await JMAWeatherService.shared.observation(
                at: recordDate, coordinate: location.coordinate
            )
            let placeName = await WeatherLocationService.shared.placeName(for: location)
            apply(observation, placeName: placeName)
            // 成功したときだけ記録する。失敗を数えると、通信が悪いだけで
            // 次の取得に広告が要る状態になってしまう
            lastFetchAt = Date()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func apply(_ observation: JMAObservation, placeName: String) {
        isApplyingFetched = true
        defer { isApplyingFetched = false }

        // 手で直した項目は上書きしない
        if !tempEdited, let temp = observation.temp_10c {
            tempText = Self.decimalText(temp, scale: 1, isSet: true)
        }
        if !humidityEdited, let humidity = observation.humidity_p {
            humidityText = "\(humidity)"
        }
        if !pressureEdited, let pressure = observation.pressure_10hpa {
            pressureText = Self.decimalText(pressure, scale: 1, isSet: true)
            pressureDelta24h_10hpa = observation.pressureDelta24h_10hpa
        }
        stationID = observation.stationID
        stationName = observation.stationName
        sourceURL = observation.sourceURL
        observedAt = observation.observedAt
        pressureStationID = observation.pressureStationID
        pressureStationName = observation.pressureStationName
        pressureDistanceKm = observation.pressureDistanceKm
        if !placeName.isEmpty { place = placeName }
        source = .jma
    }

    /// 屋外の気象データと端末気圧をまとめて取る。
    ///
    /// 1つのボタンから呼ぶので、取れないものは黙って飛ばす。
    /// 端末気圧は「今」しか測れず（気圧計は過去に遡れない）、
    /// 過去日時の記録では気象データだけが入る
    // MARK: - 取得の間隔制限

    /// 最後に気象データの取得に成功した時刻（端末ローカル）
    private static let lastFetchKey = "UDEF_LastWeatherFetchAt"

    /// 前回の取得成功から1時間の間は、続けて取るのに広告の視聴を求める（広告なしのプランでは待つ）。
    /// 無料で何度も叩ける状態にしておくと、気象庁への負荷も収益機会も損なうため。
    /// アメダスの更新自体が10分間隔なので、1時間あれば値は必ず変わっている
    private static let fetchFreeInterval: TimeInterval = 3600

    private var lastFetchAt: Date? {
        get { UserDefaults.standard.object(forKey: Self.lastFetchKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: Self.lastFetchKey) }
    }

    /// 気象データを今取得できるか。利用プランで変わる
    enum WeatherGate: Equatable {
        /// そのまま取得できる
        case open
        /// 動画広告を見れば取得できる（広告付き）
        case needsAd
        /// この時刻になれば取得できる（広告なし。広告を出さない代わりに待つ）
        case waiting(until: Date)
    }

    /// 初回と、前回の成功から1時間が過ぎていれば、どのプランでもそのまま取得できる。
    /// プレミアムはいつでも取得できる（同じ値の取り直しは JMAWeatherService が抑える）
    static func weatherGate(plan: UsagePlan, lastFetchAt: Date?, now: Date = Date()) -> WeatherGate {
        guard plan != .plus, let lastFetchAt else { return .open }
        let next = lastFetchAt.addingTimeInterval(fetchFreeInterval)
        guard now < next else { return .open }
        return plan == .advertising ? .needsAd : .waiting(until: next)
    }

    var weatherGate: WeatherGate {
        // 制限は気象データの取得に対するもの。端末の気圧計だけなら掛けない。
        // 広告を見たあと取得に失敗した場合も、成功するまでは見直しを求めない
        if !offersWeatherFetch || hasWatchedAd { return .open }
        return Self.weatherGate(plan: planStore.plan, lastFetchAt: lastFetchAt)
    }

    var needsAdToFetch: Bool { weatherGate == .needsAd }

    /// 気象データの取得を待つ必要があるとき、取得できるようになる時刻
    var weatherWaitingUntil: Date? {
        guard canFetchJMA, case .waiting(let date) = weatherGate else { return nil }
        return date
    }

    /// 今ボタンを押して気象データが取れるか。待ち時間中は端末の気圧だけを測る
    var fetchesWeatherNow: Bool { offersWeatherFetch && weatherWaitingUntil == nil }

    /// 広告の視聴が済んだ扱いにする。シートを閉じるまで有効。
    /// 視聴1回で取得の成功1回ぶん。通信失敗などで取れなかったときは使い切らず、
    /// 再試行で広告をもう一度見せない（クレジットとしてシートの外へは持ち越さない）
    private var hasWatchedAd = false

    func grantAdReward() {
        hasWatchedAd = true
    }

    func fetchAll() async {
        // 広告の表示中に時間外へ変わった場合も自動取得しない
        guard canAutomaticallyFetch else {
            errorMessage = String(localized: "environment.help.manualOnly")
            return
        }
        // 広告を1回見たぶんは、気象データの取得に成功した時点で使い切る
        if fetchesWeatherNow, await fetchFromJMA() {
            hasWatchedAd = false
        }
        // 気象データ側でエラーが出ていても端末気圧は独立して測れるので続ける
        if canFetchDevicePressure {
            let weatherError = errorMessage
            await fetchDevicePressure()
            // 端末気圧が成功しても、先に出た気象データのエラーは消さない
            if errorMessage == nil { errorMessage = weatherError }
        }
    }

    /// まとめて取得できるものが1つでもあるか
    var canFetchAny: Bool { (canFetchJMA && fetchesWeatherNow) || canFetchDevicePressure }

    func fetchDevicePressure() async {
        guard !isFetchingDevicePressure else { return }
        isFetchingDevicePressure = true
        errorMessage = nil
        defer { isFetchingDevicePressure = false }
        // 時間外は端末の現在値を過去や未来の記録へ入れない
        guard canAutomaticallyFetch else {
            errorMessage = String(localized: "environment.help.manualOnly")
            return
        }
        do {
            devicePressure_10hpa = try await DevicePressureService.currentPressure_10hpa()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - 結果

    /// 入力内容をスナップショットに戻す
    func snapshot() -> EnvironmentSnapshot {
        var result = EnvironmentSnapshot()
        let temp = Self.scaledInt(tempText, scale: 1, SymptomLimits.tempRange_10c)
        let humidity = Int(humidityText.trimmingCharacters(in: .whitespaces))
        let pressure = Self.scaledInt(pressureText, scale: 1, SymptomLimits.pressureRange_10hpa)
        let indoorTemp = Self.scaledInt(indoorTempText, scale: 1, SymptomLimits.tempRange_10c)
        let indoorHumidity = Int(indoorHumidityText.trimmingCharacters(in: .whitespaces))
        let trimmedPlace = place.trimmingCharacters(in: .whitespacesAndNewlines)

        result.temp_10c = Self.clamped(temp, SymptomLimits.tempRange_10c)
        result.isTempSet = temp != nil
        result.humidity_p = Self.clamped(humidity, SymptomLimits.humidityRange_p)
        result.isHumiditySet = humidity != nil
        result.pressure_10hpa = Self.clamped(pressure, SymptomLimits.pressureRange_10hpa)
        result.place = String(trimmedPlace.prefix(SymptomLimits.weatherPlaceMaxLength))
        result.weatherSymbol = weatherSymbol
        result.devicePressure_10hpa = devicePressure_10hpa

        result.isIndoorTempSet = indoorTemp != nil
        result.indoorTemp_10c = Self.clamped(indoorTemp, SymptomLimits.tempRange_10c)
        result.isIndoorHumiditySet = indoorHumidity != nil
        result.indoorHumidity_p = Self.clamped(indoorHumidity, SymptomLimits.humidityRange_p)

        result.isTempEdited = tempEdited
        result.isHumidityEdited = humidityEdited
        result.isPressureEdited = pressureEdited

        // 気圧を手で直したら観測所由来の24時間変化量は意味を失う
        if pressureEdited {
            result.pressureDelta24h_10hpa = 0
            result.isPressureDelta24hSet = false
            result.pressureStationID = ""
            result.pressureStationDistance_10km = 0
            result.sourceURL = ""
        } else {
            result.pressureDelta24h_10hpa = Self.clamped(
                pressureDelta24h_10hpa, SymptomLimits.pressureDeltaRange_10hpa
            )
            result.isPressureDelta24hSet = pressureDelta24h_10hpa != nil
            result.pressureStationID = pressureStationID
            // 取り込んだ極端な距離でも Int 変換でクラッシュしないよう範囲へ収める
            result.pressureStationDistance_10km = pressureDistanceKm
                .flatMap { SymptomLimits.clampedScaled($0, scale: 1, SymptomLimits.pressureStationDistanceRange_10km) } ?? 0
            result.sourceURL = sourceURL
        }
        result.stationID = (tempEdited && humidityEdited) ? "" : stationID
        // 観測所の値を全部手で直したら、観測時刻も残さない（出典と食い違うため）
        result.observedAt = (tempEdited && humidityEdited) ? nil : observedAt

        let hasOutdoor = temp != nil || humidity != nil || pressure != nil || !trimmedPlace.isEmpty
        let allEdited = tempEdited && humidityEdited && pressureEdited
        if !hasOutdoor {
            result.source = .none
        } else {
            result.source = (source == .jma && !allEdited) ? .jma : .manual
        }
        return result
    }

    // MARK: - 数値の入出力

    /// 空欄にするかは isSet だけで決める。0℃ は有効値なので、値が0でも "0.0" と表示する
    /// （値で判定すると、開き直して閉じただけで0℃が未入力に上書きされる）
    private static func decimalText(_ value: Int, scale: Int, isSet: Bool) -> String {
        guard isSet else { return "" }
        return String(format: "%.\(scale)f", Double(value) / pow(10, Double(scale)))
    }

    /// 貼り付けで "1e308" のような値が入っても Int 変換でクラッシュしないよう、範囲へ収めて返す
    private static func scaledInt(_ text: String, scale: Int, _ range: (min: Int, max: Int)) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, let value = Double(trimmed) else { return nil }
        return SymptomLimits.clampedScaled(value, scale: scale, range)
    }

    private static func clamped(_ value: Int?, _ range: (min: Int, max: Int)) -> Int {
        guard let value else { return 0 }
        return min(max(value, range.min), range.max)
    }
}
