import Foundation
import UIKit
import JavaScriptCore

// MARK: - Network result

struct NetResult {
    var status: Int = 0
    var data: Data = Data()
    var headers: [String: String] = [:]
    var seconds: Double = 0
    var mime: String = ""
    var url: String = ""
    var image: UIImage? = nil
    var text: String? = nil
    var json: Any? = nil
}

enum Net {
    static func send(_ request: URLRequest) async throws -> NetResult {
        var req = request
        req.timeoutInterval = Prefs.timeout
        req.cachePolicy = .reloadIgnoringLocalCacheData
        let started = Date()
        let (data, response) = try await URLSession.shared.data(for: req)
        var result = NetResult()
        result.seconds = Date().timeIntervalSince(started)
        result.data = data
        if let http = response as? HTTPURLResponse {
            result.status = http.statusCode
            result.mime = (http.mimeType ?? "").lowercased()
            result.url = http.url?.absoluteString ?? ""
            for (key, value) in http.allHeaderFields {
                result.headers[String(describing: key)] = String(describing: value)
            }
        }
        decode(&result)
        return result
    }

    static func get(_ text: String) async throws -> NetResult {
        guard let url = URL(string: text) else {
            throw APIError(message: T("الرابط غير صالح", "Invalid URL"))
        }
        return try await send(URLRequest(url: url))
    }

    private static func decode(_ result: inout NetResult) {
        let data = result.data
        if result.mime.hasPrefix("image/") || looksLikeImage(data) {
            result.image = UIImage(data: data)
            if result.image != nil { return }
        }
        guard let text = String(data: data, encoding: .utf8) else { return }
        result.text = text
        let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first
        let jsonLike = first == "{" || first == "[" || result.mime.contains("json")
        if jsonLike {
            if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
                result.json = object
            }
        }
    }

    static func looksLikeImage(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(12))
        if b.count < 4 { return false }
        if b[0] == 0x89 && b[1] == 0x50 { return true }
        if b[0] == 0xFF && b[1] == 0xD8 { return true }
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 { return true }
        if b.count >= 12 && b[0] == 0x52 && b[1] == 0x49 && b[8] == 0x57 && b[9] == 0x45 { return true }
        return false
    }

    /// Loads an image from a link, a data URI or a long base64 string.
    static func image(fromString raw: String) async -> UIImage? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("data:image") {
            guard let comma = value.firstIndex(of: ",") else { return nil }
            let payload = String(value[value.index(after: comma)...])
            guard let data = Data(base64Encoded: payload, options: .ignoreUnknownCharacters) else { return nil }
            return UIImage(data: data)
        }
        if value.lowercased().hasPrefix("http") {
            guard let url = URL(string: value) else { return nil }
            var request = URLRequest(url: url)
            request.timeoutInterval = Prefs.timeout
            guard let pair = try? await URLSession.shared.data(for: request) else { return nil }
            return UIImage(data: pair.0)
        }
        if value.count > 200 {
            guard let data = Data(base64Encoded: value, options: .ignoreUnknownCharacters) else { return nil }
            return UIImage(data: data)
        }
        return nil
    }
}

// MARK: - JSON helpers

