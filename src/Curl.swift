import Foundation

enum CurlParser {
    static func isCurl(_ text: String) -> Bool {
        return text.trimmed.lowercased().hasPrefix("curl")
    }

    private static func normalize(_ text: String) -> String {
        var out = text
        let pairs: [(String, String)] = [
            ("\u{201C}", "\""), ("\u{201D}", "\""), ("\u{2018}", "'"), ("\u{2019}", "'"),
            ("\\\r\n", " "), ("\\\n", " ")
        ]
        for pair in pairs {
            out = out.replacingOccurrences(of: pair.0, with: pair.1)
        }
        return out
    }

    static func tokens(_ raw: String) -> [String] {
        let text = normalize(raw)
        var result: [String] = []
        var current = ""
        var quote: Character? = nil
        var started = false
        var iterator = text.makeIterator()
        while let ch = iterator.next() {
            if let open = quote {
                if ch == open {
                    quote = nil
                } else if ch == "\\" && open == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" || next == "\\" || next == "$" || next == "`" {
                            current.append(next)
                        } else {
                            current.append(ch)
                            current.append(next)
                        }
                    }
                } else {
                    current.append(ch)
                }
            } else if ch == "'" || ch == "\"" {
                quote = ch
                started = true
            } else if ch == "\\" {
                if let next = iterator.next() {
                    current.append(next)
                    started = true
                }
            } else if ch.isWhitespace {
                if started || !current.isEmpty {
                    result.append(current)
                    current = ""
                    started = false
                }
            } else {
                current.append(ch)
                started = true
            }
        }
        if started || !current.isEmpty { result.append(current) }
        return result
    }

    private static let valueFlags: Set<String> = [
        "-X", "--request", "-H", "--header", "-d", "--data", "--data-raw", "--data-binary",
        "--data-ascii", "--data-urlencode", "-u", "--user", "-A", "--user-agent", "-b", "--cookie",
        "-e", "--referer", "-F", "--form", "-o", "--output", "--url", "-m", "--max-time",
        "--connect-timeout", "-x", "--proxy", "-T", "--upload-file", "--json", "--retry"
    ]

    static func parse(_ text: String) -> APIDef? {
        var args = tokens(text)
        if args.isEmpty { return nil }
        if args[0].lowercased() == "curl" { args.removeFirst() }

        var method = ""
        var urlText = ""
        var dataParts: [String] = []
        var headers: [KV] = []
        var asQuery = false
        var skippedForm = false
        var index = 0

        while index < args.count {
            let token = args[index]
            index += 1
            if !token.hasPrefix("-") || token == "-" {
                if urlText.isEmpty { urlText = token }
                continue
            }
            if token.hasPrefix("-X") && token.count > 2 && !token.hasPrefix("--") {
                method = String(token.dropFirst(2)).uppercased()
                continue
            }
            var value = ""
            if valueFlags.contains(token) {
                if index < args.count {
                    value = args[index]
                    index += 1
                }
            }
            switch token {
            case "-X", "--request":
                method = value.uppercased()
            case "-H", "--header":
                if let colon = value.firstIndex(of: ":") {
                    let name = String(value[value.startIndex..<colon]).trimmed
                    let content = String(value[value.index(after: colon)...]).trimmed
                    if !name.isEmpty { headers.append(KV(key: name, value: content)) }
                }
            case "-d", "--data", "--data-raw", "--data-binary", "--data-ascii", "--data-urlencode":
                dataParts.append(value)
            case "--json":
                dataParts.append(value)
                headers.append(KV(key: "Content-Type", value: "application/json"))
            case "-u", "--user":
                let encoded = Data(value.utf8).base64EncodedString()
                headers.append(KV(key: "Authorization", value: "Basic " + encoded))
            case "-A", "--user-agent":
                headers.append(KV(key: "User-Agent", value: value))
            case "-b", "--cookie":
                headers.append(KV(key: "Cookie", value: value))
            case "-e", "--referer":
                headers.append(KV(key: "Referer", value: value))
            case "-F", "--form":
                skippedForm = true
            case "--url":
                urlText = value
            case "-G", "--get":
                asQuery = true
            case "-I", "--head":
                method = "GET"
            default:
                break
            }
        }

        var address = urlText.trimmed
        if address.isEmpty { return nil }
        if !address.lowercased().hasPrefix("http") { address = "https://" + address }
        guard var parts = URLComponents(string: address), let host = parts.host else { return nil }

        var query: [KV] = []
        for item in parts.queryItems ?? [] {
            query.append(KV(key: item.name, value: item.value ?? ""))
        }
        parts.query = nil
        parts.fragment = nil

        let joined = dataParts.joined(separator: "&")
        if asQuery && !joined.isEmpty {
            for piece in joined.components(separatedBy: "&") {
                let pair = piece.components(separatedBy: "=")
                let name = pair.first ?? ""
                if name.isEmpty { continue }
                let content = pair.dropFirst().joined(separator: "=")
                query.append(KV(key: name, value: content.removingPercentEncoding ?? content))
            }
        }

        var api = APIDef()
        api.name = host
        api.icon = "terminal.fill"
        api.colorIndex = 1
        api.url = parts.string ?? address
        api.staticQuery = query
        api.headers = headers
        api.outputType = "auto"

        let allowed = Meta.methods
        var chosen = method
        if chosen.isEmpty {
            chosen = (!joined.isEmpty && !asQuery) ? "POST" : "GET"
        }
        api.method = allowed.contains(chosen) ? chosen : "GET"

        if !joined.isEmpty && !asQuery && api.method != "GET" {
            let start = joined.trimmed.first
            if start == "{" || start == "[" {
                api.bodyMode = "json"
            } else {
                api.bodyMode = "raw"
                var hasType = false
                for pair in headers where pair.key.lowercased() == "content-type" { hasType = true }
                if !hasType && joined.contains("=") {
                    api.headers.append(KV(key: "Content-Type", value: "application/x-www-form-urlencoded"))
                }
            }
            api.bodyRaw = joined
        }
        var notes = T("مستورد من cURL.", "Imported from cURL.")
        if skippedForm {
            notes += " " + T("تم تجاهل حقول multipart.", "Multipart fields were ignored.")
        }
        api.note = notes
        return api
    }
}
