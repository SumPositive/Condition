// HealthStandards.swift
// 血圧・BMI の区分基準
//
// 基準は端末のリージョン（住んでいる国の医療機関と同じ物差し）で選び、
// 区分名はアプリの表示言語で出す。
//
// JP      … 血圧：日本高血圧学会 JSH 2019（診察室血圧）／BMI：日本肥満学会 JASSO
// KR      … 血圧：대한고혈압학회 KSH 2022             ／BMI：대한비만학회 KSSO 2022
// TW      … 血圧：台灣心臟學會・高血壓學會 2022        ／BMI：國民健康署 HPA
// US      … 血圧：ACC/AHA 2017                        ／BMI：WHO（CDC と同じ区分）
// その他  … 血圧：ESH 2023                            ／BMI：WHO

import SwiftUI

// MARK: - 区分

/// 区分ひとつ（名称キーと表示色）
struct HealthCategory: Equatable {
    /// Localizable のキー
    let nameKey: String
    let color: Color

    var name: String { String(localized: String.LocalizationValue(nameKey)) }
}

/// 区分の色（危険度順。統計の血圧分布と共通）
enum HealthCategoryColor {
    static let low      = Color(red: 0.30, green: 0.60, blue: 0.95)
    static let optimal  = Color(red: 0.20, green: 0.50, blue: 0.90)
    static let normal   = Color(red: 0.25, green: 0.72, blue: 0.35)
    static let caution  = Color(white: 0.55)
    static let grade1   = Color(red: 1.00, green: 0.55, blue: 0.00)
    static let grade2   = Color(red: 0.95, green: 0.25, blue: 0.00)
    static let grade3   = Color(red: 0.80, green: 0.00, blue: 0.00)
    static let grade4   = Color(red: 0.60, green: 0.00, blue: 0.10)
}

// MARK: - 地域

enum HealthStandardRegion {
    case japan, korea, taiwan, unitedStates, international

    /// 端末のリージョンから選ぶ
    static var current: HealthStandardRegion {
        switch Locale.current.region?.identifier {
        case "JP": return .japan
        case "KR": return .korea
        case "TW": return .taiwan
        case "US": return .unitedStates
        default:   return .international
        }
    }

    var bloodPressure: BloodPressureStandard {
        switch self {
        case .japan:         return .jsh
        case .korea:         return .ksh
        case .taiwan:        return .taiwan
        case .unitedStates:  return .accAha
        case .international: return .esh
        }
    }

    var bmi: BMIStandard {
        switch self {
        case .japan:                        return .jasso
        case .korea:                        return .ksso
        case .taiwan:                       return .hpa
        case .unitedStates, .international: return .who
        }
    }
}

// MARK: - 血圧

/// 血圧の区分ひとつ。上が systolic 以上、または下が diastolic 以上で当てはまる。
/// diastolic が nil の区分（正常高値・Elevated など）は上だけで判定する
struct BloodPressureClass: Equatable {
    let category: HealthCategory
    let systolic: Int
    let diastolic: Int?
}

enum BloodPressureStandard {
    case jsh, ksh, taiwan, accAha, esh

    /// 一覧の見出しに使う短い名称
    var shortName: String {
        switch self {
        case .jsh:    return "JSH 2019"
        case .ksh:    return "KSH 2022"
        case .taiwan: return "TSOC/THS 2022"
        case .accAha: return "ACC/AHA 2017"
        case .esh:    return "ESH 2023"
        }
    }

    /// 基準表シートの表題
    var titleKey: String { "bpStandard.\(keyName).title" }

    private var keyName: String {
        switch self {
        case .jsh:    return "jsh"
        case .ksh:    return "ksh"
        case .taiwan: return "tw"
        case .accAha: return "acc"
        case .esh:    return "esh"
        }
    }

    private func cat(_ name: String, _ color: Color) -> HealthCategory {
        HealthCategory(nameKey: "bpClass.\(keyName).\(name)", color: color)
    }

