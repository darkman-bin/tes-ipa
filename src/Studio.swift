import SwiftUI
import UIKit

// MARK: - Models

struct RepoEntry: Identifiable {
    let path: String
    let size: Int
    let sha: String
    let mode: String

    var id: String { return path }
    var name: String { return (path as NSString).lastPathComponent }
    var folder: String {
        let dir = (path as NSString).deletingLastPathComponent
        return dir.isEmpty ? "" : dir + "/"
    }
}

enum StudioChange {
    case added
    case modified
    case deleted

    var symbol: String {
        switch self {
        case .added: return "plus.circle.fill"
        case .modified: return "pencil.circle.fill"
        case .deleted: return "minus.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .added: return Color.green
        case .modified: return Color.orange
        case .deleted: return Color.red
        }
    }
}

struct SavedWorking: Codable {
    var edits: [String: String]
    var removed: [String]
    var bases: [String: String]
}

// MARK: - Store

@MainActor
final class StudioStore: ObservableObject {
    static let shared = StudioStore()

    @Published var entries: [RepoEntry] = []
    @Published var edits: [String: String] = [:]
    @Published var removed: Set<String> = []
    @Published var loading = false
    @Published var busy: String? = nil
    @Published var notice: String? = nil
    @Published var noticeStyle = "info"
    @Published var conflicts: [String] = []
    @Published var patchTick = 0
    @Published var truncated = false

    private(set) var branch = "main"
    private(set) var headSHA = ""
    private(set) var treeSHA = ""
    private var originals: [String: String] = [:]
    private var bases: [String: String] = [:]
    private var saveWork: DispatchWorkItem? = nil

    private init() {
        restore()
    }

    // MARK: Persistence of the working copy

