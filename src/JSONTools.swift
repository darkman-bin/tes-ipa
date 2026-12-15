import SwiftUI
import UIKit

// MARK: - JSON model that keeps key order and number text

indirect enum JNode {
    case null
    case bool(Bool)
    case number(String)
    case string(String)
    case array([JNode])
    case object([JMember])
}

struct JMember {
    let key: String
    let value: JNode
}

struct JSONFailure: Error {
    let message: String
    let line: Int
    let column: Int
}

// MARK: - Parser

struct JParser {
    private let bytes: [UInt8]
    private var pos = 0
    private var depth = 0

    private init(_ text: String) {
        var raw = Array(text.utf8)
        if raw.count >= 3 && raw[0] == 0xEF && raw[1] == 0xBB && raw[2] == 0xBF {
            raw.removeFirst(3)
        }
        bytes = raw
    }

    static func parse(_ text: String) throws -> JNode {
        var parser = JParser(text)
        parser.skipSpace()
        if parser.pos >= parser.bytes.count {
            throw parser.fail(T("النص فاضي", "The text is empty"))
        }
        let value = try parser.parseValue()
        parser.skipSpace()
        if parser.pos < parser.bytes.count {
            throw parser.fail(T("نص زائد بعد نهاية JSON", "Unexpected text after the JSON value"))
        }
        return value
    }

    private var unexpectedEnd: String {
        return T("انتهى النص بشكل مفاجئ", "The text ended unexpectedly")
    }

    private func fail(_ message: String) -> JSONFailure {
        var line = 1
        var column = 1
        var index = 0
        let limit = min(pos, bytes.count)
        while index < limit {
            let byte = bytes[index]
            if byte == 10 {
                line += 1
                column = 1
            } else if (byte & 0xC0) != 0x80 {
                column += 1
            }
            index += 1
        }
        return JSONFailure(message: message, line: line, column: column)
    }

    private func isDigit(_ c: UInt8) -> Bool {
        return c >= 48 && c <= 57
    }

    private mutating func skipSpace() {
        while pos < bytes.count {
            let c = bytes[pos]
            if c == 32 || c == 9 || c == 10 || c == 13 {
                pos += 1
            } else {
                break
            }
        }
    }

    private mutating func parseValue() throws -> JNode {
        if pos >= bytes.count { throw fail(unexpectedEnd) }
        let c = bytes[pos]
        if c == 123 { return try parseObject() }
        if c == 91 { return try parseArray() }
        if c == 34 {
            let text = try parseString()
            return JNode.string(text)
        }
        if c == 116 {
            try expect("true")
            return JNode.bool(true)
        }
        if c == 102 {
            try expect("false")
            return JNode.bool(false)
        }
        if c == 110 {
            try expect("null")
            return JNode.null
        }
        if c == 45 || isDigit(c) { return try parseNumber() }
        let shown = String(Character(UnicodeScalar(c)))
        throw fail(T("حرف غير متوقع ", "Unexpected character ") + "'" + shown + "'")
    }

    private mutating func expect(_ word: String) throws {
        let target = Array(word.utf8)
        if pos + target.count <= bytes.count {
            let slice = Array(bytes[pos..<(pos + target.count)])
            if slice == target {
                pos += target.count
                return
            }
        }
        throw fail(T("قيمة غير صالحة", "Invalid value"))
    }

    private mutating func parseObject() throws -> JNode {
        depth += 1
        if depth > 400 { throw fail(T("التداخل عميق جداً", "Nesting is too deep")) }
        pos += 1
        var members: [JMember] = []
        skipSpace()
        if pos < bytes.count && bytes[pos] == 125 {
            pos += 1
            depth -= 1
            return JNode.object(members)
        }
        while true {
            skipSpace()
            if pos >= bytes.count { throw fail(unexpectedEnd) }
            if bytes[pos] == 125 {
                throw fail(T("فاصلة زائدة قبل «}»", "Trailing comma before '}'"))
            }
            if bytes[pos] != 34 {
                throw fail(T("المفتاح لازم يكون نص بين علامتي تنصيص", "Keys must be strings in double quotes"))
            }
            let key = try parseString()
            skipSpace()
            if pos >= bytes.count || bytes[pos] != 58 {
                throw fail(T("ينقص «:» بعد المفتاح", "Missing ':' after the key"))
            }
            pos += 1
            skipSpace()
            let value = try parseValue()
            members.append(JMember(key: key, value: value))
            skipSpace()
            if pos >= bytes.count { throw fail(unexpectedEnd) }
            if bytes[pos] == 44 {
                pos += 1
                continue
            }
            if bytes[pos] == 125 {
                pos += 1
                depth -= 1
                return JNode.object(members)
            }
            throw fail(T("ينقص «,» أو «}»", "Expected ',' or '}'"))
        }
    }

