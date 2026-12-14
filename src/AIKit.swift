import SwiftUI
import UIKit
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - Settings

enum AIProvider: String, CaseIterable {
    case claude
    case device

    var title: String {
        switch self {
        case .claude: return T("Claude (إنترنت)", "Claude (online)")
        case .device: return T("على الجهاز (بدون إنترنت)", "On-device (offline)")
        }
    }
}

struct AIFailure: LocalizedError {
    let message: String
    var errorDescription: String? { return message }
}

struct AIMessage: Codable, Identifiable {
    var id = UUID()
    var role: String
    var text: String
}

enum AISettings {
    static let models = ["claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5-5"]

    static var provider: AIProvider {
        return AIProvider(rawValue: Prefs.string("ai.provider", "claude")) ?? AIProvider.claude
    }

    static var model: String {
        if AIEndpoint.isCustom { return AIEndpoint.customModel }
        let saved = Prefs.string("ai.model", models[0]).trimmed
        return saved.isEmpty ? models[0] : saved
    }

    /// The key of the service in use (Anthropic or the custom provider).
    static var apiKey: String {
        if AIEndpoint.isCustom { return AIEndpoint.customKey }
        return KeychainStore.read("ai.key").trimmed
    }

    static func saveKey(_ value: String) {
        KeychainStore.write("ai.key", value.trimmed)
    }

    static func modelLabel(_ id: String) -> String {
        switch id {
        case "claude-sonnet-5-5": return T("Sonnet 5.5 (متوازن)", "Sonnet 5.5 (balanced)")
        case "claude-haiku-5-5": return T("Haiku 5.5 (سريع ورخيص)", "Haiku 5.5 (fast, cheap)")
        case "claude-opus-5-5": return T("Opus 5.5 (الأقوى)", "Opus 5.5 (strongest)")
        default: return id
        }
    }
}

// MARK: - Claude API

@MainActor
enum ClaudeClient {
    static func explain(_ code: Int, _ body: String) -> String {
        var detail = ""
        if let data = body.data(using: .utf8),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = object["error"] as? [String: Any],
           let message = err["message"] as? String {
            detail = message
        }
        var head = "HTTP " + String(code)
        switch code {
        case 401:
            head = T("مفتاح Claude غير صالح", "The Claude API key is invalid")
        case 403:
            head = T("المفتاح ما عنده صلاحية", "The key has no permission")
        case 404:
            head = T("اسم الموديل غير موجود", "Model name not found")
        case 429:
            head = T("وصلت للحد المسموح، جرّب بعد شوي", "Rate limit reached, try again shortly")
        case 529:
            head = T("الخدمة مشغولة، جرّب بعد شوي", "The service is overloaded, try again shortly")
        default:
            break
        }
        if detail.isEmpty { return head }
        return head + "\n" + detail
    }

