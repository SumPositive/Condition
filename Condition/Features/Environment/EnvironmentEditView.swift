// EnvironmentEditView.swift
// 環境シート（室内・天候）。測定記録と症状記録の両方から開く

import SwiftUI
import UIKit

struct EnvironmentEditView: View {

    /// 編集を終えた結果を返す。キャンセル時は呼ばない
    let onDone: (EnvironmentSnapshot) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var vm: EnvironmentEditViewModel
    /// リワード広告。シートを開いた時点で読み込んでおく
    @StateObject private var adLoader = RewardedAdLoader()
    @Bindable private var settings = AppSettings.shared
    /// 内容に合わせたシートの高さ（ナビバーと下部セーフエリアを含む）
    @State private var sheetHeight: CGFloat = 560

    init(
        snapshot: EnvironmentSnapshot,
        recordDate: Date,
        onDone: @escaping (EnvironmentSnapshot) -> Void
    ) {
        self.onDone = onDone
        _vm = State(initialValue: EnvironmentEditViewModel(
            snapshot: snapshot, recordDate: recordDate
        ))
    }

    var body: some View {
        NavigationStack {
            Form {
                // 体に直接影響する、いま居るところの値を先に置く
                indoorSection
                outdoorSection
            }
            // 中身の高さ＋上下の余白（ナビバー・セーフエリア）をシートの高さにする。
            // 取得ボタンや端末気圧の有無、取得後の表示で行数が変わっても追従する
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                // 中身が並ぶ前の余白だけの高さは使わない。使うと、本来の高さが初期値と同じとき低いまま戻らない
                guard 0 < geometry.contentSize.height else { return 0 }
                return geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom
            } action: { _, height in
                if 0 < height { sheetHeight = height }
            }
            // これより大きいと1行に数文字しか入らず、かえって読みにくい（症状シートと同じ上限）
            .dynamicTypeSize(...DynamicTypeSize.accessibility3)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 4) {
                        // 環境ボタンと共通のアイコンで表示する
                        Image(systemName: "thermometer.sun")
                        Text("environment.title")
                    }
                    .font(.headline)
                    // シートのタイトルは通常のラベル色にする（他のシートと揃える）
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("environment.title"))
                }
                ToolbarItem(placement: .topBarLeading) {
                    // 下向き矢印はシートを下へ閉じる操作と向きが一致する。
                    // 入力は閉じた時点で反映されるので確定/破棄の二択にしない
                    // （症状・対処シートと同じ作法）。
                    // 破棄したいときは、呼び出し元の症状シートでキャンセルする。
                    // 反映は onDisappear に任せ、スワイプで閉じた場合と揃える
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel(Text("action.close"))
                }
            }
        }
        // 下の記録画面と同じ灰色だと、どちらを操作しているのか分からなくなる。
        // 天候のシートなので青緑を淡く混ぜ、症状(青)・対処(橙)とも区別する
        .presentationBackground(Color.azTintedSheetBackground(.systemTeal))
        // 中身に合わせた高さで開く（収まらないときは画面の高さまで）
        .presentationDetents([.height(sheetHeight)])
        // 閉じ方によらず入力を反映する（閉じるボタン・スワイプのどちらでも同じ）
        .onDisappear { onDone(vm.snapshot()) }
        .task { await vm.fillOnOpen() }
        .onAppear {
            // 押してから読み込むと待たせるので、先に用意しておく。
            // 無料で取れる間は広告が要らないため読み込まない
            if vm.canAutomaticallyFetch, vm.needsAdToFetch { adLoader.preload() }

            // 視聴完了でだけ取得を通す
            adLoader.onRewardEarned = {
                vm.grantAdReward()
                Task { await vm.fetchWeather() }
            }
            // 在庫が無い・表示できないのはユーザーの責任ではないので取得を通す
            // （設計書 6.7-4）
            adLoader.onUnavailable = {
                vm.grantAdReward()
                Task { await vm.fetchWeather() }
            }
            // 途中で閉じたときは何も起きない（再タップでやり直せる）
            adLoader.onDismissed = {}
        }
        // .sheet では App の dynamicTypeSize が届かないことがあるため明示する
        .azAppFontScale()
    }

    /// 観測時刻の書式。日付列に添えるので最短にする（9/24 0:00）。
    /// 年は出さない（保持期間が短く、記録日時から明らかなため）
    private static let observedFormatter: DateFormatter = {
        let f = AppDateCalendar.formatter()
        f.setLocalizedDateFormatFromTemplate("Mdjm")
        return f
    }()

    // MARK: - 取得ボタン

    /// 取得ボタンの色。取得できない時は灰色、広告を挟む時は少し暗くして
    /// 「いつもと同じ1タップではない」ことを色でも示す
    private var fetchButtonColor: Color {
        guard vm.canFetchWeatherNow else { return .gray }
        return vm.needsAdToFetch ? .indigo : .accentColor
    }

    /// 気象データの取得ボタンと自動取得のスイッチ。屋外の値の先頭に、1つのセルとして置く
    private var weatherFetchCell: some View {
        VStack(alignment: .leading, spacing: 6) {
            if vm.offersWeatherFetch {
                if vm.showsWeatherFetchButton {
                    weatherFetchButton
                }
            } else {
                // 国外では、気象データが自動で入らない理由と、手入力できることを示す
                fetchNote(Text("environment.help.japanOnly"))
            }

            if let message = vm.errorMessage {
                errorLabel(message)
            }
            if vm.allowsWeatherAutoFetch {
                // ボタンに添える設定なので、見出しとスイッチを右端に寄せる
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        autoFetchProgress
                        Spacer(minLength: 8)
                        Toggle("environment.autoFetch", isOn: $settings.weatherAutoFetch)
                            .fixedSize()
                    }
                    // 1行に収まらないときは、見出しを折り返してスイッチを行の中に残す
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) { autoFetchProgress }
                        Toggle("environment.autoFetch", isOn: $settings.weatherAutoFetch)
                    }
                }
                .font(.subheadline)
                .padding(.top, vm.showsWeatherFetchButton ? 4 : 0)
                // オンにしたら、次に開くのを待たずに取得する
                .onChange(of: settings.weatherAutoFetch) { _, _ in
                    if vm.fetchesWeatherAutomatically { Task { await vm.fetchWeather() } }
                }
            }
            // 広告を挟むときだけ、その条件を押す前に知らせる。
            // 無料で取れる間は出さない（読む必要が無いため）
            if vm.canFetchWeatherNow, vm.needsAdToFetch {
                fetchNote(Text("environment.help.fetchInterval"))
            }
            // 広告なしのプランで待ち時間中なら、いつから取得できるかを示す
            if let date = vm.weatherWaitingUntil {
                fetchNote(Text(String(
                    format: String(localized: "environment.plan.waiting"),
                    Self.observedFormatter.string(from: date)
                )))
            }
        }
        .padding(.vertical, 4)
    }

    /// ボタンを隠している間は、取得中であることをスイッチの行で示す
    @ViewBuilder
    private var autoFetchProgress: some View {
        if vm.isFetching, !vm.showsWeatherFetchButton {
            ProgressView()
            Text("symptom.weather.fetching")
                .foregroundStyle(.secondary)
        }
    }

    private var weatherFetchButton: some View {
        Button {
            // 広告が必要なことはボタンで伝え、確認を挟まず表示する
            if vm.needsAdToFetch {
                adLoader.present()
            } else {
                Task { await vm.fetchWeather() }
            }
        } label: {
            HStack(spacing: 8) {
                if vm.isFetching {
                    ProgressView().tint(.white)
                } else {
                    // 広告を挟むときは再生マークにして、押す前に気づけるようにする
                    Image(systemName: vm.needsAdToFetch ? "play.rectangle.fill" : "location.fill")
                }
                Text(vm.isFetching ? "symptom.weather.fetching"
                     : vm.needsAdToFetch ? "environment.adGate.watch"
                     : "symptom.weather.fetchJMA")
                    .fontWeight(.semibold)
            }
            // 何が起きるボタンかを省略しないよう、収まらない文字は折り返す
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            // 太字の長い文言なので、行数が増えすぎない大きさで止める
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .foregroundStyle(.white)
            .padding(.vertical, 11)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .background(fetchButtonColor)
            // 1行ならカプセルに見え、折り返しても角が文字に掛からない丸み
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(vm.isFetching || !vm.canFetchWeatherNow)
    }

    private func fetchNote(_ text: Text) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func errorLabel(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .font(.footnote)
            .foregroundStyle(.orange)
            .fixedSize(horizontal: false, vertical: true)
    }

    // 日本の設定のまま海外にいる人は端末の情報では見分けられないので、
    // 自動取得が国内だけであることをヘルプで読めるようにする
    private var outdoorHeader: some View {
        HStack(spacing: 6) {
            Text("environment.section.outdoor")
            InlineHelpButton("environment.help.outdoor", title: "environment.section.outdoor", tight: true)
            Spacer(minLength: 0)
        }
    }

    // MARK: - 屋外

    private var outdoorSection: some View {
        Section {
            if vm.canAutomaticallyFetch {
                weatherFetchCell
            } else {
                // 記録日時が現在から離れている場合は手入力だけにする
                Text("environment.help.manualOnly")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // 気温は2桁打った時点で小数点を入れる（302 → 30.2）
            // 範囲は世界の観測記録を少し上回る程度に取り、打ち間違いだけを弾く
            // 決定したら、気温 → 湿度 → 気圧 の順に続けて入力する
            let humidity = EnvNumpadItem(
                titleKey: "symptom.weather.outdoorHumidity", text: $vm.humidityText,
                decimal: false, unit: "%", range: 0...100
            )
            let pressure = EnvNumpadItem(
                titleKey: "symptom.weather.pressure", text: $vm.pressureText,
                decimal: true, unit: "hPa", range: 870...1085
            )
            EnvNumpadField(
                item: EnvNumpadItem(
                    titleKey: "symptom.weather.outdoorTemp", text: $vm.tempText,
                    decimal: true, allowsNegative: true, unit: "℃",
                    autoDecimalAfter: 2, range: -50...60
                ),
                following: [humidity, pressure]
            )
            EnvNumpadField(item: humidity, following: [pressure])
            EnvNumpadField(item: pressure)

            if let delta = vm.pressureDelta24h_10hpa {
                AZAdaptiveControlRow {
                    Text("symptom.weather.pressureDelta")
                } control: {
                    Text(String(format: "%+.1f hPa", Double(delta) / 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            // 取得前は出さない。空欄を見せても何を入れるのか分からず、
            // 気象データを取ると自動で埋まる。手入力した値があるときも出す
            if !vm.place.isEmpty || vm.source.isPresent {
                // 取得元の観測所名なので編集させない。
                // 直しても観測値そのものは変わらず、出典と食い違うだけになる
                AZAdaptiveControlRow {
                    Text("symptom.weather.place")
                } control: {
                    // 地名も時刻も省略しない。並べて収まらなければ時刻を次の段へ送る
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) { placeAndTime }
                        VStack(alignment: .trailing, spacing: 2) { placeAndTime }
                    }
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                }
            }
        } header: {
            outdoorHeader
        } footer: {
            outdoorFooter
        }
    }

    @ViewBuilder
    private var placeAndTime: some View {
        Text(vm.place)
        // いつの観測値かが分かるよう時刻を添える。
        // アメダスは10分ごとなので記録時刻とは少しずれる
        if let observedAt = vm.observedAt {
            Text(Self.observedFormatter.string(from: observedAt))
                .monospacedDigit()
        }
    }

    /// 観測所と出典。別地点の値であることを隠さない
    @ViewBuilder
    private var outdoorFooter: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 観測所番号が一致する場合だけまとめ、未取得同士の空文字は一致と扱わない
            if !vm.stationID.isEmpty, vm.stationID == vm.pressureStationID,
               !vm.stationName.isEmpty {
                Text(String(
                    format: String(localized: "symptom.weather.sameStationNote"),
                    vm.stationName
                ))
            } else {
                if !vm.stationName.isEmpty {
                    Text(String(
                        format: String(localized: "symptom.weather.stationNote"),
                        vm.stationName
                    ))
                }
                // 別の観測所から取得した場合は、気圧側の観測所と距離を示す
                if !vm.pressureStationName.isEmpty, let distance = vm.pressureDistanceKm {
                    Text(String(
                        format: String(localized: "symptom.weather.pressureStationNote"),
                        vm.pressureStationName, distance
                    ))
                }
            }
            if vm.source == .jma {
                Text("symptom.weather.jmaAttribution")
            }
        }
    }

    // MARK: - 室内

    private var indoorSection: some View {
        Section {
            // 室温も気温と同じく2桁で小数点を入れる
            // 室温は屋外より狭く取る（暖房のない寒冷地〜冷房のない酷暑）
            // 室温を決定したら、そのまま湿度の入力へ移る
            let humidity = EnvNumpadItem(
                titleKey: "symptom.weather.indoorHumidity", text: $vm.indoorHumidityText,
                decimal: false, unit: "%", range: 0...100
            )
            let pressure = EnvNumpadItem(
                titleKey: "symptom.weather.pressure", text: $vm.indoorPressureText,
                decimal: true, unit: "hPa", range: 800...1100
            )
            // 気圧計で測れるときは、続けて手で入力させない
            let pressureToType = vm.canFetchDevicePressure ? [] : [pressure]
            EnvNumpadField(
                item: EnvNumpadItem(
                    titleKey: "symptom.weather.indoorTemp", text: $vm.indoorTempText,
                    decimal: true, allowsNegative: true, unit: "℃",
                    autoDecimalAfter: 2, range: -20...50
                ),
                following: [humidity] + pressureToType
            )
            EnvNumpadField(item: humidity, following: pressureToType)
            EnvNumpadField(item: pressure) {
                // 開いたときに自動で測れなかったときや、値を消したときに測り直せる
                if vm.indoorPressureText.isEmpty, vm.canFetchDevicePressure {
                    Button {
                        Task { await vm.fetchDevicePressure() }
                    } label: {
                        if vm.isFetchingDevicePressure {
                            ProgressView()
                        } else {
                            Text("environment.device.measure")
                        }
                    }
                    .buttonStyle(.borderless)
                    .disabled(vm.isFetchingDevicePressure)
                }
            }
            if let message = vm.pressureErrorMessage {
                errorLabel(message)
            }
        } header: {
            // ヘルプは見出しの右に置く。屋外の気温より優先されることは
            // 入力欄を見ただけでは分からないので、開いて読めるようにする
            HStack(spacing: 6) {
                Text("symptom.section.indoor")
                InlineHelpButton("symptom.help.indoor", title: "symptom.section.indoor", tight: true)
                Spacer(minLength: 0)
            }
        }
    }
}
