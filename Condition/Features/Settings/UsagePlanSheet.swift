// UsagePlanSheet.swift
// 利用プランの選択・購入画面と、プランで隠れている記録の案内

import StoreKit
import SwiftData
import SwiftUI

private extension UsagePlan {
    var title: LocalizedStringKey {
        switch self {
        case .free:        return "plan.free"
        case .advertising: return "plan.ads"
        // 購入画面では買い切りを含む商品名を表示する
        case .plus:        return "plan.premium.displayName"
        }
    }

    /// プランの内容。気象データの自動取得は国内だけなので、使えない地域では条件を出さない
    @MainActor
    var details: [LocalizedStringKey] {
        let offersWeather = EnvironmentEditViewModel.isLikelyInJapan
        switch self {
        case .free:
            return ["plan.detail.noAds", "plan.detail.recent"] + (offersWeather ? ["plan.detail.weatherHourly"] : [])
        case .advertising:
            return ["plan.detail.banner", "plan.detail.allRecords"] + (offersWeather ? ["plan.detail.weatherAd"] : [])
        case .plus:
            // ストアと同じ説明に続けて追加機能を案内する
            return ["plan.premium.description", "plan.detail.report", "plan.detail.compare"]
                + (offersWeather ? ["plan.detail.weatherAnytime"] : [])
        }
    }
}

// MARK: - 設定の行

/// 設定画面に置く、今のプランを示して選択画面を開く行
struct UsagePlanSettingsRow: View {
    @State private var showsPlans = false
    private let store = UsagePlanStore.shared

    var body: some View {
        Button {
            showsPlans = true
        } label: {
            HStack {
                Label("plan.title", systemImage: "checkmark.seal")
                Spacer()
                if store.isChecking {
                    ProgressView()
                } else if store.plan == .plus {
                    PremiumBadge()
                } else {
                    Text(store.plan.title).foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsPlans) { UsagePlanSheet() }
    }
}

// MARK: - 隠れている記録の案内

/// 「広告なし」で隠れている記録があることを知らせ、プランの選択へ案内する。
/// 記録が消えたと誤解されないよう、件数と保管していることを示す
struct HiddenRecordsNotice: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "archivebox")
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(format: String(localized: "plan.hidden.count"), count))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("plan.hidden.action")
                        .foregroundStyle(Color.accentColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - プランの選択

struct UsagePlanSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Query(filter: #Predicate<BodyRecord> { $0.dateTime < bodyRecordGoalDate })
    private var bodyRecords: [BodyRecord]
    @Query private var symptomRecords: [SymptomRecord]
    @State private var message: String?
    private let store = UsagePlanStore.shared

    private var totalCount: Int { bodyRecords.count + symptomRecords.count }

    private var visibleCount: Int {
        let cutoff = store.cutoff
        return bodyRecords.visible(from: cutoff).count + symptomRecords.visible(from: cutoff).count
    }

    var body: some View {
        NavigationStack {
            List {
                recordCountSection
                #if DEBUG
                debugSection
                #endif
                planSection
                restoreSection
            }
            .navigationTitle("plan.title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                    }
                    .accessibilityLabel(Text("action.close"))
                }
            }
            .alert(
                "plan.title",
                isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })
            ) {
                Button("action.ok", role: .cancel) { }
            } message: {
                Text(verbatim: message ?? "")
            }
            .onAppear {
                if store.plan != .plus { store.loadProduct() }
            }
        }
        .azAppFontScale()
    }

    private var recordCountSection: some View {
        Section {
            LabeledContent("plan.records.total") {
                Text(totalCount.formatted()).monospacedDigit()
            }
            LabeledContent("plan.records.visible") {
                Text(visibleCount.formatted()).monospacedDigit()
            }
        } footer: {
            Text("plan.records.note")
        }
    }

    #if DEBUG
    private var debugSection: some View {
        Section {
            @Bindable var debugStore = store
            Toggle("plan.plus", isOn: $debugStore.debugPremium)
                .disabled(store.isBusy)
        } header: {
            Text(verbatim: "DEBUG")
        }
    }
    #endif

    private var planSection: some View {
        Section {
            ForEach([UsagePlan.free, .advertising], id: \.self) { option in
                Button {
                    store.choose(option)
                    AppAnalytics.shared.logFeature("usage_plan_select", parameters: ["plan": option.rawValue])
                } label: {
                    planRow(option)
                }
                .buttonStyle(.plain)
                .disabled(store.plan == .plus || !canChange)
            }
            premiumRow
        }
    }

    @ViewBuilder
    private var premiumRow: some View {
        if store.plan == .plus {
            planRow(.plus)
        } else if let product = store.product {
            Button {
                Task { message = await store.purchase() }
            } label: {
                planRow(.plus, price: product.displayPrice)
            }
            .buttonStyle(.plain)
            .disabled(!isSelectable(.plus))
        } else {
            VStack(alignment: .trailing, spacing: 8) {
                planRow(.plus)
                if store.productLoadFailed {
                    Button("plan.retry") { store.loadProduct() }
                        .buttonStyle(.bordered)
                        .disabled(store.isBusy)
                } else {
                    ProgressView()
                }
            }
        }
    }

    private var restoreSection: some View {
        Section {
            if store.needsVerification {
                Text("plan.unverified").foregroundStyle(.orange)
            }
            Button("plan.restore") {
                Task { message = await store.restore() }
            }
            .disabled(store.isBusy || store.isChecking)
            if store.isBusy { ProgressView() }
        }
    }

    private var canChange: Bool { !store.isChecking && !store.isBusy }

    /// 今のプランではなく、押せば切り替えや購入ができるか。
    /// プレミアムは、販売情報を取得できるまで押せない
    private func isSelectable(_ option: UsagePlan) -> Bool {
        guard canChange, store.plan != .plus, store.plan != option else { return false }
        return option != .plus || (store.product != nil && !store.needsVerification)
    }

    private func planRow(_ option: UsagePlan, price: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 4) {
                // 各画面の印がこのプランを指すと分かるよう、同じ印を添える
                if option == .plus {
                    Image(systemName: PremiumBadge.symbolName).accessibilityHidden(true)
                }
                Text(option.title)
                Spacer(minLength: 8)
                // 補足文の幅が選択の有無で変わらないよう、チェックはタイトルの行に置く
                if store.plan == option && !store.isChecking {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .font(.headline)
            // 押して選べるプランは、名前を青くしてボタンだと分かるようにする
            .foregroundStyle(isSelectable(option) ? Color.accentColor : Color.primary)
            if let price {
                // 価格はストアから取得した現地通貨で示す
                Text(verbatim: price)
                    .font(.subheadline.bold())
                    .foregroundStyle(Color.accentColor)
            }
            ForEach(Array(option.details.enumerated()), id: \.offset) { _, detail in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: "•").accessibilityHidden(true)
                    Text(detail).fixedSize(horizontal: false, vertical: true)
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(store.plan == option && !store.isChecking ? .isSelected : [])
    }
}