    /// Streams the answer. `onText` receives the full text so far.
    static func stream(system: String, messages: [AIMessage], maxTokens: Int,
                       onText: (String) -> Void) async throws -> String {
        let key = AISettings.apiKey
        if key.isEmpty {
            throw AIFailure(message: T("ما في مفتاح Claude. أضفه من إعدادات الذكاء", "No Claude key. Add it in the AI settings"))
        }
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else {
            throw AIFailure(message: T("رابط غير صالح", "Invalid URL"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 180
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")

        var list: [[String: String]] = []
        for message in messages where !message.text.trimmed.isEmpty {
            list.append(["role": message.role, "content": message.text])
        }
        if AIEndpoint.isCustom {
            var plain: JDict = ["max_tokens": maxTokens, "messages": list]
            if !system.isEmpty { plain["system"] = system }
            let reply = try await LLM.send(plain, timeout: 180)
            var text = ""
            for block in (reply["content"] as? [JDict]) ?? [] where (block["type"] as? String) == "text" {
                text += (block["text"] as? String) ?? ""
            }
            onText(text)
            return text
        }
        var payload: [String: Any] = [
            "model": AISettings.model,
            "max_tokens": maxTokens,
            "stream": true,
            "messages": list
        ]
        if !system.isEmpty { payload["system"] = system }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await URLSession.shared.bytes(for: request)
        } catch {
            throw AIFailure(message: T("تعذر الاتصال بالإنترنت", "Could not reach the network"))
        }
        guard let http = response as? HTTPURLResponse else {
            throw AIFailure(message: T("استجابة غير مفهومة", "Unexpected response"))
        }
        if http.statusCode != 200 {
            var body = ""
            do {
                for try await line in bytes.lines {
                    body += line + "\n"
                    if body.count > 3000 { break }
                }
            } catch {
                body = ""
            }
            throw AIFailure(message: explain(http.statusCode, body))
        }

        var full = ""
        do {
            for try await line in bytes.lines {
                if !line.hasPrefix("data:") { continue }
                let text = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                guard let data = text.data(using: .utf8) else { continue }
                guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                let kind = (object["type"] as? String) ?? ""
                if kind == "content_block_delta" {
                    if let delta = object["delta"] as? [String: Any], let piece = delta["text"] as? String {
                        full += piece
                        onText(full)
                    }
                } else if kind == "error" {
                    var message = T("خطأ من الخدمة", "Service error")
                    if let err = object["error"] as? [String: Any], let detail = err["message"] as? String {
                        message = detail
                    }
                    throw AIFailure(message: message)
                }
            }
        } catch let failure as AIFailure {
            throw failure
        } catch {
            if full.isEmpty && !Task.isCancelled {
                throw AIFailure(message: T("انقطع الاتصال", "The connection dropped"))
            }
        }
        return full
    }
}

// MARK: - On-device model

enum OnDeviceAI {
    /// Whether the on-device model can answer right now, and if not, why.
    static var status: (ok: Bool, message: String) {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                return (true, "")
            case .unavailable(let reason):
                let name = String(describing: reason)
                if name.contains("deviceNotEligible") {
                    return (false, T("جهازك لا يدعم Apple Intelligence", "This device does not support Apple Intelligence"))
                }
                if name.contains("appleIntelligenceNotEnabled") {
                    return (false, T("فعّل Apple Intelligence من إعدادات الآيفون", "Turn on Apple Intelligence in iPhone settings"))
                }
                if name.contains("modelNotReady") {
                    return (false, T("النموذج ما زال يتحمّل، جرّب بعد شوي", "The model is still downloading, try again shortly"))
                }
                return (false, T("النموذج غير متاح الآن", "The model is not available right now"))
            @unknown default:
                return (false, T("النموذج غير متاح الآن", "The model is not available right now"))
            }
        }
        #endif
        return (false, T("يتطلب iOS 26 وجهازاً يدعم Apple Intelligence", "Requires iOS 26 and a device with Apple Intelligence"))
    }

    static var supportsArabic: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            return SystemLanguageModel.default.supportsLocale(Locale(identifier: "ar"))
        }
        #endif
        return false
    }

    static func respond(system: String, prompt: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: system)
            do {
                let response = try await session.respond(to: prompt)
                return response.content
            } catch {
                throw AIFailure(message: T("فشل النموذج على الجهاز", "The on-device model failed") + "\n" + error.localizedDescription)
            }
        }
        #endif
        throw AIFailure(message: status.message)
    }
}

// MARK: - Engine

@MainActor
enum AIEngine {
    static var provider: AIProvider { return AISettings.provider }

    /// nil when ready, otherwise the reason it is not.
    static var problem: String? {
        switch provider {
        case .claude:
            if AISettings.apiKey.isEmpty {
                return T("أضف المفتاح من إعدادات الذكاء", "Add your key in the AI settings")
            }
            return nil
        case .device:
            let state = OnDeviceAI.status
            return state.ok ? nil : state.message
        }
    }

    static var label: String {
        switch provider {
        case .claude: return AIEndpoint.serviceName + " · " + AISettings.model
        case .device: return T("على الجهاز", "On-device")
        }
    }

    static let baseSystem = "You are Darkman AI, a concise assistant inside an iPhone app made by Darkman. " +
        "Answer in the same language the user writes in (Arabic users write Gulf Arabic, answer in clear Arabic). " +
        "Keep answers short enough for a phone screen. Put code in fenced code blocks."

    static func run(system: String, prompt: String, maxTokens: Int = 2000,
                    onPartial: (String) -> Void) async throws -> String {
        if let reason = problem { throw AIFailure(message: reason) }
        switch provider {
        case .claude:
            let message = AIMessage(role: "user", text: prompt)
            return try await ClaudeClient.stream(system: system, messages: [message], maxTokens: maxTokens, onText: onPartial)
        case .device:
            let text = try await OnDeviceAI.respond(system: system, prompt: prompt)
            onPartial(text)
            return text
        }
    }

