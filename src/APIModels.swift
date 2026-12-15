import SwiftUI
import UIKit

// MARK: - Models

struct KV: Codable, Identifiable, Hashable {
    var id = UUID()
    var key = ""
    var value = ""
}

struct APIField: Codable, Identifiable, Hashable {
    var id = UUID()
    var key = ""
    var label = ""
    var kind = "text"
    var place = "query"
    var defaultValue = ""
    var placeholder = ""
    var isRequired = false
    var options = ""
    var dependsKey = ""
    var dependsValue = ""
    var sendEmpty = false
}

struct Condition: Codable, Identifiable, Hashable {
    var id = UUID()
    var srcType = "json"
    var srcKey = ""
    var op = "equals"
    var value = ""
}

struct Rule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var matchAll = true
    var conditions: [Condition] = []
    var action = "text"
    var template = ""
    var style = "info"
}

struct APIDef: Codable, Identifiable, Hashable {
    var id = UUID()
    var name = ""
    var icon = "bolt.fill"
    var colorIndex = 0
    var method = "GET"
    var url = ""
    var headers: [KV] = []
    var staticQuery: [KV] = []
    var fields: [APIField] = []
    var bodyMode = "none"
    var bodyRaw = ""
    var outputType = "auto"
    var outputPath = ""
    var rules: [Rule] = []
    var script = ""
    var note = ""
}

// MARK: - Tolerant reading (missing or differently named keys fall back to defaults)

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int?

    init(_ text: String) {
        stringValue = text
        intValue = nil
    }

    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

enum Lenient {
    static func text(_ box: KeyedDecodingContainer<AnyKey>, _ keys: [String], _ fallback: String = "") -> String {
        for key in keys {
            let name = AnyKey(key)
            if let value = try? box.decodeIfPresent(String.self, forKey: name) { return value }
            if let value = try? box.decodeIfPresent(Int.self, forKey: name) { return String(value) }
            if let value = try? box.decodeIfPresent(Double.self, forKey: name) { return String(value) }
            if let value = try? box.decodeIfPresent(Bool.self, forKey: name) { return value ? "true" : "false" }
        }
        return fallback
    }

    static func flag(_ box: KeyedDecodingContainer<AnyKey>, _ keys: [String], _ fallback: Bool) -> Bool {
        for key in keys {
            let name = AnyKey(key)
            if let value = try? box.decodeIfPresent(Bool.self, forKey: name) { return value }
            if let value = try? box.decodeIfPresent(Int.self, forKey: name) { return value != 0 }
            if let value = try? box.decodeIfPresent(String.self, forKey: name) {
                let lower = value.lowercased()
                return lower == "true" || lower == "1" || lower == "yes"
            }
        }
        return fallback
    }

    static func number(_ box: KeyedDecodingContainer<AnyKey>, _ keys: [String], _ fallback: Int) -> Int {
        for key in keys {
            let name = AnyKey(key)
            if let value = try? box.decodeIfPresent(Int.self, forKey: name) { return value }
            if let value = try? box.decodeIfPresent(Double.self, forKey: name) { return Int(value) }
            if let value = try? box.decodeIfPresent(String.self, forKey: name), let whole = Int(value.trimmed) { return whole }
        }
        return fallback
    }

    static func uuid(_ box: KeyedDecodingContainer<AnyKey>) -> UUID {
        if let value = try? box.decodeIfPresent(String.self, forKey: AnyKey("id")), let id = UUID(uuidString: value) {
            return id
        }
        return UUID()
    }

    static func pairs(_ box: KeyedDecodingContainer<AnyKey>, _ keys: [String]) -> [KV] {
        for key in keys {
            let name = AnyKey(key)
            if let list = try? box.decodeIfPresent([KV].self, forKey: name) { return list }
            if let map = try? box.decodeIfPresent([String: String].self, forKey: name) {
                var out: [KV] = []
                for item in map.keys.sorted() { out.append(KV(key: item, value: map[item] ?? "")) }
                return out
            }
        }
        return []
    }
}

