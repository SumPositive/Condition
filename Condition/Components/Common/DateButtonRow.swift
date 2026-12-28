// DateButtonRow.swift
// 日付を選ぶ行（書き出し・通院用レポート・期間比較で共用）

import SwiftUI

/// 標準の日付欄はアプリの文字サイズを変えると日付が欠けることがあるため、
/// 日付全体を示すボタンを置き、押したときだけ下にカレンダーを開く。
/// Form の中では、ボタンとカレンダーがそれぞれ1行になる
struct DateButtonRow: View {
    let titleKey: LocalizedStringKey
    @Binding var date: Date
    let range: ClosedRange<Date>
    @State private var showsCalendar = false

    init(_ titleKey: LocalizedStringKey, date: Binding<Date>, in range: ClosedRange<Date>) {
        self.titleKey = titleKey
        _date = date
        self.range = range
    }

    var body: some View {
        Button {
            withAnimation { showsCalendar.toggle() }
        } label: {
            HStack(spacing: 8) {
                Text(titleKey)
                Spacer(minLength: 8)
                Text(verbatim: Self.text(date))
                    .monospacedDigit()
                    .foregroundStyle(showsCalendar ? Color.accentColor : Color.primary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    // 幅が足りないときも、日付のほうを優先して全部見せる
                    .layoutPriority(1)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        if showsCalendar {
            DatePicker(
                titleKey,
                selection: Binding(
                    get: { date },
                    set: { newDate in
                        date = newDate
                        withAnimation { showsCalendar = false }
                    }
                ),
                in: range,
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()
        }
    }

    /// 年月日を数字だけの短い形で、端末の地域の並びにする
    static func text(_ date: Date) -> String {
        let formatter = AppDateCalendar.formatter()
        formatter.setLocalizedDateFormatFromTemplate("yMd")
        return formatter.string(from: date)
    }
}
