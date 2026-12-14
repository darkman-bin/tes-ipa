import SwiftUI
import UIKit

// MARK: - Shared helpers for the developer tools

/// Smart punctuation turns straight quotes into curly ones, which breaks code and JSON.
func straightQuotes(_ value: String) -> String {
    var fixed = value
    fixed = fixed.replacingOccurrences(of: "\u{201C}", with: "\"")
    fixed = fixed.replacingOccurrences(of: "\u{201D}", with: "\"")
    fixed = fixed.replacingOccurrences(of: "\u{2018}", with: "'")
    fixed = fixed.replacingOccurrences(of: "\u{2019}", with: "'")
    return fixed
}

struct CodeResultCard: View {
    let title: String
    let text: String
    var icon: String = "checkmark.seal.fill"
    var useTitle: String = ""
    var useAction: (() -> Void)? = nil
    @State private var copied = false

    private var shown: String {
        if text.utf8.count > 20_000 {
            return String(text.prefix(20_000)) + "\n…"
        }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: title, icon: icon)
            Text(shown)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
            if text.utf8.count > 20_000 {
                Text(T("العرض مختصر. انسخ النتيجة للحصول على الكل", "The preview is shortened. Copy the result to get everything"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                Button {
                    UIPasteboard.general.string = text
                    copied = true
                    Haptics.success()
                } label: {
                    ActionChip(title: copied ? T("تم النسخ", "Copied") : T("نسخ", "Copy"), icon: "doc.on.doc.fill")
                }
                ShareLink(item: text) {
                    ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
                }
                if let action = useAction {
                    Button {
                        action()
                        Haptics.select()
                    } label: {
                        ActionChip(title: useTitle.isEmpty ? T("استخدمه", "Use it") : useTitle, icon: "arrow.up.doc.fill")
                    }
                }
            }
        }
        .panel()
    }
}

/// A code editor box that keeps quotes straight.
struct CodeEditorBox: View {
    let title: String
    @Binding var text: String
    var minHeight: CGFloat = 220

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.system(size: 13, design: .monospaced))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .frame(minHeight: minHeight)
                .padding(8)
                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
                .onChange(of: text) { value in
                    let fixed = straightQuotes(value)
                    if fixed != value { text = fixed }
                }
        }
    }
}