extension KV {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: AnyKey.self)
        self.init()
        id = Lenient.uuid(box)
        key = Lenient.text(box, ["key", "name"])
        value = Lenient.text(box, ["value"])
    }
}

extension APIField {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: AnyKey.self)
        self.init()
        id = Lenient.uuid(box)
        key = Lenient.text(box, ["key", "name"])
        label = Lenient.text(box, ["label", "title"], key)
        kind = Meta.normalizeKind(Lenient.text(box, ["kind", "type"], "text"))
        place = Meta.normalizePlace(Lenient.text(box, ["place", "in", "location"], "query"))
        defaultValue = Lenient.text(box, ["defaultValue", "default", "default_value"])
        placeholder = Lenient.text(box, ["placeholder", "hint"])
        isRequired = Lenient.flag(box, ["isRequired", "required"], false)
        if let list = try? box.decodeIfPresent([String].self, forKey: AnyKey("options")) {
            options = list.joined(separator: ",")
        } else {
            options = Lenient.text(box, ["options"])
        }
        dependsKey = Lenient.text(box, ["dependsKey", "depends_key"])
        dependsValue = Lenient.text(box, ["dependsValue", "depends_value"])
        sendEmpty = Lenient.flag(box, ["sendEmpty", "send_empty"], false)
    }
}

extension Condition {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: AnyKey.self)
        self.init()
        id = Lenient.uuid(box)
        srcType = Lenient.text(box, ["srcType", "source"], "json")
        srcKey = Lenient.text(box, ["srcKey", "key", "path"])
        op = Lenient.text(box, ["op", "operator"], "equals")
        value = Lenient.text(box, ["value"])
    }
}

extension Rule {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: AnyKey.self)
        self.init()
        id = Lenient.uuid(box)
        name = Lenient.text(box, ["name"])
        matchAll = Lenient.flag(box, ["matchAll", "all"], true)
        conditions = (try? box.decodeIfPresent([Condition].self, forKey: AnyKey("conditions"))) ?? []
        action = Lenient.text(box, ["action"], "text")
        template = Lenient.text(box, ["template", "text"])
        style = Lenient.text(box, ["style"], "info")
    }
}

extension APIDef {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: AnyKey.self)
        self.init()
        id = Lenient.uuid(box)
        name = Lenient.text(box, ["name", "title"])
        icon = Lenient.text(box, ["icon"], "bolt.fill")
        colorIndex = max(0, min(7, Lenient.number(box, ["colorIndex", "color"], 0)))
        let verb = Lenient.text(box, ["method"], "GET").uppercased()
        method = Meta.methods.contains(verb) ? verb : "GET"
        url = Lenient.text(box, ["url", "endpoint"])
        headers = Lenient.pairs(box, ["headers"])
        staticQuery = Lenient.pairs(box, ["staticQuery", "static_query", "query", "params"])
        fields = (try? box.decodeIfPresent([APIField].self, forKey: AnyKey("fields"))) ?? []
        let mode = Lenient.text(box, ["bodyMode", "body_mode"], "none").lowercased()
        bodyMode = Meta.bodyModes.contains(mode) ? mode : "none"
        bodyRaw = Lenient.text(box, ["bodyRaw", "body_raw", "body"])
        let output = Lenient.text(box, ["outputType", "output_type"], "auto").lowercased()
        outputType = Meta.outputs.contains(output) ? output : "auto"
        outputPath = Lenient.text(box, ["outputPath", "output_path"])
        rules = (try? box.decodeIfPresent([Rule].self, forKey: AnyKey("rules"))) ?? []
        script = Lenient.text(box, ["script"])
        note = Lenient.text(box, ["note", "description"])
    }
}

extension Meta {
    static func normalizeKind(_ raw: String) -> String {
        let value = raw.lowercased().trimmed
        if kinds.contains(value) { return value }
        switch value {
        case "textarea", "long", "longtext", "paragraph": return "multiline"
        case "int", "integer", "float", "double", "decimal": return "number"
        case "link", "uri": return "url"
        case "password", "key", "token", "apikey", "api_key": return "secret"
        case "select", "enum", "list", "dropdown", "options": return "choice"
        case "bool", "boolean", "switch", "checkbox": return "toggle"
        default: return "text"
        }
    }