    private static func fileURL() -> URL? {
        let manager = FileManager.default
        guard let base = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                          appropriateFor: nil, create: true) else { return nil }
        return base.appendingPathComponent("studio-working.json")
    }

    private func restore() {
        guard let url = StudioStore.fileURL(), let data = try? Data(contentsOf: url) else { return }
        if let saved = try? JSONDecoder().decode(SavedWorking.self, from: data) {
            edits = saved.edits
            removed = Set(saved.removed)
            bases = saved.bases
        }
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            self.saveNow()
        }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    private func saveNow() {
        guard let url = StudioStore.fileURL() else { return }
        let value = SavedWorking(edits: edits, removed: Array(removed), bases: bases)
        if let data = try? JSONEncoder().encode(value) {
            try? data.write(to: url, options: .atomic)
        }
    }

    // MARK: Helpers

    func say(_ text: String?, _ style: String = "info") {
        notice = text
        noticeStyle = style
    }

    func entry(_ path: String) -> RepoEntry? {
        return entries.first(where: { $0.path == path })
    }

    var hasToken: Bool { return DeployStore.shared.hasToken }

    var repoName: String { return DeployConfig.owner + "/" + DeployConfig.repo }

    var branchName: String { return branch }

    var hasSources: Bool {
        return entries.contains(where: { $0.path.hasPrefix("src/") && $0.path.hasSuffix(".swift") })
    }

    func change(_ path: String) -> StudioChange? {
        if removed.contains(path) { return StudioChange.deleted }
        guard let text = edits[path] else { return nil }
        if entry(path) == nil { return StudioChange.added }
        if let original = originals[path], original == text { return nil }
        return StudioChange.modified
    }

    var dirtyPaths: [String] {
        var all = Set<String>(edits.keys)
        all.formUnion(removed)
        return all.filter { change($0) != nil }.sorted()
    }

    var allPaths: [String] {
        var set = Set<String>(entries.map { $0.path })
        for (path, _) in edits where !removed.contains(path) { set.insert(path) }
        return set.sorted()
    }

    /// The text as it is in the repository (before local edits), if it was loaded.
    func baseText(_ path: String) -> String? {
        return originals[path]
    }

    var headCommit: String { return headSHA }

    func currentText(_ path: String) -> String? {
        if let text = edits[path] { return text }
        return originals[path]
    }

    static func isTextFile(_ path: String, size: Int) -> Bool {
        if size > 400_000 { return false }
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".") && path.hasPrefix("src/") { return false }
        if name == ".DS_Store" { return false }
        let ext = (path as NSString).pathExtension.lowercased()
        let textual: Set<String> = ["swift", "yml", "yaml", "json", "md", "txt", "py", "sh", "plist", "js",
                                    "ts", "html", "css", "strings", "gitignore", "xml", "csv", "toml"]
        if ext.isEmpty { return true }
        return textual.contains(ext)
    }

    // MARK: Loading

    func loadTree() async {
        if !hasToken {
            say(T("أضف التوكن من «البناء والتحديث» أولاً", "Add the token in Build & update first"), "warning")
            return
        }
        loading = true
        defer { loading = false }
        do {
            try await fetchTree()
            if entries.isEmpty {
                say(T("الريبو فاضي. ارفع build.yml وانتظر أول بناء", "The repo is empty. Upload build.yml and wait for the first build"), "warning")
            } else if !hasSources {
                say(T("ما في مجلد src بعد. ارفع build.yml الجديد وخلّ أول بناء يزرع الملفات تلقائياً", "No src folder yet. Upload the new build.yml and let the first build seed the files"), "warning")
            } else {
                say(nil)
            }
        } catch {
            say(error.localizedDescription, "error")
        }
    }

    private func fetchTree() async throws {
        let client = GitHubClient.shared
        let info = try await client.repoInfo()
        branch = info.branch
        let refData = try await client.api("/git/ref/heads/" + client.urlEncoded(branch))
        let ref = client.parse(refData)
        let object = ref["object"] as? [String: Any]
        guard let head = object?["sha"] as? String else {
            throw GHError(message: T("ما قدرت أقرأ آخر نسخة", "Could not read the latest commit"))
        }
        let commitData = try await client.api("/git/commits/" + head)
        let commit = client.parse(commitData)
        let tree = commit["tree"] as? [String: Any]
        guard let treeID = tree?["sha"] as? String else {
            throw GHError(message: T("ما قدرت أقرأ شجرة الملفات", "Could not read the file tree"))
        }
        let listData = try await client.api("/git/trees/" + treeID + "?recursive=1")
        let list = client.parse(listData)
        var found: [RepoEntry] = []
        if let items = list["tree"] as? [[String: Any]] {
            for item in items {
                guard (item["type"] as? String) == "blob" else { continue }
                guard let path = item["path"] as? String, let sha = item["sha"] as? String else { continue }
                let size = (item["size"] as? Int) ?? 0
                if !StudioStore.isTextFile(path, size: size) { continue }
                let mode = (item["mode"] as? String) ?? "100644"
                found.append(RepoEntry(path: path, size: size, sha: sha, mode: mode))
            }
        }
        truncated = (list["truncated"] as? Bool) ?? false
        headSHA = head
        treeSHA = treeID
        entries = found.sorted { $0.path < $1.path }
    }

    func content(of path: String) async throws -> String {
        if let text = edits[path] { return text }
        if let text = originals[path] { return text }
        let client = GitHubClient.shared
        let url = "/contents/" + client.urlEncoded(path) + "?ref=" + client.urlEncoded(branch)
        let data = try await client.api(url, raw: true)
        guard let text = String(data: data, encoding: .utf8) else {
            throw GHError(message: T("هذا الملف ليس نصاً", "This file is not text"))
        }
        originals[path] = text
        if bases[path] == nil, let known = entry(path) { bases[path] = known.sha }
        return text
    }

    // MARK: Editing

    func setText(_ path: String, _ text: String) {
        if entry(path) != nil, let original = originals[path], original == text {
            edits.removeValue(forKey: path)
        } else {
            edits[path] = text
        }
        removed.remove(path)
        scheduleSave()
    }

    func applyExternal(_ path: String, _ text: String) {
        setText(path, text)
        patchTick += 1
    }

    func addFile(_ path: String, text: String) {
        edits[path] = text
        removed.remove(path)
        scheduleSave()
    }

    func deleteFile(_ path: String) {
        edits.removeValue(forKey: path)
        if entry(path) != nil { removed.insert(path) }
        patchTick += 1
        scheduleSave()
    }

    func discard(_ path: String) {
        edits.removeValue(forKey: path)
        removed.remove(path)
        patchTick += 1
        scheduleSave()
    }

    func discardAll() {
        edits = [:]
        removed = []
        conflicts = []
        patchTick += 1
        scheduleSave()
    }

    // MARK: Commit

    func commit(message: String, force: Bool) async -> Bool {
        let paths = dirtyPaths
        if paths.isEmpty { return false }
        busy = T("جاري رفع التعديلات…", "Committing…")
        conflicts = []
        defer { busy = nil }
        do {
            try await fetchTree()
            if !force {
                var clash: [String] = []
                for path in paths {
                    guard let known = entry(path), let base = bases[path] else { continue }
                    if known.sha != base { clash.append(path) }
                }
                if !clash.isEmpty {
                    conflicts = clash
                    say(T("تغيّرت هذه الملفات في الريبو بعد ما فتحتها. راجعها أو ارفع بالقوة", "These files changed in the repo after you opened them. Review them or commit anyway"), "warning")
                    return false
                }
            }
            var items: [[String: Any]] = []
            for path in paths {
                let mode = entry(path)?.mode ?? "100644"
                if removed.contains(path) {
                    items.append(["path": path, "mode": mode, "type": "blob", "sha": NSNull()])
                } else if let text = edits[path] {
                    items.append(["path": path, "mode": mode, "type": "blob", "content": text])
                }
            }
            let client = GitHubClient.shared
            let treeBody: [String: Any] = ["base_tree": treeSHA, "tree": items]
            let treeData = try await client.api("/git/trees", method: "POST", body: treeBody)
            guard let newTree = client.parse(treeData)["sha"] as? String else {
                throw GHError(message: T("فشل إنشاء شجرة الملفات", "Could not create the file tree"))
            }
            let commitBody: [String: Any] = ["message": message, "tree": newTree, "parents": [headSHA]]
            let commitData = try await client.api("/git/commits", method: "POST", body: commitBody)
            guard let newCommit = client.parse(commitData)["sha"] as? String else {
                throw GHError(message: T("فشل إنشاء النسخة", "Could not create the commit"))
            }
            let refBody: [String: Any] = ["sha": newCommit, "force": false]
            _ = try await client.api("/git/refs/heads/" + client.urlEncoded(branch), method: "PATCH", body: refBody)

            for path in paths {
                if removed.contains(path) {
                    originals.removeValue(forKey: path)
                } else if let text = edits[path] {
                    originals[path] = text
                }
                bases.removeValue(forKey: path)
            }
            edits = [:]
            removed = []
            saveNow()
            patchTick += 1
            try? await fetchTree()
            say(T("تم الرفع وبدأ البناء. تابعه من «البناء والتحديث»", "Committed. The build is starting. Follow it in Build & update"), "success")
            Haptics.success()
            Task { @MainActor in await DeployStore.shared.buildExpected() }
            return true
        } catch {
            say(error.localizedDescription, "error")
            Haptics.error()
            return false
        }
    }
}