enum JSONTool {
    static func value(at path: String, in root: Any?) -> Any? {
        var cleaned = path.trimmingCharacters(in: .whitespaces)
        let prefixes = ["json.", "response.", "$."]
        for prefix in prefixes {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
            }
        }
        if cleaned.isEmpty || cleaned == "$" || cleaned == "json" || cleaned == "response" {
            return root
        }
        cleaned = cleaned.replacingOccurrences(of: "[", with: ".")
        cleaned = cleaned.replacingOccurrences(of: "]", with: "")
        var current: Any? = root
        for part in cleaned.split(separator: ".") {
            let key = String(part)
            if let dict = current as? [String: Any] {
                current = dict[key]
            } else if let array = current as? [Any], let index = Int(key), index >= 0, index < array.count {
                current = array[index]
            } else {
                return nil
            }
        }
        return current
    }

    static func string(_ value: Any?) -> String {
        guard let value = value else { return "" }
        if value is NSNull { return "null" }
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            let d = number.doubleValue
            if d == d.rounded() && abs(d) < 1e15 { return String(Int64(d)) }
            return number.stringValue
        }
        if JSONSerialization.isValidJSONObject(value) { return pretty(value) }
        return String(describing: value)
    }

    static func pretty(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object,
                                                     options: [.prettyPrinted, .sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return String(describing: object)
        }
        return text.replacingOccurrences(of: "\\/", with: "/")
    }

    static func escape(_ value: String) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: [value], options: []),
              let text = String(data: data, encoding: .utf8), text.count >= 4 else {
            return value
        }
        let start = text.index(text.startIndex, offsetBy: 2)
        let end = text.index(text.endIndex, offsetBy: -2)
        return String(text[start..<end])
    }

    /// Replaces every {{name}} using the lookup function.
    static func fill(_ template: String, lookup: (String) -> String?) -> String {
        var output = ""
        var rest = Substring(template)
        while let open = rest.range(of: "{{") {
            output.append(contentsOf: rest[rest.startIndex..<open.lowerBound])
            let after = rest[open.upperBound...]
            if let close = after.range(of: "}}") {
                let name = after[after.startIndex..<close.lowerBound].trimmingCharacters(in: .whitespaces)
                output.append(lookup(name) ?? "")
                rest = after[close.upperBound...]
            } else {
                output.append(contentsOf: rest[open.lowerBound...])
                rest = Substring("")
            }
        }
        output.append(contentsOf: rest)
        return output
    }

    static func findImage(in root: Any?, depth: Int = 0) -> String? {
        if depth > 6 { return nil }
        if let text = root as? String {
            let lower = text.lowercased()
            if lower.hasPrefix("data:image") { return text }
            if lower.hasPrefix("http") {
                let clean = lower.components(separatedBy: "?").first ?? lower
                let extensions = [".png", ".jpg", ".jpeg", ".webp", ".gif", ".heic"]
                for ext in extensions {
                    if clean.hasSuffix(ext) { return text }
                }
            }
            return nil
        }
        if let dict = root as? [String: Any] {
            let strong = ["image", "image_url", "imageurl", "banner", "banner_url", "img",
                          "picture", "photo", "avatar_url", "thumbnail"]
            for (key, value) in dict {
                guard strong.contains(key.lowercased()), let text = value as? String else { continue }
                if text.hasPrefix("http") || text.hasPrefix("data:image") || text.count > 200 {
                    return text
                }
            }
            for (_, value) in dict {
                if let hit = findImage(in: value, depth: depth + 1) { return hit }
            }
            return nil
        }
        if let array = root as? [Any] {
            for item in array.prefix(5) {
                if let hit = findImage(in: item, depth: depth + 1) { return hit }
            }
        }
        return nil
    }
}

// MARK: - JavaScript

struct ScriptOutput: Sendable {
    var kind: String = ""
    var value: String = ""
    var style: String = "info"
    var error: String? = nil
    var empty: Bool = false
}

struct JSBox: @unchecked Sendable {
    let json: Any?
}

enum ScriptRunner {
    static func run(script: String, box: JSBox, text: String, status: Int,
                    fields: [String: String]) async -> ScriptOutput {
        return await Task.detached(priority: .userInitiated) { () -> ScriptOutput in
            return execute(script: script, json: box.json, text: text, status: status, fields: fields)
        }.value
    }

    private static func execute(script: String, json: Any?, text: String, status: Int,
                                fields: [String: String]) -> ScriptOutput {
        var output = ScriptOutput()
        guard let context = JSContext() else {
            output.error = "JavaScript unavailable"
            return output
        }
        var failure: String? = nil
        context.exceptionHandler = { _, exception in
            failure = exception?.toString()
        }
        let wrapped = "(function(response, status, fields, text){\n" + script + "\n})"
        guard let function = context.evaluateScript(wrapped), failure == nil else {
            output.error = failure ?? "Script error"
            return output
        }
        let rootValue: Any = json ?? NSNull()
        let arguments: [Any] = [rootValue, status, fields, text]
        let result = function.call(withArguments: arguments)
        if let message = failure {
            output.error = message
            return output
        }
        guard let value = result, !value.isUndefined, !value.isNull else {
            output.empty = true
            return output
        }
        let object = value.toObject()
        if let dict = object as? [String: Any], dict["type"] != nil || dict["value"] != nil {
            let kind = JSONTool.string(dict["type"]).lowercased()
            output.kind = kind.isEmpty ? "text" : kind
            output.value = JSONTool.string(dict["value"])
            let style = JSONTool.string(dict["style"]).lowercased()
            output.style = style.isEmpty ? "info" : style
        } else if let object = object, !(object is String), !(object is NSNumber),
                  JSONSerialization.isValidJSONObject(object) {
            output.kind = "json"
            output.value = JSONTool.pretty(object)
        } else {
            output.kind = "text"
            output.value = value.toString() ?? ""
        }
        return output
    }
}
