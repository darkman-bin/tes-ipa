import SwiftUI
import UIKit
import Security
import CryptoKit

// MARK: - Base64

enum B64 {
    static func encode(_ data: Data, urlSafe: Bool, pad: Bool) -> String {
        var text = data.base64EncodedString()
        if urlSafe {
            text = text.replacingOccurrences(of: "+", with: "-")
            text = text.replacingOccurrences(of: "/", with: "_")
        }
        if !pad { text = text.replacingOccurrences(of: "=", with: "") }
        return text
    }

    /// Accepts standard and URL-safe alphabets, whitespace and missing padding.
    static func decode(_ raw: String) -> Data? {
        var text = ""
        for ch in raw where !ch.isWhitespace {
            text.append(ch)
        }
        text = text.replacingOccurrences(of: "-", with: "+")
        text = text.replacingOccurrences(of: "_", with: "/")
        text = text.replacingOccurrences(of: "=", with: "")
        let remainder = text.count % 4
        if remainder == 1 { return nil }
        if remainder > 0 { text += String(repeating: "=", count: 4 - remainder) }
        return Data(base64Encoded: text)
    }
}

// MARK: - JWT

struct JWTInfo {
    var header: String
    var payload: String
    var algorithm: String
    var claims: [String]
    var signingInput: String
    var signature: String
}

enum JWTKit {
    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func parse(_ raw: String) -> JWTInfo? {
        var token = raw.trimmed
        if token.lowercased().hasPrefix("bearer ") {
            token = String(token.dropFirst(7)).trimmed
        }
        let parts = token.components(separatedBy: ".")
        if parts.count < 2 { return nil }
        guard let headData = B64.decode(parts[0]), let bodyData = B64.decode(parts[1]) else { return nil }
        let headText = String(decoding: headData, as: UTF8.self)
        let bodyText = String(decoding: bodyData, as: UTF8.self)
        var algorithm = "?"
        var claims: [String] = []
        var headerShown = headText
        var payloadShown = bodyText
        if let node = try? JParser.parse(headText) {
            headerShown = JPrinter.pretty(node, indent: "  ", sortKeys: false)
            if case .object(let members) = node {
                for member in members where member.key == "alg" {
                    if case .string(let value) = member.value { algorithm = value }
                }
            }
        }
        if let node = try? JParser.parse(bodyText) {
            payloadShown = JPrinter.pretty(node, indent: "  ", sortKeys: false)
            claims = timeClaims(node)
        }
        let signature = parts.count > 2 ? parts[2] : ""
        return JWTInfo(header: headerShown, payload: payloadShown, algorithm: algorithm, claims: claims,
                       signingInput: parts[0] + "." + parts[1], signature: signature)
    }

    private static func timeClaims(_ node: JNode) -> [String] {
        guard case .object(let members) = node else { return [] }
        var lines: [String] = []
        let now = Date()
        for name in ["iat", "nbf", "exp"] {
            guard let member = members.first(where: { $0.key == name }) else { continue }
            guard case .number(let text) = member.value else { continue }
            guard let seconds = Double(text) else { continue }
            let date = Date(timeIntervalSince1970: seconds)
            var line = name + ": " + stamp.string(from: date)
            if name == "exp" {
                if date < now {
                    line += T("  ← منتهي", "  ← expired")
                } else {
                    line += T("  ← ساري", "  ← valid")
                }
            }
            lines.append(line)
        }
        return lines
    }

    /// nil when the algorithm is not HMAC based.
    static func verify(_ info: JWTInfo, secret: String) -> Bool? {
        let key = SymmetricKey(data: Data(secret.utf8))
        let message = Data(info.signingInput.utf8)
        guard let given = B64.decode(info.signature) else { return false }
        var expected = Data()
        switch info.algorithm {
        case "HS256":
            expected = Data(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case "HS384":
            expected = Data(HMAC<SHA384>.authenticationCode(for: message, using: key))
        case "HS512":
            expected = Data(HMAC<SHA512>.authenticationCode(for: message, using: key))
        default:
            return nil
        }
        return expected == given
    }
}

// MARK: - Hash

enum HashKit {
    static let names = ["MD5", "SHA1", "SHA256", "SHA384", "SHA512"]