    static func chat(history: [AIMessage], onPartial: (String) -> Void) async throws -> String {
        if let reason = problem { throw AIFailure(message: reason) }
        switch provider {
        case .claude:
            return try await ClaudeClient.stream(system: baseSystem, messages: history, maxTokens: 3000, onText: onPartial)
        case .device:
            var prompt = ""
            let recent = history.suffix(7)
            if recent.count > 1 {
                prompt += "Conversation so far:\n"
                for message in recent.dropLast() {
                    let who = message.role == "user" ? "User" : "Assistant"
                    prompt += who + ": " + String(message.text.prefix(1200)) + "\n"
                }
                prompt += "\nAnswer the last user message:\n"
            }
            prompt += recent.last?.text ?? ""
            let text = try await OnDeviceAI.respond(system: baseSystem, prompt: prompt)
            onPartial(text)
            return text
        }
    }
}

// MARK: - Quick tasks

enum AIQuickTask: String, CaseIterable, Identifiable {
    case summary
    case points
    case tasks
    case toEnglish
    case toArabic
    case proofread

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .summary: return T("لخّص", "Summarize")
        case .points: return T("نقاط رئيسية", "Key points")
        case .tasks: return T("استخرج المهام", "Extract tasks")
        case .toEnglish: return T("ترجم للإنجليزي", "To English")
        case .toArabic: return T("ترجم للعربي", "To Arabic")
        case .proofread: return T("صحّح النص", "Proofread")
        }
    }

    var icon: String {
        switch self {
        case .summary: return "text.alignleft"
        case .points: return "list.bullet"
        case .tasks: return "checklist"
        case .toEnglish: return "character.bubble"
        case .toArabic: return "character.book.closed"
        case .proofread: return "checkmark.seal"
        }
    }

    var instruction: String {
        switch self {
        case .summary: return "Summarize the text below in a short paragraph. Use the same language as the text."
        case .points: return "List the key points of the text below as short bullet points. Use the same language as the text."
        case .tasks: return "Extract every action item, task or deadline from the text below as a checklist. Use the same language as the text. If there are none, say so."
        case .toEnglish: return "Translate the text below to natural English. Output only the translation."
        case .toArabic: return "Translate the text below to clear Arabic. Output only the translation."
        case .proofread: return "Fix spelling, grammar and punctuation of the text below without changing its meaning or language. Output only the corrected text."
        }
    }
}

// MARK: - Shared views

struct RichPart: Identifiable {
    let id: Int
    let isCode: Bool
    let body: String
}

enum RichText {
    static func split(_ text: String) -> [RichPart] {
        let pieces = text.components(separatedBy: "```")
        var out: [RichPart] = []
        for (index, piece) in pieces.enumerated() {
            if index % 2 == 1 {
                var body = piece
                if let newline = body.firstIndex(of: "\n") {
                    let first = body[body.startIndex..<newline]
                    if !first.contains(" ") && first.count < 20 {
                        body = String(body[body.index(after: newline)...])
                    }
                }
                out.append(RichPart(id: index, isCode: true, body: body.trimmingCharacters(in: .newlines)))
            } else if !piece.trimmed.isEmpty {
                out.append(RichPart(id: index, isCode: false, body: piece.trimmed))
            }
        }
        return out
    }

    static func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let value = try? AttributedString(markdown: text, options: options) { return value }
        return AttributedString(text)
    }
}

