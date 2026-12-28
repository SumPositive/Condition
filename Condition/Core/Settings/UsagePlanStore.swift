// UsagePlanStore.swift
// 利用プラン（広告なし・広告付き・プレミアム）と、検証済みの買い切り購入を管理する

import Foundation
import Observation
import StoreKit

enum UsagePlan: String, CaseIterable {
    /// 広告なし。直近の記録だけを表示する（古い記録も消さずに保管する）
    case free
    /// 広告付き。全期間の記録を表示する
    case advertising
    /// プレミアム（買い切り）。広告なしで全期間の記録を表示する
    case plus

    /// 記録を表示する日数。nil は全期間
    var visibleDays: Int? {
        self == .free ? 30 : nil
    }

    /// この日時より前の記録を隠す。nil なら隠さない。
    /// 分析ページの「1か月」がちょうど収まるよう、30日前の日の初めを境にする
    func cutoff(now: Date = Date()) -> Date? {
        guard let visibleDays else { return nil }
        let calendar = AppDateCalendar.gregorian
        guard let day = calendar.date(byAdding: .day, value: -visibleDays, to: now) else { return nil }
        return calendar.startOfDay(for: day)
    }
}

/// プランで表示できる記録かどうかの判定。隠すだけで、保存した記録には触らない
enum RecordVisibility {
    static func shows(measurementAt dateTime: Date, cutoff: Date?) -> Bool {
        guard let cutoff else { return true }
        return cutoff <= dateTime
    }

    /// 症状は、期間内に続いていれば発症が古くても見せる。
    /// 継続中の症状まで隠すと、終息を記録できなくなるため
    static func shows(symptomFrom startAt: Date, endAt: Date?, isOngoing: Bool, cutoff: Date?) -> Bool {
        guard let cutoff else { return true }
        if isOngoing || cutoff <= startAt { return true }
        guard let endAt else { return false }
        return cutoff <= endAt
    }
}

extension Array where Element == BodyRecord {
    func visible(from cutoff: Date?) -> [BodyRecord] {
        guard cutoff != nil else { return self }
        return filter { RecordVisibility.shows(measurementAt: $0.dateTime, cutoff: cutoff) }
    }
}

extension Array where Element == SymptomRecord {
    func visible(from cutoff: Date?) -> [SymptomRecord] {
        guard cutoff != nil else { return self }
        return filter {
            RecordVisibility.shows(
                symptomFrom: $0.startAt, endAt: $0.endAt, isOngoing: $0.bOngoing, cutoff: cutoff
            )
        }
    }
}

@MainActor
@Observable
final class UsagePlanStore {
    static let shared = UsagePlanStore()

    static let productID = "com.azukid.AzBodyNote.plus"
    /// 以前の買い切り製品。購入済みの人にはプレミアムを引き継ぐ
    private static let premiumProductIDs: Set<String> = [productID, AppConstants.unlockProductID]
    /// 販売を終えた投げ銭。旧版で承認待ちだった取引を完了するためだけに残す
    private static let tipProductIDs: Set<String> = ["Tips_1", "Tips_5"]

    private enum Entitlement { case checking, none, plus, unverified }
    private var entitlement: Entitlement = .checking
    @ObservationIgnored private let defaults: UserDefaults
    /// 無料の2プランのどちらか。まだ決めていなければ nil
    private var choice: UsagePlan?
    @ObservationIgnored private var refreshGeneration = 0