    private mutating func parseArray() throws -> JNode {
        depth += 1
        if depth > 400 { throw fail(T("التداخل عميق جداً", "Nesting is too deep")) }
        pos += 1
        var items: [JNode] = []
        skipSpace()
        if pos < bytes.count && bytes[pos] == 93 {
            pos += 1
            depth -= 1
            return JNode.array(items)
        }
        while true {
            skipSpace()
            if pos >= bytes.count { throw fail(unexpectedEnd) }
            if bytes[pos] == 93 {
                throw fail(T("فاصلة زائدة قبل «]»", "Trailing comma before ']'"))
            }
            let value = try parseValue()
            items.append(value)
            skipSpace()
            if pos >= bytes.count { throw fail(unexpectedEnd) }
            if bytes[pos] == 44 {
                pos += 1
                continue
            }
            if bytes[pos] == 93 {
                pos += 1
                depth -= 1
                return JNode.array(items)
            }
            throw fail(T("ينقص «,» أو «]»", "Expected ',' or ']'"))
        }
    }

    private mutating func parseString() throws -> String {
        pos += 1
        var buffer: [UInt8] = []
        while pos < bytes.count {
            let c = bytes[pos]
            if c == 34 {
                pos += 1
                return String(decoding: buffer, as: UTF8.self)
            }
            if c == 92 {
                pos += 1
                if pos >= bytes.count { break }
                let e = bytes[pos]
                switch e {
                case 34: buffer.append(34)
                case 92: buffer.append(92)
                case 47: buffer.append(47)
                case 98: buffer.append(8)
                case 102: buffer.append(12)
                case 110: buffer.append(10)
                case 114: buffer.append(13)
                case 116: buffer.append(9)
                case 117:
                    let scalar = try parseUnicodeEscape()
                    buffer.append(contentsOf: Array(String(scalar).utf8))
                    continue
                default:
                    throw fail(T("رمز هروب غير صالح", "Invalid escape sequence"))
                }
                pos += 1
                continue
            }
            if c < 32 {
                throw fail(T("سطر جديد أو حرف تحكم داخل النص. استخدم \\n", "Line break inside a string. Use \\n instead"))
            }
            buffer.append(c)
            pos += 1
        }
        throw fail(T("نص غير مغلق", "Unterminated string"))
    }

    private func readHex4(from start: Int) -> Int? {
        if start + 4 > bytes.count { return nil }
        var value = 0
        var index = start
        while index < start + 4 {
            let c = Int(bytes[index])
            var digit = -1
            if c >= 48 && c <= 57 {
                digit = c - 48
            } else if c >= 65 && c <= 70 {
                digit = c - 55
            } else if c >= 97 && c <= 102 {
                digit = c - 87
            }
            if digit < 0 { return nil }
            value = value * 16 + digit
            index += 1
        }
        return value
    }