struct CodeSnippetBox: View {
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Button {
                UIPasteboard.general.string = code
                copied = true
                Haptics.success()
            } label: {
                Label(copied ? T("تم النسخ", "Copied") : T("نسخ", "Copy"), systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .environment(\.layoutDirection, LayoutDirection.leftToRight)
        }
        .padding(10)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Light markdown (headings, lists, quotes, tables)

struct MDLine: Identifiable {
    enum Kind {
        case paragraph
        case heading
        case bullet
        case number
        case quote
        case table
        case rule
    }

    let id: Int
    let kind: Kind
    let text: String
    var level: Int = 0
    var mark: String = ""
}

enum MarkdownParse {
    private static func numberPrefix(_ line: String) -> (String, String)? {
        var digits = ""
        for character in line {
            if character.isNumber {
                digits.append(character)
            } else {
                break
            }
        }
        if digits.isEmpty || digits.count > 3 { return nil }
        let rest = line.dropFirst(digits.count)
        if rest.hasPrefix(". ") || rest.hasPrefix(") ") {
            return (digits, String(rest.dropFirst(2)))
        }
        return nil
    }

    static func lines(_ text: String) -> [MDLine] {
        var out: [MDLine] = []
        var paragraph: [String] = []
        var table: [String] = []

        func flush() {
            if !paragraph.isEmpty {
                out.append(MDLine(id: out.count, kind: .paragraph, text: paragraph.joined(separator: "\n")))
                paragraph = []
            }
            if !table.isEmpty {
                out.append(MDLine(id: out.count, kind: .table, text: table.joined(separator: "\n")))
                table = []
            }
        }

        for raw in text.components(separatedBy: "\n") {
            let indent = raw.prefix(while: { $0 == " " }).count
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("|") {
                if !paragraph.isEmpty {
                    out.append(MDLine(id: out.count, kind: .paragraph, text: paragraph.joined(separator: "\n")))
                    paragraph = []
                }
                table.append(line)
                continue
            }
            if !table.isEmpty { flush() }
            if line.isEmpty {
                flush()
                continue
            }
            if line == "---" || line == "***" || line == "___" {
                flush()
                out.append(MDLine(id: out.count, kind: .rule, text: ""))
                continue
            }
            if line.hasPrefix("#") {
                let level = line.prefix(while: { $0 == "#" }).count
                let rest = line.dropFirst(level)
                if level <= 4 && rest.hasPrefix(" ") {
                    flush()
                    out.append(MDLine(id: out.count, kind: .heading, text: String(rest.dropFirst()), level: level))
                    continue
                }
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush()
                out.append(MDLine(id: out.count, kind: .bullet, text: String(line.dropFirst(2)), level: min(indent / 2, 3)))
                continue
            }
            if let pair = numberPrefix(line) {
                flush()
                out.append(MDLine(id: out.count, kind: .number, text: pair.1, level: min(indent / 2, 3), mark: pair.0))
                continue
            }
            if line.hasPrefix(">") {
                flush()
                out.append(MDLine(id: out.count, kind: .quote, text: String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                continue
            }
            paragraph.append(line)
        }
        flush()
        return out
    }

    /// Turns a markdown table into aligned plain text.
    static func tableText(_ text: String) -> String {
        var rows: [[String]] = []
        for line in text.components(separatedBy: "\n") {
            var cells = line.split(separator: "|", omittingEmptySubsequences: false).map { String($0).trimmingCharacters(in: .whitespaces) }
            if cells.first == "" { cells.removeFirst() }
            if cells.last == "" { cells.removeLast() }
            let divider = cells.allSatisfy { cell in !cell.isEmpty && cell.allSatisfy { $0 == "-" || $0 == ":" } }
            if !divider { rows.append(cells) }
        }
        let columns = rows.map { $0.count }.max() ?? 0
        var widths = Array(repeating: 0, count: columns)
        for row in rows {
            for (index, cell) in row.enumerated() { widths[index] = max(widths[index], min(cell.count, 28)) }
        }
        var out: [String] = []
        for (rowIndex, row) in rows.enumerated() {
            var line = ""
            for index in 0..<columns {
                let cell = index < row.count ? String(row[index].prefix(28)) : ""
                line += cell + String(repeating: " ", count: max(0, widths[index] - cell.count))
                if index < columns - 1 { line += "  │ " }
            }
            out.append(line)
            if rowIndex == 0 && rows.count > 1 {
                out.append(widths.map { String(repeating: "─", count: $0) }.joined(separator: "──┼─"))
            }
        }
        return out.joined(separator: "\n")
    }
}

struct MarkdownBlock: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ForEach(MarkdownParse.lines(text)) { line in
                row(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ line: MDLine) -> some View {
        switch line.kind {
        case .paragraph:
            Text(RichText.inline(line.text))
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .heading:
            Text(RichText.inline(line.text))
                .font(line.level <= 1 ? Font.title3.weight(.bold) : (line.level == 2 ? Font.headline : Font.subheadline.weight(.bold)))
                .padding(.top, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .bullet:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(line.level == 0 ? "•" : "◦")
                    .font(.body.weight(.bold))
                    .foregroundStyle(.tint)
                Text(RichText.inline(line.text))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(line.level) * 16)
        case .number:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(line.mark + ".")
                    .font(.body.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.tint)
                Text(RichText.inline(line.text))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.leading, CGFloat(line.level) * 16)
        case .quote:
            Text(RichText.inline(line.text))
                .font(.body)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Color.accentColor.opacity(0.6)).frame(width: 3)
                }
        case .table:
            ScrollView(.horizontal, showsIndicators: false) {
                Text(MarkdownParse.tableText(line.text))
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
            }
            .padding(10)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .rule:
            Divider().padding(.vertical, 2)
        }
    }
}

struct RichAnswer: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(RichText.split(text)) { part in
                if part.isCode {
                    CodeSnippetBox(code: part.body)
                } else {
                    MarkdownBlock(text: part.body)
                }
            }
        }
    }
}

