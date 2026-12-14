import SwiftUI
import UIKit

// MARK: - Which service answers

/// "official" talks to Anthropic directly. "custom" talks to any compatible service,
/// for example MiraiAPI, in Anthropic format or OpenAI format.
enum AIEndpoint {
    static let defaultBase = "https://api.miraiapi.com/v1"
    static let customModels = ["claude-sonnet-5", "claude-opus-5", "ccmax-claude-opus-5.5", "ccmax-claude-5.5",
                               "claude-fable-5", "claude-opus-4.8", "claude-opus-4.7", "claude-opus-4.6"]

    static var isCustom: Bool {
        return Prefs.string("ai.endpoint", "official") == "custom"
    }

    static var base: String {
        var text = Prefs.string("ai.custom.base", defaultBase).trimmed
        if text.isEmpty { text = defaultBase }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        for tail in ["/chat/completions", "/messages"] where text.hasSuffix(tail) {
            text.removeLast(tail.count)
        }
        return text
    }

    static var customKey: String {
        return KeychainStore.read("ai.custom.key").trimmed
    }

    static func saveCustomKey(_ value: String) {
        KeychainStore.write("ai.custom.key", value.trimmed)
    }

    static var customModel: String {
        let saved = Prefs.string("ai.custom.model", customModels[0]).trimmed
        return saved.isEmpty ? customModels[0] : saved
    }

    /// "auto", "anthropic" or "openai"
    static var format: String {
        return Prefs.string("ai.custom.format", "auto")
    }

    static var detected: String {
        return Prefs.string("ai.custom.detected", "")
    }

    static var serviceName: String {
        if !isCustom { return "Claude" }
        let host = URL(string: base)?.host ?? base
        if host.contains("mirai") { return "MiraiAPI" }
        return host
    }
}

// MARK: - One entry point for every AI request

@MainActor
enum LLM {
    private struct Reply {
        let status: Int
        let data: Data
    }

    private static func post(_ url: URL, _ headers: [String: String], _ body: JDict, timeout: Double) async throws -> Reply {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        return Reply(status: (response as? HTTPURLResponse)?.statusCode ?? 0, data: data)
    }

    private static func object(_ data: Data) -> JDict? {
        return (try? JSONSerialization.jsonObject(with: data)) as? JDict
    }

    /// Sends an Anthropic-style payload and always returns an Anthropic-style reply
    /// (content blocks, stop_reason, usage), whatever the service speaks.
    static func send(_ payload: JDict, timeout: Double = 600) async throws -> JDict {
        var body = payload
        body.removeValue(forKey: "stream")
        if !AIEndpoint.isCustom {
            body["model"] = AISettings.model
            return try await withRetry { try await anthropic(body, base: "https://api.anthropic.com/v1", key: AISettings.apiKey, timeout: timeout) }
        }
        let key = AIEndpoint.customKey
        if key.isEmpty {
            throw AIFailure(message: T("ما في مفتاح للمزوّد المخصص. أضفه من الإعدادات", "No key for the custom provider. Add it in settings"))
        }
        body["model"] = AIEndpoint.customModel
        let base = AIEndpoint.base
        var order: [String] = []
        switch AIEndpoint.format {
        case "anthropic": order = ["anthropic"]
        case "openai": order = ["openai"]
        default: order = AIEndpoint.detected == "openai" ? ["openai", "anthropic"] : ["anthropic", "openai"]
        }
        var lastError: Error? = nil
        for kind in order {
            do {
                let result = try await withRetry { () async throws -> JDict in
                    if kind == "openai" { return try await openAI(body, base: base, key: key, timeout: timeout) }
                    return try await anthropic(body, base: base, key: key, timeout: timeout)
                }
                if AIEndpoint.format == "auto" { UserDefaults.standard.set(kind, forKey: "ai.custom.detected") }
                return result
            } catch let failure as FormatMismatch {
                lastError = AIFailure(message: failure.message)
                continue
            }
        }
        throw lastError ?? AIFailure(message: T("فشل الطلب", "The request failed"))
    }

    /// Thrown when the service clearly does not speak this format, so the other one is tried.
    private struct FormatMismatch: Error {
        let message: String
    }

