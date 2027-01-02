import SwiftUI
import UIKit

/// Una respuesta con formato: títulos, negritas, listas, tablas y código con su botón de copiar. Un texto corrido se ve igual que siempre.
struct MarkdownView: View {
    var text: String
    /// Mientras escribe, el botón de copiar no aparece: el código todavía no terminó.
    var streaming = false

    var body: some View {
        if Markdown.worth(text) {
            let blocks = RowCache.blocks(text, keep: !streaming)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in view(block) }
            }
        } else if streaming { Text(text) } else { ChatLinks.view(text) }
    }

    @ViewBuilder private func view(_ block: MarkdownBlock) -> some View {
        switch block {
        case .text(let body): inline(body).fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let body): inline(body).font(level == 1 ? .title3.weight(.bold) : level == 2 ? .headline : .subheadline.weight(.semibold)).padding(.top, 3).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        case .item(let mark, let depth, let body, let done):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                if let done { Image(systemName: done ? "checkmark.square" : "square").font(.caption).foregroundStyle(done ? VK.ok : VK.muted).accessibilityLabel(done ? "hecho" : "pendiente") }
                else { Text(mark).foregroundStyle(VK.venusText).monospacedDigit() }
                inline(body).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 14)
        case .quote(let body):
            inline(body).foregroundStyle(VK.muted).fixedSize(horizontal: false, vertical: true).padding(.leading, 10)
                .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1).fill(VK.venus.opacity(0.6)).frame(width: 2) }
        case .rule: Rectangle().fill(VK.line).frame(height: 1).padding(.vertical, 2).accessibilityHidden(true)
        case .code(let language, let body): CodeBlock(language: language, code: body, copies: !streaming)
        case .table(let header, let rows): table(header, rows)
        }
    }

    private func inline(_ body: String) -> Text { RowCache.inline(body, keep: !streaming).map { Text($0) } ?? Text(body) }

    private func table(_ header: [String], _ rows: [[String]]) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow { ForEach(Array(header.enumerated()), id: \.offset) { _, one in cell(one, strong: true) } }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    Rectangle().fill(VK.line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    GridRow { ForEach(Array(row.enumerated()), id: \.offset) { _, one in cell(one, strong: false) } }
                }
            }
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(VK.field.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(VK.line, lineWidth: 1))
            .padding(.bottom, 4)
        }
    }
    private func cell(_ body: String, strong: Bool) -> some View {
        inline(body).font(.footnote.weight(strong ? .semibold : .regular)).multilineTextAlignment(.leading).frame(maxWidth: 220, alignment: .leading).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 9).padding(.vertical, 6)
    }
}

/// Código tal cual, con desplazamiento al costado y un botón para copiarlo entero.
struct CodeBlock: View {
    var language: String
    var code: String
    var copies = true
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "código" : language).font(.caption2.weight(.semibold)).foregroundStyle(VK.muted)
                Spacer()
                if copies {
                    Button {
                        UIPasteboard.general.string = code
                        copied = true
                        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                    } label: { Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc").font(.caption2.weight(.semibold)).foregroundStyle(VK.venusText).frame(minHeight: 28) }
                        .buttonStyle(.plain).accessibilityLabel("Copiar el código")
                }
            }
            .padding(.horizontal, 10).padding(.top, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code).font(.footnote.monospaced()).foregroundStyle(VK.text).fixedSize(horizontal: true, vertical: true).padding(.horizontal, 10).padding(.bottom, 10).padding(.top, 2)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VK.field))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(VK.line, lineWidth: 1))
    }
}