struct AIAnswerCard: View {
    let title: String
    let text: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: title, icon: "sparkles")
                MiniButton(symbol: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = text
                    copied = true
                    Haptics.success()
                }
                ShareLink(item: text) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.07), in: Circle())
                }
            }
            RichAnswer(text: text)
        }
        .panel()
    }
}

/// Buttons that run a quick AI task on `text` and show the answer under them.
struct AIQuickPanel: View {
    let text: String
    @AppStorage("ai.provider") private var providerRaw = "claude"
    @State private var running: AIQuickTask? = nil
    @State private var answer = ""
    @State private var answerTitle = ""
    @State private var problem: String? = nil
    @State private var showSettings = false

    private let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(title: T("الذكاء الاصطناعي", "AI tools"), icon: "sparkles")
                MiniButton(symbol: "slider.horizontal.3") { showSettings = true }
            }
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(AIQuickTask.allCases) { task in
                    Button {
                        run(task)
                    } label: {
                        HStack(spacing: 6) {
                            if running == task {
                                ProgressView().scaleEffect(0.8)
                            } else {
                                Image(systemName: task.icon)
                            }
                            Text(task.title).lineLimit(1)
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .glass(14)
                    }
                    .disabled(running != nil || text.trimmed.isEmpty)
                }
            }
            if let message = problem {
                NoticeView(text: message, style: "warning")
            }
            if !answer.isEmpty {
                AIAnswerCard(title: answerTitle, text: answer)
            }
        }
        .panel()
        .sheet(isPresented: $showSettings) {
            AISettingsSheet()
        }
    }

    private func run(_ task: AIQuickTask) {
        problem = nil
        running = task
        answer = ""
        answerTitle = task.title
        let source = String(text.prefix(12_000))
        Task { @MainActor in
            do {
                let system = AIEngine.baseSystem + " " + task.instruction
                let result = try await AIEngine.run(system: system, prompt: source, maxTokens: 2000, onPartial: { partial in
                    answer = partial
                })
                answer = result
            } catch {
                problem = error.localizedDescription
            }
            running = nil
        }
    }
}

// MARK: - Settings sheet

struct AISettingsSheet: View {
    @AppStorage("ai.provider") private var providerRaw = "claude"

    private var providerBinding: Binding<String> {
        return Binding<String>(
            get: { providerRaw },
            set: { value in providerRaw = value })
    }

    var body: some View {
        SheetPage(title: T("إعدادات الذكاء", "AI settings")) {
            VStack(alignment: .leading, spacing: 12) {
                MenuPicker(title: T("المصدر", "Provider"),
                           options: AIProvider.allCases.map { $0.rawValue },
                           label: { (value: String) -> String in
                               return (AIProvider(rawValue: value) ?? AIProvider.claude).title
                           },
                           selection: providerBinding)
                if providerRaw == AIProvider.claude.rawValue {
                    AIEndpointSection()
                } else {
                    deviceStatus
                }
            }
            .panel()
        }
    }

    @ViewBuilder
    private var deviceStatus: some View {
        let state = OnDeviceAI.status
        if state.ok {
            NoticeView(text: T("النموذج على الجهاز جاهز. يشتغل بدون إنترنت وبدون مفتاح.", "The on-device model is ready. It works offline and needs no key."),
                       style: "success")
            if !OnDeviceAI.supportsArabic {
                NoticeView(text: T("النموذج ما يدعم العربية على جهازك حالياً. الإنجليزي أدق.", "The model does not support Arabic on this device right now. English works best."),
                           style: "warning")
            }
        } else {
            NoticeView(text: state.message, style: "warning")
        }
    }
}

