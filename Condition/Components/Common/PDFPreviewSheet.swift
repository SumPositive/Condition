// PDFPreviewSheet.swift
// 書き出したPDFを確認してから、共有・印刷するシート（分析ページと記録一覧で共用）

import PDFKit
import SwiftUI
import UIKit

/// プレビューに渡すPDF。書き出すたびに新しいシートとして開く
struct PDFPreviewFile: Identifiable {
    let id = UUID()
    let url: URL

    var name: String { url.lastPathComponent }
}

struct PDFPreviewSheet: View {
    let file: PDFPreviewFile
    @Environment(\.dismiss) private var dismiss
    /// iPad で印刷ポップオーバーの起点にも使うので、シート側で保持する
    @State private var pdfView = PDFView()
    @State private var printError: String?

    var body: some View {
        NavigationStack {
            PDFCanvas(view: pdfView, url: file.url)
                .ignoresSafeArea(edges: .horizontal)
                .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
                .navigationTitle("pdf.preview")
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
                    "pdf.print.failed",
                    isPresented: Binding(
                        get: { printError != nil },
                        set: { if !$0 { printError = nil } }
                    )
                ) {
                    Button("action.ok", role: .cancel) { }
                } message: {
                    Text(verbatim: printError ?? "")
                }
        }
    }

    private var actionBar: some View {
        HStack(spacing: 20) {
            ShareLink(item: file.url, preview: SharePreview(file.name)) {
                Label("pdf.share", systemImage: "square.and.arrow.up")
            }
            if UIPrintInteractionController.isPrintingAvailable {
                Button { printFile() } label: {
                    Label("pdf.print", systemImage: "printer")
                }
            }
        }
        // 共有も印刷も同じくらい使うので、見た目に差を付けない
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        // プレビューを広く見せるため、ボタンは文字の幅に収める
        .controlSize(.regular)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func printFile() {
        let controller = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = file.name
        info.outputType = .general
        // 用紙の向きはPDFの1ページ目に合わせる
        if let bounds = pdfView.document?.page(at: 0)?.bounds(for: .mediaBox) {
            info.orientation = bounds.height < bounds.width ? .landscape : .portrait
        }
        controller.printInfo = info
        controller.printingItem = file.url
        // キャンセル時は何も出さず、印刷エラーだけを知らせる
        let completion: UIPrintInteractionController.CompletionHandler = { _, _, error in
            if let error { printError = error.localizedDescription }
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            // iPad は右下の印刷ボタンの近くからポップオーバーを出す
            let anchor = CGRect(
                x: pdfView.bounds.width * 0.75, y: pdfView.bounds.maxY - 1, width: 1, height: 1
            )
            controller.present(from: anchor, in: pdfView, animated: true, completionHandler: completion)
        } else {
            controller.present(animated: true, completionHandler: completion)
        }
    }
}

/// 拡大と縦スクロールはPDFKitに任せる
private struct PDFCanvas: UIViewRepresentable {
    let view: PDFView
    let url: URL

    func makeUIView(context: Context) -> PDFView {
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.document = PDFDocument(url: url)
        view.autoScales = true
        return view
    }

    func updateUIView(_ uiView: PDFView, context: Context) {}
}