    static func normalizePlace(_ raw: String) -> String {
        let value = raw.lowercased().trimmed
        if places.contains(value) { return value }
        switch value {
        case "path", "template", "none", "inline": return "url"
        case "headers": return "header"
        case "json", "form", "data", "payload": return "body"
        default: return "query"
        }
    }
}

// MARK: - Option lists and titles

enum Meta {
    static let methods = ["GET", "POST", "PUT", "PATCH", "DELETE"]
    static let kinds = ["text", "multiline", "number", "url", "secret", "choice", "toggle"]
    static let places = ["query", "header", "body", "url"]
    static let bodyModes = ["none", "json", "form", "raw"]
    static let outputs = ["auto", "text", "image", "json"]
    static let ops = ["equals", "notEquals", "contains", "notContains", "startsWith",
                      "greater", "less", "exists", "empty"]
    static let sources = ["json", "status", "text", "field"]
    static let actions = ["text", "image", "link"]
    static let styles = ["info", "success", "warning", "error"]
    static let icons = ["bolt.fill", "photo.fill", "text.bubble.fill", "globe",
                        "paperplane.fill", "magnifyingglass", "person.crop.circle.fill", "cloud.fill",
                        "chart.bar.fill", "cart.fill", "music.note", "gamecontroller.fill",
                        "qrcode", "doc.text.fill", "lock.fill", "sparkles"]

    static func kindTitle(_ value: String) -> String {
        switch value {
        case "multiline": return T("نص طويل", "Long text")
        case "number": return T("رقم", "Number")
        case "url": return T("رابط", "Link")
        case "secret": return T("سري", "Secret")
        case "choice": return T("اختيار", "Choice")
        case "toggle": return T("مفتاح", "Switch")
        default: return T("نص", "Text")
        }
    }

    static func kindIcon(_ value: String) -> String {
        switch value {
        case "multiline": return "text.alignright"
        case "number": return "number"
        case "url": return "link"
        case "secret": return "key.fill"
        case "choice": return "list.bullet"
        case "toggle": return "switch.2"
        default: return "textformat"
        }
    }

    static func placeTitle(_ value: String) -> String {
        switch value {
        case "header": return T("ترويسة (Header)", "Header")
        case "body": return T("جسم الطلب (Body)", "Body")
        case "url": return T("داخل الرابط {{مفتاح}}", "Inside URL {{key}}")
        default: return T("معامل في الرابط (Query)", "Query parameter")
        }
    }

    static func bodyTitle(_ value: String) -> String {
        switch value {
        case "json": return "JSON"
        case "form": return T("نموذج (Form)", "Form")
        case "raw": return T("نص خام", "Raw text")
        default: return T("بدون", "None")
        }
    }

    static func outputTitle(_ value: String) -> String {
        switch value {
        case "text": return T("نص", "Text")
        case "image": return T("صورة", "Image")
        case "json": return "JSON"
        default: return T("تلقائي", "Automatic")
        }
    }

    static func opTitle(_ value: String) -> String {
        switch value {
        case "notEquals": return T("لا يساوي", "does not equal")
        case "contains": return T("يحتوي", "contains")
        case "notContains": return T("لا يحتوي", "does not contain")
        case "startsWith": return T("يبدأ بـ", "starts with")
        case "greater": return T("أكبر من", "greater than")
        case "less": return T("أصغر من", "less than")
        case "exists": return T("موجود", "exists")
        case "empty": return T("فارغ", "is empty")
        default: return T("يساوي", "equals")
        }
    }

    static func sourceTitle(_ value: String) -> String {
        switch value {
        case "status": return T("رمز الحالة", "Status code")
        case "text": return T("كل النص", "Whole text")
        case "field": return T("حقل مدخل", "Input field")
        default: return T("حقل JSON", "JSON field")
        }
    }

    static func actionTitle(_ value: String) -> String {
        switch value {
        case "image": return T("عرض صورة", "Show image")
        case "link": return T("عرض رابط", "Show link")
        default: return T("عرض نص", "Show text")
        }
    }