    private static func hex<Bytes: Sequence>(_ bytes: Bytes) -> String where Bytes.Element == UInt8 {
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func digest(_ name: String, _ data: Data) -> String {
        switch name {
        case "MD5": return hex(Insecure.MD5.hash(data: data))
        case "SHA1": return hex(Insecure.SHA1.hash(data: data))
        case "SHA256": return hex(SHA256.hash(data: data))
        case "SHA384": return hex(SHA384.hash(data: data))
        default: return hex(SHA512.hash(data: data))
        }
    }

    static func hmac(_ name: String, data: Data, key: Data) -> String {
        let symmetric = SymmetricKey(data: key)
        switch name {
        case "MD5": return hex(HMAC<Insecure.MD5>.authenticationCode(for: data, using: symmetric))
        case "SHA1": return hex(HMAC<Insecure.SHA1>.authenticationCode(for: data, using: symmetric))
        case "SHA256": return hex(HMAC<SHA256>.authenticationCode(for: data, using: symmetric))
        case "SHA384": return hex(HMAC<SHA384>.authenticationCode(for: data, using: symmetric))
        default: return hex(HMAC<SHA512>.authenticationCode(for: data, using: symmetric))
        }
    }

    static func randomBytes(_ count: Int) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        if status != errSecSuccess {
            var index = 0
            while index < count {
                bytes[index] = UInt8.random(in: 0...255)
                index += 1
            }
        }
        return Data(bytes)
    }
}

// MARK: - URL

enum URLKit {
    static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    static func decode(_ text: String) -> String? {
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding
    }

    static func parse(_ text: String) -> String? {
        guard let comps = URLComponents(string: text.trimmed) else { return nil }
        var lines: [String] = []
        if let value = comps.scheme { lines.append("scheme: " + value) }
        if let value = comps.user { lines.append("user: " + value) }
        if let value = comps.host { lines.append("host: " + value) }
        if let value = comps.port { lines.append("port: " + String(value)) }
        if !comps.path.isEmpty { lines.append("path: " + comps.path) }
        if let items = comps.queryItems, !items.isEmpty {
            lines.append("query:")
            for item in items {
                let value = item.value ?? ""
                lines.append("  " + item.name + " = " + value)
            }
        }
        if let value = comps.fragment { lines.append("fragment: " + value) }
        if lines.isEmpty { return nil }
        return lines.joined(separator: "\n")
    }
}

struct HashLine: Identifiable {
    let name: String
    let value: String
    var id: String { return name }
}

// MARK: - Screen

struct CodecTool: View {
    @State private var mode = 0

    @State private var jwtInput = ""
    @State private var jwtSecret = ""
    @State private var jwt: JWTInfo? = nil
    @State private var verifyText: String? = nil
    @State private var verifyStyle = "info"

    @State private var b64Input = ""
    @State private var b64UrlSafe = false
    @State private var b64Pad = true

    @State private var urlInput = ""

    @State private var hashInput = ""
    @State private var hmacKey = ""
    @State private var hashUpper = false
    @State private var hashes: [HashLine] = []

    @State private var uuidCount = 5
    @State private var uuidUpper = false
    @State private var uuidDash = true
    @State private var tokenSize = "32"
    @State private var tokenBase64 = false

    @State private var output = ""
    @State private var outputTitle = ""
    @State private var note: String? = nil

    var body: some View {
        ToolPage(title: T("ترميز وهاش", "Encode & hash")) {
            Picker("", selection: $mode) {
                Text("JWT").tag(0)
                Text("Base64").tag(1)
                Text("URL").tag(2)
                Text("Hash").tag(3)
                Text("UUID").tag(4)
            }
            .pickerStyle(.segmented)
            modeContent
            if let text = note {
                NoticeView(text: text, style: "warning")
            }
            if mode == 3 {
                if !hashes.isEmpty { hashResults }
            } else if mode != 0 && !output.isEmpty {
                CodeResultCard(title: outputTitle, text: output)
            }
        }
        .onChange(of: mode) { _ in
            output = ""
            note = nil
        }
    }

    @ViewBuilder
    private var modeContent: some View {
        switch mode {
        case 0: jwtContent
        case 1: base64Content
        case 2: urlContent
        case 3: hashContent
        default: uuidContent
        }
    }

    // MARK: Pieces

    private func pasteRow(into binding: Binding<String>) -> some View {
        HStack(spacing: 10) {
            PasteButton(payloadType: String.self) { items in
                if let value = items.first { binding.wrappedValue = value }
            }
            .labelStyle(.titleAndIcon)
            Spacer(minLength: 0)
            MiniButton(symbol: "xmark") {
                binding.wrappedValue = ""
                output = ""
                note = nil
            }
        }
    }

    private func actionButton(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button {
            hideKeyboard()
            action()
        } label: {
            Label(title, systemImage: symbol)
        }
        .buttonStyle(PrimaryButtonStyle(compact: true))
    }

    // MARK: JWT