    /// `pos` points at the `u`. Leaves `pos` after the escape.
    private mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
        let replacement: Unicode.Scalar = "\u{FFFD}"
        guard let first = readHex4(from: pos + 1) else {
            throw fail(T("رمز unicode غير صالح", "Invalid unicode escape"))
        }
        pos += 5
        if first >= 0xD800 && first <= 0xDBFF {
            if pos + 6 <= bytes.count && bytes[pos] == 92 && bytes[pos + 1] == 117 {
                if let second = readHex4(from: pos + 2), second >= 0xDC00, second <= 0xDFFF {
                    pos += 6
                    let combined = 0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00)
                    return Unicode.Scalar(UInt32(combined)) ?? replacement
                }
            }
            return replacement
        }
        if first >= 0xDC00 && first <= 0xDFFF { return replacement }
        return Unicode.Scalar(UInt32(first)) ?? replacement
    }

    private mutating func parseNumber() throws -> JNode {
        let start = pos
        if bytes[pos] == 45 { pos += 1 }
        if pos >= bytes.count { throw fail(T("رقم غير صالح", "Invalid number")) }
        if bytes[pos] == 48 {
            pos += 1
        } else if bytes[pos] >= 49 && bytes[pos] <= 57 {
            while pos < bytes.count && isDigit(bytes[pos]) { pos += 1 }
        } else {
            throw fail(T("رقم غير صالح", "Invalid number"))
        }
        if pos < bytes.count && bytes[pos] == 46 {
            pos += 1
            let from = pos
            while pos < bytes.count && isDigit(bytes[pos]) { pos += 1 }
            if pos == from { throw fail(T("رقم غير صالح بعد الفاصلة العشرية", "Invalid number after the decimal point")) }
        }
        if pos < bytes.count && (bytes[pos] == 101 || bytes[pos] == 69) {
            pos += 1
            if pos < bytes.count && (bytes[pos] == 43 || bytes[pos] == 45) { pos += 1 }
            let from = pos
            while pos < bytes.count && isDigit(bytes[pos]) { pos += 1 }
            if pos == from { throw fail(T("أس غير صالح في الرقم", "Invalid exponent in the number")) }
        }
        let text = String(decoding: bytes[start..<pos], as: UTF8.self)
        return JNode.number(text)
    }
}

// MARK: - Printer

enum JPrinter {
    static func pretty(_ node: JNode, indent: String, sortKeys: Bool) -> String {
        var out = ""
        write(node, &out, 0, indent, sortKeys, false)
        return out
    }

    static func minify(_ node: JNode, sortKeys: Bool) -> String {
        var out = ""
        write(node, &out, 0, "", sortKeys, true)
        return out
    }

    static func quote(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 32 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
        return out
    }

    private static func write(_ node: JNode, _ out: inout String, _ level: Int, _ unit: String,
                              _ sortKeys: Bool, _ compact: Bool) {
        switch node {
        case .null:
            out += "null"
        case .bool(let flag):
            out += flag ? "true" : "false"
        case .number(let text):
            out += text
        case .string(let text):
            out += quote(text)
        case .array(let items):
            if items.isEmpty {
                out += "[]"
                return
            }
            out += "["
            var first = true
            for item in items {
                if !first { out += "," }
                first = false
                if !compact { out += "\n" + String(repeating: unit, count: level + 1) }
                write(item, &out, level + 1, unit, sortKeys, compact)
            }
            if !compact { out += "\n" + String(repeating: unit, count: level) }
            out += "]"
        case .object(let members):
            if members.isEmpty {
                out += "{}"
                return
            }
            var list = members
            if sortKeys { list.sort { $0.key < $1.key } }
            out += "{"
            var first = true
            for member in list {
                if !first { out += "," }
                first = false
                if !compact { out += "\n" + String(repeating: unit, count: level + 1) }
                out += quote(member.key)
                out += compact ? ":" : ": "
                write(member.value, &out, level + 1, unit, sortKeys, compact)
            }
            if !compact { out += "\n" + String(repeating: unit, count: level) }
            out += "}"
        }
    }
}

// MARK: - Stats

enum JStats {
    static func depth(_ node: JNode) -> Int {
        switch node {
        case .array(let items):
            var best = 0
            for item in items { best = max(best, depth(item)) }
            return best + 1
        case .object(let members):
            var best = 0
            for member in members { best = max(best, depth(member.value)) }
            return best + 1
        default:
            return 0
        }
    }

    static func typeName(_ node: JNode) -> String {
        switch node {
        case .null: return "null"
        case .bool: return "boolean"
        case .number: return "number"
        case .string: return "string"
        case .array(let items): return "array (" + String(items.count) + ")"
        case .object(let members): return "object (" + String(members.count) + ")"
        }
    }
}

// MARK: - Query

enum JStep {
    case key(String)
    case index(Int)
    case all
}