// MARK: - Build issues

struct BuildIssue: Identifiable {
    let id = UUID()
    let file: String
    let line: Int
    let column: Int
    let message: String
}

enum IssueParser {
    static func parse(_ digest: String) -> [BuildIssue] {
        guard let regex = try? NSRegularExpression(pattern: #"([A-Za-z0-9_+\-]+\.swift):(\d+):(\d+): error: (.*)"#) else {
            return []
        }
        var out: [BuildIssue] = []
        var seen = Set<String>()
        for line in digest.components(separatedBy: "\n") {
            let ns = line as NSString
            let range = NSRange(location: 0, length: ns.length)
            guard let match = regex.firstMatch(in: line, options: [], range: range) else { continue }
            let file = ns.substring(with: match.range(at: 1))
            let row = Int(ns.substring(with: match.range(at: 2))) ?? 0
            let column = Int(ns.substring(with: match.range(at: 3))) ?? 0
            let message = ns.substring(with: match.range(at: 4))
            let key = file + ":" + String(row) + ":" + message
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(BuildIssue(file: file, line: row, column: column, message: message))
        }
        return out
    }
}

// MARK: - Patches from the AI

struct PatchEdit: Identifiable {
    let id = UUID()
    var path: String
    var find: String
    var replace: String
    var isNewFile: Bool
    var enabled = true
    var problem: String? = nil
}

enum PatchParser {
    private enum Mode {
        case none
        case find
        case replace
        case newFile
    }

    private static func cleanPath(_ raw: String) -> String {
        var path = raw.trimmingCharacters(in: .whitespaces)
        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "`'\""))
        return path
    }

    /// Returns the edits and the free text the model wrote around them.
    static func parse(_ reply: String) -> (edits: [PatchEdit], notes: String) {
        var edits: [PatchEdit] = []
        var notes: [String] = []
        var mode = Mode.none
        var path = ""
        var findLines: [String] = []
        var replaceLines: [String] = []

        for raw in reply.components(separatedBy: "\n") {
            var line = raw
            if line.hasSuffix("\r") { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("@@@FILE") {
                path = cleanPath(String(trimmed.dropFirst(7)))
                mode = Mode.none
                continue
            }
            if trimmed.hasPrefix("@@@NEWFILE") {
                path = cleanPath(String(trimmed.dropFirst(10)))
                replaceLines = []
                mode = Mode.newFile
                continue
            }
            if trimmed == "@@@FIND" {
                findLines = []
                mode = Mode.find
                continue
            }
            if trimmed == "@@@REPLACE" {
                replaceLines = []
                mode = Mode.replace
                continue
            }
            if trimmed == "@@@END" {
                if mode == Mode.replace && !path.isEmpty {
                    edits.append(PatchEdit(path: path, find: findLines.joined(separator: "\n"),
                                           replace: replaceLines.joined(separator: "\n"), isNewFile: false))
                } else if mode == Mode.newFile && !path.isEmpty {
                    edits.append(PatchEdit(path: path, find: "", replace: replaceLines.joined(separator: "\n"), isNewFile: true))
                }
                mode = Mode.none
                continue
            }
            switch mode {
            case .find: findLines.append(line)
            case .replace, .newFile: replaceLines.append(line)
            case .none:
                if !trimmed.isEmpty && !trimmed.hasPrefix("```") { notes.append(line) }
            }
        }
        return (edits, notes.joined(separator: "\n").trimmed)
    }

    /// Resolves "Core.swift" or "src/Core.swift" to a real path in the repo.
    static func resolve(_ raw: String, in paths: [String]) -> String? {
        if paths.contains(raw) { return raw }
        let name = (raw as NSString).lastPathComponent
        let matches = paths.filter { ($0 as NSString).lastPathComponent == name }
        if matches.count == 1 { return matches[0] }
        return nil
    }

    static func apply(_ edit: PatchEdit, to text: String) -> String? {
        if edit.find.isEmpty { return nil }
        let parts = text.components(separatedBy: edit.find)
        if parts.count == 2 { return parts[0] + edit.replace + parts[1] }
        let trimmedFind = edit.find.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFind.isEmpty && trimmedFind != edit.find {
            let again = text.components(separatedBy: trimmedFind)
            if again.count == 2 {
                return again[0] + edit.replace.trimmingCharacters(in: .whitespacesAndNewlines) + again[1]
            }
        }
        return nil
    }
}

