import SwiftUI
import UIKit
import Security
import CryptoKit
import Compression
import UniformTypeIdentifiers

// MARK: - Token storage

enum KeychainStore {
    private static let service = "com.darkman.hub"

    static func read(_ key: String) -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data {
            return String(data: data, encoding: .utf8) ?? ""
        }
        return UserDefaults.standard.string(forKey: "kc." + key) ?? ""
    }

    /// Falls back to UserDefaults when the Keychain refuses (some sideload signers have no keychain entitlement).
    static func write(_ key: String, _ value: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        SecItemDelete(base as CFDictionary)
        UserDefaults.standard.removeObject(forKey: "kc." + key)
        if value.isEmpty { return }
        var item = base
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let status = SecItemAdd(item as CFDictionary, nil)
        if status != errSecSuccess {
            UserDefaults.standard.set(value, forKey: "kc." + key)
        }
    }
}

// MARK: - Configuration

enum DeployConfig {
    static let artifactName = "DarkmanHub-ipa"

    static var owner: String { return Prefs.string("gh.owner", "darkman-bin") }
    static var repo: String { return Prefs.string("gh.repo", "tes-ipa") }
    static var workflow: String { return Prefs.string("gh.workflow", "build.yml") }
    static var workflowPath: String { return ".github/workflows/" + workflow }

    static var manualToken: String { return KeychainStore.read("gh.token").trimmed }
    static var embeddedToken: String { return Secrets.ghToken.trimmed }

    static var token: String {
        let manual = manualToken
        if !manual.isEmpty { return manual }
        return embeddedToken
    }

    /// "manual", "embedded" or "none"
    static var tokenSource: String {
        if !manualToken.isEmpty { return "manual" }
        if !embeddedToken.isEmpty { return "embedded" }
        return "none"
    }
}

// MARK: - GitHub models

struct GHCommit: Decodable {
    let id: String?
    let message: String?
}

struct GHRun: Decodable, Identifiable {
    let id: Int
    let run_number: Int
    let status: String?
    let conclusion: String?
    let display_title: String?
    let head_commit: GHCommit?
    let created_at: String?
    let updated_at: String?
    let run_started_at: String?
    let html_url: String?
    let event: String?
    let head_sha: String?
}

struct GHRunsResponse: Decodable {
    let workflow_runs: [GHRun]
}

struct GHStep: Decodable {
    let name: String?
    let status: String?
    let conclusion: String?
    let number: Int?
}

struct GHJob: Decodable, Identifiable {
    let id: Int
    let name: String?
    let status: String?
    let conclusion: String?
    let steps: [GHStep]?
}

struct GHJobsResponse: Decodable {
    let jobs: [GHJob]
}

struct GHArtifact: Decodable, Identifiable {
    let id: Int
    let name: String?
    let size_in_bytes: Int?
    let expired: Bool?
}

struct GHArtifactsResponse: Decodable {
    let artifacts: [GHArtifact]
}

struct RepoInfo {
    let fullName: String
    let branch: String
    let isPrivate: Bool
    let canPush: Bool
}

struct GHError: LocalizedError {
    let message: String
    var code: Int = 0
    var errorDescription: String? { return message }
}

enum GHDate {
    private static let parser = ISO8601DateFormatter()
    private static let relative = RelativeDateTimeFormatter()

    static func parse(_ text: String?) -> Date? {
        guard let text = text else { return nil }
        return parser.date(from: text)
    }

    static func ago(_ date: Date) -> String {
        relative.unitsStyle = .short
        relative.locale = Locale(identifier: Prefs.isArabic ? "ar" : "en")
        return relative.localizedString(for: date, relativeTo: Date())
    }
}

extension GHRun {
    var isActive: Bool {
        return status != "completed"
    }

    var title: String {
        let source = display_title ?? head_commit?.message ?? "Build"
        return source.components(separatedBy: "\n").first ?? source
    }

    var symbol: String {
        if status != "completed" {
            return status == "queued" ? "clock.fill" : "arrow.triangle.2.circlepath"
        }
        switch conclusion ?? "" {
        case "success": return "checkmark.circle.fill"
        case "failure": return "xmark.octagon.fill"
        case "cancelled": return "slash.circle.fill"
        default: return "questionmark.circle.fill"
        }
    }

    var tint: Color {
        if status != "completed" { return Color.orange }
        switch conclusion ?? "" {
        case "success": return Color.green
        case "failure": return Color.red
        default: return Color.gray
        }
    }

    var statusText: String {
        if status != "completed" {
            if status == "in_progress" { return T("جاري البناء", "Building") }
            return T("بالانتظار", "Queued")
        }
        switch conclusion ?? "" {
        case "success": return T("ناجح", "Success")
        case "failure": return T("فشل", "Failed")
        case "cancelled": return T("ملغي", "Cancelled")
        default: return conclusion ?? "-"
        }
    }

    var agoText: String {
        guard let date = GHDate.parse(created_at) else { return "" }
        return GHDate.ago(date)
    }

    var durationText: String {
        guard let start = GHDate.parse(run_started_at ?? created_at) else { return "" }
        var end = Date()
        if status == "completed", let done = GHDate.parse(updated_at) { end = done }
        let secs = max(0, Int(end.timeIntervalSince(start)))
        let minutes = secs / 60
        let rest = secs % 60
        let pad = rest < 10 ? "0" : ""
        return String(minutes) + ":" + pad + String(rest)
    }
}