enum JQuery {
    static func steps(_ path: String) -> [JStep]? {
        var chars = Array(path.trimmed)
        if chars.first == "$" { chars.removeFirst() }
        var result: [JStep] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "." {
                i += 1
                continue
            }
            if c == "[" {
                guard let close = chars[i...].firstIndex(of: "]") else { return nil }
                let inner = String(chars[(i + 1)..<close]).trimmed
                if inner == "*" {
                    result.append(JStep.all)
                } else if let number = Int(inner) {
                    result.append(JStep.index(number))
                } else if inner.count >= 2 && (inner.hasPrefix("\"") || inner.hasPrefix("'")) {
                    result.append(JStep.key(String(inner.dropFirst().dropLast())))
                } else {
                    return nil
                }
                i = close + 1
                continue
            }
            var j = i
            while j < chars.count && chars[j] != "." && chars[j] != "[" { j += 1 }
            let name = String(chars[i..<j])
            if name == "*" {
                result.append(JStep.all)
            } else {
                result.append(JStep.key(name))
            }
            i = j
        }
        return result
    }

    static func run(_ root: JNode, steps: [JStep]) -> [JNode] {
        var current: [JNode] = [root]
        for step in steps {
            var next: [JNode] = []
            for node in current {
                next.append(contentsOf: apply(step, to: node))
            }
            current = next
            if current.isEmpty { break }
        }
        return current
    }

    private static func apply(_ step: JStep, to node: JNode) -> [JNode] {
        switch step {
        case .all:
            switch node {
            case .array(let items): return items
            case .object(let members): return members.map { $0.value }
            default: return []
            }
        case .index(let number):
            if case .array(let items) = node {
                let position = number < 0 ? items.count + number : number
                if position >= 0 && position < items.count { return [items[position]] }
            }
            return []
        case .key(let name):
            switch node {
            case .object(let members):
                if let hit = members.first(where: { $0.key == name }) { return [hit.value] }
                if name == "length" { return [JNode.number(String(members.count))] }
                if name == "keys" { return [JNode.array(members.map { JNode.string($0.key) })] }
                return []
            case .array(let items):
                if name == "length" { return [JNode.number(String(items.count))] }
                var out: [JNode] = []
                for item in items {
                    out.append(contentsOf: apply(step, to: item))
                }
                return out
            case .string(let text):
                if name == "length" { return [JNode.number(String(text.count))] }
                return []
            default:
                return []
            }
        }
    }
}

// MARK: - Shape inference

indirect enum JShape {
    case unknown
    case bool
    case int
    case double
    case string
    case mixed
    case array(JShape)
    case object([JField])
}

struct JField {
    var name: String
    var shape: JShape
    var optional: Bool
}

enum JInfer {
    static func shape(_ node: JNode) -> JShape {
        switch node {
        case .null:
            return JShape.unknown
        case .bool:
            return JShape.bool
        case .number(let text):
            if text.contains(".") || text.contains("e") || text.contains("E") { return JShape.double }
            if text.count > 18 { return JShape.double }
            return JShape.int
        case .string:
            return JShape.string
        case .array(let items):
            var merged = JShape.unknown
            for item in items {
                merged = merge(merged, shape(item))
            }
            return JShape.array(merged)
        case .object(let members):
            var fields: [JField] = []
            for member in members {
                var isNull = false
                if case .null = member.value { isNull = true }
                fields.append(JField(name: member.key, shape: shape(member.value), optional: isNull))
            }
            return JShape.object(fields)
        }
    }

    static func merge(_ a: JShape, _ b: JShape) -> JShape {
        switch (a, b) {
        case (.unknown, _):
            return b
        case (_, .unknown):
            return a
        case (.bool, .bool):
            return JShape.bool
        case (.int, .int):
            return JShape.int
        case (.double, .double), (.int, .double), (.double, .int):
            return JShape.double
        case (.string, .string):
            return JShape.string
        case (.array(let x), .array(let y)):
            return JShape.array(merge(x, y))
        case (.object(let x), .object(let y)):
            return JShape.object(mergeFields(x, y))
        default:
            return JShape.mixed
        }
    }

