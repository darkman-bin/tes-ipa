import SwiftUI
import UIKit

// MARK: - Model and store

struct Snippet: Codable, Identifiable {
    var id = UUID()
    var title: String
    var language: String
    var code: String
    var tags: String
    var updated: Date
}

enum SnippetLanguages {
    static let all = ["Swift", "JavaScript", "Python", "Bash", "Git", "SQL", "JSON", "HTML", "CSS", "Other"]
}

@MainActor
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()

    @Published var items: [Snippet] = []

    private init() {
        load()
        if items.isEmpty && !Prefs.bool("snippets.seeded", false) {
            items = SnippetStore.seeds()
            UserDefaults.standard.set(true, forKey: "snippets.seeded")
            save()
        }
    }

    private static func fileURL() -> URL? {
        let fm = FileManager.default
        guard let base = try? fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true) else { return nil }
        return base.appendingPathComponent("snippets.json")
    }

    private func load() {
        guard let url = SnippetStore.fileURL(), let data = try? Data(contentsOf: url) else { return }
        if let decoded = try? JSONDecoder().decode([Snippet].self, from: data) {
            items = decoded
        }
    }

    private func save() {
        guard let url = SnippetStore.fileURL() else { return }
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func item(_ id: UUID) -> Snippet? {
        return items.first(where: { $0.id == id })
    }

    func upsert(_ snippet: Snippet) {
        var copy = snippet
        copy.updated = Date()
        if let index = items.firstIndex(where: { $0.id == snippet.id }) {
            items[index] = copy
        } else {
            items.insert(copy, at: 0)
        }
        save()
    }

    func delete(_ id: UUID) {
        items.removeAll(where: { $0.id == id })
        save()
    }

    // MARK: Starter snippets

    private static func make(_ title: String, _ language: String, _ tags: String, _ code: String) -> Snippet {
        return Snippet(title: title, language: language, code: code, tags: tags, updated: Date())
    }

    static func seeds() -> [Snippet] {
        var list: [Snippet] = []
        list.append(make("URLSession async GET", "Swift", "network api", """
        func load<Model: Decodable>(_ url: URL, as type: Model.Type) async throws -> Model {
            let (data, response) = try await URLSession.shared.data(from: url)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw URLError(.badServerResponse)
            }
            return try JSONDecoder().decode(type, from: data)
        }
        """))
        list.append(make("fetch JSON (async/await)", "JavaScript", "network api", """
        (async () => {
          const res = await fetch('https://api.github.com/zen');
          console.log(res.status, await res.text());
        })();
        """))
        list.append(make("Array helpers", "JavaScript", "array map filter", """
        const items = [3, 1, 4, 1, 5, 9];
        console.log(items.filter(n => n > 2));
        console.log(items.map(n => n * 2));
        console.log(items.reduce((sum, n) => sum + n, 0));
        console.log([...new Set(items)].sort((a, b) => a - b));
        """))
        list.append(make("requests GET/POST", "Python", "network api", """
        import requests

        r = requests.get("https://api.github.com/zen", timeout=10)
        print(r.status_code, r.text)

        r = requests.post("https://httpbin.org/post", json={"name": "Ali"}, timeout=10)
        print(r.json())
        """))
        list.append(make("curl POST JSON", "Bash", "network api", """
        curl -X POST "https://httpbin.org/post" \\
          -H "Content-Type: application/json" \\
          -d '{"name":"Ali","age":30}'
        """))
        list.append(make("Git daily commands", "Git", "git cheatsheet", """
        git status
        git add -A
        git commit -m "message"
        git pull --rebase
        git push
        git log --oneline -10
        git stash && git stash pop
        git restore --staged <file>
        git checkout -b feature/name
        """))
        list.append(make("SQL join + group", "SQL", "database", """
        SELECT c.name, COUNT(o.id) AS orders, SUM(o.total) AS revenue
        FROM customers c
        JOIN orders o ON o.customer_id = c.id
        WHERE o.created_at >= '2026-01-01'
        GROUP BY c.name
        HAVING COUNT(o.id) > 1
        ORDER BY revenue DESC;
        """))
        list.append(make("Dockerfile for Node", "Bash", "docker node", """
        FROM node:20-alpine
        WORKDIR /app
        COPY package*.json ./
        RUN npm ci --omit=dev
        COPY . .
        EXPOSE 3000
        CMD ["node", "index.js"]
        """))
        list.append(make("Flexbox center", "CSS", "layout", """
        .center {
          display: flex;
          align-items: center;
          justify-content: center;
          min-height: 100vh;
        }
        """))
        list.append(make("Workflow dispatch (GitHub Actions)", "Other", "github actions", """
        name: Build
        on:
          push:
          workflow_dispatch:
        jobs:
          build:
            runs-on: macos-latest
            steps:
              - uses: actions/checkout@v4
              - run: echo "hello"
        """))
        return list
    }
}

// MARK: - List screen

struct SnippetsTool: View {
    @ObservedObject private var store = SnippetStore.shared
    @State private var query = ""
    @State private var language = "All"
    @State private var editing: Snippet? = nil

    private var languages: [String] {
        return ["All"] + SnippetLanguages.all
    }

    private var filtered: [Snippet] {
        let needle = query.trimmed.lowercased()
        let list = store.items.filter { (item: Snippet) -> Bool in
            if language != "All" && item.language != language { return false }
            if needle.isEmpty { return true }
            let haystack = (item.title + " " + item.tags + " " + item.language + " " + item.code).lowercased()
            return haystack.contains(needle)
        }
        return list.sorted { $0.updated > $1.updated }
    }