// MARK: - Chat

@MainActor
final class AIChatModel: ObservableObject {
    @Published var messages: [AIMessage] = []
    @Published var busy = false
    @Published var error: String? = nil
    private var task: Task<Void, Never>? = nil

    init() {
        if let data = UserDefaults.standard.data(forKey: "ai.chat"),
           let list = try? JSONDecoder().decode([AIMessage].self, from: data) {
            messages = list
        }
    }

    private func save() {
        let keep = Array(messages.suffix(40))
        if let data = try? JSONEncoder().encode(keep) {
            UserDefaults.standard.set(data, forKey: "ai.chat")
        }
    }

    func send(_ text: String) {
        let clean = text.trimmed
        if clean.isEmpty || busy { return }
        error = nil
        messages.append(AIMessage(role: "user", text: clean))
        let history = messages
        messages.append(AIMessage(role: "assistant", text: ""))
        let slot = messages.count - 1
        busy = true
        task = Task { @MainActor [self] in
            do {
                let result = try await AIEngine.chat(history: history, onPartial: { partial in
                    if slot < self.messages.count { self.messages[slot].text = partial }
                })
                if slot < messages.count { messages[slot].text = result }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            if slot < messages.count && messages[slot].text.isEmpty {
                messages.remove(at: slot)
            }
            busy = false
            save()
        }
    }

    func stop() {
        task?.cancel()
    }

    func clear() {
        task?.cancel()
        messages = []
        error = nil
        busy = false
        UserDefaults.standard.removeObject(forKey: "ai.chat")
    }
}

struct ChatBubble: View {
    let message: AIMessage

    var body: some View {
        let isUser = message.role == "user"
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(alignment: .top, spacing: 0) {
            if isUser { Spacer(minLength: 44) }
            Group {
                if isUser {
                    Text(message.text)
                        .font(.body)
                        .foregroundStyle(.white)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .tintFill(shape)
                } else if message.text.isEmpty {
                    ProgressView()
                        .padding(14)
                        .glass(18)
                } else {
                    RichAnswer(text: message.text)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .glass(18)
                }
            }
            if !isUser { Spacer(minLength: 24) }
        }
    }
}

struct AIChatTool: View {
    @StateObject private var model = AIChatModel()
    @AppStorage("ai.provider") private var providerRaw = "claude"
    @State private var input = ""
    @State private var showSettings = false

    var body: some View {
        ZStack {
            BackgroundView()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        statusChip
                        if model.messages.isEmpty {
                            EmptyState(icon: "sparkles", title: T("اسألني أي شيء", "Ask me anything"),
                                       text: T("كود، ترجمة، أفكار، شرح أخطاء…", "Code, translation, ideas, explaining errors…"))
                        }
                        ForEach(model.messages) { message in
                            ChatBubble(message: message)
                        }
                        if let message = model.error {
                            NoticeView(text: message, style: "error")
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: model.messages.last?.text) { _ in
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { inputBar }
        .navigationTitle(T("مساعد الذكاء", "AI assistant"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        showSettings = true
                    } label: {
                        Label(T("الإعدادات", "Settings"), systemImage: "slider.horizontal.3")
                    }
                    Button(role: .destructive) {
                        model.clear()
                    } label: {
                        Label(T("مسح المحادثة", "Clear chat"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            AISettingsSheet()
        }
    }

    private var statusChip: some View {
        let problem = AIEngine.problem
        return Button {
            showSettings = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: problem == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(problem == nil ? Color.green : Color.orange)
                Text(problem ?? AIEngine.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glass(14)
        }
        .buttonStyle(PressStyle())
        .id(providerRaw)
    }

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(T("اكتب سؤالك…", "Ask something…"), text: $input, axis: .vertical)
                .lineLimit(1...5)
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .glass(22)
            Button {
                if model.busy {
                    model.stop()
                } else {
                    let text = input
                    input = ""
                    Haptics.tap()
                    model.send(text)
                }
            } label: {
                Image(systemName: model.busy ? "stop.fill" : "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .tintFill(Circle())
            }
            .disabled(!model.busy && input.trimmed.isEmpty)
            .opacity(!model.busy && input.trimmed.isEmpty ? 0.5 : 1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }
}