    private var jwtContent: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                FieldBox(title: "JWT", icon: "key.horizontal.fill", text: $jwtInput,
                         placeholder: "eyJhbGciOi...", multiline: true, mono: true)
                pasteRow(into: $jwtInput)
            }
            .panel()
            if let info = jwt {
                CodeResultCard(title: T("الترويسة", "Header") + " · " + info.algorithm, text: info.header, icon: "doc.text.fill")
                CodeResultCard(title: T("البيانات", "Payload"), text: info.payload, icon: "doc.text.fill")
                if !info.claims.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        SectionLabel(title: T("التواريخ", "Dates"), icon: "calendar")
                        ForEach(info.claims, id: \.self) { line in
                            Text(line)
                                .font(.system(size: 12, design: .monospaced))
                                .environment(\.layoutDirection, LayoutDirection.leftToRight)
                        }
                    }
                    .panel()
                }
                verifyCard(info)
            }
        }
        .onChange(of: jwtInput) { _ in
            decodeJWT()
        }
    }

    private func verifyCard(_ info: JWTInfo) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("التحقق من التوقيع", "Verify signature"), icon: "checkmark.shield.fill")
            FieldBox(title: T("المفتاح السري", "Secret"), icon: "lock.fill", text: $jwtSecret, mono: true)
            actionButton(T("تحقق", "Verify"), "checkmark.seal.fill") {
                if let ok = JWTKit.verify(info, secret: jwtSecret) {
                    verifyText = ok ? T("التوقيع صحيح ✓", "Signature is valid ✓") : T("التوقيع غير مطابق ✗", "Signature does not match ✗")
                    verifyStyle = ok ? "success" : "error"
                } else {
                    verifyText = T("التحقق متاح فقط لـ HS256 وHS384 وHS512", "Only HS256, HS384 and HS512 can be verified here")
                    verifyStyle = "warning"
                }
            }
            if let text = verifyText {
                NoticeView(text: text, style: verifyStyle)
            }
            Text(T("هذي الأداة تفك الرمز فقط. وجود البيانات لا يعني أنها موثوقة.",
                   "This only decodes the token. Readable data is not proof it is trusted."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .panel()
    }

    private func decodeJWT() {
        verifyText = nil
        if jwtInput.trimmed.isEmpty {
            jwt = nil
            note = nil
            return
        }
        if let info = JWTKit.parse(jwtInput) {
            jwt = info
            note = nil
        } else {
            jwt = nil
            note = T("هذا مو JWT صالح. لازم يكون ثلاثة أجزاء بينها نقاط", "Not a valid JWT. It needs parts separated by dots")
        }
    }

    // MARK: Base64

    private var base64Content: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                FieldBox(title: T("النص", "Text"), icon: "text.alignleft", text: $b64Input, multiline: true, mono: true)
                pasteRow(into: $b64Input)
                Toggle(T("نسخة URL الآمنة (- و _)", "URL-safe variant (- and _)"), isOn: $b64UrlSafe)
                    .font(.subheadline)
                Toggle(T("إضافة الحشو =", "Add = padding"), isOn: $b64Pad)
                    .font(.subheadline)
                HStack(spacing: 10) {
                    actionButton(T("ترميز", "Encode"), "arrow.right.circle.fill") { encodeB64() }
                    actionButton(T("فك", "Decode"), "arrow.left.circle.fill") { decodeB64() }
                }
            }
            .panel()
        }
    }

    private func encodeB64() {
        note = nil
        output = B64.encode(Data(b64Input.utf8), urlSafe: b64UrlSafe, pad: b64Pad)
        outputTitle = "Base64"
        Haptics.success()
    }

    private func decodeB64() {
        note = nil
        guard let data = B64.decode(b64Input) else {
            output = ""
            note = T("نص Base64 غير صالح", "Invalid Base64 text")
            Haptics.error()
            return
        }
        if let text = String(data: data, encoding: .utf8) {
            output = text
            outputTitle = T("النص", "Text")
        } else {
            output = data.map { String(format: "%02x", $0) }.joined()
            outputTitle = "Hex"
            note = T("الناتج ليس نصاً UTF-8، فعرضته بصيغة Hex", "The result is not UTF-8 text, so it is shown as hex")
        }
        Haptics.success()
    }

    // MARK: URL

    private var urlContent: some View {
        VStack(spacing: 10) {
            FieldBox(title: T("النص أو الرابط", "Text or URL"), icon: "link", text: $urlInput, multiline: true, mono: true)
            pasteRow(into: $urlInput)
            HStack(spacing: 10) {
                actionButton(T("ترميز", "Encode"), "arrow.right.circle.fill") {
                    note = nil
                    output = URLKit.encode(urlInput)
                    outputTitle = T("مرمّز", "Encoded")
                }
                actionButton(T("فك", "Decode"), "arrow.left.circle.fill") {
                    note = nil
                    if let text = URLKit.decode(urlInput) {
                        output = text
                        outputTitle = T("مفكوك", "Decoded")
                    } else {
                        output = ""
                        note = T("ترميز النسبة المئوية غير صالح", "Invalid percent-encoding")
                    }
                }
            }
            actionButton(T("حلّل الرابط", "Parse URL"), "list.bullet.rectangle") {
                note = nil
                if let text = URLKit.parse(urlInput) {
                    output = text
                    outputTitle = T("أجزاء الرابط", "URL parts")
                } else {
                    output = ""
                    note = T("هذا مو رابط صالح", "This is not a valid URL")
                }
            }
        }
        .panel()
    }

    // MARK: Hash

    private var hashContent: some View {
        VStack(spacing: 10) {
            FieldBox(title: T("النص", "Text"), icon: "text.alignleft", text: $hashInput, multiline: true, mono: true)
            pasteRow(into: $hashInput)
            FieldBox(title: T("مفتاح HMAC (اختياري)", "HMAC key (optional)"), icon: "key.fill", text: $hmacKey, mono: true)
            Toggle(T("أحرف كبيرة", "Uppercase"), isOn: $hashUpper)
                .font(.subheadline)
        }
        .panel()
        .onChange(of: hashInput) { _ in computeHashes() }
        .onChange(of: hmacKey) { _ in computeHashes() }
        .onChange(of: hashUpper) { _ in computeHashes() }
    }

    private var hashResults: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: hmacKey.isEmpty ? T("البصمات", "Digests") : "HMAC", icon: "number")
            ForEach(hashes) { line in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(line.name)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        MiniButton(symbol: "doc.on.doc") {
                            UIPasteboard.general.string = line.value
                            Haptics.success()
                        }
                    }
                    Text(line.value)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, LayoutDirection.leftToRight)
                }
            }
        }
        .panel()
    }

    private func computeHashes() {
        if hashInput.isEmpty {
            hashes = []
            return
        }
        if hashInput.utf8.count > 2_000_000 {
            note = T("النص كبير جداً", "The text is too large")
            return
        }
        let data = Data(hashInput.utf8)
        var lines: [HashLine] = []
        for name in HashKit.names {
            var value = ""
            if hmacKey.isEmpty {
                value = HashKit.digest(name, data)
            } else {
                value = HashKit.hmac(name, data: data, key: Data(hmacKey.utf8))
            }
            if hashUpper { value = value.uppercased() }
            lines.append(HashLine(name: name, value: value))
        }
        hashes = lines
    }

    // MARK: UUID and tokens

    private var uuidContent: some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                Stepper(T("العدد: ", "Count: ") + String(uuidCount), value: $uuidCount, in: 1...30)
                    .font(.subheadline)
                Toggle(T("أحرف كبيرة", "Uppercase"), isOn: $uuidUpper)
                    .font(.subheadline)
                Toggle(T("مع الشرطات", "With dashes"), isOn: $uuidDash)
                    .font(.subheadline)
                actionButton(T("ولّد UUID", "Generate UUID"), "wand.and.stars") { makeUUIDs() }
            }
            .panel()
            VStack(spacing: 10) {
                MenuPicker(title: T("عدد البايتات", "Bytes"), options: ["16", "24", "32", "48", "64"],
                           label: { (value: String) -> String in value },
                           selection: $tokenSize)
                Toggle(T("Base64 بدل Hex", "Base64url instead of hex"), isOn: $tokenBase64)
                    .font(.subheadline)
                actionButton(T("ولّد رمزاً عشوائياً", "Generate random token"), "dice.fill") { makeToken() }
            }
            .panel()
        }
    }

    private func makeUUIDs() {
        note = nil
        var lines: [String] = []
        var index = 0
        while index < uuidCount {
            var text = UUID().uuidString
            if !uuidDash { text = text.replacingOccurrences(of: "-", with: "") }
            if !uuidUpper { text = text.lowercased() }
            lines.append(text)
            index += 1
        }
        output = lines.joined(separator: "\n")
        outputTitle = "UUID v4"
        Haptics.success()
    }

    private func makeToken() {
        note = nil
        let size = Int(tokenSize) ?? 32
        let data = HashKit.randomBytes(size)
        if tokenBase64 {
            output = B64.encode(data, urlSafe: true, pad: false)
        } else {
            output = data.map { String(format: "%02x", $0) }.joined()
        }
        outputTitle = T("رمز عشوائي آمن", "Secure random token")
        Haptics.success()
    }
}