    static func styleTitle(_ value: String) -> String {
        switch value {
        case "success": return T("نجاح", "Success")
        case "warning": return T("تنبيه", "Warning")
        case "error": return T("خطأ", "Error")
        default: return T("معلومة", "Info")
        }
    }

    static func styleColor(_ value: String) -> Color {
        switch value {
        case "success": return Color.green
        case "warning": return Color.orange
        case "error": return Color.red
        default: return Color.blue
        }
    }

    static func choices(_ field: APIField) -> [String] {
        let parts = field.options.split(separator: ",")
        var result: [String] = []
        for part in parts {
            let value = String(part).trimmed
            if !value.isEmpty { result.append(value) }
        }
        return result
    }
}

// MARK: - Rules

struct EvalContext {
    var status: Int
    var text: String
    var json: Any?
    var values: [String: String]
}

enum RuleEngine {
    static func lookup(_ name: String, _ context: EvalContext) -> String? {
        if name == "status" { return String(context.status) }
        if name == "text" || name == "raw" { return context.text }
        if let value = context.values[name] { return value }
        if let found = JSONTool.value(at: name, in: context.json), !(found is NSNull) {
            return JSONTool.string(found)
        }
        return nil
    }

    static func fill(_ template: String, _ context: EvalContext) -> String {
        return JSONTool.fill(template) { (name: String) -> String? in
            return lookup(name, context)
        }
    }

    static func matches(_ rule: Rule, _ context: EvalContext) -> Bool {
        if rule.conditions.isEmpty { return true }
        if rule.matchAll {
            for condition in rule.conditions {
                if !test(condition, context) { return false }
            }
            return true
        }
        for condition in rule.conditions {
            if test(condition, context) { return true }
        }
        return false
    }

    private static func left(_ condition: Condition, _ context: EvalContext) -> String? {
        switch condition.srcType {
        case "status":
            return String(context.status)
        case "text":
            return context.text
        case "field":
            return context.values[condition.srcKey]
        default:
            let raw = JSONTool.value(at: condition.srcKey, in: context.json)
            if let raw = raw, !(raw is NSNull) { return JSONTool.string(raw) }
            return nil
        }
    }

    private static func same(_ a: String, _ b: String) -> Bool {
        let x = a.trimmed
        let y = b.trimmed
        if let p = Double(x), let q = Double(y) { return p == q }
        return x.lowercased() == y.lowercased()
    }

    static func test(_ condition: Condition, _ context: EvalContext) -> Bool {
        let value = left(condition, context)
        if condition.op == "exists" { return !(value ?? "").isEmpty }
        if condition.op == "empty" { return (value ?? "").trimmed.isEmpty }
        guard let leftValue = value else {
            return condition.op == "notEquals" || condition.op == "notContains"
        }
        let target = condition.value
        switch condition.op {
        case "equals":
            return same(leftValue, target)
        case "notEquals":
            return !same(leftValue, target)
        case "contains":
            return leftValue.localizedCaseInsensitiveContains(target)
        case "notContains":
            return !leftValue.localizedCaseInsensitiveContains(target)
        case "startsWith":
            return leftValue.lowercased().hasPrefix(target.lowercased())
        case "greater":
            if let p = Double(leftValue.trimmed), let q = Double(target.trimmed) { return p > q }
            return false
        case "less":
            if let p = Double(leftValue.trimmed), let q = Double(target.trimmed) { return p < q }
            return false
        default:
            return false
        }
    }
}

// MARK: - Building the request

enum RequestBuilder {
    static func isVisible(_ field: APIField, _ values: [String: String]) -> Bool {
        if field.dependsKey.trimmed.isEmpty { return true }
        return (values[field.dependsKey] ?? "") == field.dependsValue
    }

    static func firstMissing(_ api: APIDef, _ values: [String: String]) -> String? {
        for field in api.fields {
            if !field.isRequired || !isVisible(field, values) { continue }
            if (values[field.key] ?? "").trimmed.isEmpty {
                return field.label.isEmpty ? field.key : field.label
            }
        }
        return nil
    }