    private static func mergeFields(_ x: [JField], _ y: [JField]) -> [JField] {
        var result: [JField] = []
        for fx in x {
            if let fy = y.first(where: { $0.name == fx.name }) {
                let merged = merge(fx.shape, fy.shape)
                result.append(JField(name: fx.name, shape: merged, optional: fx.optional || fy.optional))
            } else {
                result.append(JField(name: fx.name, shape: fx.shape, optional: true))
            }
        }
        for fy in y {
            if !x.contains(where: { $0.name == fy.name }) {
                result.append(JField(name: fy.name, shape: fy.shape, optional: true))
            }
        }
        return result
    }
}

// MARK: - Naming helpers

enum JNames {
    static let swiftKeywords: Set<String> = [
        "class", "struct", "enum", "func", "var", "let", "default", "internal", "public", "private",
        "protocol", "extension", "import", "return", "switch", "case", "for", "while", "if", "else",
        "in", "is", "as", "do", "try", "throw", "init", "self", "static", "subscript", "operator",
        "where", "super", "nil", "true", "false", "repeat", "guard", "defer", "break", "continue",
        "fallthrough", "associatedtype", "typealias", "inout", "throws", "rethrows", "any", "some"
    ]

    static let reservedTypes: Set<String> = [
        "Data", "URL", "Date", "Error", "Result", "Type", "Set", "Array", "String", "Int",
        "Double", "Bool", "Optional", "Codable", "Self"
    ]