    /// 重い区分から順に並べる。最後の区分は下限なし（どれにも当てはまらないとき）
    var classes: [BloodPressureClass] {
        typealias C = HealthCategoryColor
        switch self {
        case .jsh:
            return [
                .init(category: cat("grade3", C.grade3), systolic: 180, diastolic: 110),
                .init(category: cat("grade2", C.grade2), systolic: 160, diastolic: 100),
                .init(category: cat("grade1", C.grade1), systolic: 140, diastolic: 90),
                .init(category: cat("elevated", C.caution), systolic: 130, diastolic: 80),
                .init(category: cat("highNormal", C.normal), systolic: 120, diastolic: nil),
                .init(category: cat("normal", C.optimal), systolic: 0, diastolic: 0),
            ]
        case .esh:
            return [
                .init(category: cat("grade3", C.grade3), systolic: 180, diastolic: 110),
                .init(category: cat("grade2", C.grade2), systolic: 160, diastolic: 100),
                .init(category: cat("grade1", C.grade1), systolic: 140, diastolic: 90),
                .init(category: cat("highNormal", C.caution), systolic: 130, diastolic: 85),
                .init(category: cat("normal", C.normal), systolic: 120, diastolic: 80),
                .init(category: cat("optimal", C.optimal), systolic: 0, diastolic: 0),
            ]
        case .ksh:
            return [
                .init(category: cat("stage2", C.grade2), systolic: 160, diastolic: 100),
                .init(category: cat("stage1", C.grade1), systolic: 140, diastolic: 90),
                .init(category: cat("prehypertension", C.caution), systolic: 130, diastolic: 80),
                .init(category: cat("elevated", C.normal), systolic: 120, diastolic: nil),
                .init(category: cat("normal", C.optimal), systolic: 0, diastolic: 0),
            ]
        case .taiwan:
            return [
                .init(category: cat("stage2", C.grade2), systolic: 140, diastolic: 90),
                .init(category: cat("stage1", C.grade1), systolic: 130, diastolic: 80),
                .init(category: cat("elevated", C.normal), systolic: 120, diastolic: nil),
                .init(category: cat("normal", C.optimal), systolic: 0, diastolic: 0),
            ]
        case .accAha:
            return [
                .init(category: cat("stage2", C.grade2), systolic: 140, diastolic: 90),
                .init(category: cat("stage1", C.grade1), systolic: 130, diastolic: 80),
                .init(category: cat("elevated", C.normal), systolic: 120, diastolic: nil),
                .init(category: cat("normal", C.optimal), systolic: 0, diastolic: 0),
            ]
        }
    }

    /// 当てはまる区分の位置（classes の添字）
    func classIndex(systolic hi: Int, diastolic lo: Int) -> Int {
        let list = classes
        for (index, c) in list.enumerated() where index < list.count - 1 {
            if c.systolic <= hi { return index }
            if let d = c.diastolic, d <= lo { return index }
        }
        return list.count - 1
    }

    func classify(systolic hi: Int, diastolic lo: Int) -> HealthCategory? {
        guard 0 < hi, 0 < lo else { return nil }
        return classes[classIndex(systolic: hi, diastolic: lo)].category
    }

    /// 区分の右端（下の値）の境目。下で判定しない区分は、ひとつ重い区分の境目を使う
    func effectiveDiastolic(at index: Int) -> Int {
        let list = classes
        var i = index
        while 0 <= i {
            if let d = list[i].diastolic, 0 < d { return d }
            i -= 1
        }
        return 0
    }

    /// 基準表に出す条件（例：上 140-159 または 下 90-99）
    func criteriaText(at index: Int) -> String {
        let list = classes
        let c = list[index]
        let isTop = index == 0
        let isBottom = index == list.count - 1
        let upper = isTop ? nil : list[index - 1]

        func range(_ lower: Int, _ upperBound: Int?) -> String {
            if let upperBound { return "\(lower)-\(upperBound - 1)" }
            return "≥ \(lower)"
        }

        if isBottom {
            let s = "< \(list[index - 1].systolic)"
            let d = "< \(effectiveDiastolic(at: index - 1))"
            return String(format: String(localized: "bpCriteria.and"), s, d)
        }
        let s = range(c.systolic, upper?.systolic)
        guard let dia = c.diastolic else {
            // 上だけで判定する区分は、下がひとつ重い区分の境目未満
            let d = "< \(effectiveDiastolic(at: index))"
            return String(format: String(localized: "bpCriteria.and"), s, d)
        }
        let d = range(dia, upper.map { _ in effectiveDiastolic(at: index - 1) })
        return String(format: String(localized: "bpCriteria.or"), s, d)
    }
}