    private static func withRetry(_ work: () async throws -> JDict) async throws -> JDict {
        var last: Error? = nil
        for attempt in 0..<3 {
            if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 4_000_000_000) }
            do {
                return try await work()
            } catch let busy as Busy {
                last = AIFailure(message: busy.message)
            }
        }
        throw last ?? AIFailure(message: T("الخدمة مشغولة، جرّب بعد شوي", "The service is busy, try again shortly"))
    }

    private struct Busy: Error {
        let message: String
    }

    private static func check(_ reply: Reply) throws -> JDict {
        if reply.status == 200 {
            guard let value = object(reply.data) else {
                throw FormatMismatch(message: T("الخدمة ردّت بشكل غير مفهوم", "The service replied in an unknown shape"))
            }
            return value
        }
        let text = String(decoding: reply.data, as: UTF8.self)
        let message = ClaudeClient.explain(reply.status, text)
        if reply.status == 429 || reply.status == 529 || reply.status >= 500 { throw Busy(message: message) }
        if reply.status == 404 || reply.status == 405 { throw FormatMismatch(message: message) }
        throw AIFailure(message: message)
    }

    private static func networkError(_ error: Error) -> Error {
        if error is CancellationError || Task.isCancelled { return error }
        return AIFailure(message: T("تعذر الاتصال بالإنترنت", "Could not reach the network") + "\n" + error.localizedDescription)
    }

    // MARK: Anthropic format

    private static func anthropic(_ body: JDict, base: String, key: String, timeout: Double) async throws -> JDict {
        if key.isEmpty { throw AIFailure(message: T("ما في مفتاح Claude. أضفه من الإعدادات", "No Claude key. Add it in settings")) }
        guard let url = URL(string: base + "/messages") else { throw AIFailure(message: "URL") }
        var headers = ["x-api-key": key, "anthropic-version": "2023-06-01"]
        if AIEndpoint.isCustom { headers["Authorization"] = "Bearer " + key }
        var reply: Reply
        do {
            reply = try await post(url, headers, body, timeout: timeout)
            if reply.status == 400 && body["thinking"] != nil {
                let text = String(decoding: reply.data, as: UTF8.self).lowercased()
                if text.contains("thinking") {
                    var plain = body
                    plain.removeValue(forKey: "thinking")
                    reply = try await post(url, headers, plain, timeout: timeout)
                }
            }
        } catch {
            throw networkError(error)
        }
        let value = try check(reply)
        if value["content"] as? [JDict] == nil {
            throw FormatMismatch(message: T("الرد ليس بصيغة Anthropic", "The reply is not in Anthropic format"))
        }
        return value
    }

    // MARK: OpenAI format

    private static func plainText(_ value: Any?) -> String {
        if let text = value as? String { return text }
        var out = ""
        for block in (value as? [JDict]) ?? [] where (block["type"] as? String) == "text" {
            if !out.isEmpty { out += "\n" }
            out += (block["text"] as? String) ?? ""
        }
        return out
    }

    private static func toOpenAI(_ body: JDict) -> JDict {
        var messages: [JDict] = []
        let system = plainText(body["system"])
        if !system.isEmpty { messages.append(["role": "system", "content": system]) }
        for message in (body["messages"] as? [JDict]) ?? [] {
            let role = (message["role"] as? String) ?? "user"
            if let text = message["content"] as? String {
                messages.append(["role": role, "content": text])
                continue
            }
            let blocks = (message["content"] as? [JDict]) ?? []
            if role == "assistant" {
                var text = ""
                var calls: [JDict] = []
                for block in blocks {
                    let type = (block["type"] as? String) ?? ""
                    if type == "text" {
                        text += (block["text"] as? String) ?? ""
                    } else if type == "tool_use" {
                        let input = (block["input"] as? JDict) ?? [:]
                        let arguments = (try? JSONSerialization.data(withJSONObject: input)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                        let function: JDict = ["name": (block["name"] as? String) ?? "", "arguments": arguments]
                        calls.append(["id": (block["id"] as? String) ?? UUID().uuidString, "type": "function", "function": function])
                    }
                }
                var out: JDict = ["role": "assistant"]
                if calls.isEmpty {
                    out["content"] = text
                } else {
                    out["content"] = text.isEmpty ? NSNull() : text
                    out["tool_calls"] = calls
                }
                messages.append(out)
                continue
            }
            // user turn: tool results first (they must follow the assistant's tool calls), then text and images
            var parts: [JDict] = []
            for block in blocks {
                let type = (block["type"] as? String) ?? ""
                if type == "tool_result" {
                    var content = plainText(block["content"])
                    if (block["is_error"] as? Bool) == true { content = "ERROR: " + content }
                    messages.append(["role": "tool", "tool_call_id": (block["tool_use_id"] as? String) ?? "", "content": content])
                } else if type == "text" {
                    parts.append(["type": "text", "text": (block["text"] as? String) ?? ""])
                } else if type == "image", let source = block["source"] as? JDict {
                    let media = (source["media_type"] as? String) ?? "image/jpeg"
                    let data = (source["data"] as? String) ?? ""
                    parts.append(["type": "image_url", "image_url": ["url": "data:" + media + ";base64," + data]])
                }
            }
            if !parts.isEmpty {
                if parts.count == 1, (parts[0]["type"] as? String) == "text" {
                    messages.append(["role": "user", "content": (parts[0]["text"] as? String) ?? ""])
                } else {
                    messages.append(["role": "user", "content": parts])
                }
            }
        }
        var out: JDict = ["model": (body["model"] as? String) ?? "", "messages": messages]
        if let limit = body["max_tokens"] { out["max_tokens"] = limit }
        if let tools = body["tools"] as? [JDict], !tools.isEmpty {
            var list: [JDict] = []
            for tool in tools {
                let schema: Any = tool["input_schema"] ?? (["type": "object"] as JDict)
                let function: JDict = ["name": (tool["name"] as? String) ?? "",
                                       "description": (tool["description"] as? String) ?? "",
                                       "parameters": schema]
                list.append(["type": "function", "function": function])
            }
            out["tools"] = list
        }
        return out
    }

    private static func fromOpenAI(_ value: JDict) throws -> JDict {
        guard let choices = value["choices"] as? [JDict], let first = choices.first,
              let message = first["message"] as? JDict else {
            throw FormatMismatch(message: T("الرد ليس بصيغة OpenAI", "The reply is not in OpenAI format"))
        }
        var content: [JDict] = []
        let text = plainText(message["content"])
        if !text.isEmpty { content.append(["type": "text", "text": text]) }
        let calls = (message["tool_calls"] as? [JDict]) ?? []
        for call in calls {
            let function = (call["function"] as? JDict) ?? [:]
            var input: JDict = [:]
            if let raw = function["arguments"] as? String, let data = raw.data(using: .utf8),
               let parsed = (try? JSONSerialization.jsonObject(with: data)) as? JDict {
                input = parsed
            } else if let parsed = function["arguments"] as? JDict {
                input = parsed
            }
            content.append(["type": "tool_use", "id": (call["id"] as? String) ?? UUID().uuidString,
                            "name": (function["name"] as? String) ?? "", "input": input])
        }
        let finish = (first["finish_reason"] as? String) ?? ""
        var stop = "end_turn"
        if !calls.isEmpty || finish == "tool_calls" {
            stop = "tool_use"
        } else if finish == "length" {
            stop = "max_tokens"
        }
        var usage: JDict = [:]
        if let used = value["usage"] as? JDict {
            usage["input_tokens"] = used["prompt_tokens"] ?? 0
            usage["output_tokens"] = used["completion_tokens"] ?? 0
        }
        return ["content": content, "stop_reason": stop, "usage": usage]
    }

    private static func openAI(_ body: JDict, base: String, key: String, timeout: Double) async throws -> JDict {
        guard let url = URL(string: base + "/chat/completions") else { throw AIFailure(message: "URL") }
        let reply: Reply
        do {
            reply = try await post(url, ["Authorization": "Bearer " + key], toOpenAI(body), timeout: timeout)
        } catch {
            throw networkError(error)
        }
        return try fromOpenAI(try check(reply))
    }

    // MARK: Helpers for the settings screen

    static func listModels() async -> [String] {
        guard let url = URL(string: AIEndpoint.base + "/models") else { return [] }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let key = AIEndpoint.customKey
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        guard let pair = try? await URLSession.shared.data(for: request),
              let value = object(pair.0), let list = value["data"] as? [JDict] else { return [] }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    static func test() async -> (ok: Bool, message: String) {
        UserDefaults.standard.removeObject(forKey: "ai.custom.detected")
        let payload: JDict = ["max_tokens": 30,
                              "messages": [["role": "user", "content": "Reply with exactly: OK"]]]
        do {
            let reply = try await send(payload, timeout: 60)
            let text = plainText(reply["content"]).trimmed
            var used = AIEndpoint.format
            if used == "auto" { used = AIEndpoint.detected }
            let label = used == "openai" ? "OpenAI" : "Anthropic"
            return (true, T("الاتصال ناجح بصيغة ", "Connected using the ") + label + T(". الرد: ", " format. Reply: ") + String(text.prefix(60)))
        } catch {
            return (false, error.localizedDescription)
        }
    }
}

// MARK: - Settings section shared by the AI and agent screens

struct AIEndpointSection: View {
    @AppStorage("ai.endpoint") private var endpoint = "official"
    @AppStorage("ai.model") private var officialModel = "claude-sonnet-5-5"
    @AppStorage("ai.custom.base") private var base = AIEndpoint.defaultBase
    @AppStorage("ai.custom.model") private var customModel = "claude-sonnet-5"
    @AppStorage("ai.custom.format") private var format = "auto"
    @State private var officialKey = ""
    @State private var customKey = ""
    @State private var loaded = false
    @State private var fetched: [String] = []
    @State private var testing = false
    @State private var result: (ok: Bool, message: String)? = nil

    private var officialModels: [String] {
        var list = AISettings.models
        if !list.contains(officialModel) { list.append(officialModel) }
        return list
    }

    private var customModels: [String] {
        var list = fetched.isEmpty ? AIEndpoint.customModels : fetched
        if !customModel.isEmpty && !list.contains(customModel) { list.insert(customModel, at: 0) }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $endpoint) {
                Text("Anthropic").tag("official")
                Text(T("مزوّد مخصص (Mirai)", "Custom (Mirai)")).tag("custom")
            }
            .pickerStyle(.segmented)
            if endpoint == "custom" {
                customFields
            } else {
                officialFields
            }
        }
        .onAppear {
            if !loaded {
                officialKey = KeychainStore.read("ai.key")
                customKey = AIEndpoint.customKey
                loaded = true
            }
        }
        .onChange(of: officialKey) { value in if loaded { AISettings.saveKey(value) } }
        .onChange(of: customKey) { value in if loaded { AIEndpoint.saveCustomKey(value) } }
        .onChange(of: endpoint) { _ in result = nil }
    }

    @ViewBuilder
    private var officialFields: some View {
        FieldBox(title: T("مفتاح Claude API", "Claude API key"), icon: "key.fill", text: $officialKey,
                 placeholder: "sk-ant-…", secure: true, mono: true)
        MenuPicker(title: T("الموديل", "Model"), options: officialModels,
                   label: { (value: String) -> String in AISettings.modelLabel(value) },
                   selection: $officialModel)
        Text(T("المفتاح من console.anthropic.com ويُحفظ في سلسلة المفاتيح.", "Get the key from console.anthropic.com. It is kept in the keychain."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var customFields: some View {
        FieldBox(title: T("رابط الخدمة", "Service URL"), icon: "link", text: $base, placeholder: AIEndpoint.defaultBase, link: true)
        FieldBox(title: T("المفتاح", "Key"), icon: "key.fill", text: $customKey, placeholder: T("مفتاح MiraiAPI", "MiraiAPI key"), secure: true, mono: true)
        MenuPicker(title: T("الموديل", "Model"), options: customModels,
                   label: { (value: String) -> String in value },
                   selection: $customModel)
        FieldBox(title: T("أو اكتب اسم الموديل", "Or type the model name"), icon: "cpu", text: $customModel, mono: true)
        MenuPicker(title: T("الصيغة", "Format"), options: ["auto", "anthropic", "openai"],
                   label: { (value: String) -> String in
                       switch value {
                       case "anthropic": return "Anthropic"
                       case "openai": return "OpenAI"
                       default: return T("تلقائي", "Automatic")
                       }
                   },
                   selection: $format)
        HStack(spacing: 10) {
            Button {
                runTest()
            } label: {
                HStack(spacing: 6) {
                    if testing { ProgressView().tint(.white) }
                    Text(T("اختبر الاتصال", "Test connection"))
                }
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(testing || customKey.trimmed.isEmpty)
            Button {
                Task { @MainActor in
                    fetched = await LLM.listModels()
                    if fetched.isEmpty {
                        result = (false, T("الخدمة ما رجّعت قائمة موديلات. اكتب الاسم يدوياً.", "The service returned no model list. Type the name by hand."))
                    }
                }
            } label: {
                ActionChip(title: T("جلب الموديلات", "Fetch models"), icon: "arrow.down.circle")
            }
            .disabled(customKey.trimmed.isEmpty)
        }
        if let outcome = result {
            NoticeView(text: outcome.message, style: outcome.ok ? "success" : "error")
        }
        Text(T("كل طلبات الذكاء في التطبيق (الوكيل، المساعد، الاستوديو) تمر على هذي الخدمة، ومعها محادثاتك وصورك والكود. الصيغة التلقائية تجرّب Anthropic ثم OpenAI وتحفظ اللي ينجح.",
               "Every AI request in the app (agent, assistant, studio) goes through this service, with your chats, photos and code. Automatic format tries Anthropic, then OpenAI, and remembers what works."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func runTest() {
        testing = true
        result = nil
        Task { @MainActor in
            let outcome = await LLM.test()
            result = outcome
            testing = false
            Haptics.tap()
        }
    }
}
