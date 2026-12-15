import SwiftUI
import UIKit
import PhotosUI
import UserNotifications

// MARK: - Basic types

typealias JDict = [String: Any]

struct AgentOutcome {
    var text: String
    var isError: Bool = false
    var image: UIImage? = nil
}

struct AgentSessionMeta: Codable, Identifiable {
    var id: UUID
    var title: String
    var updated: Date
    var count: Int
    var mode: String? = nil

    /// Old chats without a mode count as assistant chats.
    var modeRaw: String { return mode ?? AgentMode.general.rawValue }
}

struct AgentApproval: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let diff: String
}

struct AgentItem: Identifiable {
    enum Kind {
        case user
        case images
        case assistant
        case tool
    }

    let id: String
    var kind: Kind
    var text: String = ""
    var images: [UIImage] = []
    var toolName: String = ""
    var toolInput: String = ""
    var toolResult: String? = nil
    var toolFailed = false
}

enum AgentMode: String, CaseIterable {
    case general
    case developer

    var title: String {
        switch self {
        case .general: return T("مساعد", "Assistant")
        case .developer: return T("مطوّر التطبيق", "App developer")
        }
    }
}

// MARK: - Small helpers

enum AgentText {
    static func clip(_ text: String, _ limit: Int) -> String {
        if text.count <= limit { return text }
        let head = String(text.prefix(limit))
        return head + "\n…[" + String(text.count - limit) + " more characters cut]"
    }