    private static func encodeComponent(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func plain(_ text: String, _ values: [String: String]) -> String {
        return JSONTool.fill(text) { (name: String) -> String? in
            return values[name]
        }
    }

    private static func typed(_ field: APIField, _ value: String) -> Any {
        switch field.kind {
        case "number":
            if let whole = Int(value) { return whole }
            if let real = Double(value) { return real }
            return value
        case "toggle":
            return value == "true"
        default:
            return value
        }
    }

    static func build(_ api: APIDef, _ values: [String: String]) throws -> URLRequest {
        var text = api.url.trimmed
        if text.isEmpty {
            throw APIError(message: T("أدخل رابط الـAPI", "Enter the API URL"))
        }
        if !text.lowercased().hasPrefix("http") { text = "https://" + text }
        text = JSONTool.fill(text) { (name: String) -> String? in
            guard let value = values[name] else { return nil }
            return encodeComponent(value)
        }
        guard var parts = URLComponents(string: text) else {
            throw APIError(message: T("الرابط غير صالح", "Invalid URL"))
        }
        var items: [URLQueryItem] = parts.queryItems ?? []
        for pair in api.staticQuery where !pair.key.trimmed.isEmpty {
            items.append(URLQueryItem(name: pair.key.trimmed, value: plain(pair.value, values)))
        }
        for field in api.fields where field.place == "query" && isVisible(field, values) {
            let value = values[field.key] ?? ""
            if value.isEmpty && !field.sendEmpty { continue }
            items.append(URLQueryItem(name: field.key, value: value))
        }
        if !items.isEmpty {
            parts.queryItems = items
            let encoded = parts.percentEncodedQuery ?? ""
            parts.percentEncodedQuery = encoded.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url, url.host != nil else {
            throw APIError(message: T("الرابط غير صالح", "Invalid URL"))
        }

        var request = URLRequest(url: url)
        request.httpMethod = api.method
        for pair in api.headers where !pair.key.trimmed.isEmpty {
            request.setValue(plain(pair.value, values), forHTTPHeaderField: pair.key.trimmed)
        }
        for field in api.fields where field.place == "header" && isVisible(field, values) {
            let value = values[field.key] ?? ""
            if !value.isEmpty { request.setValue(value, forHTTPHeaderField: field.key) }
        }
        if api.method != "GET" && api.bodyMode != "none" {
            try attachBody(&request, api, values)
        }
        return request
    }

    private static func attachBody(_ request: inout URLRequest, _ api: APIDef,
                                   _ values: [String: String]) throws {
        var bodyFields: [APIField] = []
        for field in api.fields where field.place == "body" && isVisible(field, values) {
            bodyFields.append(field)
        }
        var contentType = "text/plain; charset=utf-8"
        switch api.bodyMode {
        case "json":
            contentType = "application/json"
            if !api.bodyRaw.trimmed.isEmpty {
                let filled = JSONTool.fill(api.bodyRaw) { (name: String) -> String? in
                    guard let value = values[name] else { return nil }
                    return JSONTool.escape(value)
                }
                request.httpBody = Data(filled.utf8)
            } else {
                var object: [String: Any] = [:]
                for field in bodyFields {
                    object[field.key] = typed(field, values[field.key] ?? "")
                }
                request.httpBody = try JSONSerialization.data(withJSONObject: object, options: [])
            }
        case "form":
            contentType = "application/x-www-form-urlencoded"
            var parts = URLComponents()
            var items: [URLQueryItem] = []
            for field in bodyFields {
                items.append(URLQueryItem(name: field.key, value: values[field.key] ?? ""))
            }
            parts.queryItems = items
            let encoded = (parts.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
            request.httpBody = Data(encoded.utf8)
        default:
            request.httpBody = Data(plain(api.bodyRaw, values).utf8)
        }
        if request.value(forHTTPHeaderField: "Content-Type") == nil {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }
    }
}

// MARK: - Showing the answer

struct Outcome {
    var kind = "text"
    var text = ""
    var image: UIImage? = nil
    var style = "info"
    var ruleName = ""
    var net: NetResult? = nil
}

enum Presenter {
    static func present(api: APIDef, net: NetResult, values: [String: String]) async -> Outcome {
        let context = EvalContext(status: net.status, text: net.text ?? "", json: net.json, values: values)
        if !api.script.trimmed.isEmpty {
            let result = await ScriptRunner.run(script: api.script, box: JSBox(json: net.json),
                                                text: context.text, status: net.status, fields: values)
            if let message = result.error {
                var out = Outcome()
                out.kind = "error"
                out.style = "error"
                out.text = "JavaScript: " + message
                out.net = net
                return out
            }
            if !result.empty {
                return await show(kind: result.kind, value: result.value, style: result.style,
                                  name: "JavaScript", net: net)
            }
        }
        for rule in api.rules {
            if RuleEngine.matches(rule, context) {
                let value = RuleEngine.fill(rule.template, context)
                let name = rule.name.isEmpty ? T("شرط", "Rule") : rule.name
                return await show(kind: rule.action, value: value, style: rule.style, name: name, net: net)
            }
        }
        return await auto(api, net, context)
    }

    private static func show(kind: String, value: String, style: String, name: String,
                             net: NetResult) async -> Outcome {
        var out = Outcome()
        out.net = net
        out.style = style
        out.ruleName = name
        switch kind {
        case "image":
            if let image = await Net.image(fromString: value) {
                out.kind = "image"
                out.image = image
            } else {
                out.kind = "error"
                out.style = "error"
                out.text = T("تعذر تحميل الصورة: ", "Could not load the image: ") + value
            }
        case "link":
            out.kind = "link"
            out.text = value
        case "json":
            out.kind = "json"
            out.text = value
        default:
            out.kind = "text"
            out.text = value
        }
        return out
    }

    private static func errorOutcome(_ text: String, _ net: NetResult) -> Outcome {
        var out = Outcome()
        out.kind = "error"
        out.style = "error"
        out.text = text
        out.net = net
        return out
    }

    private static func imageOutcome(_ image: UIImage, _ net: NetResult) -> Outcome {
        var out = Outcome()
        out.kind = "image"
        out.image = image
        out.style = "success"
        out.net = net
        return out
    }

    private static func textOutcome(_ kind: String, _ text: String, _ net: NetResult) -> Outcome {
        var out = Outcome()
        out.kind = kind
        out.text = text
        out.net = net
        return out
    }

    private static func auto(_ api: APIDef, _ net: NetResult, _ context: EvalContext) async -> Outcome {
        let ok = net.status >= 200 && net.status < 300
        if !ok {
            let body = String((net.text ?? "").prefix(600))
            let extra = body.isEmpty ? "" : "\n" + body
            return errorOutcome("HTTP \(net.status)" + extra, net)
        }
        let wanted = api.outputType
        let path = api.outputPath.trimmed

        if !path.isEmpty {
            guard let found = JSONTool.value(at: path, in: net.json), !(found is NSNull) else {
                return errorOutcome(T("المسار غير موجود في الرد: ", "Path not found in the response: ") + path, net)
            }
            if wanted == "image" || wanted == "auto" {
                if let link = found as? String, let image = await Net.image(fromString: link) {
                    return imageOutcome(image, net)
                }
                if wanted == "image" {
                    return errorOutcome(T("القيمة ليست صورة", "The value is not an image"), net)
                }
            }
            let isContainer = found is [String: Any] || found is [Any]
            if wanted == "json" || isContainer {
                return textOutcome("json", JSONTool.string(found), net)
            }
            return textOutcome("text", JSONTool.string(found), net)
        }

        if let image = net.image { return imageOutcome(image, net) }

        if let object = net.json {
            if wanted == "auto" || wanted == "image" {
                if let link = JSONTool.findImage(in: object), let image = await Net.image(fromString: link) {
                    return imageOutcome(image, net)
                }
                if wanted == "image" {
                    return errorOutcome(T("لم أجد صورة داخل الرد", "No image found in the response"), net)
                }
            }
            if wanted == "text", let raw = net.text { return textOutcome("text", raw, net) }
            return textOutcome("json", JSONTool.pretty(object), net)
        }

        let raw = net.text ?? ""
        let single = raw.trimmed
        if wanted == "image" || wanted == "auto" {
            if !single.contains("\n"), let link = JSONTool.findImage(in: single),
               let image = await Net.image(fromString: link) {
                return imageOutcome(image, net)
            }
            if wanted == "image" {
                return errorOutcome(T("الرد ليس صورة", "The response is not an image"), net)
            }
        }
        if raw.isEmpty {
            return textOutcome("text", "(\(net.data.count) bytes)", net)
        }
        return textOutcome("text", raw, net)
    }
}

// MARK: - Runner

@MainActor
final class APIRunner: ObservableObject {
    @Published var loading = false
    @Published var outcome: Outcome? = nil
    var recordsHistory = true

    func run(_ api: APIDef, values rawValues: [String: String]) async {
        if loading { return }
        loading = true
        outcome = nil
        defer { loading = false }

        var values = rawValues
        for field in api.fields {
            var value = values[field.key] ?? ""
            if value.isEmpty { value = field.defaultValue }
            if field.kind == "number" { value = value.asciiDigits.trimmed }
            if field.kind == "toggle" && value.isEmpty { value = "false" }
            values[field.key] = value
        }
        if let missing = RequestBuilder.firstMissing(api, values) {
            var out = Outcome()
            out.kind = "error"
            out.style = "warning"
            out.text = T("املأ الحقل: ", "Please fill in: ") + missing
            outcome = out
            Haptics.error()
            return
        }
        do {
            let request = try RequestBuilder.build(api, values)
            let net = try await Net.send(request)
            let result = await Presenter.present(api: api, net: net, values: values)
            outcome = result
            if recordsHistory {
                HistoryStore.shared.record(api: api, outcome: result)
            }
            if result.kind == "error" {
                Haptics.error()
            } else {
                Haptics.success()
            }
            if result.kind == "image", let image = result.image, Prefs.bool("autosave", false) {
                try? await PhotoSaver.save(image)
            }
        } catch let failure as APIError {
            outcome = failed(failure.message)
        } catch {
            outcome = failed(T("تعذر الاتصال: ", "Connection failed: ") + error.localizedDescription)
        }
    }

    private func failed(_ message: String) -> Outcome {
        var out = Outcome()
        out.kind = "error"
        out.style = "error"
        out.text = message
        Haptics.error()
        return out
    }
}

// MARK: - Storage

@MainActor
final class APIStore: ObservableObject {
    /// One store for the whole app, so the APIs tab, Today and the agent always see the same list.
    static let shared = APIStore()

    @Published var items: [APIDef] = []
    @Published var favorites: Set<UUID> = []
    private let storageKey = "apis.v1"
    private let favoritesKey = "fav.v1"

    var sortedItems: [APIDef] {
        var top: [APIDef] = []
        var rest: [APIDef] = []
        for api in items {
            if favorites.contains(api.id) { top.append(api) } else { rest.append(api) }
        }
        return top + rest
    }

    var favoriteItems: [APIDef] {
        return items.filter { favorites.contains($0.id) }
    }

    func isFavorite(_ api: APIDef) -> Bool {
        return favorites.contains(api.id)
    }

    func toggleFavorite(_ api: APIDef) {
        if favorites.contains(api.id) {
            favorites.remove(api.id)
        } else {
            favorites.insert(api.id)
        }
        saveFavorites()
    }

    private func saveFavorites() {
        let list: [String] = favorites.map { (id: UUID) -> String in id.uuidString }
        UserDefaults.standard.set(list, forKey: favoritesKey)
    }

    init() {
        if let stored = UserDefaults.standard.stringArray(forKey: favoritesKey) {
            var set = Set<UUID>()
            for text in stored {
                if let id = UUID(uuidString: text) { set.insert(id) }
            }
            favorites = set
        }
        load()
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "apis.seeded") {
            defaults.set(true, forKey: "apis.seeded")
            if items.isEmpty {
                items = [Templates.banner()]
                save()
            }
        }
    }

    private func load() {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([APIDef].self, from: data) else { return }
        items = list
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    func upsert(_ api: APIDef) {
        if let index = items.firstIndex(where: { $0.id == api.id }) {
            items[index] = api
        } else {
            items.insert(api, at: 0)
        }
        save()
    }

    func add(copyOf api: APIDef) {
        var copy = api
        copy.id = UUID()
        items.insert(copy, at: 0)
        save()
    }

    func duplicate(_ api: APIDef) {
        var copy = api
        copy.id = UUID()
        copy.name = api.name + " 2"
        items.insert(copy, at: 0)
        save()
    }

    func delete(_ api: APIDef) {
        items.removeAll { $0.id == api.id }
        UserDefaults.standard.removeObject(forKey: "vals." + api.id.uuidString)
        if favorites.contains(api.id) {
            favorites.remove(api.id)
            saveFavorites()
        }
        save()
    }

    func exportText(_ list: [APIDef]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(list), let text = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return text
    }

    func importText(_ text: String) -> Int {
        let data = Data(text.trimmed.utf8)
        var found: [APIDef] = []
        if let list = try? JSONDecoder().decode([APIDef].self, from: data) {
            found = list
        } else if let single = try? JSONDecoder().decode(APIDef.self, from: data) {
            found = [single]
        }
        for api in found {
            var copy = api
            copy.id = UUID()
            items.insert(copy, at: 0)
        }
        if !found.isEmpty { save() }
        return found.count
    }
}

// MARK: - Ready-made examples

enum Templates {
    private static func field(_ key: String, _ label: String, kind: String = "text",
                              place: String = "query", value: String = "",
                              required: Bool = false) -> APIField {
        var item = APIField()
        item.key = key
        item.label = label
        item.kind = kind
        item.place = place
        item.defaultValue = value
        item.isRequired = required
        return item
    }

    private static func condition(_ type: String, _ key: String, _ op: String, _ value: String) -> Condition {
        var item = Condition()
        item.srcType = type
        item.srcKey = key
        item.op = op
        item.value = value
        return item
    }

    static func banner() -> APIDef {
        var api = APIDef()
        api.name = T("بانر فري فاير", "Free Fire banner")
        api.icon = "photo.fill"
        api.colorIndex = 4
        api.url = "https://ffbanner.lovable.app/api/public/generate-banner"
        api.fields = [field("uid", "UID", kind: "number", value: "442819905", required: true)]
        return api
    }

    static func github() -> APIDef {
        var api = APIDef()
        api.name = T("مثال: مستخدم GitHub", "Example: GitHub user")
        api.icon = "person.crop.circle.fill"
        api.colorIndex = 1
        api.url = "https://api.github.com/users/{{user}}"
        api.fields = [field("user", T("اسم المستخدم", "Username"), place: "url", value: "octocat", required: true)]
        var missing = Rule()
        missing.name = T("غير موجود", "Not found")
        missing.conditions = [condition("status", "", "equals", "404")]
        missing.template = T("هذا المستخدم غير موجود", "This user does not exist")
        missing.style = "error"
        var busy = Rule()
        busy.name = T("نشيط", "Active")
        busy.conditions = [condition("json", "public_repos", "greater", "50")]
        busy.template = T("{{login}} نشيط جداً: {{public_repos}} مشروع", "{{login}} is very active: {{public_repos}} repos")
        busy.style = "success"
        var normal = Rule()
        normal.name = T("عادي", "Otherwise")
        normal.template = "{{name}} (@{{login}})\n{{public_repos}} repos - {{followers}} followers"
        api.rules = [missing, busy, normal]
        return api
    }

    static func script() -> APIDef {
        var api = APIDef()
        api.name = T("مثال: جافاسكربت", "Example: JavaScript")
        api.icon = "curlybraces"
        api.colorIndex = 3
        api.url = "https://api.github.com/users/{{user}}"
        api.fields = [field("user", T("اسم المستخدم", "Username"), place: "url", value: "octocat", required: true)]
        var code = "if (status !== 200) {\n"
        code += "  return { type: 'text', style: 'error', value: 'HTTP ' + status };\n"
        code += "}\n"
        code += "return { type: 'image', value: response.avatar_url };"
        api.script = code
        return api
    }

    static func all() -> [APIDef] {
        return [banner(), github(), script()]
    }
}