    private(set) var product: Product?
    private(set) var productLoadFailed = false
    private(set) var isBusy = false
    @ObservationIgnored private var productRequestID: UUID?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 購入済みかどうかは端末の設定から復元せず、毎回 StoreKit で確かめる
        choice = defaults.string(forKey: UDefKeys.usagePlanChoice)
            .flatMap(UsagePlan.init(rawValue:))
            .flatMap { $0 == .plus ? nil : $0 }
        #if DEBUG
        debugPremium = defaults.bool(forKey: UDefKeys.debugPremium)
        #endif
    }

    #if DEBUG
    /// 検証用の切り替え。購入状態や無料プランの選択とは分けて保存する
    var debugPremium: Bool {
        didSet { defaults.set(debugPremium, forKey: UDefKeys.debugPremium) }
    }
    #endif

    private var effectiveEntitlement: Entitlement {
        #if DEBUG
        // 撮影中は広告も期間の制限も出さない
        if debugPremium || SnapshotSeed.isActive { return .plus }
        #endif
        return entitlement
    }

    // MARK: - 現在のプラン

    var plan: UsagePlan {
        effectiveEntitlement == .plus ? .plus : choice ?? .advertising
    }
    var isChecking: Bool { effectiveEntitlement == .checking }
    var needsVerification: Bool { effectiveEntitlement == .unverified }

    /// プレミアム機能に目印を付けるか。購入済みの人と、購入の確認中には出さない
    var showsPremiumMark: Bool { !isChecking && plan != .plus }

    /// 購入の確認が済むまで、また初期プランが決まるまでは広告を出さない
    var showsAds: Bool { effectiveEntitlement == .none && choice == .advertising }

    /// 隠す記録の境。購入の確認中は、購入済みの人の記録が一瞬消えて見えないよう制限しない
    var cutoff: Date? { isChecking ? nil : plan.cutoff() }

    /// 分析ページの期間がプランで選べるか
    func allows(_ period: GraphPeriod) -> Bool {
        guard !isChecking, let days = plan.visibleDays else { return true }
        return period.rawValue <= days
    }

    /// 選んである期間は保存したまま、プランで見られる長さに縮めて使う
    func effectivePeriod(_ period: GraphPeriod) -> GraphPeriod {
        allows(period) ? period : .month
    }

    // MARK: - 無料プランの選択

    /// 初回だけ、既存の利用者はこれまでどおりの「広告付き」、新しい利用者は「広告なし」で始める。
    /// 旧データの移行が済んでいない間は記録の有無を判断できないので、保存せず「広告付き」として扱う
    func setInitialPlanIfNeeded(hasRecords: @autoclosure () -> Bool, isMigrationDone: Bool) {
        guard defaults.object(forKey: UDefKeys.usagePlanChoice) == nil else { return }
        guard isMigrationDone else {
            choice = .advertising
            return
        }
        let initial: UsagePlan = hasRecords() ? .advertising : .free
        choice = initial
        defaults.set(initial.rawValue, forKey: UDefKeys.usagePlanChoice)
    }

    func choose(_ option: UsagePlan) {
        guard option != .plus, plan != .plus, !isBusy, !isChecking else { return }
        choice = option
        defaults.set(option.rawValue, forKey: UDefKeys.usagePlanChoice)
    }

    // MARK: - 購入状態

    func refreshEntitlement() async {
        _ = await checkEntitlement()
    }

    /// 後から始まった確認に状態の更新を譲った場合も、確かめた結果は呼び出し元へ返す
    private func checkEntitlement() async -> Entitlement {
        refreshGeneration += 1
        let generation = refreshGeneration
        // 返金やファミリー共有の解除も、現在の購入権利から判定する
        var status: Entitlement = .none
        for await result in Transaction.currentEntitlements {
            switch result {
            case .verified(let transaction)
                where Self.premiumProductIDs.contains(transaction.productID) && transaction.revocationDate == nil:
                status = .plus
            case .unverified(let transaction, _)
                where Self.premiumProductIDs.contains(transaction.productID) && status != .plus:
                status = .unverified
            default:
                break
            }
            if status == .plus { break }
        }
        if !Task.isCancelled, generation == refreshGeneration { entitlement = status }
        return status
    }

    /// 承認待ちだった購入や、他の端末での購入・返金を受け取る
    func observePurchases() async {
        for await result in Transaction.updates {
            guard !Task.isCancelled else { return }
            switch result {
            case .verified(let transaction) where Self.premiumProductIDs.contains(transaction.productID):
                await refreshEntitlement()
                await transaction.finish()
            case .unverified(let transaction, _) where Self.premiumProductIDs.contains(transaction.productID):
                await refreshEntitlement()
            // 承認待ちだった投げ銭は、プランを変えずに取引だけ完了する
            case .verified(let transaction) where Self.tipProductIDs.contains(transaction.productID):
                await transaction.finish()
            default:
                continue
            }
        }
    }

    // MARK: - 購入・復元

    func loadProduct() {
        guard product == nil, productRequestID == nil, !isBusy else { return }
        let requestID = UUID()
        productRequestID = requestID
        productLoadFailed = false
        // 応答を待つ処理と期限を分け、応答が止まっても再試行できるようにする
        Task {
            let loaded = try? await Product.products(for: [Self.productID]).first
            finishProductLoad(loaded, requestID: requestID)
        }
        Task {
            try? await Task.sleep(for: .seconds(15))
            finishProductLoad(nil, requestID: requestID)
        }
    }

    private func finishProductLoad(_ loaded: Product?, requestID: UUID) {
        // 期限を過ぎた要求の応答で、新しい要求の状態を上書きしない
        guard productRequestID == requestID else { return }
        productRequestID = nil
        // 別種の課金商品が設定されていたら購入ボタンを出さない
        product = loaded?.type == .nonConsumable ? loaded : nil
        productLoadFailed = product == nil
    }

    /// - Returns: 利用者へ知らせる文。成功とキャンセルでは nil
    func purchase() async -> String? {
        guard let product, entitlement == .none, !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction))
                where transaction.productID == Self.productID && transaction.revocationDate == nil:
                // 購入を確認できた時点で、広告を止めて期間の制限を外す
                refreshGeneration += 1
                entitlement = .plus
                await transaction.finish()
                return nil
            case .success:
                return String(localized: "plan.unverified")
            case .pending:
                return String(localized: "plan.approval")
            case .userCancelled:
                return nil
            @unknown default:
                return String(localized: "plan.unverified")
            }
        } catch {
            return String(localized: "plan.failed")
        }
    }

    func restore() async -> String? {
        guard !isBusy else { return nil }
        isBusy = true
        defer { isBusy = false }
        do {
            // 認証を求められるので、ボタンを押したときだけ強制同期する
            try await AppStore.sync()
            // 認証画面が閉じると別の確認も始まるため、共有の状態ではなくこの確認の結果で判定する
            switch await checkEntitlement() {
            case .plus: return String(localized: "plan.restored")
            case .unverified: return String(localized: "plan.unverified")
            case .none, .checking: return String(localized: "plan.missing")
            }
        } catch {
            return String(localized: "plan.restore.failed")
        }
    }
}