// MARK: - Prompts

enum StudioPrompts {
    static let format = """
    Reply with edit blocks only, in exactly this format, one block per change:
    @@@FILE src/Name.swift
    @@@FIND
    (the exact existing lines to change, copied verbatim, without line numbers)
    @@@REPLACE
    (the new lines)
    @@@END
    Rules: FIND must match the file exactly and appear only once, so include enough context but keep it short. \
    Keep the original indentation. Do not rewrite unrelated code. Do not use markdown fences. \
    To create a new file write @@@NEWFILE src/Name.swift, then the complete file content, then @@@END.
    """

    static let fixSystem = "You repair compile errors in a SwiftUI iPhone app (Swift 5 language mode, iOS 16 deployment target, built with the Xcode 26 SDK). " +
        "You receive compiler errors and numbered excerpts of the files involved. " + format

    static let editSystem = "You edit a SwiftUI iPhone app (Swift 5 language mode, iOS 16 deployment target, Xcode 26 SDK). " +
        "You receive one file and an instruction. Make the smallest correct change. " +
        "You may add one or two short sentences of explanation before the blocks. " + format

    static func numbered(_ lines: [String], from start: Int, to end: Int) -> String {
        var out = ""
        var number = start
        while number <= end && number <= lines.count {
            let pad = String(repeating: " ", count: max(0, 5 - String(number).count))
            out += pad + String(number) + "| " + lines[number - 1] + "\n"
            number += 1
        }
        return out
    }
}

// MARK: - Studio home

struct StudioTool: View {
    @ObservedObject private var store = StudioStore.shared
    @ObservedObject private var deploy = DeployStore.shared
    @State private var query = ""
    @State private var showCommit = false
    @State private var showNewFile = false
    @State private var issues: [BuildIssue] = []
    @State private var issueRun = 0
    @State private var reading = false
    @State private var issueNote: String? = nil
    @State private var showFix = false

    private var shownPaths: [String] {
        let needle = query.trimmed.lowercased()
        let all = store.allPaths.filter { path in
            if let known = store.entry(path) {
                return StudioStore.isTextFile(path, size: known.size)
            }
            return true
        }
        if needle.isEmpty { return all }
        return all.filter { $0.lowercased().contains(needle) }
    }

    var body: some View {
        ToolPage(title: T("استوديو الكود", "Code studio")) {
            headerCard
            if let message = store.notice {
                NoticeView(text: message, style: store.noticeStyle)
            }
            if !store.dirtyPaths.isEmpty { changesCard }
            buildCard
            issuesCard
            filesCard
        }
        .task {
            if store.entries.isEmpty { await store.loadTree() }
        }
        .refreshable { await store.loadTree() }
        .sheet(isPresented: $showCommit) { CommitSheet() }
        .sheet(isPresented: $showNewFile) { NewFileSheet() }
        .sheet(isPresented: $showFix) {
            StudioAISheet(mode: StudioAIMode.fix(issues))
        }
    }