// MARK: - BMI

/// BMI の区分ひとつ（lower 以上 upper 未満）
struct BMIClass: Equatable {
    let category: HealthCategory
    let lower: Double
    let upper: Double?
}

enum BMIStandard {
    case jasso, ksso, hpa, who

    var shortName: String {
        switch self {
        case .jasso: return "JASSO"
        case .ksso:  return "KSSO 2022"
        case .hpa:   return "HPA"
        case .who:   return "WHO"
        }
    }

    var titleKey: String { "bmiStandard.\(keyName).title" }

    private var keyName: String {
        switch self {
        case .jasso: return "jasso"
        case .ksso:  return "ksso"
        case .hpa:   return "hpa"
        case .who:   return "who"
        }
    }

    private func cat(_ name: String, _ color: Color) -> HealthCategory {
        HealthCategory(nameKey: "bmiClass.\(keyName).\(name)", color: color)
    }

    /// 軽い区分から順に並べる
    var classes: [BMIClass] {
        typealias C = HealthCategoryColor
        switch self {
        case .jasso:
            return [
                .init(category: cat("underweight", C.low), lower: 0, upper: 18.5),
                .init(category: cat("normal", C.normal), lower: 18.5, upper: 25),
                .init(category: cat("obesity1", C.grade1), lower: 25, upper: 30),
                .init(category: cat("obesity2", C.grade2), lower: 30, upper: 35),
                .init(category: cat("obesity3", C.grade3), lower: 35, upper: 40),
                .init(category: cat("obesity4", C.grade4), lower: 40, upper: nil),
            ]
        case .ksso:
            return [
                .init(category: cat("underweight", C.low), lower: 0, upper: 18.5),
                .init(category: cat("normal", C.normal), lower: 18.5, upper: 23),
                .init(category: cat("preObesity", C.caution), lower: 23, upper: 25),
                .init(category: cat("obesity1", C.grade1), lower: 25, upper: 30),
                .init(category: cat("obesity2", C.grade2), lower: 30, upper: 35),
                .init(category: cat("obesity3", C.grade3), lower: 35, upper: nil),
            ]
        case .hpa:
            return [
                .init(category: cat("underweight", C.low), lower: 0, upper: 18.5),
                .init(category: cat("normal", C.normal), lower: 18.5, upper: 24),
                .init(category: cat("overweight", C.caution), lower: 24, upper: 27),
                .init(category: cat("mild", C.grade1), lower: 27, upper: 30),
                .init(category: cat("moderate", C.grade2), lower: 30, upper: 35),
                .init(category: cat("severe", C.grade3), lower: 35, upper: nil),
            ]
        case .who:
            return [
                .init(category: cat("underweight", C.low), lower: 0, upper: 18.5),
                .init(category: cat("normal", C.normal), lower: 18.5, upper: 25),
                .init(category: cat("overweight", C.caution), lower: 25, upper: 30),
                .init(category: cat("obesity1", C.grade1), lower: 30, upper: 35),
                .init(category: cat("obesity2", C.grade2), lower: 35, upper: 40),
                .init(category: cat("obesity3", C.grade3), lower: 40, upper: nil),
            ]
        }
    }

    func classify(bmi: Double) -> HealthCategory? {
        guard 0 < bmi else { return nil }
        // 区分の境目は小数1桁の BMI で判定する（基準表と同じ丸め）
        let v = (bmi * 10).rounded() / 10
        return classes.last { $0.lower <= v }?.category
    }

    /// 体重（0.1kg 単位）と身長（cm）から区分を返す
    func classify(weight10Kg: Int, heightCm: Int) -> HealthCategory? {
        guard 0 < weight10Kg, 0 < heightCm else { return nil }
        let m = Double(heightCm) / 100
        return classify(bmi: (Double(weight10Kg) / 10) / (m * m))
    }

    /// 基準表に出す範囲（例：18.5 – 25.0）
    static func rangeText(_ c: BMIClass) -> String {
        let f = { (v: Double) in String(format: "%.1f", v) }
        if c.lower <= 0 { return "< \(f(c.upper ?? 0))" }
        guard let upper = c.upper else { return "≥ \(f(c.lower))" }
        return "\(f(c.lower)) – \(f(upper))"
    }
}