    var body: some View {
        ToolPage(title: T("مكتبة المقتطفات", "Snippets")) {
            VStack(spacing: 10) {
                FieldBox(title: T("بحث", "Search"), icon: "magnifyingglass", text: $query)
                MenuPicker(title: T("اللغة", "Language"), options: languages,
                           label: { (value: String) -> String in
                               if value == "All" { return T("الكل", "All") }
                               return value
                           },
                           selection: $language)
                Button {
                    editing = Snippet(title: "", language: "Swift", code: "", tags: "", updated: Date())
                } label: {
                    Label(T("مقتطف جديد", "New snippet"), systemImage: "plus.circle.fill")
                }
                .buttonStyle(PrimaryButtonStyle(compact: true))
            }
            .panel()
            if filtered.isEmpty {
                EmptyState(icon: "curlybraces.square", title: T("ما في مقتطفات", "No snippets"),
                           text: T("أضف مقتطفاً جديداً أو غيّر البحث", "Add a snippet or change the search"))
            } else {
                VStack(spacing: 10) {
                    ForEach(filtered) { item in
                        NavigationLink(value: "snip:" + item.id.uuidString) {
                            SnippetRow(item: item)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
            }
        }
        .sheet(item: $editing) { item in
            SnippetEditor(item: item)
        }
    }
}

struct SnippetRow: View {
    let item: Snippet

    private var preview: String {
        let lines = item.code.components(separatedBy: "\n")
        return lines.prefix(3).joined(separator: "\n")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(item.title.isEmpty ? "—" : item.title)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(item.language)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.18), in: Capsule())
            }
            Text(preview)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.layoutDirection, LayoutDirection.leftToRight)
        }
        .padding(14)
        .glass(18)
    }
}

// MARK: - Detail

struct SnippetDetail: View {
    let snippetID: UUID
    @ObservedObject private var store = SnippetStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var editing: Snippet? = nil
    @State private var confirmDelete = false
    @State private var copied = false

    var body: some View {
        ToolPage(title: T("مقتطف", "Snippet")) {
            if let item = store.item(snippetID) {
                header(item)
                CodeResultCard(title: item.language, text: item.code, icon: "chevron.left.forwardslash.chevron.right")
                actions(item)
            } else {
                EmptyState(icon: "questionmark.folder", title: T("غير موجود", "Not found"),
                           text: T("ربما انحذف هذا المقتطف", "This snippet may have been deleted"))
            }
        }
        .sheet(item: $editing) { item in
            SnippetEditor(item: item)
        }
        .confirmationDialog(T("حذف المقتطف؟", "Delete this snippet?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(T("حذف", "Delete"), role: .destructive) {
                store.delete(snippetID)
                dismiss()
            }
        }
    }

    private func header(_ item: Snippet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title.isEmpty ? "—" : item.title)
                .font(.title3.weight(.bold))
            if !item.tags.trimmed.isEmpty {
                Text(item.tags)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .panel()
    }

    private func actions(_ item: Snippet) -> some View {
        VStack(spacing: 10) {
            if item.language == "JavaScript" {
                NavigationLink(value: "jsplay") {
                    Label(T("شغّله في الملعب", "Run in playground"), systemImage: "play.fill")
                        .font(.headline.bold())
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .tintFill(Capsule())
                }
                .buttonStyle(PressStyle())
                .simultaneousGesture(TapGesture().onEnded {
                    UserDefaults.standard.set(item.code, forKey: "js.draft")
                })
            }
            HStack(spacing: 10) {
                Button {
                    editing = item
                } label: {
                    ActionChip(title: T("تعديل", "Edit"), icon: "pencil")
                }
                Button {
                    var copy = item
                    copy.id = UUID()
                    copy.title = item.title + " " + T("(نسخة)", "(copy)")
                    store.upsert(copy)
                    Haptics.success()
                } label: {
                    ActionChip(title: T("تكرار", "Duplicate"), icon: "plus.square.on.square")
                }
            }
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Text(T("حذف المقتطف", "Delete snippet"))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
        }
    }
}

// MARK: - Editor

struct SnippetEditor: View {
    @State private var draft: Snippet
    @ObservedObject private var store = SnippetStore.shared

    init(item: Snippet) {
        _draft = State(initialValue: item)
    }

    var body: some View {
        SheetPage(title: draft.title.isEmpty ? T("مقتطف جديد", "New snippet") : T("تعديل المقتطف", "Edit snippet"),
                  saveTitle: T("حفظ", "Save"),
                  canSave: !draft.title.trimmed.isEmpty && !draft.code.trimmed.isEmpty,
                  onSave: { store.upsert(draft) }) {
            VStack(spacing: 12) {
                FieldBox(title: T("العنوان", "Title"), icon: "textformat", text: $draft.title)
                MenuPicker(title: T("اللغة", "Language"), options: SnippetLanguages.all,
                           label: { (value: String) -> String in value },
                           selection: $draft.language)
                FieldBox(title: T("وسوم (اختياري)", "Tags (optional)"), icon: "tag.fill", text: $draft.tags)
            }
            .panel()
            CodeEditorBox(title: T("الكود", "Code"), text: $draft.code, minHeight: 280)
                .panel()
        }
    }
}
