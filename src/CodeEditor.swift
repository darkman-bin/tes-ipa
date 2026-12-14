import SwiftUI
import UIKit

// MARK: - Languages

enum SyntaxRole {
    case keyword
    case string
    case comment
    case number
    case type
    case attribute
    case key
}

struct SyntaxLang {
    let name: String
    let rules: [(NSRegularExpression, SyntaxRole)]

    private static func make(_ pattern: String, _ options: NSRegularExpression.Options = []) -> NSRegularExpression? {
        return try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func words(_ list: [String]) -> String {
        return #"\b(?:"# + list.joined(separator: "|") + #")\b"#
    }

    private static func build(_ name: String, _ items: [(String, SyntaxRole, NSRegularExpression.Options)]) -> SyntaxLang {
        var rules: [(NSRegularExpression, SyntaxRole)] = []
        for item in items {
            if let regex = make(item.0, item.2) { rules.append((regex, item.1)) }
        }
        return SyntaxLang(name: name, rules: rules)
    }

    static let swift: SyntaxLang = {
        let keywords = ["import", "struct", "class", "enum", "protocol", "extension", "func", "var", "let", "if", "else",
                        "guard", "switch", "case", "default", "for", "while", "repeat", "in", "return", "break",
                        "continue", "fallthrough", "throw", "throws", "rethrows", "try", "catch", "do", "defer",
                        "init", "deinit", "self", "Self", "super", "nil", "true", "false", "static", "private",
                        "fileprivate", "internal", "public", "open", "final", "override", "mutating", "lazy",
                        "weak", "unowned", "inout", "where", "as", "is", "async", "await", "some", "any",
                        "typealias", "associatedtype", "subscript", "operator", "nonisolated", "convenience"]
        return build("swift", [
            (#"\b[A-Z][A-Za-z0-9_]*\b"#, SyntaxRole.type, []),
            (words(keywords), SyntaxRole.keyword, []),
            (#"\b(?:0x[0-9A-Fa-f_]+|\d[\d_]*(?:\.\d+)?)\b"#, SyntaxRole.number, []),
            (#"[@#][A-Za-z_][A-Za-z0-9_]*"#, SyntaxRole.attribute, []),
            ("\"\"\"[\\s\\S]*?\"\"\"", SyntaxRole.string, []),
            (#""(?:\\.|[^"\\\n])*""#, SyntaxRole.string, []),
            (#"/\*[\s\S]*?\*/"#, SyntaxRole.comment, []),
            (#"//[^\n]*"#, SyntaxRole.comment, [])
        ])
    }()

    static let script: SyntaxLang = {
        let keywords = ["function", "const", "let", "var", "return", "if", "else", "for", "while", "do", "switch", "case",
                        "default", "break", "continue", "new", "this", "class", "extends", "import", "export", "from",
                        "async", "await", "try", "catch", "finally", "throw", "typeof", "null", "undefined", "true",
                        "false", "interface", "type", "def", "elif", "pass", "lambda", "None", "True", "False", "and",
                        "or", "not", "with", "yield", "in", "is", "raise", "except"]
        return build("script", [
            (#"\b[A-Z][A-Za-z0-9_]*\b"#, SyntaxRole.type, []),
            (words(keywords), SyntaxRole.keyword, []),
            (#"\b\d[\d_]*(?:\.\d+)?\b"#, SyntaxRole.number, []),
            (#""(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'"#, SyntaxRole.string, []),
            (#"`[^`]*`"#, SyntaxRole.string, []),
            (#"/\*[\s\S]*?\*/"#, SyntaxRole.comment, []),
            (#"(?://|#)[^\n]*"#, SyntaxRole.comment, [])
        ])
    }()

    static let yaml: SyntaxLang = {
        return build("yaml", [
            (#"^\s*-?\s*[A-Za-z_][A-Za-z0-9_.-]*(?=\s*:)"#, SyntaxRole.key, [.anchorsMatchLines]),
            (#"\$\{\{[^}]*\}\}"#, SyntaxRole.attribute, []),
            (#"\b(?:true|false|null)\b"#, SyntaxRole.keyword, []),
            (#"\b\d[\d.]*\b"#, SyntaxRole.number, []),
            (#""(?:\\.|[^"\\\n])*"|'[^'\n]*'"#, SyntaxRole.string, []),
            (#"(?:^|\s)#[^\n]*"#, SyntaxRole.comment, [.anchorsMatchLines])
        ])
    }()

    static let json: SyntaxLang = {
        return build("json", [
            (#""(?:\\.|[^"\\\n])*"(?=\s*:)"#, SyntaxRole.key, []),
            (#""(?:\\.|[^"\\\n])*""#, SyntaxRole.string, []),
            (#"-?\b\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#, SyntaxRole.number, []),
            (#"\b(?:true|false|null)\b"#, SyntaxRole.keyword, [])
        ])
    }()

    static let plain = SyntaxLang(name: "plain", rules: [])

    static func forPath(_ path: String) -> SyntaxLang {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return swift
        case "js", "ts", "py", "sh", "css", "html": return script
        case "yml", "yaml": return yaml
        case "json", "plist": return json
        default: return plain
        }
    }
}

// MARK: - Colors

enum CodeColors {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> UIColor {
        return UIColor { trait in
            let value = trait.userInterfaceStyle == .dark ? dark : light
            let red = CGFloat((value >> 16) & 0xFF) / 255
            let green = CGFloat((value >> 8) & 0xFF) / 255
            let blue = CGFloat(value & 0xFF) / 255
            return UIColor(red: red, green: green, blue: blue, alpha: 1)
        }
    }

    static let keyword = dynamic(0xAD3DA4, 0xFC5FA3)
    static let string = dynamic(0xD12F1B, 0xFC6A5D)
    static let comment = dynamic(0x6C7986, 0x7F8C98)
    static let number = dynamic(0x272AD8, 0xD0BF69)
    static let type = dynamic(0x1C7A86, 0x5DD8FF)
    static let attribute = dynamic(0x9B5A1F, 0xFD8F3F)
    static let key = dynamic(0x0F68A0, 0x6BDFFF)

    static func color(_ role: SyntaxRole) -> UIColor {
        switch role {
        case .keyword: return keyword
        case .string: return string
        case .comment: return comment
        case .number: return number
        case .type: return type
        case .attribute: return attribute
        case .key: return key
        }
    }
}

// MARK: - Highlighter

@MainActor
final class CodeHighlighter {
    let lang: SyntaxLang
    let font: UIFont

    init(lang: SyntaxLang, size: CGFloat) {
        self.lang = lang
        self.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        return [.font: font, .foregroundColor: UIColor.label]
    }

    func apply(_ storage: NSTextStorage, range: NSRange) {
        let length = storage.length
        if length == 0 { return }
        let safe = NSIntersectionRange(range, NSRange(location: 0, length: length))
        if safe.length == 0 { return }
        let text = storage.string
        storage.beginEditing()
        storage.setAttributes(baseAttributes, range: safe)
        for rule in lang.rules {
            let color = CodeColors.color(rule.1)
            rule.0.enumerateMatches(in: text, options: [], range: safe) { match, _, _ in
                if let found = match?.range {
                    storage.addAttribute(.foregroundColor, value: color, range: found)
                }
            }
        }
        storage.endEditing()
    }

    func applyAll(_ storage: NSTextStorage) {
        apply(storage, range: NSRange(location: 0, length: storage.length))
    }
}

// MARK: - Controller

@MainActor
final class CodeEditorController: ObservableObject {
    weak var textView: UITextView? = nil
    @Published var caret = "1:1"

    func insert(_ text: String) {
        guard let view = textView else { return }
        view.insertText(text)
    }

    func undo() {
        textView?.undoManager?.undo()
    }

    func redo() {
        textView?.undoManager?.redo()
    }

    func hideKeyboard() {
        textView?.resignFirstResponder()
    }

    func find() {
        guard let view = textView else { return }
        view.becomeFirstResponder()
        view.findInteraction?.presentFindNavigator(showingReplace: true)
    }

    func jump(toLine line: Int) {
        guard let view = textView else { return }
        let storage = view.textStorage
        let text = storage.string as NSString
        var current = 1
        var location = 0
        while current < line && location < text.length {
            let range = text.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(range)
            current += 1
        }
        if location > text.length { location = text.length }
        let lineRange = text.lineRange(for: NSRange(location: min(location, max(0, text.length - 1)), length: 0))
        view.selectedRange = NSRange(location: lineRange.location, length: 0)
        view.scrollRangeToVisible(lineRange)
        let mark = UIColor.systemYellow.withAlphaComponent(0.35)
        storage.addAttribute(.backgroundColor, value: mark, range: lineRange)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak storage] in
            guard let storage = storage else { return }
            let full = NSRange(location: 0, length: storage.length)
            let safe = NSIntersectionRange(lineRange, full)
            if safe.length > 0 { storage.removeAttribute(.backgroundColor, range: safe) }
        }
    }

    var currentText: String {
        return textView?.text ?? ""
    }
}

// MARK: - Keyboard bar

@MainActor
enum CodeKeyboardBar {
    private static let symbols = ["{", "}", "(", ")", "[", "]", "<", ">", "\"", "'", ";", ":", "=", "!", "?", ".", ",",
                                  "/", "\\", "|", "&", "_", "$", "#", "@", "+", "-", "*", "%", "`", "~"]

    static func make(_ controller: CodeEditorController) -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 44), inputViewStyle: .keyboard)
        bar.allowsSelfSizing = true
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsHorizontalScrollIndicator = false
        bar.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        stack.addArrangedSubview(button(title: nil, image: "keyboard.chevron.compact.down") { controller.hideKeyboard() })
        stack.addArrangedSubview(button(title: "⇥", image: nil) { controller.insert("    ") })
        stack.addArrangedSubview(button(title: nil, image: "arrow.uturn.backward") { controller.undo() })
        stack.addArrangedSubview(button(title: nil, image: "arrow.uturn.forward") { controller.redo() })
        for symbol in symbols {
            stack.addArrangedSubview(button(title: symbol, image: nil) { controller.insert(symbol) })
        }

        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 44),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
        ])
        return bar
    }

    private static func button(title: String?, image: String?, action: @escaping () -> Void) -> UIButton {
        let button = UIButton(type: .system)
        if let title = title {
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .medium)
        }
        if let image = image {
            button.setImage(UIImage(systemName: image), for: .normal)
        }
        button.backgroundColor = UIColor.tertiarySystemFill
        button.layer.cornerRadius = 8
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 34).isActive = true
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return button
    }
}

// MARK: - Text view

struct CodeTextView: UIViewRepresentable {
    @Binding var text: String
    let language: SyntaxLang
    let controller: CodeEditorController
    var fontSize: CGFloat = 13

    func makeCoordinator() -> Coordinator {
        return Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = UIColor.clear
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.spellCheckingType = .no
        view.keyboardDismissMode = .interactive
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 10, left: 6, bottom: 60, right: 6)
        view.isFindInteractionEnabled = true
        view.font = context.coordinator.highlighter.font
        view.textColor = UIColor.label
        view.semanticContentAttribute = .forceLeftToRight
        view.textAlignment = .left
        view.inputAccessoryView = CodeKeyboardBar.make(controller)
        view.text = text
        context.coordinator.highlighter.applyAll(view.textStorage)
        controller.textView = view
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        controller.textView = view
        if view.text != text {
            let selection = view.selectedRange
            view.text = text
            context.coordinator.highlighter.applyAll(view.textStorage)
            let length = (view.text as NSString).length
            if selection.location <= length {
                view.selectedRange = NSRange(location: selection.location, length: 0)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: CodeTextView
        let highlighter: CodeHighlighter
        private var pending: DispatchWorkItem? = nil

        init(parent: CodeTextView) {
            self.parent = parent
            self.highlighter = CodeHighlighter(lang: parent.language, size: parent.fontSize)
        }

        func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String) -> Bool {
            if replacement == "\n" {
                let ns = textView.text as NSString
                let lineRange = ns.lineRange(for: NSRange(location: min(range.location, ns.length), length: 0))
                let line = ns.substring(with: lineRange)
                var indent = ""
                for character in line {
                    if character == " " || character == "\t" { indent.append(character) } else { break }
                }
                if range.location > 0 && range.location <= ns.length {
                    let before = ns.character(at: range.location - 1)
                    if before == 0x7B || before == 0x28 || before == 0x5B { indent += "    " }
                }
                if !indent.isEmpty {
                    textView.insertText("\n" + indent)
                    return false
                }
            }
            return true
        }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            let ns = textView.text as NSString
            let spot = min(textView.selectedRange.location, ns.length)
            let paragraph = ns.paragraphRange(for: NSRange(location: spot, length: 0))
            highlighter.apply(textView.textStorage, range: paragraph)
            textView.typingAttributes = highlighter.baseAttributes
            pending?.cancel()
            let work = DispatchWorkItem { [weak self, weak textView] in
                guard let self = self, let textView = textView else { return }
                self.highlighter.applyAll(textView.textStorage)
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7, execute: work)
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            let ns = textView.text as NSString
            let spot = min(textView.selectedRange.location, ns.length)
            var line = 1
            var column = 1
            var index = 0
            while index < spot {
                if ns.character(at: index) == 0x0A {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
                index += 1
            }
            parent.controller.caret = String(line) + ":" + String(column)
        }
    }
}

struct CaretLabel: View {
    @ObservedObject var controller: CodeEditorController

    var body: some View {
        Text(controller.caret)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(.secondary)
    }
}