// MARK: - GitHub client

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class GitHubClient {
    static let shared = GitHubClient()

    private let api = "https://api.github.com"
    private let session: URLSession

    private init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 40
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
    }

    private var base: String {
        return "/repos/" + DeployConfig.owner + "/" + DeployConfig.repo
    }

    private func encoded(_ text: String) -> String {
        return text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? text
    }

    private func json(_ data: Data) -> [String: Any] {
        let raw = try? JSONSerialization.jsonObject(with: data)
        return (raw as? [String: Any]) ?? [:]
    }

    private func makeRequest(_ path: String, method: String = "GET", body: Data? = nil) throws -> URLRequest {
        let token = DeployConfig.token
        if token.isEmpty {
            throw GHError(message: T("لا يوجد توكن. أضفه من الإعدادات أسفل الشاشة",
                                     "No token. Add one in the settings at the bottom"))
        }
        guard let url = URL(string: api + path) else {
            throw GHError(message: T("رابط غير صالح", "Invalid URL"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("DarkmanHub", forHTTPHeaderField: "User-Agent")
        if let body = body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    private func explain(_ code: Int, _ data: Data) -> String {
        var detail = ""
        let obj = json(data)
        if let text = obj["message"] as? String { detail = text }
        var head = "HTTP " + String(code)
        switch code {
        case 401:
            head = T("التوكن غير صالح أو منتهي", "The token is invalid or expired")
        case 403:
            head = T("التوكن ما عنده صلاحية كافية أو وصلت للحد المسموح",
                     "The token lacks permission, or a rate limit was hit")
        case 404:
            head = T("غير موجود. تأكد من اسم الريبو والملف وأن التوكن يشمل هذا الريبو",
                     "Not found. Check the repo and file names and that the token covers this repo")
        case 422:
            head = T("GitHub رفض الطلب", "GitHub rejected the request")
        default:
            break
        }
        if detail.isEmpty { return head }
        return head + "\n" + detail
    }

    private func networkError(_ error: Error) -> GHError {
        let text = T("تعذر الاتصال بالإنترنت", "Could not reach the network")
        return GHError(message: text + "\n" + error.localizedDescription)
    }

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let pair: (Data, URLResponse)
        do {
            pair = try await session.data(for: request)
        } catch {
            throw networkError(error)
        }
        guard let http = pair.1 as? HTTPURLResponse else {
            throw GHError(message: T("استجابة غير مفهومة", "Unexpected response"))
        }
        if http.statusCode >= 400 {
            throw GHError(message: explain(http.statusCode, pair.0), code: http.statusCode)
        }
        return (pair.0, http)
    }

    private func decode<Model: Decodable>(_ type: Model.Type, _ data: Data) throws -> Model {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw GHError(message: T("بيانات غير متوقعة من GitHub", "Unexpected data from GitHub"))
        }
    }

    // MARK: Repo and runs

    func repoInfo() async throws -> RepoInfo {
        let request = try makeRequest(base)
        let (data, _) = try await send(request)
        let obj = json(data)
        let perms = obj["permissions"] as? [String: Any]
        let push = (perms?["push"] as? Bool) ?? false
        return RepoInfo(fullName: (obj["full_name"] as? String) ?? (DeployConfig.owner + "/" + DeployConfig.repo),
                        branch: (obj["default_branch"] as? String) ?? "main",
                        isPrivate: (obj["private"] as? Bool) ?? true,
                        canPush: push)
    }

    func runs(limit: Int, onlySuccess: Bool = false) async throws -> [GHRun] {
        var path = base + "/actions/workflows/" + DeployConfig.workflow + "/runs?per_page=" + String(limit)
        if onlySuccess { path += "&status=success" }
        let request = try makeRequest(path)
        let (data, _) = try await send(request)
        let decoded = try decode(GHRunsResponse.self, data)
        return decoded.workflow_runs
    }

    func jobs(_ runID: Int) async throws -> [GHJob] {
        let request = try makeRequest(base + "/actions/runs/" + String(runID) + "/jobs")
        let (data, _) = try await send(request)
        let decoded = try decode(GHJobsResponse.self, data)
        return decoded.jobs
    }

    func artifacts(_ runID: Int) async throws -> [GHArtifact] {
        let request = try makeRequest(base + "/actions/runs/" + String(runID) + "/artifacts")
        let (data, _) = try await send(request)
        let decoded = try decode(GHArtifactsResponse.self, data)
        return decoded.artifacts
    }

    // MARK: Actions

    func dispatch(branch: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["ref": branch])
        let path = base + "/actions/workflows/" + DeployConfig.workflow + "/dispatches"
        let request = try makeRequest(path, method: "POST", body: body)
        _ = try await send(request)
    }

    func cancel(_ runID: Int) async throws {
        let path = base + "/actions/runs/" + String(runID) + "/cancel"
        let request = try makeRequest(path, method: "POST", body: Data("{}".utf8))
        _ = try await send(request)
    }

    func rerun(_ runID: Int) async throws {
        let path = base + "/actions/runs/" + String(runID) + "/rerun"
        let request = try makeRequest(path, method: "POST", body: Data("{}".utf8))
        _ = try await send(request)
    }

    // MARK: Files

    func fileSHA(path: String, branch: String) async throws -> String? {
        let request = try makeRequest(base + "/contents/" + path + "?ref=" + encoded(branch))
        do {
            let (data, _) = try await send(request)
            let obj = json(data)
            return obj["sha"] as? String
        } catch let error as GHError {
            if error.code == 404 { return nil }
            throw error
        }
    }

    func putFile(path: String, data: Data, message: String, sha: String?, branch: String) async throws {
        var object: [String: Any] = [
            "message": message,
            "content": data.base64EncodedString(),
            "branch": branch
        ]
        if let sha = sha { object["sha"] = sha }
        let body = try JSONSerialization.data(withJSONObject: object)
        let request = try makeRequest(base + "/contents/" + path, method: "PUT", body: body)
        _ = try await send(request)
    }

    // MARK: Generic

    /// `path` is relative to the repo, for example "/git/ref/heads/main".
    func api(_ path: String, method: String = "GET", body: [String: Any]? = nil, raw: Bool = false) async throws -> Data {
        var payload: Data? = nil
        if let body = body { payload = try JSONSerialization.data(withJSONObject: body) }
        var request = try makeRequest(base + path, method: method, body: payload)
        if raw { request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept") }
        let (data, _) = try await send(request)
        return data
    }

    func parse(_ data: Data) -> [String: Any] {
        return json(data)
    }

    func urlEncoded(_ text: String) -> String {
        return text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? text
    }

    // MARK: Downloads

    private func redirectURL(_ path: String) async throws -> URL {
        let request = try makeRequest(path)
        let pair: (Data, URLResponse)
        do {
            pair = try await session.data(for: request, delegate: NoRedirect())
        } catch {
            throw networkError(error)
        }
        guard let http = pair.1 as? HTTPURLResponse else {
            throw GHError(message: T("استجابة غير مفهومة", "Unexpected response"))
        }
        if let location = http.value(forHTTPHeaderField: "Location"), let url = URL(string: location) {
            return url
        }
        if http.statusCode >= 400 {
            throw GHError(message: explain(http.statusCode, pair.0), code: http.statusCode)
        }
        throw GHError(message: T("ما لقيت رابط التنزيل", "No download link found"))
    }

    func downloadArtifact(_ id: Int) async throws -> Data {
        let target = try await redirectURL(base + "/actions/artifacts/" + String(id) + "/zip")
        do {
            let (tmp, response) = try await URLSession.shared.download(from: target)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                throw GHError(message: T("فشل التنزيل", "Download failed") + " (HTTP " + String(http.statusCode) + ")")
            }
            let data = try Data(contentsOf: tmp)
            try? FileManager.default.removeItem(at: tmp)
            return data
        } catch let error as GHError {
            throw error
        } catch {
            throw networkError(error)
        }
    }

    func jobLog(_ jobID: Int) async throws -> String {
        let target = try await redirectURL(base + "/actions/jobs/" + String(jobID) + "/logs")
        do {
            let (data, _) = try await URLSession.shared.data(from: target)
            return String(decoding: data, as: UTF8.self)
        } catch {
            throw networkError(error)
        }
    }
}

