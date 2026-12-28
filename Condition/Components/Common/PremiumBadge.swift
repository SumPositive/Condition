// PremiumBadge.swift
// プレミアム機能の目印。Packlin と同じ印と色を使う

import SwiftUI

struct PremiumBadge: View {
    /// ボタンに小さく重ねるときも、この印を使う
    static let symbolName = "sparkles"

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: Self.symbolName).accessibilityHidden(true)
            Text("plan.plus")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Color.orange.opacity(0.2), in: Capsule())
        .lineLimit(1)
        .layoutPriority(1)
    }
}