    // MARK: Cards

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadge(symbol: "chevron.left.forwardslash.chevron.right", size: 44, color: Palette.color(0))
                VStack(alignment: .leading, spacing: 3) {
                    Text(store.repoName)
                        .font(.subheadline.weight(.bold))
                    Text(T("الفرع: ", "Branch: ") + store.branchName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if store.loading || store.busy != nil {
                    ProgressView()
                } else {
                    MiniButton(symbol: "arrow.clockwise") {
                        Task { @MainActor in await store.loadTree() }
                    }
                }
            }
            if let busy = store.busy {
                Text(busy)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .panel()
    }

    private var changesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("تعديلات غير مرفوعة", "Pending changes"), icon: "square.and.pencil")
            Text(String(store.dirtyPaths.count) + T(" ملف", " file(s)"))
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button {
                    showCommit = true
                } label: {
                    Label(T("ارفع وابنِ", "Commit & build"), systemImage: "arrow.up.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                Button {
                    store.discardAll()
                } label: {
                    ActionChip(title: T("تجاهل الكل", "Discard all"), icon: "trash")
                }
            }
        }
        .panel()
    }

    private var buildCard: some View {
        let latest = deploy.runs.first
        return NavigationLink(value: "deploy") {
            HStack(spacing: 12) {
                Image(systemName: latest?.symbol ?? "hammer.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(latest?.tint ?? Color.secondary)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(T("آخر بناء", "Latest build"))
                        .font(.subheadline.weight(.bold))
                    Text(latest.map { "#" + String($0.run_number) + " · " + $0.statusText } ?? T("افتح للمتابعة", "Open to follow builds"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
            .glass(18)
        }
        .buttonStyle(PressStyle())
    }

    private var issuesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: T("أخطاء البناء", "Build errors"), icon: "exclamationmark.triangle.fill")
            Button {
                Task { @MainActor in await readIssues() }
            } label: {
                HStack(spacing: 8) {
                    if reading { ProgressView().scaleEffect(0.8) }
                    Text(T("اجلب أخطاء آخر بناء فاشل", "Fetch errors of the last failed build"))
                }
                .font(.subheadline.bold())
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .glass(16)
            }
            .disabled(reading)
            if let note = issueNote {
                Text(note)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(issues) { issue in
                NavigationLink(value: "studio:" + resolvedPath(issue.file) + "#" + String(issue.line)) {
                    issueRow(issue)
                }
                .buttonStyle(PressStyle())
            }
            if !issues.isEmpty {
                Button {
                    showFix = true
                } label: {
                    Label(T("أصلحها بالذكاء الاصطناعي", "Fix with AI"), systemImage: "sparkles")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
        }
        .panel()
    }

    private func issueRow(_ issue: BuildIssue) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(issue.file + ":" + String(issue.line))
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(Color.red)
            Text(issue.message)
                .font(.footnote)
                .foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .environment(\.layoutDirection, LayoutDirection.leftToRight)
    }

    private var filesCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(title: T("الملفات", "Files"), icon: "folder.fill")
                MiniButton(symbol: "plus") { showNewFile = true }
            }
            FieldBox(title: T("بحث عن ملف", "Search files"), icon: "magnifyingglass", text: $query, mono: true)
            if shownPaths.isEmpty {
                Text(T("ما في ملفات", "No files"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(shownPaths, id: \.self) { path in
                NavigationLink(value: "studio:" + path) {
                    fileRow(path)
                }
                .buttonStyle(PressStyle())
            }
        }
        .panel()
    }

    private func fileRow(_ path: String) -> some View {
        let change = store.change(path)
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        return HStack(spacing: 10) {
            Image(systemName: path.hasSuffix(".swift") ? "swift" : "doc.text")
                .foregroundStyle(.tint)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.system(size: 14, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                if !dir.isEmpty {
                    Text(dir + "/")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let mark = change {
                Image(systemName: mark.symbol)
                    .foregroundStyle(mark.tint)
            }
        }
        .padding(.vertical, 6)
        .environment(\.layoutDirection, LayoutDirection.leftToRight)
    }

    // MARK: Actions

    private func resolvedPath(_ file: String) -> String {
        if let found = store.allPaths.first(where: { ($0 as NSString).lastPathComponent == file }) { return found }
        return "src/" + file
    }

    private func readIssues() async {
        reading = true
        issueNote = nil
        defer { reading = false }
        if deploy.runs.isEmpty { await deploy.refresh() }
        guard let run = deploy.runs.first(where: { $0.status == "completed" && $0.conclusion == "failure" }) else {
            issues = []
            issueNote = T("ما في بناء فاشل حديث", "No recent failed build")
            return
        }
        let digest = await deploy.errorSummary(run)
        issueRun = run.run_number
        issues = IssueParser.parse(digest)
        if issues.isEmpty {
            issueNote = T("البناء #", "Build #") + String(run.run_number) + T(" فشل لكن ما لقيت أخطاء كود. افتح تفاصيله من «البناء والتحديث».",
                                                                              " failed but no code errors were found. Open its details in Build & update.")
        } else {
            issueNote = T("البناء #", "Build #") + String(run.run_number) + " · " + String(issues.count) + T(" خطأ", " error(s)")
        }
    }
}

// MARK: - File editor

struct StudioEditor: View {
    let path: String
    var line: Int = 0

    @ObservedObject private var store = StudioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var loaded = false
    @State private var problem: String? = nil
    @State private var controller = CodeEditorController()
    @State private var showAI = false
    @State private var showJump = false
    @State private var jumpText = ""
    @State private var confirmDelete = false

    static func from(_ id: String) -> StudioEditor {
        let rest = String(id.dropFirst(7))
        let parts = rest.components(separatedBy: "#")
        let row = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        return StudioEditor(path: parts[0], line: row)
    }

    private var name: String { return (path as NSString).lastPathComponent }

    var body: some View {
        ZStack {
            BackgroundView()
            VStack(spacing: 0) {
                if let message = problem {
                    NoticeView(text: message, style: "error")
                        .padding(12)
                }
                if loaded {
                    CodeTextView(text: $text, language: SyntaxLang.forPath(path), controller: controller)
                } else if problem == nil {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else {
                    Spacer()
                }
                if showJump { jumpBar }
                statusBar
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    controller.find()
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                Button {
                    showAI = true
                } label: {
                    Image(systemName: "sparkles")
                }
                Menu {
                    Button {
                        showJump.toggle()
                    } label: {
                        Label(T("اذهب إلى سطر", "Go to line"), systemImage: "arrow.down.to.line")
                    }
                    Button {
                        store.discard(path)
                    } label: {
                        Label(T("تجاهل تعديلاتي", "Discard my edits"), systemImage: "arrow.uturn.backward")
                    }
                    Button(role: .destructive) {
                        confirmDelete = true
                    } label: {
                        Label(T("حذف الملف", "Delete file"), systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .task { await load() }
        .onChange(of: text) { value in
            if loaded { store.setText(path, value) }
        }
        .onChange(of: store.patchTick) { _ in
            if let fresh = store.currentText(path), fresh != text { text = fresh }
        }
        .sheet(isPresented: $showAI) {
            StudioAISheet(mode: StudioAIMode.edit(path))
        }
        .confirmationDialog(T("حذف هذا الملف؟", "Delete this file?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(T("حذف", "Delete"), role: .destructive) {
                store.deleteFile(path)
                dismiss()
            }
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Text(path)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let mark = store.change(path) {
                Image(systemName: mark.symbol).foregroundStyle(mark.tint)
            }
            CaretLabel(controller: controller)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .environment(\.layoutDirection, LayoutDirection.leftToRight)
    }

    private var jumpBar: some View {
        HStack(spacing: 10) {
            TextField(T("رقم السطر", "Line number"), text: $jumpText)
                .keyboardType(.numberPad)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glass(14)
            Button(T("اذهب", "Go")) {
                if let number = Int(jumpText.trimmed) {
                    controller.jump(toLine: number)
                    showJump = false
                    jumpText = ""
                }
            }
            .font(.subheadline.bold())
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func load() async {
        if loaded { return }
        do {
            let value = try await store.content(of: path)
            text = value
            loaded = true
            if line > 0 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                controller.jump(toLine: line)
            }
        } catch {
            problem = error.localizedDescription
        }
    }
}

// MARK: - Commit

struct CommitSheet: View {
    @ObservedObject private var store = StudioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var message = "Update from Darkman Hub"
    @State private var working = false

    var body: some View {
        SheetPage(title: T("رفع التعديلات", "Commit changes")) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: T("الملفات", "Files"), icon: "doc.on.doc")
                ForEach(store.dirtyPaths, id: \.self) { path in
                    HStack(spacing: 8) {
                        if let mark = store.change(path) {
                            Image(systemName: mark.symbol).foregroundStyle(mark.tint)
                        }
                        Text(path)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .environment(\.layoutDirection, LayoutDirection.leftToRight)
                }
            }
            .panel()
            VStack(alignment: .leading, spacing: 12) {
                FieldBox(title: T("رسالة الرفع", "Commit message"), icon: "text.bubble", text: $message)
                if !store.conflicts.isEmpty {
                    NoticeView(text: T("تغيّرت هذه الملفات في الريبو:\n", "These files changed in the repo:\n") + store.conflicts.joined(separator: "\n"),
                               style: "warning")
                }
                Button {
                    run(force: false)
                } label: {
                    HStack(spacing: 8) {
                        if working { ProgressView().tint(.white) }
                        Label(T("ارفع وابنِ", "Commit & build"), systemImage: "arrow.up.circle.fill")
                    }
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(working || message.trimmed.isEmpty)
                if !store.conflicts.isEmpty {
                    Button {
                        run(force: true)
                    } label: {
                        ActionChip(title: T("ارفع بالقوة (يستبدل نسخة الريبو)", "Commit anyway (overwrites the repo version)"), icon: "exclamationmark.arrow.triangle.2.circlepath")
                    }
                    .disabled(working)
                }
                if let note = store.notice, store.conflicts.isEmpty {
                    NoticeView(text: note, style: store.noticeStyle)
                }
            }
            .panel()
        }
    }

    private func run(force: Bool) {
        working = true
        Task { @MainActor in
            let ok = await store.commit(message: message.trimmed, force: force)
            working = false
            if ok { dismiss() }
        }
    }
}

// MARK: - New file

struct NewFileSheet: View {
    @ObservedObject private var store = StudioStore.shared
    @State private var path = "src/NewFeature.swift"

    private var valid: Bool {
        let clean = path.trimmed
        if clean.isEmpty || clean.contains(" ") || clean.hasPrefix("/") || clean.contains("..") { return false }
        return store.entry(clean) == nil && store.edits[clean] == nil
    }

    var body: some View {
        SheetPage(title: T("ملف جديد", "New file"),
                  saveTitle: T("إنشاء", "Create"),
                  canSave: valid,
                  onSave: {
                      let clean = path.trimmed
                      let body = clean.hasSuffix(".swift") ? "import SwiftUI\n\n" : ""
                      store.addFile(clean, text: body)
                  }) {
            VStack(alignment: .leading, spacing: 10) {
                FieldBox(title: T("مسار الملف", "File path"), icon: "doc.badge.plus", text: $path, mono: true)
                Text(T("ملفات src/*.swift تدخل البناء تلقائياً.", "Files in src/*.swift are compiled automatically."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .panel()
        }
    }
}

// MARK: - AI assistant for the studio

enum StudioAIMode {
    case fix([BuildIssue])
    case edit(String)
}

struct StudioAISheet: View {
    let mode: StudioAIMode
    @ObservedObject private var store = StudioStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var instruction = ""
    @State private var busy = false
    @State private var progress = 0
    @State private var problem: String? = nil
    @State private var notes = ""
    @State private var edits: [PatchEdit] = []
    @State private var finished = false
    @State private var showSettings = false

    private var title: String {
        switch mode {
        case .fix: return T("إصلاح الأخطاء بالذكاء", "Fix errors with AI")
        case .edit: return T("تعديل بالذكاء", "Edit with AI")
        }
    }

    private var isEdit: Bool {
        if case StudioAIMode.edit = mode { return true }
        return false
    }

    var body: some View {
        SheetPage(title: title) {
            introCard
            if let message = problem {
                NoticeView(text: message, style: "error")
            }
            if busy {
                HStack(spacing: 10) {
                    ProgressView()
                    Text(T("جاري الكتابة… ", "Writing… ") + String(progress) + T(" حرف", " chars"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .glass(18)
            }
            if !notes.isEmpty {
                AIAnswerCard(title: T("ملاحظة الذكاء", "AI note"), text: notes)
            }
            if finished { resultCard }
        }
        .sheet(isPresented: $showSettings) { AISettingsSheet() }
    }

    private var introCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(title: AIEngine.label, icon: "sparkles")
                MiniButton(symbol: "slider.horizontal.3") { showSettings = true }
            }
            if AIEngine.provider == AIProvider.device {
                NoticeView(text: T("النموذج على الجهاز ضعيف في تعديل الكود. الأفضل Claude.", "The on-device model is weak at editing code. Claude works much better."),
                           style: "warning")
            }
            if let reason = AIEngine.problem {
                NoticeView(text: reason, style: "warning")
            }
            if isEdit {
                FieldBox(title: T("شنو تبي تعدّل؟", "What should change?"), icon: "wand.and.stars", text: $instruction, multiline: true)
            } else {
                Text(T("بيقرأ الأخطاء مع الأسطر المحيطة بها ويقترح تعديلات. ما يتطبق شيء إلا بعد موافقتك.",
                       "It reads the errors with the surrounding lines and proposes edits. Nothing is applied until you approve."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button {
                Task { @MainActor in await start() }
            } label: {
                Label(isEdit ? T("اقترح التعديل", "Propose the edit") : T("اقترح الإصلاح", "Propose a fix"), systemImage: "sparkles")
            }
            .buttonStyle(PrimaryButtonStyle(compact: true))
            .disabled(busy || AIEngine.problem != nil || (isEdit && instruction.trimmed.isEmpty))
        }
        .panel()
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(title: T("التعديلات المقترحة", "Proposed edits"), icon: "list.bullet.rectangle")
            if edits.isEmpty {
                Text(T("ما طلع تعديل قابل للتطبيق.", "No applicable edit came back."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(0..<edits.count, id: \.self) { index in
                editRow(index)
            }
            if !edits.isEmpty {
                Button {
                    applyAll()
                } label: {
                    Label(T("طبّق المحدد على نسختي", "Apply selected to my copy"), systemImage: "checkmark.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
                .disabled(!edits.contains(where: { $0.enabled && $0.problem == nil }))
            }
        }
        .panel()
    }

    private func editRow(_ index: Int) -> some View {
        let edit = edits[index]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding<Bool>(
                    get: { edits[index].enabled },
                    set: { value in edits[index].enabled = value }))
                    .labelsHidden()
                    .disabled(edit.problem != nil)
                Text(edit.path + (edit.isNewFile ? "  (new)" : ""))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            if let issue = edit.problem {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            }
            if !edit.find.isEmpty {
                diffBox(String(edit.find.prefix(700)), tint: Color.red, mark: "−")
            }
            diffBox(String(edit.replace.prefix(900)), tint: Color.green, mark: "+")
        }
        .padding(10)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func diffBox(_ code: String, tint: Color, mark: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(mark)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(tint)
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: true)
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .environment(\.layoutDirection, LayoutDirection.leftToRight)
    }

    // MARK: Running

    private func prompt() async throws -> (system: String, user: String) {
        switch mode {
        case .edit(let path):
            let text = try await store.content(of: path)
            if text.utf8.count > 90_000 {
                throw GHError(message: T("الملف كبير على الذكاء. جرّب ملفاً أصغر.", "The file is too large for the AI. Try a smaller file."))
            }
            let user = "FILE " + path + "\n" + StudioPrompts.numbered(text.components(separatedBy: "\n"), from: 1, to: 100_000) +
                "\nINSTRUCTION:\n" + instruction.trimmed
            return (StudioPrompts.editSystem, user)
        case .fix(let list):
            var user = "COMPILER ERRORS:\n"
            var wanted: [String: [Int]] = [:]
            for issue in list.prefix(12) {
                user += issue.file + ":" + String(issue.line) + ":" + String(issue.column) + " error: " + issue.message + "\n"
                var lines = wanted[issue.file] ?? []
                lines.append(issue.line)
                wanted[issue.file] = lines
            }
            user += "\nFILE EXCERPTS (line numbers are only for reference):\n"
            for (file, rows) in wanted.sorted(by: { $0.key < $1.key }) {
                guard let path = PatchParser.resolve(file, in: store.allPaths) else { continue }
                let text = try await store.content(of: path)
                let all = text.components(separatedBy: "\n")
                user += "\nFILE " + path + "\n"
                if all.count <= 220 {
                    user += StudioPrompts.numbered(all, from: 1, to: all.count)
                } else {
                    var ranges: [(Int, Int)] = []
                    for row in rows.sorted() {
                        let low = max(1, row - 25)
                        let high = min(all.count, row + 25)
                        if let last = ranges.last, low <= last.1 + 1 {
                            ranges[ranges.count - 1] = (last.0, max(last.1, high))
                        } else {
                            ranges.append((low, high))
                        }
                    }
                    for range in ranges {
                        user += StudioPrompts.numbered(all, from: range.0, to: range.1) + "   ...\n"
                    }
                }
            }
            return (StudioPrompts.fixSystem, user)
        }
    }

    private func start() async {
        problem = nil
        notes = ""
        edits = []
        finished = false
        progress = 0
        busy = true
        defer { busy = false }
        do {
            let built = try await prompt()
            let reply = try await AIEngine.run(system: built.system, prompt: built.user, maxTokens: 6000, onPartial: { partial in
                progress = partial.count
            })
            let parsed = PatchParser.parse(reply)
            notes = parsed.notes
            var list = parsed.edits
            let paths = store.allPaths
            var working: [String: String] = [:]
            for index in 0..<list.count {
                if list[index].isNewFile {
                    if paths.contains(list[index].path) {
                        list[index].problem = T("الملف موجود أصلاً", "The file already exists")
                        list[index].enabled = false
                    }
                    continue
                }
                guard let real = PatchParser.resolve(list[index].path, in: paths) else {
                    list[index].problem = T("ما لقيت هذا الملف", "File not found")
                    list[index].enabled = false
                    continue
                }
                list[index].path = real
                var base = working[real]
                if base == nil { base = try await store.content(of: real) }
                if let result = PatchParser.apply(list[index], to: base ?? "") {
                    working[real] = result
                } else {
                    list[index].problem = T("النص القديم ما تطابق مع الملف (أو يتكرر)", "The old text did not match the file (or appears twice)")
                    list[index].enabled = false
                }
            }
            edits = list
            finished = true
        } catch {
            problem = error.localizedDescription
        }
    }

    private func applyAll() {
        var working: [String: String] = [:]
        var applied = 0
        for edit in edits where edit.enabled && edit.problem == nil {
            if edit.isNewFile {
                store.addFile(edit.path, text: edit.replace + "\n")
                store.applyExternal(edit.path, edit.replace + "\n")
                applied += 1
                continue
            }
            let base = working[edit.path] ?? store.currentText(edit.path) ?? ""
            if let result = PatchParser.apply(edit, to: base) {
                working[edit.path] = result
                applied += 1
            }
        }
        for (path, text) in working {
            store.applyExternal(path, text)
        }
        Haptics.success()
        store.say(T("طُبّق ", "Applied ") + String(applied) + T(" تعديل على نسختك. ارفعها لتبدأ البناء.", " edit(s) to your copy. Commit them to start a build."), "success")
        dismiss()
    }
}