// MARK: - Small helpers

enum GitSHA {
    static func blob(_ data: Data) -> String {
        var buffer = Data(("blob " + String(data.count) + "\u{0}").utf8)
        buffer.append(data)
        let digest = Insecure.SHA1.hash(data: buffer)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

enum MiniZip {
    struct Item {
        let name: String
        let data: Data
    }

    private static func le16(_ b: [UInt8], _ i: Int) -> Int {
        return Int(b[i]) | (Int(b[i + 1]) << 8)
    }

    private static func le32(_ b: [UInt8], _ i: Int) -> Int {
        var value = Int(b[i])
        value |= Int(b[i + 1]) << 8
        value |= Int(b[i + 2]) << 16
        value |= Int(b[i + 3]) << 24
        return value
    }

    /// Returns the first file whose name ends with `suffix`.
    static func extract(_ zip: Data, suffix: String) -> Item? {
        let bytes = [UInt8](zip)
        let total = bytes.count
        if total < 22 { return nil }
        var end = -1
        var pos = total - 22
        let floorPos = max(0, total - 65_557)
        while pos >= floorPos {
            if le32(bytes, pos) == 0x06054b50 {
                end = pos
                break
            }
            pos -= 1
        }
        if end < 0 { return nil }
        let count = le16(bytes, end + 10)
        var cursor = le32(bytes, end + 16)
        var index = 0
        while index < count {
            if cursor + 46 > total { return nil }
            if le32(bytes, cursor) != 0x02014b50 { return nil }
            let method = le16(bytes, cursor + 10)
            let compSize = le32(bytes, cursor + 20)
            let size = le32(bytes, cursor + 24)
            let nameLen = le16(bytes, cursor + 28)
            let extraLen = le16(bytes, cursor + 30)
            let commentLen = le16(bytes, cursor + 32)
            let local = le32(bytes, cursor + 42)
            if cursor + 46 + nameLen > total { return nil }
            let nameBytes = Array(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let name = String(decoding: nameBytes, as: UTF8.self)
            cursor += 46 + nameLen + extraLen + commentLen
            index += 1
            if name.lowercased().hasSuffix(suffix) {
                if let data = readEntry(bytes, local: local, method: method, compSize: compSize, size: size) {
                    return Item(name: name, data: data)
                }
                return nil
            }
        }
        return nil
    }

    private static func readEntry(_ b: [UInt8], local: Int, method: Int, compSize: Int, size: Int) -> Data? {
        if local + 30 > b.count { return nil }
        if le32(b, local) != 0x04034b50 { return nil }
        let nameLen = le16(b, local + 26)
        let extraLen = le16(b, local + 28)
        let start = local + 30 + nameLen + extraLen
        if start + compSize > b.count { return nil }
        if method == 0 {
            return Data(b[start..<(start + compSize)])
        }
        if method != 8 { return nil }
        if size == 0 { return Data() }
        if size > 400_000_000 { return nil }
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { dst.deallocate() }
        let written: Int = b.withUnsafeBufferPointer { (src: UnsafeBufferPointer<UInt8>) -> Int in
            guard let from = src.baseAddress else { return 0 }
            return compression_decode_buffer(dst, size, from + start, compSize, nil, COMPRESSION_ZLIB)
        }
        if written != size { return nil }
        return Data(bytes: dst, count: size)
    }
}

enum LogDigest {
    private static func clean(_ raw: String) -> String {
        var line = raw
        if line.hasSuffix("\r") { line.removeLast() }
        if line.hasPrefix("20"), let space = line.firstIndex(of: " ") {
            if line.distance(from: line.startIndex, to: space) <= 30 {
                line = String(line[line.index(after: space)...])
            }
        }
        if let range = line.range(of: ".swift:") {
            let prefix = line[line.startIndex..<range.lowerBound]
            if let slash = prefix.lastIndex(of: "/") {
                line = String(line[line.index(after: slash)...])
            }
        }
        return line
    }

    static func errors(from log: String) -> String {
        let lines = log.components(separatedBy: "\n").map { clean($0) }
        var out: [String] = []
        var seen = Set<String>()
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if line.contains(": error:") && !seen.contains(line) {
                seen.insert(line)
                out.append(line)
                var k = 1
                while k <= 2 && index + k < lines.count {
                    out.append(lines[index + k])
                    k += 1
                }
                out.append("")
            }
            if out.count > 150 { break }
            index += 1
        }
        if !out.isEmpty { return out.joined(separator: "\n") }
        let marked = lines.filter { $0.contains("##[error]") }
        if !marked.isEmpty { return marked.prefix(20).joined(separator: "\n") }
        return lines.suffix(30).joined(separator: "\n")
    }
}

/// Looks for real tokens (long random tails), so source code that merely mentions a prefix is not flagged.
enum TokenScan {
    private static let regex: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(github_pat_[A-Za-z0-9_]{40,}|gh[pousr]_[A-Za-z0-9]{30,})")

    static func found(in text: String) -> Bool {
        guard let expression = regex else { return false }
        let range = NSRange(location: 0, length: (text as NSString).length)
        return expression.firstMatch(in: text, options: [], range: range) != nil
    }
}

struct PendingUpdate: Identifiable {
    let id = UUID()
    let name: String
    let data: Data
    let lineCount: Int
    let problems: [String]
    let warnings: [String]
    let identical: Bool

    var sizeText: String {
        return ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
    }
}

// MARK: - Store

@MainActor
final class DeployStore: ObservableObject {
    static let shared = DeployStore()

    @Published var runs: [GHRun] = []
    @Published var loading = false
    @Published var busy: String? = nil
    @Published var message: String? = nil
    @Published var messageStyle = "info"
    @Published var repo: RepoInfo? = nil
    @Published var failed = false
    @Published var updateRun: GHRun? = nil

    private var pollTask: Task<Void, Never>? = nil
    private var graceUntil = Date.distantPast
    private var checkedOnce = false

    private init() {}

    var hasToken: Bool { return !DeployConfig.token.isEmpty }

    var currentBuild: Int { return Int(Brand.build) ?? 0 }

    var branch: String { return repo?.branch ?? "main" }

    var isActive: Bool {
        if Date() < graceUntil { return true }
        return runs.contains(where: { $0.status != "completed" })
    }

    func say(_ text: String?, _ style: String = "info") {
        message = text
        messageStyle = style
    }

    func reset() {
        repo = nil
        failed = false
        runs = []
        updateRun = nil
        message = nil
    }

    // MARK: Connection

    func onOpen() async {
        if !hasToken {
            say(T("أضف التوكن من الإعدادات أسفل الشاشة", "Add your token in the settings below"), "warning")
            return
        }
        say(nil)
        await connect()
        await refresh()
        await checkForUpdate()
        startPolling()
    }

    func connect() async {
        do {
            repo = try await GitHubClient.shared.repoInfo()
            failed = false
        } catch {
            repo = nil
            failed = true
            say(error.localizedDescription, "error")
        }
    }

    func refresh() async {
        if !hasToken { return }
        loading = true
        defer { loading = false }
        let before = Set(runs.filter { $0.status != "completed" }.map { $0.id })
        do {
            let fresh = try await GitHubClient.shared.runs(limit: 15)
            runs = fresh
            if !before.isEmpty {
                for run in fresh where before.contains(run.id) && run.status == "completed" {
                    if run.conclusion == "success" {
                        Haptics.success()
                        await checkForUpdate()
                    } else {
                        Haptics.error()
                    }
                }
            }
        } catch {
            say(error.localizedDescription, "error")
        }
    }

    func startPolling() {
        if pollTask != nil { return }
        pollTask = Task { [weak self] in
            var rounds = 0
            while rounds < 400 {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { break }
                guard let store = self else { return }
                if !store.isActive { break }
                await store.refresh()
                rounds += 1
            }
            self?.pollTask = nil
        }
    }

    /// Called after a commit from the code studio, which starts a build by itself.
    func buildExpected() async {
        graceUntil = Date().addingTimeInterval(60)
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        await refresh()
        startPolling()
    }

    // MARK: Update check

    func checkForUpdate() async {
        if !hasToken { return }
        do {
            let list = try await GitHubClient.shared.runs(limit: 1, onlySuccess: true)
            if let latest = list.first, latest.run_number > currentBuild {
                updateRun = latest
            } else {
                updateRun = nil
            }
        } catch {
            // Silent: the banner simply does not show.
        }
    }

    func autoCheckOnce() async {
        if checkedOnce { return }
        checkedOnce = true
        if !Prefs.bool("gh.autocheck", true) { return }
        await checkForUpdate()
    }

    // MARK: Build and upload

    func build() async {
        if !hasToken {
            say(T("أضف التوكن أولاً", "Add a token first"), "warning")
            return
        }
        busy = T("جاري تشغيل البناء…", "Starting the build…")
        defer { busy = nil }
        do {
            if repo == nil { repo = try await GitHubClient.shared.repoInfo() }
            try await GitHubClient.shared.dispatch(branch: branch)
            graceUntil = Date().addingTimeInterval(45)
            say(T("بدأ البناء. تابعه من القائمة تحت", "Build started. Follow it in the list below"), "success")
            Haptics.success()
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await refresh()
            startPolling()
        } catch {
            say(error.localizedDescription, "error")
            Haptics.error()
        }
    }

    func prepare(_ raw: Data, name: String) async -> PendingUpdate? {
        guard var text = String(data: raw, encoding: .utf8) else {
            say(T("الملف مو نص UTF-8", "The file is not UTF-8 text"), "error")
            return nil
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        text = text.replacingOccurrences(of: "\r\n", with: "\n")
        let data = Data(text.utf8)
        var problems: [String] = []
        var warnings: [String] = []
        if data.count > 500_000 {
            problems.append(T("الملف أكبر من 500KB وGitHub ما يقبله", "The file is over 500 KB and GitHub will not accept it"))
        }
        if !text.contains("jobs:") || !text.contains("runs-on") {
            problems.append(T("هذا مو ملف workflow صالح", "This is not a valid workflow file"))
        }
        if TokenScan.found(in: text) {
            problems.append(T("الملف يحتوي توكن. GitHub يلغيه تلقائياً إذا انرفع", "The file contains a token. GitHub revokes it automatically once pushed"))
        }
        if !text.contains("upload-artifact") {
            warnings.append(T("ما في خطوة رفع للـIPA. ما بيطلع ملف للتنزيل", "No upload step for the IPA, so nothing can be downloaded"))
        }
        if !text.contains("secrets.DARKMAN_TOKEN") {
            warnings.append(T("ما فيه حقن للتوكن. النسخة الجديدة بتحتاج لصق التوكن يدوياً", "No token injection, so the new build needs a manual token"))
        }
        var same = false
        do {
            if repo == nil { repo = try await GitHubClient.shared.repoInfo() }
            let remote = try await GitHubClient.shared.fileSHA(path: DeployConfig.workflowPath, branch: branch)
            if let remote = remote { same = (remote == GitSHA.blob(data)) }
        } catch {
            warnings.append(error.localizedDescription)
        }
        let lineCount = text.components(separatedBy: "\n").count
        return PendingUpdate(name: name, data: data, lineCount: lineCount,
                             problems: problems, warnings: warnings, identical: same)
    }

    func upload(_ data: Data) async {
        busy = T("جاري رفع الملف…", "Uploading the file…")
        defer { busy = nil }
        let startedAt = Date()
        do {
            if repo == nil { repo = try await GitHubClient.shared.repoInfo() }
            let path = DeployConfig.workflowPath
            let sha = try await GitHubClient.shared.fileSHA(path: path, branch: branch)
            try await GitHubClient.shared.putFile(path: path, data: data,
                                                  message: "Update build.yml via Darkman Hub",
                                                  sha: sha, branch: branch)
            graceUntil = Date().addingTimeInterval(60)
            say(T("تم رفع الملف. ننتظر بدء البناء…", "File uploaded. Waiting for the build to start…"), "success")
            Haptics.success()
            try? await Task.sleep(nanoseconds: 7_000_000_000)
            await refresh()
            let cutoff = startedAt.addingTimeInterval(-5)
            let started = runs.contains(where: { (run: GHRun) -> Bool in
                if let created = GHDate.parse(run.created_at) { return created > cutoff }
                return false
            })
            if !started {
                try await GitHubClient.shared.dispatch(branch: branch)
                say(T("تم الرفع وتشغيل البناء", "Uploaded and build started"), "success")
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                await refresh()
            } else {
                say(T("تم الرفع وبدأ البناء تلقائياً", "Uploaded and the build started automatically"), "success")
            }
            startPolling()
        } catch {
            var text = error.localizedDescription
            if let gh = error as? GHError, gh.code == 403 || gh.code == 404 {
                text += "\n" + T("تأكد أن التوكن فيه Contents و Workflows بصلاحية Read and write",
                                 "Make sure the token has Contents and Workflows set to Read and write")
            }
            say(text, "error")
            Haptics.error()
        }
    }

    func cancel(_ run: GHRun) async {
        do {
            try await GitHubClient.shared.cancel(run.id)
            say(T("تم طلب الإلغاء", "Cancel requested"), "info")
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            await refresh()
        } catch {
            say(error.localizedDescription, "error")
        }
    }

    func rerun(_ run: GHRun) async {
        do {
            try await GitHubClient.shared.rerun(run.id)
            graceUntil = Date().addingTimeInterval(45)
            say(T("أُعيد تشغيل البناء", "Build restarted"), "success")
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await refresh()
            startPolling()
        } catch {
            say(error.localizedDescription, "error")
        }
    }

    // MARK: Downloads

    static func buildsFolder() throws -> URL {
        let fm = FileManager.default
        let docs = try fm.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("Builds", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func existingBuild(_ number: Int) -> URL? {
        guard let dir = try? buildsFolder() else { return nil }
        let url = dir.appendingPathComponent("DarkmanHub-" + String(number) + ".ipa")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        return nil
    }

    private static func saveBuild(_ data: Data, name: String) throws -> URL {
        let dir = try buildsFolder()
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        prune(dir, keep: 4)
        return url
    }

    private static func prune(_ dir: URL, keep: Int) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys) else { return }
        var dated: [(URL, Date)] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let date = values?.contentModificationDate ?? Date.distantPast
            dated.append((url, date))
        }
        dated.sort { $0.1 > $1.1 }
        for item in dated.dropFirst(keep) {
            try? fm.removeItem(at: item.0)
        }
    }

    func downloadIPA(_ run: GHRun) async -> URL? {
        busy = T("جاري تنزيل الـIPA…", "Downloading the IPA…")
        defer { busy = nil }
        do {
            let list = try await GitHubClient.shared.artifacts(run.id)
            let live = list.filter { ($0.expired ?? false) == false }
            var pick = live.first(where: { $0.name == DeployConfig.artifactName })
            if pick == nil { pick = live.first }
            guard let artifact = pick else {
                say(T("ما لقيت ملف جاهز. ممكن انتهت صلاحيته", "No file found. It may have expired"), "warning")
                return nil
            }
            let zip = try await GitHubClient.shared.downloadArtifact(artifact.id)
            let stem = "DarkmanHub-" + String(run.run_number)
            if let file = MiniZip.extract(zip, suffix: ".ipa") {
                let url = try Self.saveBuild(file.data, name: stem + ".ipa")
                say(T("الـIPA جاهز", "The IPA is ready"), "success")
                Haptics.success()
                return url
            }
            let url = try Self.saveBuild(zip, name: stem + ".zip")
            say(T("ما قدرت أفك الضغط. الملف محفوظ كـ zip وتقدر تفكه من تطبيق الملفات",
                  "Could not unzip it. Saved as a zip you can open in the Files app"), "warning")
            return url
        } catch {
            say(error.localizedDescription, "error")
            Haptics.error()
            return nil
        }
    }

    func errorSummary(_ run: GHRun) async -> String {
        busy = T("جاري قراءة سجل البناء…", "Reading the build log…")
        defer { busy = nil }
        do {
            let jobs = try await GitHubClient.shared.jobs(run.id)
            var chosen = jobs.first(where: { $0.conclusion == "failure" })
            if chosen == nil { chosen = jobs.first }
            guard let job = chosen else {
                return T("ما في تفاصيل متاحة", "No details available")
            }
            var head = "Build #" + String(run.run_number)
            if let step = job.steps?.first(where: { $0.conclusion == "failure" }), let name = step.name {
                head += " | " + name
            }
            let log = try await GitHubClient.shared.jobLog(job.id)
            return head + "\n\n" + LogDigest.errors(from: log)
        } catch {
            return error.localizedDescription
        }
    }
}

// MARK: - Views

struct BuildRunRow: View {
    let run: GHRun

    private var detail: String {
        var text = run.statusText
        let ago = run.agoText
        if !ago.isEmpty { text += " · " + ago }
        let duration = run.durationText
        if !duration.isEmpty { text += " · " + duration }
        return text
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: run.symbol)
                .font(.title3)
                .foregroundStyle(run.tint)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text("#" + String(run.run_number) + "  " + run.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }
}

struct UpdateBanner: View {
    @ObservedObject private var deploy = DeployStore.shared

    var body: some View {
        if let run = deploy.updateRun {
            NavigationLink(value: "deploy") {
                HStack(spacing: 12) {
                    IconBadge(symbol: "arrow.down.circle.fill", size: 40, color: Color.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(T("يوجد تحديث جديد", "Update available"))
                            .font(.subheadline.weight(.bold))
                        Text(T("بناء رقم ", "Build ") + String(run.run_number) + T(" جاهز للتنزيل", " is ready to download"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .glass(20)
            }
            .buttonStyle(PressStyle())
        }
    }
}

struct DeployTool: View {
    @ObservedObject private var deploy = DeployStore.shared
    @State private var showImporter = false
    @State private var pending: PendingUpdate? = nil
    @State private var selected: GHRun? = nil
    @State private var showSettings = false
    @State private var ownerText = DeployConfig.owner
    @State private var repoText = DeployConfig.repo
    @State private var workflowText = DeployConfig.workflow
    @State private var tokenText = ""
    @AppStorage("gh.autocheck") private var autoCheck = true

    var body: some View {
        ToolPage(title: T("البناء والتحديث", "Build & update")) {
            statusCard
            if let info = deploy.repo, !info.isPrivate {
                NoticeView(text: T("الريبو عام. التوكن ما يندمج في التطبيق لحمايته، ألصقه يدوياً من الإعدادات أو حوّل الريبو لخاص",
                                   "The repo is public, so the token is not embedded to protect it. Paste it manually in settings or make the repo private"),
                           style: "warning")
            }
            if let run = deploy.updateRun {
                updateCard(run)
            }
            actionsCard
            if let busy = deploy.busy {
                busyRow(busy)
            }
            if let note = deploy.message {
                NoticeView(text: note, style: deploy.messageStyle)
            }
            runsCard
            settingsCard
        }
        .task { await deploy.onOpen() }
        .refreshable { await deploy.refresh() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [UTType.item], allowsMultipleSelection: false) { result in
            handleImport(result)
        }
        .sheet(item: $pending) { item in
            UpdateSheet(update: item)
        }
        .sheet(item: $selected) { run in
            RunDetailSheet(initial: run)
        }
    }

    // MARK: Cards

    private var statusLine: String {
        if !deploy.hasToken { return T("لا يوجد توكن", "No token") }
        if deploy.failed { return T("تعذر الاتصال", "Connection failed") }
        guard let info = deploy.repo else { return T("جاري الاتصال…", "Connecting…") }
        var text = T("متصل · الفرع ", "Connected · branch ") + info.branch
        text += info.isPrivate ? T(" · ريبو خاص", " · private repo") : T(" · ريبو عام", " · public repo")
        return text
    }

    private var statusCard: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: "arrow.triangle.2.circlepath.circle.fill", size: 50, color: Palette.color(6))
            VStack(alignment: .leading, spacing: 4) {
                Text(DeployConfig.owner + "/" + DeployConfig.repo)
                    .font(.headline)
                    .lineLimit(1)
                Text(statusLine)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .panel()
    }

    private func updateCard(_ run: GHRun) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: "arrow.down.circle.fill", size: 44, color: Color.green)
            VStack(alignment: .leading, spacing: 3) {
                Text(T("يوجد تحديث جديد", "Update available"))
                    .font(.subheadline.weight(.bold))
                Text(T("بناء رقم ", "Build ") + String(run.run_number) + T(" · أنت على ", " · you have ") + Brand.build)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                selected = run
            } label: {
                Text(T("افتح", "Open"))
                    .font(.subheadline.bold())
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .foregroundStyle(.white)
                    .tintFill(Capsule())
            }
            .buttonStyle(PressStyle())
        }
        .panel()
    }

    private var actionsCard: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.tap()
                Task { @MainActor in await deploy.build() }
            } label: {
                Label(T("ابنِ الآن", "Build now"), systemImage: "hammer.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                Button {
                    showImporter = true
                } label: {
                    ActionChip(title: T("تحديث من ملف", "Update from file"), icon: "arrow.up.doc.fill")
                }
                Button {
                    pasteUpdate()
                } label: {
                    ActionChip(title: T("من الحافظة", "From clipboard"), icon: "doc.on.clipboard.fill")
                }
            }
            Text(T("اختر ملف build.yml الجديد وسيتم فحصه ورفعه للريبو ثم يبدأ البناء",
                   "Pick the new build.yml. It is checked, uploaded to the repo, then built"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(deploy.busy != nil || !deploy.hasToken)
        .panel()
    }

    private func busyRow(_ text: String) -> some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(14)
        .glass(18)
    }

    private var runsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(title: T("آخر عمليات البناء", "Recent builds"), icon: "clock.arrow.circlepath")
            if deploy.runs.isEmpty {
                Text(deploy.loading ? T("جاري التحميل…", "Loading…") : T("ما في عمليات بناء بعد", "No builds yet"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(Array(deploy.runs.prefix(10))) { run in
                    Button {
                        selected = run
                    } label: {
                        BuildRunRow(run: run)
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .panel()
    }

    private var tokenNote: String {
        switch DeployConfig.tokenSource {
        case "manual": return T("يستخدم التوكن اليدوي المحفوظ في الجهاز", "Using the manual token saved on this device")
        case "embedded": return T("يستخدم التوكن المدمج في التطبيق", "Using the token embedded in the app")
        default: return T("ما في توكن. ألصقه تحت أو أضف Secret باسم DARKMAN_TOKEN في الريبو", "No token. Paste one below or add a repo secret named DARKMAN_TOKEN")
        }
    }

    private var settingsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeOut(duration: 0.2)) { showSettings.toggle() }
            } label: {
                HStack {
                    SectionLabel(title: T("إعدادات الاتصال", "Connection settings"), icon: "gearshape.fill")
                    Image(systemName: showSettings ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            if showSettings {
                Text(tokenNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                FieldBox(title: T("اسم الحساب", "Owner"), icon: "person.fill", text: $ownerText, link: true)
                FieldBox(title: T("اسم الريبو", "Repository"), icon: "folder.fill", text: $repoText, link: true)
                FieldBox(title: T("ملف الـworkflow", "Workflow file"), icon: "doc.text.fill", text: $workflowText, link: true)
                FieldBox(title: T("توكن يدوي (اختياري)", "Manual token (optional)"), icon: "key.fill",
                         text: $tokenText, secure: true)
                Toggle(T("تنبيه عند وجود تحديث", "Notify when an update exists"), isOn: $autoCheck)
                    .font(.subheadline)
                Button {
                    saveSettings()
                } label: {
                    Label(T("حفظ والاتصال", "Save and connect"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                if !DeployConfig.manualToken.isEmpty {
                    Button(role: .destructive) {
                        KeychainStore.write("gh.token", "")
                        deploy.reset()
                        Task { @MainActor in await deploy.onOpen() }
                    } label: {
                        Text(T("حذف التوكن اليدوي", "Remove the manual token"))
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .panel()
    }

    // MARK: Actions

    private func saveSettings() {
        let defaults = UserDefaults.standard
        let pairs: [(String, String)] = [
            ("gh.owner", ownerText.trimmed),
            ("gh.repo", repoText.trimmed),
            ("gh.workflow", workflowText.trimmed)
        ]
        for pair in pairs {
            if pair.1.isEmpty {
                defaults.removeObject(forKey: pair.0)
            } else {
                defaults.set(pair.1, forKey: pair.0)
            }
        }
        let token = tokenText.trimmed
        if !token.isEmpty {
            KeychainStore.write("gh.token", token)
            tokenText = ""
        }
        hideKeyboard()
        deploy.reset()
        Task { @MainActor in await deploy.onOpen() }
    }

    private func pasteUpdate() {
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            deploy.say(T("الحافظة فاضية", "The clipboard is empty"), "warning")
            return
        }
        let data = Data(text.utf8)
        Task { @MainActor in
            pending = await deploy.prepare(data, name: T("من الحافظة", "From clipboard"))
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let name = url.lastPathComponent
                Task { @MainActor in
                    pending = await deploy.prepare(data, name: name)
                }
            } catch {
                deploy.say(error.localizedDescription, "error")
            }
        case .failure(let error):
            deploy.say(error.localizedDescription, "error")
        }
    }
}

struct UpdateSheet: View {
    let update: PendingUpdate
    @ObservedObject private var deploy = DeployStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: T("تحديث التطبيق", "App update")) {
            VStack(spacing: 10) {
                IconBadge(symbol: "arrow.up.doc.fill", size: 58)
                Text(update.name)
                    .font(.headline)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(update.sizeText + " · " + String(update.lineCount) + T(" سطر", " lines"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .panel()
            if update.identical {
                NoticeView(text: T("الملف مطابق للموجود في الريبو، ما في شي يتغير. تقدر تبني بدون رفع",
                                   "The file matches the repo, so nothing changes. You can build without uploading"),
                           style: "info")
            }
            ForEach(update.problems, id: \.self) { text in
                NoticeView(text: text, style: "error")
            }
            ForEach(update.warnings, id: \.self) { text in
                NoticeView(text: text, style: "warning")
            }
            Button {
                Haptics.tap()
                let data = update.data
                let same = update.identical
                dismiss()
                Task { @MainActor in
                    if same {
                        await deploy.build()
                    } else {
                        await deploy.upload(data)
                    }
                }
            } label: {
                Label(update.identical ? T("ابنِ الآن بدون رفع", "Build without uploading") : T("ارفع وابدأ البناء", "Upload and build"),
                      systemImage: "paperplane.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!update.problems.isEmpty)
        }
    }
}

struct RunDetailSheet: View {
    let initial: GHRun
    @ObservedObject private var deploy = DeployStore.shared
    @State private var jobs: [GHJob] = []
    @State private var ipaURL: URL? = nil
    @State private var errorText: String? = nil
    @State private var copied = false

    private var run: GHRun {
        return deploy.runs.first(where: { $0.id == initial.id }) ?? initial
    }

    private var steps: [GHStep] {
        return jobs.flatMap { $0.steps ?? [] }
    }

    var body: some View {
        SheetPage(title: "#" + String(initial.run_number)) {
            headerCard
            if !steps.isEmpty { stepsCard }
            if let busy = deploy.busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(busy).font(.subheadline).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .glass(18)
            }
            if let note = deploy.message {
                NoticeView(text: note, style: deploy.messageStyle)
            }
            actionsCard
            if let url = ipaURL { ipaCard(url) }
            if let text = errorText { errorCard(text) }
        }
        .task { await loop() }
    }

    private var headerCard: some View {
        HStack(spacing: 14) {
            Image(systemName: run.symbol)
                .font(.system(size: 30))
                .foregroundStyle(run.tint)
            VStack(alignment: .leading, spacing: 4) {
                Text(run.title)
                    .font(.headline)
                    .lineLimit(2)
                Text(run.statusText + " · " + run.durationText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .panel()
    }

    private func stepIcon(_ step: GHStep) -> some View {
        Group {
            if step.status == "in_progress" {
                ProgressView().scaleEffect(0.8)
            } else if step.conclusion == "success" {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
            } else if step.conclusion == "failure" {
                Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.red)
            } else if step.conclusion == "skipped" {
                Image(systemName: "minus.circle").foregroundStyle(.secondary)
            } else {
                Image(systemName: "circle").foregroundStyle(.secondary)
            }
        }
        .frame(width: 24)
    }

    private var stepsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title: T("مراحل البناء", "Build steps"), icon: "list.bullet")
            ForEach(0..<steps.count, id: \.self) { index in
                HStack(spacing: 10) {
                    stepIcon(steps[index])
                    Text(steps[index].name ?? "-")
                        .font(.footnote)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .panel()
    }

    private var actionsCard: some View {
        VStack(spacing: 10) {
            if run.isActive {
                Button {
                    Task { @MainActor in await deploy.cancel(run) }
                } label: {
                    ActionChip(title: T("إلغاء البناء", "Cancel build"), icon: "stop.circle.fill")
                }
            }
            if run.status == "completed" && run.conclusion == "success" {
                Button {
                    Haptics.tap()
                    Task { @MainActor in
                        ipaURL = await deploy.downloadIPA(run)
                    }
                } label: {
                    Label(T("تنزيل الـIPA", "Download the IPA"), systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            if run.status == "completed" && run.conclusion == "failure" {
                Button {
                    Task { @MainActor in
                        errorText = await deploy.errorSummary(run)
                    }
                } label: {
                    Label(T("اعرض الأخطاء وانسخها", "Show and copy the errors"), systemImage: "exclamationmark.triangle.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            HStack(spacing: 10) {
                if run.status == "completed" {
                    Button {
                        Task { @MainActor in await deploy.rerun(run) }
                    } label: {
                        ActionChip(title: T("إعادة التشغيل", "Re-run"), icon: "arrow.clockwise")
                    }
                }
                if let link = URL(string: run.html_url ?? "") {
                    Link(destination: link) {
                        ActionChip(title: T("فتح في GitHub", "Open on GitHub"), icon: "safari")
                    }
                }
            }
        }
        .disabled(deploy.busy != nil)
    }

    private func sizeText(_ url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    private func ipaCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("جاهز للتوقيع", "Ready to sign"), icon: "checkmark.seal.fill")
            Text(url.lastPathComponent + " · " + sizeText(url))
                .font(.subheadline.weight(.semibold))
            ShareLink(item: url) {
                ActionChip(title: T("حفظ أو مشاركة", "Save or share"), icon: "square.and.arrow.up.fill")
            }
            Text(T("الملف غير موقّع. وقّعه بطريقتك ثم ثبّته. ونسخة منه محفوظة في الملفات › Darkman Hub › Builds",
                   "The file is unsigned. Sign it your way, then install it. A copy is kept in Files › Darkman Hub › Builds"))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .panel()
    }

    private func errorCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("أخطاء البناء", "Build errors"), icon: "exclamationmark.triangle.fill")
            ScrollView {
                Text(text)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .environment(\.layoutDirection, LayoutDirection.leftToRight)
            }
            .frame(maxHeight: 260)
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
            }
        }
        .panel()
    }

    @MainActor
    private func loop() async {
        ipaURL = DeployStore.existingBuild(initial.run_number)
        while !Task.isCancelled {
            if let list = try? await GitHubClient.shared.jobs(initial.id) {
                jobs = list
            }
            if !run.isActive { break }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            await deploy.refresh()
        }
    }
}