    static func json(_ value: Any) -> String {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]) else {
            return String(describing: value)
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func str(_ input: JDict, _ key: String) -> String {
        if let text = input[key] as? String { return text }
        if let number = input[key] as? NSNumber { return number.stringValue }
        return ""
    }

    static func int(_ input: JDict, _ key: String) -> Int? {
        if let number = input[key] as? NSNumber { return number.intValue }
        if let text = input[key] as? String { return Int(text.trimmed) }
        return nil
    }

    static func lines(_ text: String) -> [String] {
        return text.components(separatedBy: "\n")
    }

    /// A short readable diff: the changed middle part between the shared start and end.
    static func diff(old: String, new: String, limit: Int = 60) -> String {
        let a = lines(old)
        let b = lines(new)
        if old == new { return "(no change)" }
        var start = 0
        while start < a.count && start < b.count && a[start] == b[start] { start += 1 }
        var endA = a.count
        var endB = b.count
        while endA > start && endB > start && a[endA - 1] == b[endB - 1] {
            endA -= 1
            endB -= 1
        }
        var out = "@@ line " + String(start + 1) + "\n"
        let contextStart = max(0, start - 2)
        if contextStart < start {
            for index in contextStart..<start { out += "  " + a[index] + "\n" }
        }
        let removed = Array(a[start..<endA])
        let added = Array(b[start..<endB])
        for line in removed.prefix(limit) { out += "- " + line + "\n" }
        if removed.count > limit { out += "- …(" + String(removed.count - limit) + " more)\n" }
        for line in added.prefix(limit) { out += "+ " + line + "\n" }
        if added.count > limit { out += "+ …(" + String(added.count - limit) + " more)\n" }
        let contextEnd = min(b.count, endB + 2)
        if endB < contextEnd {
            for index in endB..<contextEnd { out += "  " + b[index] + "\n" }
        }
        return out
    }

    static func imageBlock(_ image: UIImage) -> JDict? {
        let small = image.shrunk(to: 1568)
        guard let data = small.jpegData(compressionQuality: 0.8) else { return nil }
        let source: JDict = ["type": "base64", "media_type": "image/jpeg", "data": data.base64EncodedString()]
        return ["type": "image", "source": source]
    }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []

    func add(_ level: String, _ text: String) {
        lock.lock()
        if lines.count < 300 {
            lines.append(level == "log" ? text : "[" + level + "] " + text)
        }
        lock.unlock()
    }

    var text: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Tool definitions

enum AgentTools {
    private static func prop(_ type: String, _ text: String) -> JDict {
        return ["type": type, "description": text]
    }

    private static func tool(_ name: String, _ text: String, _ props: JDict, _ required: [String] = []) -> JDict {
        let schema: JDict = ["type": "object", "properties": props, "required": required]
        return ["name": name, "description": text, "input_schema": schema]
    }

    static let all: [JDict] = {
        var list: [JDict] = []
        list.append(tool("current_datetime", "Current date, time and time zone of the phone.", [:]))
        list.append(tool("http_request", "Send an HTTP request from the phone and get status, headers and body (body is cut after about 12000 characters). Non-GET requests need the user's approval.",
                         ["url": prop("string", "Full URL"),
                          "method": prop("string", "GET, POST, PUT, PATCH or DELETE. Default GET"),
                          "headers": prop("object", "Header names and values"),
                          "body": prop("string", "Request body text, for example JSON")],
                         ["url"]))
        list.append(tool("list_saved_apis", "List the APIs the user saved in the app (name, method, URL and input fields).", [:]))
        list.append(tool("run_saved_api", "Run one saved API by its name or id with field values. Returns the result text; an image result is shown to the user.",
                         ["name": prop("string", "API name or id"),
                          "values": prop("object", "Field key to value")],
                         ["name"]))
        list.append(tool("run_javascript", "Run JavaScript in a sandbox (JavaScriptCore). console.log output and the value of the last expression are returned. fetch, setTimeout and Promises work. Limit 20 seconds.",
                         ["code": prop("string", "JavaScript code")], ["code"]))
        list.append(tool("json_query", "Pick values from JSON text with a path like data.items[0].name, items[*].id, or $ for the root.",
                         ["json": prop("string", "JSON text"), "path": prop("string", "Path")], ["json", "path"]))
        list.append(tool("prayer_times", "Today's prayer times for a city in Oman (Arabic city name, for example مسقط). Without a city the user's saved city is used.",
                         ["city": prop("string", "Arabic city name")]))
        list.append(tool("schedule_reminder", "Schedule a local notification on the phone.",
                         ["title": prop("string", "Notification title"),
                          "body": prop("string", "Notification text"),
                          "minutes_from_now": prop("number", "Minutes from now"),
                          "at_local": prop("string", "Local date and time 'yyyy-MM-dd HH:mm' (instead of minutes_from_now)")],
                         ["title"]))
        list.append(tool("search_my_notes", "Search the user's voice notes and code snippets saved in the app.",
                         ["query": prop("string", "Words to look for")], ["query"]))
        list.append(tool("save_snippet", "Save a code snippet in the user's snippets library, or update one when id is given.",
                         ["title": prop("string", "Title"), "language": prop("string", "Swift, JavaScript, Python, Bash, Git, SQL, JSON, HTML, CSS or Other"),
                          "code": prop("string", "Code"), "tags": prop("string", "Tags"),
                          "id": prop("string", "Id of a snippet to update (from list_snippets)")],
                         ["title", "code"]))
        list.append(tool("copy_to_clipboard", "Copy text to the phone clipboard.",
                         ["text": prop("string", "Text")], ["text"]))
        // App source code (GitHub repository)
        list.append(tool("repo_list_files", "List text files of the app repository (the app's own source code lives in src/).",
                         ["prefix": prop("string", "Optional folder prefix, for example src/")]))
        list.append(tool("repo_read_file", "Read a repository file with line numbers (local unsaved edits included). Up to 700 lines per call; use start_line to read more.",
                         ["path": prop("string", "File path, for example src/Tools.swift"),
                          "start_line": prop("integer", "First line, default 1"),
                          "end_line": prop("integer", "Last line")],
                         ["path"]))
        list.append(tool("repo_search", "Search text in the repository files (case-insensitive). Returns path:line: text.",
                         ["query": prop("string", "Text to find"), "prefix": prop("string", "Optional folder prefix")], ["query"]))
        list.append(tool("repo_edit_file", "Developer mode only. Replace exact text in a file. old_text must appear exactly once; copy it exactly, without line numbers. Changes stay local until repo_commit_and_build.",
                         ["path": prop("string", "File path"), "old_text": prop("string", "Exact current text"),
                          "new_text": prop("string", "Replacement text")],
                         ["path", "old_text", "new_text"]))
        list.append(tool("repo_write_file", "Developer mode only. Create a file or replace its whole content (local until committed). Use for new files; prefer repo_edit_file for small changes.",
                         ["path": prop("string", "File path, for example src/NewTool.swift"), "content": prop("string", "Full file content")],
                         ["path", "content"]))
        list.append(tool("repo_delete_file", "Developer mode only. Delete a file (local until committed).",
                         ["path": prop("string", "File path")], ["path"]))
        list.append(tool("repo_pending_changes", "Show local changes that are not committed yet, with diffs.", [:]))
        list.append(tool("repo_discard_changes", "Developer mode only. Throw away all local uncommitted changes.", [:]))
        list.append(tool("repo_commit_and_build", "Developer mode only. Commit all local changes to GitHub, which starts a new build of the app. The user approves first. At most 3 builds per request.",
                         ["message": prop("string", "Short commit message")], ["message"]))
        list.append(tool("wait_for_build", "Wait until the build of the last commit finishes (can take 5 to 20 minutes). Returns success, or the compiler errors.", [:]))
        list.append(tool("build_status", "Status of the latest builds of the app.", [:]))
        list.append(tool("last_build_errors", "Compiler errors of the most recent failed build.", [:]))
        list.append(contentsOf: AppTools.definitions)
        if var last = list.popLast() {
            last["cache_control"] = ["type": "ephemeral"]
            list.append(last)
        }
        return list
    }()

    static let writeTools: Set<String> = ["repo_edit_file", "repo_write_file", "repo_delete_file",
                                          "repo_discard_changes", "repo_commit_and_build"]

    static func label(_ name: String) -> String {
        switch name {
        case "current_datetime": return T("الوقت والتاريخ", "Date and time")
        case "http_request": return T("طلب HTTP", "HTTP request")
        case "list_saved_apis": return T("قائمة الـAPIs", "Saved APIs")
        case "run_saved_api": return T("تشغيل API", "Run API")
        case "run_javascript": return T("تشغيل JavaScript", "Run JavaScript")
        case "json_query": return T("استعلام JSON", "JSON query")
        case "prayer_times": return T("أوقات الصلاة", "Prayer times")
        case "schedule_reminder": return T("تذكير", "Reminder")
        case "search_my_notes": return T("بحث في ملاحظاتي", "Search my notes")
        case "save_snippet": return T("حفظ مقتطف", "Save snippet")
        case "copy_to_clipboard": return T("نسخ", "Copy")
        case "repo_list_files": return T("ملفات الريبو", "Repo files")
        case "repo_read_file": return T("قراءة ملف", "Read file")
        case "repo_search": return T("بحث في الكود", "Search code")
        case "repo_edit_file": return T("تعديل ملف", "Edit file")
        case "repo_write_file": return T("كتابة ملف", "Write file")
        case "repo_delete_file": return T("حذف ملف", "Delete file")
        case "repo_pending_changes": return T("التعديلات المحلية", "Local changes")
        case "repo_discard_changes": return T("تجاهل التعديلات", "Discard changes")
        case "repo_commit_and_build": return T("رفع وبناء", "Commit & build")
        case "wait_for_build": return T("انتظار البناء", "Waiting for build")
        case "build_status": return T("حالة البناء", "Build status")
        case "last_build_errors": return T("أخطاء البناء", "Build errors")
        default: return AppTools.label(name) ?? name
        }
    }

    static func icon(_ name: String) -> String {
        if let special = AppTools.icon(name) { return special }
        if name.hasPrefix("repo_") { return "chevron.left.forwardslash.chevron.right" }
        if name.contains("build") { return "hammer.fill" }
        switch name {
        case "http_request", "run_saved_api", "list_saved_apis": return "network"
        case "run_javascript": return "terminal.fill"
        case "json_query": return "curlybraces"
        case "prayer_times": return "moon.stars.fill"
        case "schedule_reminder": return "bell.fill"
        case "search_my_notes", "save_snippet": return "note.text"
        case "copy_to_clipboard": return "doc.on.doc"
        default: return "wrench.and.screwdriver.fill"
        }
    }

    /// One line shown under the tool name.
    static func summary(_ name: String, _ input: JDict) -> String {
        let keys = ["target", "key", "path", "url", "name", "query", "message", "title", "city", "what", "date", "text", "code", "id"]
        for key in keys {
            let value = AgentText.str(input, key)
            if !value.isEmpty {
                let line = value.components(separatedBy: "\n").first ?? value
                return String(line.prefix(80))
            }
        }
        return ""
    }
}

// MARK: - Prompts

enum AgentPrompts {
    static func system(mode: AgentMode) -> String {
        var text = """
        You are Darkman Agent, the agent inside "Darkman Hub", an iPhone app made by darkman. \
        You act by calling the tools; the app runs them on the user's phone and returns the results. \
        Answer in the user's language (the user usually writes Gulf Arabic; answer in clear, friendly Arabic). \
        Keep answers short for a phone screen, use short lists when helpful, put code in fenced blocks. \
        The user can attach photos: read them carefully (errors, screenshots, documents, designs). \
        Never invent tool results. If a tool fails, explain it simply and suggest what to do. \
        The app asks the user to approve risky actions itself, so do not ask for permission in text before calling a tool.
        """
        text += "\n\n" + appControl
        if mode == .developer {
            text += "\n\n" + developer
        } else {
            text += "\n\nDeveloper tools that change code (repo_edit_file, repo_write_file, repo_delete_file, repo_commit_and_build) are switched off in this mode. " +
                "If the user wants to change the app, tell them to switch to developer mode at the top of the screen. You may still read the code."
        }
        return text
    }

    static let appControl = """
    APP CONTROL. You operate the whole Darkman Hub app through tools, exactly as if your hands were on the screen. \
    Never tell the user your access is limited or that they must do something themselves when a tool can do it; \
    when unsure what exists, call app_overview or get_settings first.
    - "Open / take me to / show me X" (افتح، دخلني، روّحني، وريني): call open_screen. It switches tabs, opens tools and sheets, \
    and scrolls Settings to a section with a highlight. Then answer in one short line saying what is open.
    - "Change / turn on / turn off X" (غيّر، فعّل، طفّ، خلّ): call set_setting (theme, accent color, language, app icon, text size, \
    haptics, start tab, prayer city and reminders, AI provider and model, and more). Apply it directly.
    - "Add this API" (ضيف هذا الـAPI): call create_api with a complete definition, then open it with open=true. Turn every input \
    into a field with a {{key}} placeholder; put a key the user gave you in a header or a secret field's default. \
    Choose output_path so the result shows cleanly. For a cURL command pass curl; for exported JSON pass json. \
    Edit with update_api, remove with delete_api, run with run_saved_api.
    - Notes, clipboard history, snippets, voice notes, results history, reminders and permissions all have list, save and delete tools.
    - Some actions need the user's hands (choosing a photo or file, taking a picture, scanning, answering an iOS dialog): \
    open the right screen and say exactly what to tap.
    - If something truly does not exist in the app, say so in one line and offer to build it in developer mode.
    """

    static let developer = """
    DEVELOPER MODE. You develop this app itself. Its source code is in the user's GitHub repository, folder src/. \
    Every commit starts a GitHub Actions build that compiles all src/*.swift files together with swiftc \
    (no Xcode project, no Swift packages, no asset catalogs, no app extensions or widgets; Info.plist and the icon are made by the workflow and cannot be changed from src). \
    Language: Swift 5 mode, -parse-as-library, deployment target iOS 16, Xcode 26 SDK, so SwiftUI View is @MainActor: \
    start async work from closures with Task { @MainActor in ... }, use only iOS 16 APIs unless guarded by #available. \
    Avoid very long single expressions (split string concatenations with +=), keep ViewBuilder blocks under 10 children, \
    and never reuse an existing type name.

    Shared helpers you should reuse (read Core.swift for exact signatures): T("عربي", "English") for every user-facing text; \
    Prefs (string/bool/int), Haptics (tap/success/error/select), ToolPage(title:) { ... } for a tool screen, SheetPage, \
    FieldBox, MenuPicker, NoticeView(text:style:), ActionChip(title:icon:), SectionLabel(title:icon:), IconBadge, MiniButton, \
    PrimaryButtonStyle(compact:), EmptyState, the .panel() and .glass(radius) modifiers, Palette.color(index). \
    A new tool needs a ToolItem entry in the tools list in Tools.swift and a case in ToolRouter's switch in Tools.swift.

    Method: 1) read the relevant files and search before editing; 2) make small, exact edits with repo_edit_file \
    (copy old_text exactly from repo_read_file output, without the line number prefix); 3) call repo_commit_and_build; \
    4) call wait_for_build; 5) if the build fails, read the errors and the lines around them, fix, and build again. \
    Stop after 3 builds and explain what is left. Never edit .github/ or Secrets.swift, never put keys or tokens in code. \
    When the build succeeds, tell the user to install the update from the update banner or from Build & update.
    """
}

// MARK: - Model

@MainActor
final class AgentModel: ObservableObject {
    static let shared = AgentModel()

    @Published var items: [AgentItem] = []
    @Published var busy = false
    @Published var activity = ""
    @Published var error: String? = nil
    @Published var approval: AgentApproval? = nil
    @Published var usageIn = 0
    @Published var usageOut = 0

    private var messages: [JDict] = []
    private var imageCache: [String: UIImage] = [:]
    private var toolImages: [String: UIImage] = [:]
    private var task: Task<Void, Never>? = nil
    private var approvalWaiter: CheckedContinuation<Bool, Never>? = nil
    private var buildsThisTurn = 0

    var mode: AgentMode {
        return AgentMode(rawValue: Prefs.string("agent.mode", "general")) ?? AgentMode.general
    }

    private init() {
        load()
        rebuild()
    }

    // MARK: Sessions

    @Published var sessions: [AgentSessionMeta] = []
    @Published private(set) var currentID = UUID()

    var currentTitle: String {
        if let meta = sessions.first(where: { $0.id == currentID }), !meta.title.isEmpty { return meta.title }
        return T("محادثة جديدة", "New chat")
    }

    private static func folder() -> URL? {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("agent-sessions", isDirectory: true)
        try? manager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private static func sessionURL(_ id: UUID) -> URL? {
        return folder()?.appendingPathComponent(id.uuidString + ".json")
    }

    private static func indexURL() -> URL? {
        return folder()?.appendingPathComponent("index.json")
    }

    private static func readMessages(_ id: UUID) -> [JDict] {
        guard let url = sessionURL(id), let data = try? Data(contentsOf: url) else { return [] }
        return ((try? JSONSerialization.jsonObject(with: data)) as? [JDict]) ?? []
    }

    private static func makeTitle(_ list: [JDict]) -> String {
        for message in list where isPlainUser(message) {
            var text = ""
            if let plain = message["content"] as? String { text = plain }
            for block in (message["content"] as? [JDict]) ?? [] where (block["type"] as? String) == "text" {
                text = (block["text"] as? String) ?? ""
            }
            let clean = text.trimmed
            if clean.isEmpty || clean == "(photo)" || clean == "[photo]" { return T("📷 صورة", "📷 Photo") }
            let line = clean.components(separatedBy: "\n").first ?? clean
            return line.count > 42 ? String(line.prefix(42)) + "…" : line
        }
        return ""
    }

    private func writeIndex() {
        guard let url = AgentModel.indexURL(), let data = try? JSONEncoder().encode(sessions) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func load() {
        if let url = AgentModel.indexURL(), let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([AgentSessionMeta].self, from: data) {
            sessions = list.sorted { $0.updated > $1.updated }
        }
        migrateOldChat()
        // Every fresh launch starts a new empty chat (old chats stay in the history list)
        // and always in the general assistant mode, never developer mode.
        currentID = UUID()
        messages = []
        UserDefaults.standard.set(AgentMode.general.rawValue, forKey: "agent.mode")
    }

    /// The single chat of older versions becomes the first session.
    private func migrateOldChat() {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: false) else { return }
        let old = base.appendingPathComponent("agent-chat.json")
        guard let data = try? Data(contentsOf: old) else { return }
        let list = ((try? JSONSerialization.jsonObject(with: data)) as? [JDict]) ?? []
        if !list.isEmpty, let url = AgentModel.sessionURL(currentID) {
            try? data.write(to: url, options: .atomic)
            sessions.insert(AgentSessionMeta(id: currentID, title: AgentModel.makeTitle(list), updated: Date(), count: list.count), at: 0)
            writeIndex()
        }
        try? manager.removeItem(at: old)
    }

    private func save() {
        if messages.isEmpty { return }
        guard let url = AgentModel.sessionURL(currentID) else { return }
        var stored: [JDict] = []
        for message in messages.suffix(120) {
            var copy = message
            if var blocks = message["content"] as? [JDict] {
                for index in 0..<blocks.count where (blocks[index]["type"] as? String) == "image" {
                    blocks[index] = ["type": "text", "text": "[photo]"]
                }
                copy["content"] = blocks
            }
            stored.append(copy)
        }
        if let data = try? JSONSerialization.data(withJSONObject: stored) {
            try? data.write(to: url, options: .atomic)
        }
        var meta = sessions.first(where: { $0.id == currentID })
            ?? AgentSessionMeta(id: currentID, title: "", updated: Date(), count: 0)
        if meta.title.isEmpty { meta.title = AgentModel.makeTitle(messages) }
        if meta.mode == nil { meta.mode = sessionMode }
        meta.updated = Date()
        meta.count = messages.count
        sessions.removeAll(where: { $0.id == currentID })
        sessions.insert(meta, at: 0)
        writeIndex()
    }

    private func resetView() {
        imageCache = [:]
        toolImages = [:]
        error = nil
        usageIn = 0
        usageOut = 0
        rebuild()
    }

    /// The mode this chat belongs to. Assistant and developer chats never mix.
    @Published private(set) var sessionMode: String = AgentMode.general.rawValue

    func newSession() {
        if busy { return }
        currentID = UUID()
        messages = []
        sessionMode = mode.rawValue
        resetView()
    }

    func clear() {
        newSession()
    }

    /// Called when the user switches between assistant and developer.
    /// A chat that already has messages stays in its own mode; a fresh chat starts for the new mode.
    func modeChanged(_ raw: String) {
        if raw == sessionMode { return }
        if busy {
            UserDefaults.standard.set(sessionMode, forKey: "agent.mode")
            return
        }
        if messages.isEmpty {
            sessionMode = raw
            return
        }
        newSession()
    }

    func open(_ id: UUID) {
        if busy || id == currentID { return }
        let target = sessions.first(where: { $0.id == id })?.modeRaw ?? AgentMode.general.rawValue
        sessionMode = target
        UserDefaults.standard.set(target, forKey: "agent.mode")
        currentID = id
        messages = AgentModel.readMessages(id)
        resetView()
    }

    func delete(_ id: UUID) {
        if busy && id == currentID { return }
        if let url = AgentModel.sessionURL(id) { try? FileManager.default.removeItem(at: url) }
        sessions.removeAll(where: { $0.id == id })
        writeIndex()
        if id == currentID { newSession() }
    }

    func deleteAll() {
        if busy { return }
        for meta in sessions {
            if let url = AgentModel.sessionURL(meta.id) { try? FileManager.default.removeItem(at: url) }
        }
        sessions = []
        writeIndex()
        newSession()
    }

    func rename(_ id: UUID, _ title: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].title = title.trimmed
        writeIndex()
    }

    // MARK: Items for the screen

    private func rebuild() {
        var list: [AgentItem] = []
        var toolIndex: [String: Int] = [:]
        for (mi, message) in messages.enumerated() {
            let role = (message["role"] as? String) ?? "user"
            if let plain = message["content"] as? String {
                if !plain.trimmed.isEmpty {
                    list.append(AgentItem(id: "m\(mi)", kind: role == "user" ? .user : .assistant, text: plain))
                }
                continue
            }
            guard let blocks = message["content"] as? [JDict] else { continue }
            var photos: [UIImage] = []
            for (bi, block) in blocks.enumerated() where (block["type"] as? String) == "image" {
                if let image = imageCache["m\(mi)b\(bi)"] { photos.append(image) }
            }
            if !photos.isEmpty {
                list.append(AgentItem(id: "m\(mi)img", kind: .images, images: photos))
            }
            for (bi, block) in blocks.enumerated() {
                let type = (block["type"] as? String) ?? ""
                let key = "m\(mi)b\(bi)"
                switch type {
                case "text":
                    let text = (block["text"] as? String) ?? ""
                    if text.trimmed.isEmpty { continue }
                    if role == "user" && (text == "[photo]" || text == "(photo)") {
                        if photos.isEmpty {
                            list.append(AgentItem(id: key, kind: .user, text: T("📷 صورة", "📷 Photo")))
                        }
                    } else {
                        list.append(AgentItem(id: key, kind: role == "user" ? .user : .assistant, text: text))
                    }
                case "tool_use":
                    let toolID = (block["id"] as? String) ?? key
                    let name = (block["name"] as? String) ?? ""
                    let input = (block["input"] as? JDict) ?? [:]
                    var item = AgentItem(id: toolID, kind: .tool)
                    item.toolName = name
                    item.toolInput = AgentTools.summary(name, input)
                    if let image = toolImages[toolID] { item.images = [image] }
                    toolIndex[toolID] = list.count
                    list.append(item)
                case "tool_result":
                    let toolID = (block["tool_use_id"] as? String) ?? ""
                    if let index = toolIndex[toolID] {
                        list[index].toolResult = (block["content"] as? String) ?? ""
                        list[index].toolFailed = (block["is_error"] as? Bool) ?? false
                    }
                default:
                    continue
                }
            }
        }
        items = list
    }

    // MARK: Sending

    func send(text: String, images: [UIImage]) {
        let clean = text.trimmed
        if busy || (clean.isEmpty && images.isEmpty) { return }
        repairHistory()
        var blocks: [JDict] = []
        let index = messages.count
        for image in images.prefix(4) {
            if let block = AgentText.imageBlock(image) {
                imageCache["m\(index)b\(blocks.count)"] = image.shrunk(to: 600)
                blocks.append(block)
            }
        }
        blocks.append(["type": "text", "text": clean.isEmpty ? "(photo)" : clean])
        messages.append(["role": "user", "content": blocks])
        startLoop()
    }

    private func startLoop() {
        error = nil
        rebuild()
        buildsThisTurn = 0
        busy = true
        UIApplication.shared.isIdleTimerDisabled = true
        task = Task { @MainActor [self] in
            await loop()
            busy = false
            activity = ""
            UIApplication.shared.isIdleTimerDisabled = false
            repairHistory()
            save()
            rebuild()
            if AppNav.shared.tab != 1 { AppNav.shared.agentUnseen = true }
        }
    }

    private var lastUserIndex: Int? {
        return messages.lastIndex(where: { AgentModel.isPlainUser($0) })
    }

    var canRegenerate: Bool {
        return !busy && lastUserIndex != nil
    }

    /// Asks again for the answer to the last message.
    func regenerate() {
        guard !busy, let index = lastUserIndex else { return }
        messages = Array(messages[0...index])
        startLoop()
    }

    /// Takes the last message back so it can be edited; returns its text.
    func takeBackLast() -> String? {
        guard !busy, let index = lastUserIndex else { return nil }
        var text = ""
        if let plain = messages[index]["content"] as? String { text = plain }
        for block in (messages[index]["content"] as? [JDict]) ?? [] where (block["type"] as? String) == "text" {
            text = (block["text"] as? String) ?? ""
        }
        messages = Array(messages[..<index])
        error = nil
        rebuild()
        if messages.isEmpty {
            delete(currentID)
        } else {
            save()
        }
        return text == "(photo)" ? "" : text
    }

    func stop() {
        answer(false)
        task?.cancel()
    }

    /// The API needs a result for every tool call; fill in any that were cut off.
    private func repairHistory() {
        guard let last = messages.last, (last["role"] as? String) == "assistant",
              let blocks = last["content"] as? [JDict] else { return }
        var results: [JDict] = []
        for block in blocks where (block["type"] as? String) == "tool_use" {
            let toolID = (block["id"] as? String) ?? ""
            results.append(["type": "tool_result", "tool_use_id": toolID,
                            "content": "Stopped by the user before this tool finished.", "is_error": true])
        }
        if !results.isEmpty {
            messages.append(["role": "user", "content": results])
        }
    }

    private func requestMessages() -> [JDict] {
        var list = messages
        // keep the request a sensible size: drop the oldest turns
        var total = 0
        for message in list { total += AgentText.json(message).count }
        while total > 600_000 && list.count > 2 {
            let removed = list.removeFirst()
            total -= AgentText.json(removed).count
            while let first = list.first, !AgentModel.isPlainUser(first), list.count > 1 {
                total -= AgentText.json(first).count
                list.removeFirst()
            }
        }
        // cache everything up to the newest message
        if var last = list.popLast() {
            if var blocks = last["content"] as? [JDict], var block = blocks.popLast() {
                block["cache_control"] = ["type": "ephemeral"]
                blocks.append(block)
                last["content"] = blocks
            }
            list.append(last)
        }
        return list
    }

    private static func isPlainUser(_ message: JDict) -> Bool {
        if (message["role"] as? String) != "user" { return false }
        if message["content"] is String { return true }
        guard let blocks = message["content"] as? [JDict] else { return false }
        return !blocks.contains(where: { ($0["type"] as? String) == "tool_result" })
    }

    private func call() async throws -> JDict {
        if AISettings.apiKey.isEmpty {
            throw AIFailure(message: T("ما في مفتاح. أضفه من ⚙ في أعلى الشاشة", "No key. Add it from ⚙ at the top"))
        }
        let systemBlock: JDict = ["type": "text", "text": AgentPrompts.system(mode: mode),
                                  "cache_control": ["type": "ephemeral"]]
        var payload: JDict = [
            "max_tokens": 16000,
            "system": [systemBlock],
            "tools": AgentTools.all,
            "messages": requestMessages()
        ]
        if Prefs.bool("agent.thinking", true) {
            payload["thinking"] = ["type": "adaptive"]
        }
        return try await LLM.send(payload)
    }

    private func loop() async {
        let maxSteps = mode == .developer ? 60 : 20
        var step = 0
        while step < maxSteps {
            step += 1
            if Task.isCancelled { return }
            activity = T("يفكّر…", "Thinking…")
            let reply: JDict
            do {
                reply = try await call()
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
                return
            }
            if Task.isCancelled { return }
            if let usage = reply["usage"] as? JDict {
                usageIn += AgentText.int(usage, "input_tokens") ?? 0
                usageIn += AgentText.int(usage, "cache_read_input_tokens") ?? 0
                usageIn += AgentText.int(usage, "cache_creation_input_tokens") ?? 0
                usageOut += AgentText.int(usage, "output_tokens") ?? 0
            }
            let content = (reply["content"] as? [JDict]) ?? []
            let stopReason = (reply["stop_reason"] as? String) ?? ""
            messages.append(["role": "assistant", "content": content])
            rebuild()

            let calls = content.filter { ($0["type"] as? String) == "tool_use" }
            if calls.isEmpty {
                if stopReason == "max_tokens" {
                    error = T("الرد طويل وانقطع. اكتب «كمّل»", "The reply was cut off. Type “continue”")
                } else if stopReason == "refusal" {
                    error = T("رفض الطلب", "The request was declined")
                }
                save()
                return
            }
            var results: [JDict] = []
            for block in calls {
                let toolID = (block["id"] as? String) ?? UUID().uuidString
                let name = (block["name"] as? String) ?? ""
                let input = (block["input"] as? JDict) ?? [:]
                activity = AgentTools.label(name) + "…"
                var outcome: AgentOutcome
                if Task.isCancelled {
                    outcome = AgentOutcome(text: "Stopped by the user.", isError: true)
                } else {
                    outcome = await execute(name, input)
                }
                if let image = outcome.image { toolImages[toolID] = image }
                results.append(["type": "tool_result", "tool_use_id": toolID,
                                "content": AgentText.clip(outcome.text.isEmpty ? "(empty)" : outcome.text, 16_000),
                                "is_error": outcome.isError])
            }
            messages.append(["role": "user", "content": results])
            rebuild()
            save()
        }
        error = T("وقف الوكيل بعد خطوات كثيرة. اكتب «كمّل» لو تبيه يكمل", "The agent stopped after many steps. Type “continue” to go on")
    }

    // MARK: Approval

    func ask(_ request: AgentApproval) async -> Bool {
        if Task.isCancelled { return false }
        Haptics.select()
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            approvalWaiter = cont
            approval = request
        }
    }

    func answer(_ ok: Bool) {
        let waiter = approvalWaiter
        approvalWaiter = nil
        approval = nil
        waiter?.resume(returning: ok)
    }

    // MARK: Tools

    private func execute(_ name: String, _ input: JDict) async -> AgentOutcome {
        if AgentTools.writeTools.contains(name) && mode != .developer {
            return AgentOutcome(text: "Developer mode is off. Ask the user to switch to developer mode at the top of the agent screen.", isError: true)
        }
        switch name {
        case "current_datetime":
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEEE yyyy-MM-dd HH:mm:ss"
            var now = formatter.string(from: Date()) + " (" + TimeZone.current.identifier + ")"
            now += "\nHijri: " + HijriKit.hijriString(Date())
            return AgentOutcome(text: now)
        case "http_request": return await httpRequest(input)
        case "list_saved_apis": return listAPIs()
        case "run_saved_api": return await runAPI(input)
        case "run_javascript": return await runJS(AgentText.str(input, "code"))
        case "json_query": return jsonQuery(input)
        case "prayer_times": return await prayer(input)
        case "schedule_reminder": return await reminder(input)
        case "search_my_notes": return searchNotes(AgentText.str(input, "query"))
        case "save_snippet":
            let code = AgentText.str(input, "code")
            if code.trimmed.isEmpty { return AgentOutcome(text: "code is empty", isError: true) }
            var language = AgentText.str(input, "language")
            if !SnippetLanguages.all.contains(language) { language = "Other" }
            var snippet = Snippet(title: AgentText.str(input, "title"), language: language, code: code,
                                  tags: AgentText.str(input, "tags"), updated: Date())
            let wanted = AgentText.str(input, "id").trimmed.lowercased()
            if !wanted.isEmpty, let existing = SnippetStore.shared.items.first(where: { $0.id.uuidString.lowercased() == wanted }) {
                snippet.id = existing.id
            }
            SnippetStore.shared.upsert(snippet)
            return AgentOutcome(text: "Saved in the snippets library [id " + snippet.id.uuidString + "].")
        case "copy_to_clipboard":
            UIPasteboard.general.string = AgentText.str(input, "text")
            Haptics.success()
            return AgentOutcome(text: "Copied.")
        case "repo_list_files", "repo_read_file", "repo_search", "repo_edit_file", "repo_write_file",
             "repo_delete_file", "repo_pending_changes", "repo_discard_changes", "repo_commit_and_build":
            return await repoTool(name, input)
        case "wait_for_build": return await waitForBuild()
        case "build_status": return await buildStatus()
        case "last_build_errors": return await lastErrors()
        default:
            if let outcome = await appTool(name, input) { return outcome }
            return AgentOutcome(text: "Unknown tool " + name, isError: true)
        }
    }

    private func httpRequest(_ input: JDict) async -> AgentOutcome {
        let address = AgentText.str(input, "url").trimmed
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return AgentOutcome(text: "Invalid URL", isError: true)
        }
        var method = AgentText.str(input, "method").uppercased().trimmed
        if method.isEmpty { method = "GET" }
        let body = AgentText.str(input, "body")
        if method != "GET" && method != "HEAD" {
            let ok = await ask(AgentApproval(title: T("إرسال طلب ", "Send a ") + method + T("", " request"),
                                             detail: address, diff: AgentText.clip(body, 2000)))
            if !ok { return AgentOutcome(text: "The user declined this request.", isError: true) }
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 40
        if let headers = input["headers"] as? JDict {
            for (key, value) in headers { request.setValue(String(describing: value), forHTTPHeaderField: key) }
        }
        if !body.isEmpty { request.httpBody = Data(body.utf8) }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let http = response as? HTTPURLResponse
            var out = "HTTP " + String(http?.statusCode ?? 0) + "\n"
            for key in ["Content-Type", "Content-Length", "Location"] {
                if let value = http?.value(forHTTPHeaderField: key) { out += key + ": " + value + "\n" }
            }
            let type = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
            if type.hasPrefix("image/"), let image = UIImage(data: data) {
                return AgentOutcome(text: out + "\n(image, shown to the user)", image: image)
            }
            out += "\n" + AgentText.clip(String(decoding: data, as: UTF8.self), 12_000)
            return AgentOutcome(text: out)
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private func listAPIs() -> AgentOutcome {
        let store = APIStore.shared
        if store.items.isEmpty { return AgentOutcome(text: "The user has no saved APIs.") }
        var out = ""
        for api in store.items {
            out += "- " + api.name + " [id " + api.id.uuidString + "] "
            out += api.method + " " + api.url + "\n"
            for field in api.fields {
                out += "    field " + field.key + " (" + field.label + ")"
                if field.isRequired { out += " required" }
                if !field.defaultValue.isEmpty { out += " default=" + field.defaultValue }
                out += "\n"
            }
        }
        return AgentOutcome(text: out)
    }

    private func runAPI(_ input: JDict) async -> AgentOutcome {
        let wanted = AgentText.str(input, "name").trimmed
        let store = APIStore.shared
        let found = store.items.first(where: { $0.id.uuidString == wanted })
            ?? store.items.first(where: { $0.name == wanted })
            ?? store.items.first(where: { $0.name.lowercased().contains(wanted.lowercased()) && !wanted.isEmpty })
        guard let api = found else {
            return AgentOutcome(text: "No saved API named " + wanted + ". Call list_saved_apis.", isError: true)
        }
        var values: [String: String] = [:]
        if let given = input["values"] as? JDict {
            for (key, value) in given { values[key] = String(describing: value) }
        }
        let runner = APIRunner()
        await runner.run(api, values: values)
        guard let outcome = runner.outcome else { return AgentOutcome(text: "No result", isError: true) }
        var text = outcome.text
        if let status = outcome.net?.status { text = "HTTP " + String(status) + "\n" + text }
        if outcome.kind == "image" {
            return AgentOutcome(text: "The API returned an image; it is shown to the user.", image: outcome.image)
        }
        return AgentOutcome(text: AgentText.clip(text, 12_000), isError: outcome.kind == "error")
    }

    private func runJS(_ code: String) async -> AgentOutcome {
        if code.trimmed.isEmpty { return AgentOutcome(text: "code is empty", isError: true) }
        let collector = LineCollector()
        let once = OnceBox()
        let text: String = await withCheckedContinuation { (cont: CheckedContinuation<String, Never>) in
            let run = JSRun(onLine: { level, line in
                collector.add(level, line)
            }, onDone: {
                if once.first() { cont.resume(returning: collector.text) }
            })
            run.start(code)
            DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
                if once.first() {
                    run.stop()
                    cont.resume(returning: collector.text + "\n[stopped after 20 seconds]")
                }
            }
        }
        let failed = text.contains("[error]")
        return AgentOutcome(text: text.isEmpty ? "(no output)" : AgentText.clip(text, 12_000), isError: failed)
    }

    private func jsonQuery(_ input: JDict) -> AgentOutcome {
        do {
            let root = try JParser.parse(AgentText.str(input, "json"))
            guard let steps = JQuery.steps(AgentText.str(input, "path")) else {
                return AgentOutcome(text: "Invalid path", isError: true)
            }
            let found = JQuery.run(root, steps: steps)
            if found.isEmpty { return AgentOutcome(text: "Nothing matched.") }
            var out = ""
            for node in found.prefix(50) { out += JPrinter.pretty(node, indent: "  ", sortKeys: false) + "\n" }
            return AgentOutcome(text: AgentText.clip(out, 12_000))
        } catch {
            return AgentOutcome(text: "Invalid JSON: " + error.localizedDescription, isError: true)
        }
    }

    private func prayer(_ input: JDict) async -> AgentOutcome {
        let store = PrayerStore.shared
        let city = AgentText.str(input, "city").trimmed
        do {
            let day: PrayerDay
            if city.isEmpty || city == store.city {
                if !store.isFresh { await store.refresh() }
                guard let known = store.day else {
                    return AgentOutcome(text: store.error ?? "No prayer times yet", isError: true)
                }
                day = known
            } else {
                day = try await PrayerAPI.fetch(city: city)
            }
            var out = day.city + " · " + day.hijri + "\n"
            for kind in PrayerKind.allCases {
                let time = day.times[kind.rawValue] ?? "--"
            out += kind.title + ": " + time + "\n"
            }
            if let next = store.upcoming(from: Date()), city.isEmpty {
                out += "Next: " + next.kind.title + " in " + PrayerClock.remaining(next.date, from: Date())
            }
            return AgentOutcome(text: out)
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private func reminder(_ input: JDict) async -> AgentOutcome {
        var wait: Double = 0
        let atText = AgentText.str(input, "at_local").trimmed
        if !atText.isEmpty {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd HH:mm"
            guard let when = formatter.date(from: atText.asciiDigits) else {
                return AgentOutcome(text: "at_local must look like 2026-12-31 18:30", isError: true)
            }
            wait = when.timeIntervalSinceNow
        } else if let minutes = input["minutes_from_now"] as? NSNumber {
            wait = minutes.doubleValue * 60
        } else {
            return AgentOutcome(text: "Give minutes_from_now or at_local", isError: true)
        }
        if wait < 1 { return AgentOutcome(text: "That time has already passed", isError: true) }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }
        let after = await center.notificationSettings()
        if after.authorizationStatus != .authorized && after.authorizationStatus != .provisional {
            return AgentOutcome(text: "Notifications are turned off for this app in iPhone settings.", isError: true)
        }
        let content = UNMutableNotificationContent()
        content.title = AgentText.str(input, "title")
        content.body = AgentText.str(input, "body")
        content.sound = UNNotificationSound.default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: wait, repeats: false)
        let request = UNNotificationRequest(identifier: "agent." + UUID().uuidString, content: content, trigger: trigger)
        do {
            try await center.add(request)
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
        let minutes = Int((wait / 60).rounded())
        return AgentOutcome(text: "Reminder set for " + String(minutes) + " minutes from now.")
    }

    private func searchNotes(_ query: String) -> AgentOutcome {
        let needle = query.trimmed.lowercased()
        if needle.isEmpty { return AgentOutcome(text: "query is empty", isError: true) }
        var out = ""
        for note in VoiceNoteStore.shared.items where (note.title + " " + note.text).lowercased().contains(needle) {
            out += "Voice note \"" + note.title + "\" (" + GHDate.ago(note.created) + "):\n"
            out += String(note.text.prefix(1500)) + "\n\n"
        }
        for snippet in SnippetStore.shared.items where (snippet.title + " " + snippet.tags + " " + snippet.code).lowercased().contains(needle) {
            out += "Snippet \"" + snippet.title + "\" (" + snippet.language + "):\n"
            out += String(snippet.code.prefix(1500)) + "\n\n"
        }
        return AgentOutcome(text: out.isEmpty ? "Nothing found." : AgentText.clip(out, 12_000))
    }

    // MARK: Repository tools

    private static func safePath(_ raw: String) -> String? {
        var path = raw.trimmed
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty || path.contains("..") || path.contains(" ") { return nil }
        return path
    }

    private static func writable(_ path: String) -> Bool {
        if path.hasPrefix(".github/") { return false }
        if (path as NSString).lastPathComponent == "Secrets.swift" { return false }
        if path.hasPrefix("src/.") { return false }
        return true
    }

    private func repoTool(_ name: String, _ input: JDict) async -> AgentOutcome {
        let store = StudioStore.shared
        if !store.hasToken {
            return AgentOutcome(text: "No GitHub token. The user must add it in Tools > Build & update.", isError: true)
        }
        if store.entries.isEmpty {
            await store.loadTree()
            if store.entries.isEmpty {
                return AgentOutcome(text: store.notice ?? "Could not read the repository.", isError: true)
            }
        }
        do {
            switch name {
            case "repo_list_files":
                let prefix = AgentText.str(input, "prefix").trimmed
                var out = ""
                for path in store.allPaths where prefix.isEmpty || path.hasPrefix(prefix) {
                    let size = store.entry(path)?.size ?? 0
                    out += path + "  (" + String(size) + " bytes)"
                    if let change = store.change(path) { out += "  [" + String(describing: change) + "]" }
                    out += "\n"
                }
                return AgentOutcome(text: out.isEmpty ? "No files." : out)

            case "repo_read_file":
                guard let path = AgentModel.safePath(AgentText.str(input, "path")),
                      let real = PatchParser.resolve(path, in: store.allPaths) else {
                    return AgentOutcome(text: "File not found. Use repo_list_files.", isError: true)
                }
                let text = try await store.content(of: real)
                let all = AgentText.lines(text)
                let first = max(1, AgentText.int(input, "start_line") ?? 1)
                var last = AgentText.int(input, "end_line") ?? (first + 699)
                last = min(min(last, first + 699), all.count)
                if first > all.count { return AgentOutcome(text: "The file has only " + String(all.count) + " lines.") }
                var out = real + " (" + String(all.count) + " lines)\n" + StudioPrompts.numbered(all, from: first, to: last)
                if last < all.count { out += "… more: call again with start_line " + String(last + 1) }
                return AgentOutcome(text: out)

            case "repo_search":
                let needle = AgentText.str(input, "query").lowercased()
                if needle.isEmpty { return AgentOutcome(text: "query is empty", isError: true) }
                let prefix = AgentText.str(input, "prefix").trimmed
                var out = ""
                var hits = 0
                for path in store.allPaths where prefix.isEmpty || path.hasPrefix(prefix) {
                    if hits >= 80 { break }
                    guard let text = try? await store.content(of: path) else { continue }
                    for (index, line) in AgentText.lines(text).enumerated() where line.lowercased().contains(needle) {
                        out += path + ":" + String(index + 1) + ": "
                        out += String(line.trimmed.prefix(200)) + "\n"
                        hits += 1
                        if hits >= 80 { out += "… (more matches cut)\n"; break }
                    }
                }
                return AgentOutcome(text: out.isEmpty ? "No matches." : out)

            case "repo_edit_file":
                guard let path = AgentModel.safePath(AgentText.str(input, "path")),
                      let real = PatchParser.resolve(path, in: store.allPaths) else {
                    return AgentOutcome(text: "File not found.", isError: true)
                }
                if !AgentModel.writable(real) { return AgentOutcome(text: "This file must not be edited.", isError: true) }
                let old = AgentText.str(input, "old_text")
                let new = AgentText.str(input, "new_text")
                if old.isEmpty { return AgentOutcome(text: "old_text is empty", isError: true) }
                let text = try await store.content(of: real)
                let count = text.components(separatedBy: old).count - 1
                var result: String? = nil
                if count == 1 {
                    result = text.replacingOccurrences(of: old, with: new)
                } else if count == 0 {
                    result = PatchParser.apply(PatchEdit(path: real, find: old, replace: new, isNewFile: false), to: text)
                }
                guard let changed = result else {
                    let why = count > 1 ? "old_text appears " + String(count) + " times; include more surrounding lines."
                        : "old_text was not found. Read the file again and copy the text exactly (no line numbers)."
                    return AgentOutcome(text: why, isError: true)
                }
                store.applyExternal(real, changed)
                return AgentOutcome(text: "Edited " + real + " (local, not committed).\n" + AgentText.diff(old: text, new: changed, limit: 30))

            case "repo_write_file":
                guard let path = AgentModel.safePath(AgentText.str(input, "path")) else {
                    return AgentOutcome(text: "Invalid path", isError: true)
                }
                if !AgentModel.writable(path) { return AgentOutcome(text: "This file must not be written.", isError: true) }
                let content = AgentText.str(input, "content")
                let real = PatchParser.resolve(path, in: store.allPaths) ?? path
                if store.allPaths.contains(real) {
                    _ = try await store.content(of: real)
                    store.applyExternal(real, content)
                    return AgentOutcome(text: "Replaced " + real + " (local, not committed).")
                }
                store.addFile(real, text: content)
                store.applyExternal(real, content)
                return AgentOutcome(text: "Created " + real + " (local, not committed).")

            case "repo_delete_file":
                guard let path = AgentModel.safePath(AgentText.str(input, "path")),
                      let real = PatchParser.resolve(path, in: store.allPaths) else {
                    return AgentOutcome(text: "File not found.", isError: true)
                }
                if !AgentModel.writable(real) { return AgentOutcome(text: "This file must not be deleted.", isError: true) }
                store.deleteFile(real)
                return AgentOutcome(text: "Deleted " + real + " (local, not committed).")

            case "repo_pending_changes":
                let text = pendingDiff(limit: 40)
                return AgentOutcome(text: text.isEmpty ? "No local changes." : AgentText.clip(text, 14_000))

            case "repo_discard_changes":
                store.discardAll()
                return AgentOutcome(text: "All local changes were discarded.")

            case "repo_commit_and_build":
                if store.dirtyPaths.isEmpty { return AgentOutcome(text: "There are no local changes to commit.", isError: true) }
                if buildsThisTurn >= 3 {
                    return AgentOutcome(text: "Limit reached: 3 builds in this request. Stop and explain the situation to the user.", isError: true)
                }
                var message = AgentText.str(input, "message").trimmed
                if message.isEmpty { message = "Update from Darkman Agent" }
                let summary = String(store.dirtyPaths.count) + T(" ملف · ", " file(s) · ") + message
                if !Prefs.bool("agent.autoCommit", false) {
                    let ok = await ask(AgentApproval(title: T("رفع التعديلات وبدء البناء؟", "Commit the changes and start a build?"),
                                                     detail: summary, diff: AgentText.clip(pendingDiff(limit: 25), 20_000)))
                    if !ok { return AgentOutcome(text: "The user declined the commit. Ask what to change.", isError: true) }
                }
                activity = T("جاري الرفع…", "Committing…")
                let done = await store.commit(message: message, force: false)
                if !done {
                    var why = store.notice ?? "Commit failed."
                    if !store.conflicts.isEmpty {
                        why += "\nChanged on GitHub meanwhile: " + store.conflicts.joined(separator: ", ")
                    }
                    return AgentOutcome(text: why, isError: true)
                }
                buildsThisTurn += 1
                let short = String(store.headCommit.prefix(7))
                return AgentOutcome(text: "Committed " + short + ". A build started. Call wait_for_build.")
            default:
                return AgentOutcome(text: "Unknown tool", isError: true)
            }
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private func pendingDiff(limit: Int) -> String {
        let store = StudioStore.shared
        var out = ""
        for path in store.dirtyPaths {
            guard let change = store.change(path) else { continue }
            switch change {
            case .deleted:
                out += "=== " + path + " (deleted)\n\n"
            case .added:
                let text = store.currentText(path) ?? ""
                out += "=== " + path + " (new, " + String(AgentText.lines(text).count) + " lines)\n"
                out += AgentText.diff(old: "", new: text, limit: limit) + "\n"
            case .modified:
                let before = store.baseText(path) ?? ""
                let after = store.currentText(path) ?? ""
                out += "=== " + path + "\n" + AgentText.diff(old: before, new: after, limit: limit) + "\n"
            }
        }
        return out
    }

    // MARK: Build tools

    private func describe(_ run: GHRun) -> String {
        var line = "#" + String(run.run_number) + " " + (run.status ?? "?")
        if let conclusion = run.conclusion { line += " / " + conclusion }
        if let title = run.display_title { line += " · " + title }
        if let sha = run.head_sha { line += " · " + String(sha.prefix(7)) }
        return line
    }

    private func buildStatus() async -> AgentOutcome {
        do {
            let runs = try await GitHubClient.shared.runs(limit: 5)
            if runs.isEmpty { return AgentOutcome(text: "No builds yet.") }
            return AgentOutcome(text: runs.map { describe($0) }.joined(separator: "\n"))
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private func errorsText(_ run: GHRun) async -> String {
        let digest = await DeployStore.shared.errorSummary(run)
        let issues = IssueParser.parse(digest)
        if issues.isEmpty { return AgentText.clip(digest, 6000) }
        var out = ""
        for issue in issues.prefix(25) {
            out += issue.file + ":" + String(issue.line) + ":" + String(issue.column)
            out += ": error: " + issue.message + "\n"
        }
        return out
    }

    private func lastErrors() async -> AgentOutcome {
        do {
            let runs = try await GitHubClient.shared.runs(limit: 10)
            guard let run = runs.first(where: { $0.status == "completed" && $0.conclusion == "failure" }) else {
                return AgentOutcome(text: "No recent failed build.")
            }
            let errors = await errorsText(run)
            return AgentOutcome(text: describe(run) + "\n" + errors)
        } catch {
            return AgentOutcome(text: error.localizedDescription, isError: true)
        }
    }

    private func waitForBuild() async -> AgentOutcome {
        let sha = StudioStore.shared.headCommit
        let started = Date()
        var seen = false
        while Date().timeIntervalSince(started) < 40 * 60 {
            if Task.isCancelled { return AgentOutcome(text: "Stopped by the user.", isError: true) }
            if let runs = try? await GitHubClient.shared.runs(limit: 10) {
                let match = sha.isEmpty ? runs.first : runs.first(where: { ($0.head_sha ?? "") == sha })
                if let run = match {
                    seen = true
                    let minutes = Int(Date().timeIntervalSince(started) / 60)
                    var label = T("البناء #", "Build #") + String(run.run_number)
                    label += " · " + (run.status ?? "")
                    label += " · " + String(minutes) + T(" د", " min")
                    activity = label
                    if run.status == "completed" {
                        if run.conclusion == "success" {
                            await DeployStore.shared.refresh()
                            return AgentOutcome(text: "Build #" + String(run.run_number) + " succeeded. The user can install it from the update banner or Tools > Build & update.")
                        }
                        let errors = await errorsText(run)
                        var report = "Build #" + String(run.run_number) + " finished: " + (run.conclusion ?? "failed")
                        report += ".\n" + errors
                        return AgentOutcome(text: report, isError: true)
                    }
                } else if !seen && Date().timeIntervalSince(started) > 180 {
                    return AgentOutcome(text: "No build started for commit " + String(sha.prefix(7)) + " after 3 minutes. Check build_status.", isError: true)
                }
            }
            try? await Task.sleep(nanoseconds: 20_000_000_000)
        }
        return AgentOutcome(text: "The build is still running after 40 minutes. Check later with build_status.", isError: true)
    }
}

// MARK: - Camera

final class CameraCoordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onPick: (UIImage?) -> Void

    init(onPick: @escaping (UIImage?) -> Void) {
        self.onPick = onPick
    }

    func imagePickerController(_ picker: UIImagePickerController,
                               didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
        onPick(info[UIImagePickerController.InfoKey.originalImage] as? UIImage)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
        onPick(nil)
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    let onPick: (UIImage?) -> Void

    func makeCoordinator() -> CameraCoordinator {
        return CameraCoordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
}

// MARK: - Screen

struct AgentScreen: View {
    @ObservedObject private var model = AgentModel.shared
    @AppStorage("agent.mode") private var modeRaw = "general"
    @State private var input = ""
    @State private var attached: [UIImage] = []
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var showSettings = false
    @State private var showSessions = false
    @State private var atBottom = true
    @FocusState private var typing: Bool

    private var suggestions: [String] {
        if modeRaw == AgentMode.developer.rawValue {
            return [T("اشرح لي بنية التطبيق باختصار", "Briefly explain the app's structure"),
                    T("أضف أداة حاسبة للبقشيش في الأدوات", "Add a tip calculator to Tools"),
                    T("اقرأ أخطاء آخر بناء فاشل وأصلحها", "Read the last failed build's errors and fix them")]
        }
        return [T("وش أوقات الصلاة اليوم؟", "What are today's prayer times?"),
                T("ذكّرني بعد 10 دقائق أشرب ماي", "Remind me in 10 minutes to drink water"),
                T("اعرض الـAPIs المحفوظة عندي", "Show my saved APIs")]
    }

    private var lastAssistantID: String? {
        return model.items.last(where: { $0.kind == .assistant })?.id
    }

    private var lastUserID: String? {
        return model.items.last(where: { $0.kind == .user })?.id
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                BackgroundView()
                messageList
                if !atBottom && !model.items.isEmpty {
                    scrollDownButton
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) { topBar }
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showSettings) { AgentSettingsSheet() }
        .onChange(of: modeRaw) { value in
            Haptics.select()
            model.modeChanged(value)
        }
        .sheet(isPresented: $showSessions) { AgentSessionsSheet() }
        .fullScreenCover(isPresented: $showCamera) {
            CameraPicker { image in
                if let image = image, attached.count < 4 { attached.append(image) }
                showCamera = false
            }
            .ignoresSafeArea()
        }
        .onChange(of: photoItems) { items in
            if items.isEmpty { return }
            Task { @MainActor in
                for item in items {
                    if attached.count >= 4 { break }
                    if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                        attached.append(image)
                    }
                }
                photoItems = []
            }
        }
    }

    // MARK: Top bar (always visible)

    private func barButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 38, height: 38)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(PressStyle())
    }

    private var topBar: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                barButton("text.bubble") { showSessions = true }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.currentTitle)
                        .font(.headline)
                        .lineLimit(1)
                    ModelMenu()
                }
                Spacer(minLength: 0)
                barButton("square.and.pencil") {
                    Haptics.tap()
                    model.newSession()
                }
                .disabled(model.busy)
                .opacity(model.busy ? 0.4 : 1)
                barButton("slider.horizontal.3") { showSettings = true }
            }
            Picker("", selection: $modeRaw) {
                ForEach(AgentMode.allCases, id: \.rawValue) { mode in
                    Text(mode.title).tag(mode.rawValue)
                }
            }
            .pickerStyle(.segmented)
            .disabled(model.busy)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
    }

    // MARK: Messages

    private var messageList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    if model.items.isEmpty { welcome }
                    ForEach(model.items) { item in
                        AgentItemView(item: item, running: model.busy,
                                      isLastAnswer: item.id == lastAssistantID && model.canRegenerate,
                                      isLastQuestion: item.id == lastUserID && model.canRegenerate,
                                      onRegenerate: { model.regenerate() },
                                      onEdit: {
                                          if let text = model.takeBackLast() {
                                              input = text
                                              typing = true
                                          }
                                      })
                    }
                    if model.busy { activityRow }
                    if let message = model.error {
                        VStack(alignment: .leading, spacing: 8) {
                            NoticeView(text: message, style: "error")
                            if model.canRegenerate {
                                Button {
                                    model.regenerate()
                                } label: {
                                    ActionChip(title: T("حاول مرة ثانية", "Try again"), icon: "arrow.clockwise")
                                }
                            }
                        }
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("end")
                        .onAppear { atBottom = true }
                        .onDisappear { atBottom = false }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: model.items.count) { _ in
                withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: model.activity) { _ in
                if atBottom { proxy.scrollTo("end", anchor: .bottom) }
            }
            .onChange(of: model.currentID) { _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
            .onChange(of: scrollRequest) { _ in
                withAnimation(.easeOut(duration: 0.3)) { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
    }

    @State private var scrollRequest = 0

    private var scrollDownButton: some View {
        Button {
            scrollRequest += 1
        } label: {
            Image(systemName: "arrow.down")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        }
        .buttonStyle(PressStyle())
        .padding(.trailing, 18)
        .padding(.bottom, 12)
        .transition(.opacity)
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LogoMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(T("أهلاً، وش نسوي اليوم؟", "Hi, what shall we do today?"))
                        .font(.headline)
                    Text(AISettings.apiKey.isEmpty ? T("أضف المفتاح من ⚙ للبدء", "Add a key from ⚙ to start") : AIEndpoint.serviceName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Text(modeRaw == AgentMode.developer.rawValue
                 ? T("أطلب أي تعديل على التطبيق: أقرأ الكود، أعدّله، أرفعه، أنتظر البناء، وأصلح الأخطاء لين ينجح. كل رفع يحتاج موافقتك.",
                     "Ask for any change to the app: I read the code, edit it, commit, wait for the build and fix errors until it passes. Every commit needs your approval.")
                 : T("أكتب طلبك أو أرسل صورة. أقدر أشغّل الـAPIs وJavaScript، أجيب أوقات الصلاة، أضبط تذكيرات، وأقرأ الصور.",
                     "Type a request or send a photo. I can run APIs and JavaScript, get prayer times, set reminders and read photos."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ForEach(suggestions, id: \.self) { text in
                Button {
                    input = text
                    typing = true
                } label: {
                    HStack {
                        Image(systemName: "arrow.up.left")
                        Text(text).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tint)
                    .padding(12)
                    .glass(14)
                }
                .buttonStyle(PressStyle())
            }
            if AISettings.apiKey.isEmpty {
                Button {
                    showSettings = true
                } label: {
                    Label(T("أضف المفتاح", "Add a key"), systemImage: "key.fill")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
        }
        .panel()
    }

    private var activityRow: some View {
        HStack(spacing: 10) {
            TypingDots()
            Text(model.activity)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(12)
        .glass(16)
    }

    // MARK: Input

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if let request = model.approval {
                AgentApprovalCard(request: request) { ok in model.answer(ok) }
            }
            if !attached.isEmpty { attachmentStrip }
            HStack(alignment: .bottom, spacing: 8) {
                PhotosPicker(selection: $photoItems, maxSelectionCount: 4, matching: .images) {
                    inputIcon("photo")
                }
                .disabled(model.busy)
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button {
                        showCamera = true
                    } label: {
                        inputIcon("camera")
                    }
                    .disabled(model.busy)
                }
                TextField(T("اكتب طلبك…", "Ask anything…"), text: $input, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($typing)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 21, style: .continuous))
                sendButton
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.5)
        }
    }

    private func inputIcon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(width: 36, height: 40)
    }

    private var canSend: Bool {
        return !input.trimmed.isEmpty || !attached.isEmpty
    }

    private var sendButton: some View {
        Button {
            if model.busy {
                model.stop()
            } else {
                let text = input
                let photos = attached
                input = ""
                attached = []
                Haptics.tap()
                model.send(text: text, images: photos)
                scrollRequest += 1
            }
        } label: {
            Image(systemName: model.busy ? "stop.fill" : "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .tintFill(Circle())
        }
        .disabled(!model.busy && !canSend)
        .opacity(!model.busy && !canSend ? 0.45 : 1)
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(0..<attached.count, id: \.self) { index in
                    ZStack(alignment: .topTrailing) {
                        Image(uiImage: attached[index])
                            .resizable()
                            .scaledToFill()
                            .frame(width: 60, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Button {
                            if index < attached.count { attached.remove(at: index) }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                                .foregroundStyle(Color.white, Color.black.opacity(0.6))
                        }
                        .offset(x: 5, y: -5)
                    }
                }
            }
            .padding(.top, 6)
        }
    }
}

// MARK: - Typing indicator

struct TypingDots: View {
    var body: some View {
        TimelineView(.periodic(from: Date(), by: 0.35)) { context in
            let step = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                        .opacity(index == step ? 1 : 0.3)
                }
            }
            .frame(width: 28)
        }
    }
}