    static func words(_ key: String) -> [String] {
        var parts: [String] = []
        var current = ""
        for ch in key {
            if ch.isLetter || ch.isNumber {
                current.append(ch)
            } else if !current.isEmpty {
                parts.append(current)
                current = ""
            }
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    static func upperFirst(_ text: String) -> String {
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    static func lowerFirst(_ text: String) -> String {
        if text == text.uppercased() { return text.lowercased() }
        return text.prefix(1).lowercased() + text.dropFirst()
    }

    static func camel(_ key: String) -> String {
        let parts = words(key)
        if parts.isEmpty { return "field" }
        var result = ""
        var index = 0
        for part in parts {
            if index == 0 {
                result += lowerFirst(part)
            } else {
                result += upperFirst(part)
            }
            index += 1
        }
        if let first = result.first, first.isNumber { result = "_" + result }
        return result
    }

    static func pascal(_ key: String) -> String {
        let parts = words(key)
        if parts.isEmpty { return "Item" }
        var result = ""
        for part in parts {
            result += upperFirst(part)
        }
        if let first = result.first, first.isNumber { result = "N" + result }
        return result
    }

    static func singular(_ name: String) -> String {
        let lower = name.lowercased()
        if lower.hasSuffix("ies") && name.count > 3 {
            return String(name.dropLast(3)) + "y"
        }
        if lower.hasSuffix("s") && !lower.hasSuffix("ss") && name.count > 3 {
            return String(name.dropLast())
        }
        return name + "Item"
    }

    private static func isIdentChar(_ scalar: Unicode.Scalar, first: Bool) -> Bool {
        let v = scalar.value
        if v >= 65 && v <= 90 { return true }
        if v >= 97 && v <= 122 { return true }
        if v == 95 || v == 36 { return true }
        if !first && v >= 48 && v <= 57 { return true }
        return false
    }

    static func isPlainIdentifier(_ key: String) -> Bool {
        var isFirst = true
        for scalar in key.unicodeScalars {
            if !isIdentChar(scalar, first: isFirst) { return false }
            isFirst = false
        }
        return !isFirst
    }
}

// MARK: - Swift generator

final class SwiftGen {
    private var decls: [String] = []
    private var names: Set<String> = []

    static func generate(_ node: JNode, root: String) -> String {
        let gen = SwiftGen()
        let name = JNames.pascal(root)
        let shape = JInfer.shape(node)
        switch shape {
        case .object(let fields):
            _ = gen.makeStruct(fields, wanted: name)
        case .array(let inner):
            let element = gen.typeText(inner, hint: JNames.singular(root))
            let alias = gen.uniqueName(name)
            gen.decls.append("typealias " + alias + " = [" + element + "]")
        default:
            let simple = gen.typeText(shape, hint: root)
            let alias = gen.uniqueName(name)
            gen.decls.append("typealias " + alias + " = " + simple)
        }
        return gen.decls.joined(separator: "\n\n")
    }

    private func uniqueName(_ wanted: String) -> String {
        var base = wanted
        if JNames.reservedTypes.contains(base) { base += "Model" }
        var name = base
        var counter = 2
        while names.contains(name) {
            name = base + String(counter)
            counter += 1
        }
        names.insert(name)
        return name
    }

    private func typeText(_ shape: JShape, hint: String) -> String {
        switch shape {
        case .unknown: return "String"
        case .bool: return "Bool"
        case .int: return "Int"
        case .double: return "Double"
        case .string: return "String"
        case .mixed: return "String"
        case .array(let inner):
            return "[" + typeText(inner, hint: JNames.singular(hint)) + "]"
        case .object(let fields):
            return makeStruct(fields, wanted: JNames.pascal(hint))
        }
    }

    private func makeStruct(_ fields: [JField], wanted: String) -> String {
        let name = uniqueName(wanted)
        let slot = decls.count
        decls.append("")
        var lines: [String] = []
        var keys: [String] = []
        var needsKeys = false
        var used: Set<String> = []
        for field in fields {
            var prop = JNames.camel(field.name)
            if used.contains(prop) { prop += String(used.count) }
            used.insert(prop)
            var safe = prop
            if JNames.swiftKeywords.contains(prop) { safe = "`" + prop + "`" }
            var type = typeText(field.shape, hint: field.name)
            if field.optional { type += "?" }
            lines.append("    let " + safe + ": " + type)
            if prop != field.name {
                needsKeys = true
                keys.append("        case " + safe + " = " + JPrinter.quote(field.name))
            } else {
                keys.append("        case " + safe)
            }
        }
        var text = "struct " + name + ": Codable {\n" + lines.joined(separator: "\n")
        if needsKeys {
            text += "\n\n    enum CodingKeys: String, CodingKey {\n" + keys.joined(separator: "\n") + "\n    }"
        }
        text += "\n}"
        decls[slot] = text
        return name
    }
}

// MARK: - TypeScript generator

final class TSGen {
    private var decls: [String] = []
    private var names: Set<String> = []

    static func generate(_ node: JNode, root: String) -> String {
        let gen = TSGen()
        let name = JNames.pascal(root)
        let shape = JInfer.shape(node)
        switch shape {
        case .object(let fields):
            _ = gen.makeInterface(fields, wanted: name)
        case .array(let inner):
            let element = gen.typeText(inner, hint: JNames.singular(root))
            let alias = gen.uniqueName(name)
            gen.decls.append("export type " + alias + " = " + element + "[];")
        default:
            let simple = gen.typeText(shape, hint: root)
            let alias = gen.uniqueName(name)
            gen.decls.append("export type " + alias + " = " + simple + ";")
        }
        return gen.decls.joined(separator: "\n\n")
    }

    private func uniqueName(_ wanted: String) -> String {
        var name = wanted
        var counter = 2
        while names.contains(name) {
            name = wanted + String(counter)
            counter += 1
        }
        names.insert(name)
        return name
    }

    private func typeText(_ shape: JShape, hint: String) -> String {
        switch shape {
        case .unknown: return "any"
        case .bool: return "boolean"
        case .int: return "number"
        case .double: return "number"
        case .string: return "string"
        case .mixed: return "any"
        case .array(let inner):
            return typeText(inner, hint: JNames.singular(hint)) + "[]"
        case .object(let fields):
            return makeInterface(fields, wanted: JNames.pascal(hint))
        }
    }

    private func makeInterface(_ fields: [JField], wanted: String) -> String {
        let name = uniqueName(wanted)
        let slot = decls.count
        decls.append("")
        var lines: [String] = []
        for field in fields {
            let key = JNames.isPlainIdentifier(field.name) ? field.name : JPrinter.quote(field.name)
            let type = typeText(field.shape, hint: field.name)
            let mark = field.optional ? "?" : ""
            var line = "  " + key + mark
            line += ": " + type + ";"
            lines.append(line)
        }
        decls[slot] = "export interface " + name + " {\n" + lines.joined(separator: "\n") + "\n}"
        return name
    }
}

// MARK: - Screen

struct JSONStudio: View {
    @State private var input = ""
    @State private var mode = 0
    @State private var indentChoice = "2"
    @State private var sortKeys = false
    @State private var path = ""
    @State private var rootName = "Root"
    @State private var output = ""
    @State private var outputTitle = ""
    @State private var canReuse = false
    @State private var failure: JSONFailure? = nil
    @State private var info = ""
    @State private var note: String? = nil

    private static let sample = """
    {"name":"Darkman Hub","version":3.2,"tags":["swift","ios"],"owner":{"id":1,"active":true,"user_name":"darkman"},"items":[{"id":1,"price":9.5,"title":"Pen"},{"id":2,"price":null}]}
    """

    var body: some View {
        ToolPage(title: T("أدوات JSON", "JSON tools")) {
            inputCard
            statusView
            Picker("", selection: $mode) {
                Text(T("تنسيق", "Format")).tag(0)
                Text(T("استعلام", "Query")).tag(1)
                Text("Swift").tag(2)
                Text("TypeScript").tag(3)
            }
            .pickerStyle(.segmented)
            modeCard
            if let text = note {
                NoticeView(text: text, style: "warning")
            }
            if !output.isEmpty {
                if canReuse {
                    CodeResultCard(title: outputTitle, text: output, useTitle: T("انقله للمدخل", "Move to input")) {
                        input = output
                    }
                } else {
                    CodeResultCard(title: outputTitle, text: output)
                }
            }
        }
        .onChange(of: input) { _ in
            validateQuietly()
        }
        .onAppear {
            if let value = AppNav.shared.takeHandoff("json") { input = value }
        }
    }

    // MARK: Cards

    private var inputCard: some View {
        VStack(spacing: 10) {
            FieldBox(title: "JSON", icon: "curlybraces", text: $input, placeholder: "{ \"name\": \"Ali\" }",
                     multiline: true, mono: true)
            HStack(spacing: 10) {
                PasteButton(payloadType: String.self) { items in
                    if let value = items.first { input = straightQuotes(value) }
                }
                .labelStyle(.titleAndIcon)
                Button {
                    input = JSONStudio.sample
                    output = ""
                    note = nil
                } label: {
                    Label(T("مثال", "Sample"), systemImage: "wand.and.stars")
                        .font(.footnote.weight(.semibold))
                }
                Spacer(minLength: 0)
                MiniButton(symbol: "xmark") {
                    input = ""
                    output = ""
                    note = nil
                }
            }
        }
        .panel()
    }

    @ViewBuilder
    private var statusView: some View {
        if let problem = failure {
            NoticeView(text: failureText(problem), style: "error")
        } else if !info.isEmpty {
            NoticeView(text: info, style: "success")
        }
    }

    @ViewBuilder
    private var modeCard: some View {
        switch mode {
        case 0: formatCard
        case 1: queryCard
        case 2: generateCard(swift: true)
        default: generateCard(swift: false)
        }
    }

    private var formatCard: some View {
        VStack(spacing: 12) {
            MenuPicker(title: T("المسافة البادئة", "Indent"), options: ["2", "4", "tab"],
                       label: { (value: String) -> String in
                           if value == "tab" { return "Tab" }
                           return value + T(" مسافات", " spaces")
                       },
                       selection: $indentChoice)
            Toggle(T("ترتيب المفاتيح أبجدياً", "Sort keys alphabetically"), isOn: $sortKeys)
                .font(.subheadline)
            HStack(spacing: 10) {
                Button {
                    formatNow(minify: false)
                } label: {
                    Label(T("نسّق", "Format"), systemImage: "text.alignleft")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                Button {
                    formatNow(minify: true)
                } label: {
                    Label(T("اضغط", "Minify"), systemImage: "arrow.down.right.and.arrow.up.left")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
        }
        .panel()
    }

    private var queryCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldBox(title: T("المسار", "Path"), icon: "arrow.triangle.branch", text: $path,
                     placeholder: "items[0].title", mono: true)
            Text(T("أمثلة: owner.id · items[0] · items[*].price · tags.length · owner.keys",
                   "Examples: owner.id · items[0] · items[*].price · tags.length · owner.keys"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
            Button {
                queryNow()
            } label: {
                Label(T("نفّذ الاستعلام", "Run query"), systemImage: "magnifyingglass")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
        }
        .panel()
    }

    private func generateCard(swift: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldBox(title: T("اسم النموذج الأساسي", "Root type name"), icon: "shippingbox.fill",
                     text: $rootName, placeholder: "Root", mono: true)
            Button {
                generateNow(swift: swift)
            } label: {
                Label(swift ? T("ولّد نماذج Swift", "Generate Swift models") : T("ولّد واجهات TypeScript", "Generate TypeScript"),
                      systemImage: "hammer.fill")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            Text(T("الحقول الناقصة أو null تصير اختيارية، وأسماء المفاتيح تتحول تلقائياً مع CodingKeys",
                   "Missing or null fields become optional, and key names are converted automatically"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .panel()
    }

    // MARK: Logic

    private func failureText(_ problem: JSONFailure) -> String {
        var text = T("السطر ", "Line ") + String(problem.line) + T("، العمود ", ", column ") + String(problem.column)
        text += "\n" + problem.message
        let lines = input.components(separatedBy: "\n")
        if problem.line >= 1 && problem.line <= lines.count {
            var excerpt = lines[problem.line - 1].trimmed
            if excerpt.count > 80 { excerpt = String(excerpt.prefix(80)) + "…" }
            if !excerpt.isEmpty { text += "\n" + excerpt }
        }
        return text
    }

    private func parsed() -> JNode? {
        hideKeyboard()
        note = nil
        if input.trimmed.isEmpty {
            failure = nil
            info = ""
            note = T("الصق JSON أولاً", "Paste some JSON first")
            return nil
        }
        do {
            let node = try JParser.parse(input)
            failure = nil
            info = summary(node)
            return node
        } catch let problem as JSONFailure {
            failure = problem
            info = ""
            output = ""
            Haptics.error()
            return nil
        } catch {
            return nil
        }
    }

    private func summary(_ node: JNode) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(input.utf8.count), countStyle: .file)
        var text = T("JSON صالح · ", "Valid JSON · ") + JStats.typeName(node)
        text += T(" · عمق ", " · depth ") + String(JStats.depth(node))
        text += " · " + size
        return text
    }

    private func validateQuietly() {
        if input.trimmed.isEmpty {
            failure = nil
            info = ""
            return
        }
        if input.utf8.count > 200_000 { return }
        do {
            let node = try JParser.parse(input)
            failure = nil
            info = summary(node)
        } catch let problem as JSONFailure {
            failure = problem
            info = ""
        } catch {
            return
        }
    }

    private func indentUnit() -> String {
        if indentChoice == "tab" { return "\t" }
        let count = Int(indentChoice) ?? 2
        return String(repeating: " ", count: count)
    }

    private func formatNow(minify: Bool) {
        guard let node = parsed() else { return }
        if minify {
            output = JPrinter.minify(node, sortKeys: sortKeys)
            outputTitle = T("JSON مضغوط", "Minified JSON")
        } else {
            output = JPrinter.pretty(node, indent: indentUnit(), sortKeys: sortKeys)
            outputTitle = T("JSON منسّق", "Formatted JSON")
        }
        canReuse = true
        Haptics.success()
    }

    private func queryNow() {
        guard let node = parsed() else { return }
        guard let steps = JQuery.steps(path), !steps.isEmpty else {
            note = T("المسار غير صالح. جرّب مثل items[0].title", "Invalid path. Try something like items[0].title")
            return
        }
        let hits = JQuery.run(node, steps: steps)
        if hits.isEmpty {
            output = ""
            note = T("ما في نتيجة لهذا المسار", "No match for this path")
            return
        }
        if hits.count == 1 {
            output = JPrinter.pretty(hits[0], indent: "  ", sortKeys: false)
        } else {
            output = JPrinter.pretty(JNode.array(hits), indent: "  ", sortKeys: false)
        }
        outputTitle = T("النتيجة (", "Result (") + String(hits.count) + ")"
        canReuse = true
        Haptics.success()
    }

    private func generateNow(swift: Bool) {
        guard let node = parsed() else { return }
        let name = rootName.trimmed.isEmpty ? "Root" : rootName.trimmed
        if swift {
            output = SwiftGen.generate(node, root: name)
            outputTitle = "Swift Codable"
        } else {
            output = TSGen.generate(node, root: name)
            outputTitle = "TypeScript"
        }
        canReuse = false
        Haptics.success()
    }
}