// MARK: - Model switcher

struct ModelMenu: View {
    @AppStorage("ai.endpoint") private var endpoint = "official"
    @AppStorage("ai.model") private var officialModel = "claude-sonnet-5-5"
    @AppStorage("ai.custom.model") private var customModel = AIEndpoint.defaultModel
    @AppStorage("ai.custom.fetched") private var fetchedRaw = ""

    private var current: String {
        return endpoint == "custom" ? customModel : AISettings.modelLabel(officialModel)
    }

    private func row(_ title: String, _ selected: Bool) -> some View {
        Group {
            if selected {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }

    var body: some View {
        Menu {
            if endpoint == "custom" {
                ForEach(AIEndpoint.groups(fetched: fetchedRaw)) { group in
                    Section(group.title) {
                        ForEach(group.models) { info in
                            Button {
                                customModel = info.id
                                Haptics.select()
                            } label: {
                                row(info.menuTitle, info.id == customModel)
                            }
                        }
                    }
                }
            } else {
                ForEach(AISettings.models, id: \.self) { id in
                    Button {
                        officialModel = id
                        Haptics.select()
                    } label: {
                        row(AISettings.modelLabel(id), id == officialModel)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(AIEndpoint.serviceName + " · " + current)
                    .font(.caption)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Sessions

struct AgentSessionsSheet: View {
    @ObservedObject private var model = AgentModel.shared
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var renaming: AgentSessionMeta? = nil
    @State private var newTitle = ""
    @State private var confirmAll = false
    @AppStorage("agent.mode") private var modeRaw = "general"

    private var modeSessions: [AgentSessionMeta] {
        return model.sessions.filter { $0.modeRaw == modeRaw }
    }

    private var shown: [AgentSessionMeta] {
        let needle = query.trimmed.lowercased()
        if needle.isEmpty { return modeSessions }
        return modeSessions.filter { $0.title.lowercased().contains(needle) }
    }

    private var modeNote: some View {
        let isDev = modeRaw == AgentMode.developer.rawValue
        return HStack(spacing: 8) {
            Image(systemName: isDev ? "hammer.fill" : "sparkles")
            Text(isDev ? T("محادثات مطوّر التطبيق فقط", "App developer chats only")
                       : T("محادثات المساعد فقط", "Assistant chats only"))
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
            Text(String(modeSessions.count))
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(isDev ? Color.orange : Color.accentColor)
        .padding(12)
        .glass(14)
    }

    var body: some View {
        SheetPage(title: T("المحادثات", "Chats")) {
            Button {
                model.newSession()
                dismiss()
            } label: {
                Label(T("محادثة جديدة", "New chat"), systemImage: "square.and.pencil")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(model.busy)
            modeNote
            if modeSessions.count > 4 {
                FieldBox(title: T("بحث", "Search"), icon: "magnifyingglass", text: $query)
            }
            if shown.isEmpty {
                EmptyState(icon: "text.bubble", title: T("ما في محادثات", "No chats"),
                           text: T("محادثاتك مع الوكيل تنحفظ هنا تلقائياً", "Your chats with the agent are saved here automatically"))
            } else {
                VStack(spacing: 8) {
                    ForEach(shown) { meta in
                        sessionRow(meta)
                    }
                }
            }
            if !model.sessions.isEmpty {
                Button(role: .destructive) {
                    confirmAll = true
                } label: {
                    Text(T("حذف كل المحادثات", "Delete all chats"))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .disabled(model.busy)
                .padding(.top, 6)
            }
        }
        .confirmationDialog(T("حذف كل المحادثات؟", "Delete all chats?"), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(T("حذف الكل", "Delete all"), role: .destructive) { model.deleteAll() }
        }
        .alert(T("إعادة تسمية", "Rename"), isPresented: Binding<Bool>(
            get: { renaming != nil },
            set: { value in if !value { renaming = nil } })) {
            TextField(T("العنوان", "Title"), text: $newTitle)
            Button(T("حفظ", "Save")) {
                if let meta = renaming { model.rename(meta.id, newTitle) }
                renaming = nil
            }
            Button(T("إلغاء", "Cancel"), role: .cancel) { renaming = nil }
        }
    }

    private func sessionRow(_ meta: AgentSessionMeta) -> some View {
        let isCurrent = meta.id == model.currentID
        return Button {
            model.open(meta.id)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrent ? "bubble.left.and.bubble.right.fill" : "bubble.left.and.bubble.right")
                    .foregroundStyle(.tint)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 3) {
                    Text(meta.title.isEmpty ? T("محادثة", "Chat") : meta.title)
                        .font(.subheadline.weight(isCurrent ? .bold : .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(GHDate.ago(meta.updated))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if isCurrent {
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8)
                }
            }
            .padding(14)
            .glass(18)
        }
        .buttonStyle(PressStyle())
        .disabled(model.busy && !isCurrent)
        .contextMenu {
            Button {
                newTitle = meta.title
                renaming = meta
            } label: {
                Label(T("إعادة تسمية", "Rename"), systemImage: "pencil")
            }
            Button(role: .destructive) {
                model.delete(meta.id)
            } label: {
                Label(T("حذف", "Delete"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Item views

struct AgentItemView: View {
    let item: AgentItem
    let running: Bool
    var isLastAnswer = false
    var isLastQuestion = false
    var onRegenerate: () -> Void = {}
    var onEdit: () -> Void = {}
    @State private var open = false
    @State private var copied = false

    var body: some View {
        switch item.kind {
        case .user:
            ChatBubble(message: AIMessage(role: "user", text: item.text))
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = item.text
                    } label: {
                        Label(T("نسخ", "Copy"), systemImage: "doc.on.doc")
                    }
                    if isLastQuestion {
                        Button {
                            onEdit()
                        } label: {
                            Label(T("تعديل وإعادة إرسال", "Edit and resend"), systemImage: "pencil")
                        }
                    }
                }
        case .assistant:
            VStack(alignment: .leading, spacing: 6) {
                ChatBubble(message: AIMessage(role: "assistant", text: item.text))
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = item.text
                        } label: {
                            Label(T("نسخ", "Copy"), systemImage: "doc.on.doc")
                        }
                        ShareLink(item: item.text) {
                            Label(T("مشاركة", "Share"), systemImage: "square.and.arrow.up")
                        }
                        if isLastAnswer {
                            Button {
                                onRegenerate()
                            } label: {
                                Label(T("إعادة التوليد", "Regenerate"), systemImage: "arrow.clockwise")
                            }
                        }
                    }
                if isLastAnswer { answerActions }
            }
        case .images:
            HStack(spacing: 6) {
                Spacer(minLength: 40)
                ForEach(0..<item.images.count, id: \.self) { index in
                    Image(uiImage: item.images[index])
                        .resizable()
                        .scaledToFill()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        case .tool:
            toolRow
        }
    }

    private var answerActions: some View {
        HStack(spacing: 14) {
            Button {
                UIPasteboard.general.string = item.text
                copied = true
                Haptics.success()
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
            }
            ShareLink(item: item.text) {
                Image(systemName: "square.and.arrow.up")
            }
            Button {
                onRegenerate()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
    }

    private var statusIcon: some View {
        Group {
            if item.toolResult == nil {
                if running {
                    ProgressView().scaleEffect(0.7)
                } else {
                    Image(systemName: "minus.circle").foregroundStyle(Color.secondary)
                }
            } else if item.toolFailed {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Color.orange)
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
            }
        }
        .frame(width: 20)
    }

    private var toolRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: AgentTools.icon(item.toolName))
                        .font(.footnote)
                        .foregroundStyle(.tint)
                        .frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(AgentTools.label(item.toolName))
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                        if !item.toolInput.isEmpty {
                            Text(item.toolInput)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    statusIcon
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(PressStyle())
            if !item.images.isEmpty {
                ForEach(0..<item.images.count, id: \.self) { index in
                    Image(uiImage: item.images[index])
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    ImageActions(image: item.images[index])
                }
            }
            if open, let result = item.toolResult {
                ScrollView {
                    Text(String(result.prefix(6000)))
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
                .padding(8)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .glass(14)
    }
}

struct AgentApprovalCard: View {
    let request: AgentApproval
    let onAnswer: (Bool) -> Void
    @State private var showDiff = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").foregroundStyle(Color.orange)
                Text(request.title).font(.subheadline.weight(.bold))
            }
            Text(request.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(3)
            if !request.diff.isEmpty {
                Button(showDiff ? T("إخفاء التفاصيل", "Hide details") : T("عرض التفاصيل", "Show details")) {
                    showDiff.toggle()
                }
                .font(.footnote.weight(.semibold))
                if showDiff {
                    ScrollView {
                        Text(request.diff)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 260)
                    .padding(8)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .environment(\.layoutDirection, LayoutDirection.leftToRight)
                }
            }
            HStack(spacing: 10) {
                Button {
                    onAnswer(true)
                } label: {
                    Label(T("موافق", "Approve"), systemImage: "checkmark")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                Button {
                    onAnswer(false)
                } label: {
                    ActionChip(title: T("رفض", "Decline"), icon: "xmark")
                }
            }
        }
        .padding(14)
        .glass(18)
    }
}

// MARK: - Settings

struct AgentSettingsSheet: View {
    @ObservedObject private var model = AgentModel.shared
    @AppStorage("agent.thinking") private var thinking = true
    @AppStorage("agent.autoCommit") private var autoCommit = false

    var body: some View {
        SheetPage(title: T("إعدادات الوكيل", "Agent settings")) {
            VStack(alignment: .leading, spacing: 12) {
                SectionLabel(title: T("الخدمة", "Service"), icon: "network")
                AIEndpointSection()
            }
            .panel()
            VStack(alignment: .leading, spacing: 12) {
                Toggle(T("تفكير عميق", "Deep thinking"), isOn: $thinking)
                    .font(.subheadline.weight(.semibold))
                Toggle(T("رفع الكود بدون سؤالي", "Commit code without asking me"), isOn: $autoCommit)
                    .font(.subheadline.weight(.semibold))
                Text(T("الوكيل يحتاج خدمة تدعم الأدوات (tool use). نموذج الجهاز ما يدعمها. وضع المطوّر يستهلك أكثر.",
                       "The agent needs a service that supports tool use; the on-device model does not. Developer mode uses more."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .panel()
            VStack(alignment: .leading, spacing: 6) {
                SectionLabel(title: T("استهلاك هذه المحادثة", "This chat's usage"), icon: "gauge.with.dots.needle.33percent")
                Text(T("مدخلات: ", "Input: ") + String(model.usageIn) + T(" توكن · مخرجات: ", " tokens · Output: ") + String(model.usageOut))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .panel()
        }
    }
}
