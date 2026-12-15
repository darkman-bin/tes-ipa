import SwiftUI
import UIKit

// MARK: - List of APIs

struct APIsScreen: View {
    @EnvironmentObject private var store: APIStore
    @ObservedObject private var nav = AppNav.shared
    @State private var editing: APIDef? = nil
    @State private var showTemplates = false
    @State private var showImport = false
    @State private var showHistory = false

    var body: some View {
        NavigationStack(path: $nav.apisPath) {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 16) {
                        ScreenHeader(title: T("الـAPIs", "APIs"),
                                     subtitle: T("أنشئ أدواتك بنفسك بدون برمجة", "Build your own tools, no coding"),
                                     icon: "curlybraces")
                        actions
                        if store.items.isEmpty {
                            EmptyState(icon: "curlybraces.square",
                                       title: T("لا توجد أدوات بعد", "No tools yet"),
                                       text: T("أضف API جديداً أو ابدأ من الأمثلة الجاهزة",
                                               "Add a new API or start from the ready examples"))
                                .glass(24)
                        } else {
                            ForEach(store.sortedItems) { api in
                                row(api)
                            }
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { id in
                destination(id)
            }
        }
        .sheet(item: $editing) { api in
            APIEditor(initial: api) { saved in store.upsert(saved) }
        }
        .sheet(isPresented: $showTemplates) {
            TemplatesSheet { picked in
                store.add(copyOf: picked)
                showTemplates = false
            }
        }
        .sheet(isPresented: $showImport) {
            ImportSheet()
        }
        .sheet(isPresented: $showHistory) {
            HistorySheet()
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            Button {
                Haptics.tap()
                editing = APIDef()
            } label: {
                Label(T("إضافة API جديد", "Add new API"), systemImage: "plus")
            }
            .buttonStyle(PrimaryButtonStyle())
            HStack(spacing: 10) {
                Button { showTemplates = true } label: {
                    ActionChip(title: T("أمثلة", "Examples"), icon: "square.stack.3d.up.fill")
                }
                Button { showImport = true } label: {
                    ActionChip(title: T("استيراد", "Import"), icon: "square.and.arrow.down")
                }
                Button { showHistory = true } label: {
                    ActionChip(title: T("السجل", "History"), icon: "clock.arrow.circlepath")
                }
            }
        }
    }

    @ViewBuilder
    private func destination(_ id: UUID) -> some View {
        if let api = store.items.first(where: { $0.id == id }) {
            RunScreen(api: api)
        } else {
            EmptyView()
        }
    }

    private func row(_ api: APIDef) -> some View {
        NavigationLink(value: api.id) {
            APIRow(api: api, showChevron: true, favorite: store.isFavorite(api))
        }
        .buttonStyle(PressStyle())
        .contextMenu {
            Button { store.toggleFavorite(api) } label: {
                Label(store.isFavorite(api) ? T("إزالة من المفضلة", "Remove favorite") : T("إضافة للمفضلة", "Add to favorites"),
                      systemImage: store.isFavorite(api) ? "star.slash" : "star")
            }
            Button { editing = api } label: {
                Label(T("تعديل", "Edit"), systemImage: "pencil")
            }
            Button { store.duplicate(api) } label: {
                Label(T("نسخ", "Duplicate"), systemImage: "plus.square.on.square")
            }
            ShareLink(item: store.exportText([api])) {
                Label(T("تصدير", "Export"), systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) { store.delete(api) } label: {
                Label(T("حذف", "Delete"), systemImage: "trash")
            }
        }
    }
}

struct APIRow: View {
    let api: APIDef
    var showChevron = true
    var favorite = false

    private var host: String {
        return URLComponents(string: api.url)?.host ?? api.url
    }

    var body: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: api.icon, size: 48, color: Palette.color(api.colorIndex))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(api.name.isEmpty ? T("بدون اسم", "Untitled") : api.name)
                        .font(.headline)
                        .lineLimit(1)
                    if favorite {
                        Image(systemName: "star.fill")
                            .font(.caption)
                            .foregroundStyle(Color.yellow)
                    }
                }
                HStack(spacing: 6) {
                    Text(api.method)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.1), in: Capsule())
                    Text(host)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 10) {
                    Label("\(api.fields.count)", systemImage: "square.and.pencil")
                    Label("\(api.rules.count)", systemImage: "arrow.triangle.branch")
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if showChevron {
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(22)
    }
}

struct TemplatesSheet: View {
    let onPick: (APIDef) -> Void
    private let items: [APIDef] = Templates.all()

    var body: some View {
        SheetPage(title: T("أمثلة جاهزة", "Ready examples")) {
            Text(T("اضغط على مثال لإضافته إلى أدواتك ثم عدّله كما تريد",
                   "Tap an example to add it, then edit it any way you like"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForEach(items) { api in
                Button { onPick(api) } label: {
                    APIRow(api: api, showChevron: false)
                }
                .buttonStyle(PressStyle())
            }
        }
    }
}

struct ImportSheet: View {
    var prefill: String = ""
    @EnvironmentObject private var store: APIStore
    @State private var text = ""
    @State private var message: String? = nil
    @State private var style = "info"

    var body: some View {
        SheetPage(title: T("استيراد APIs", "Import APIs")) {
            Text(T("الصق نص JSON الذي صدّرته من التطبيق، أو الصق أمر cURL كاملاً وسيتحول إلى API",
                   "Paste the JSON you exported from the app, or paste a full cURL command and it becomes an API"))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            FieldBox(title: "JSON / cURL", icon: "curlybraces", text: $text, multiline: true, mono: true)
                .panel()
            PasteButton(payloadType: String.self) { items in
                if let value = items.first { text = value }
            }
            Button {
                importNow()
            } label: {
                Label(T("استيراد", "Import"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(text.trimmed.isEmpty)
            if let message = message {
                NoticeView(text: message, style: style)
            }
        }
        .onAppear {
            if text.isEmpty && !prefill.isEmpty { text = prefill }
        }
    }

    private func importNow() {
        if CurlParser.isCurl(text) {
            if let api = CurlParser.parse(text) {
                store.add(copyOf: api)
                message = T("تم إنشاء API من cURL: ", "Created an API from cURL: ") + api.name
                style = "success"
                Haptics.success()
            } else {
                message = T("تعذر فهم أمر cURL. تأكد أن فيه رابطاً صحيحاً", "Could not read the cURL command. Make sure it has a valid URL")
                style = "error"
                Haptics.error()
            }
            return
        }
        let count = store.importText(text)
        if count > 0 {
            message = T("تم استيراد ", "Imported ") + String(count)
            style = "success"
            Haptics.success()
        } else {
            message = T("النص غير صالح", "The text is not valid")
            style = "error"
            Haptics.error()
        }
    }
}

// MARK: - Running an API

struct RunScreen: View {
    let api: APIDef
    @EnvironmentObject private var store: APIStore

    var body: some View {
        ToolPage(title: api.name.isEmpty ? "API" : api.name) {
            RunContent(api: api)
        }
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    store.toggleFavorite(api)
                    Haptics.select()
                } label: {
                    Image(systemName: store.isFavorite(api) ? "star.fill" : "star")
                }
            }
        }
    }
}

struct RunContent: View {
    let api: APIDef
    @StateObject private var runner = APIRunner()
    @State private var values: [String: String] = [:]
    @State private var loaded = false

    private var visibleFields: [APIField] {
        return api.fields.filter { RequestBuilder.isVisible($0, values) }
    }

    var body: some View {
        VStack(spacing: 16) {
            header
            if !visibleFields.isEmpty { form }
            runButton
            if runner.loading {
                SpinnerRing().frame(maxWidth: .infinity).padding(20)
            }
            if let outcome = runner.outcome {
                OutcomeView(outcome: outcome)
            }
        }
        .onAppear { loadValues() }
    }

    private var header: some View {
        HStack(spacing: 14) {
            IconBadge(symbol: api.icon, size: 54, color: Palette.color(api.colorIndex))
            VStack(alignment: .leading, spacing: 4) {
                Text(api.name.isEmpty ? "API" : api.name)
                    .font(.title3.weight(.bold))
                if !api.note.isEmpty {
                    Text(api.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .panel()
    }

    private var form: some View {
        VStack(spacing: 14) {
            ForEach(visibleFields) { field in
                FieldInput(field: field, text: binding(field))
            }
        }
        .panel()
    }

    private var runButton: some View {
        Button {
            hideKeyboard()
            Haptics.tap()
            saveValues()
            Task { await runner.run(api, values: values) }
        } label: {
            Label(runner.loading ? T("جاري التنفيذ...", "Running...") : T("تشغيل", "Run"),
                  systemImage: "play.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .disabled(runner.loading)
    }

    private func binding(_ field: APIField) -> Binding<String> {
        return Binding<String>(
            get: { values[field.key] ?? "" },
            set: { values[field.key] = $0 }
        )
    }

    private func loadValues() {
        if loaded { return }
        loaded = true
        let remember = Prefs.bool("remember", true)
        let stored = remember ? UserDefaults.standard.dictionary(forKey: "vals." + api.id.uuidString) : nil
        let saved: [String: String] = (stored as? [String: String]) ?? [:]
        var result: [String: String] = [:]
        for field in api.fields {
            var value = saved[field.key] ?? field.defaultValue
            if field.kind == "choice" {
                let options = Meta.choices(field)
                if !options.contains(value) { value = options.first ?? "" }
            }
            if field.kind == "toggle" && value.isEmpty { value = "false" }
            result[field.key] = value
        }
        values = result
    }

    private func saveValues() {
        if !Prefs.bool("remember", true) { return }
        var keep: [String: String] = [:]
        for field in api.fields where field.kind != "secret" {
            keep[field.key] = values[field.key] ?? ""
        }
        UserDefaults.standard.set(keep, forKey: "vals." + api.id.uuidString)
    }
}

struct FieldInput: View {
    let field: APIField
    @Binding var text: String

    private var title: String {
        return field.label.isEmpty ? field.key : field.label
    }

    var body: some View {
        switch field.kind {
        case "multiline":
            FieldBox(title: title, icon: Meta.kindIcon(field.kind), text: $text,
                     placeholder: field.placeholder, multiline: true)
        case "number":
            FieldBox(title: title, icon: Meta.kindIcon(field.kind), text: $text,
                     placeholder: field.placeholder, number: true)
        case "url":
            FieldBox(title: title, icon: Meta.kindIcon(field.kind), text: $text,
                     placeholder: field.placeholder, link: true)
        case "secret":
            FieldBox(title: title, icon: Meta.kindIcon(field.kind), text: $text,
                     placeholder: field.placeholder, secure: true)
        case "choice":
            choice
        case "toggle":
            toggle
        default:
            FieldBox(title: title, icon: Meta.kindIcon(field.kind), text: $text,
                     placeholder: field.placeholder)
        }
    }

    private var choice: some View {
        let options = Meta.choices(field)
        return HStack {
            Label(title, systemImage: Meta.kindIcon(field.kind))
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Picker(title, selection: $text) {
                ForEach(options, id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .pickerStyle(.menu)
        }
        .padding(14)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var toggle: some View {
        let isOn = Binding<Bool>(
            get: { text == "true" },
            set: { text = $0 ? "true" : "false" }
        )
        return Toggle(isOn: isOn) {
            Label(title, systemImage: Meta.kindIcon(field.kind))
                .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

// MARK: - Result

struct OutcomeView: View {
    let outcome: Outcome
    @AppStorage("details") private var autoDetails = false
    @State private var showDetails = false
    @State private var note: String? = nil
    @State private var noteStyle = "info"

    var body: some View {
        VStack(spacing: 14) {
            if !outcome.ruleName.isEmpty && outcome.kind != "error" {
                Label(outcome.ruleName, systemImage: "arrow.triangle.branch")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            content
            if let note = note {
                NoticeView(text: note, style: noteStyle)
            }
            if let net = outcome.net {
                details(net)
            }
        }
        .onAppear { showDetails = autoDetails }
    }

    @ViewBuilder
    private var content: some View {
        switch outcome.kind {
        case "image":
            imageBlock
        case "link":
            linkBlock
        case "json":
            jsonBlock
        case "error":
            NoticeView(text: outcome.text, style: outcome.style)
        default:
            textBlock
        }
    }

    @ViewBuilder
    private var imageBlock: some View {
        if let image = outcome.image {
            VStack(spacing: 12) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                ImageActions(image: image) { text, style in
                    note = text
                    noteStyle = style
                }
            }
            .padding(12)
            .glass(26)
        }
    }

    private var textBlock: some View {
        VStack(spacing: 12) {
            if outcome.style == "info" {
                Text(outcome.text)
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .panel()
            } else {
                NoticeView(text: outcome.text, style: outcome.style)
            }
            textActions
        }
    }

    private var jsonBlock: some View {
        VStack(spacing: 12) {
            Text(outcome.text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel()
            textActions
        }
    }

    private var linkBlock: some View {
        VStack(spacing: 12) {
            Text(outcome.text)
                .font(.footnote)
                .textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .panel()
            if let url = URL(string: outcome.text.trimmed) {
                Link(destination: url) {
                    ActionChip(title: T("فتح الرابط", "Open link"), icon: "arrow.up.right.square.fill")
                }
            }
            textActions
        }
    }

    private var textActions: some View {
        HStack(spacing: 10) {
            Button {
                UIPasteboard.general.string = outcome.text
                Haptics.success()
                note = T("تم النسخ", "Copied")
                noteStyle = "success"
            } label: {
                ActionChip(title: T("نسخ", "Copy"), icon: "doc.on.doc.fill")
            }
            ShareLink(item: outcome.text) {
                ActionChip(title: T("مشاركة", "Share"), icon: "square.and.arrow.up.fill")
            }
        }
    }

    private func details(_ net: NetResult) -> some View {
        let size = ByteCountFormatter.string(fromByteCount: Int64(net.data.count), countStyle: .file)
        let millis = String(format: "%.0f ms", net.seconds * 1000)
        let raw = String((net.text ?? "").prefix(3000))
        return DisclosureGroup(isExpanded: $showDetails) {
            VStack(alignment: .leading, spacing: 8) {
                detailRow("HTTP", String(net.status))
                detailRow(T("الزمن", "Time"), millis)
                detailRow(T("النوع", "Type"), net.mime.isEmpty ? "-" : net.mime)
                detailRow(T("الحجم", "Size"), size)
                detailRow("URL", net.url)
                if !raw.isEmpty {
                    Text(raw)
                        .font(.system(.caption2, design: .monospaced))
                        .textSelection(.enabled)
                        .environment(\.layoutDirection, .leftToRight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(.top, 8)
        } label: {
            Label(T("تفاصيل الاستجابة", "Response details"), systemImage: "waveform.path.ecg")
                .font(.subheadline.weight(.semibold))
        }
        .padding(14)
        .glass(20)
    }

    private func detailRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Editor pieces

struct EditorCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionLabel(title: title, icon: icon)
            content
        }
        .panel()
    }
}

struct MiniButton: View {
    let symbol: String
    var color: Color = Color.secondary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(PressStyle())
    }
}

struct MiniField: View {
    let hint: String
    @Binding var text: String

    var body: some View {
        TextField(hint, text: $text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .font(.system(.subheadline, design: .monospaced))
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

struct KVEditor: View {
    let title: String
    let icon: String
    let keyHint: String
    let valueHint: String
    @Binding var items: [KV]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title: title, icon: icon)
            ForEach($items) { $item in
                HStack(spacing: 8) {
                    MiniField(hint: keyHint, text: $item.key)
                    MiniField(hint: valueHint, text: $item.value)
                    MiniButton(symbol: "minus", color: Color.red) {
                        let removeID = item.id
                        items.removeAll { $0.id == removeID }
                    }
                }
            }
            Button {
                items.append(KV())
            } label: {
                Label(T("إضافة", "Add"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(SoftButtonStyle())
        }
    }
}

// MARK: - API editor

struct APIEditor: View {
    @State private var draft: APIDef
    @State private var editingField: APIField? = nil
    @State private var editingRule: Rule? = nil
    @State private var testing = false
    let onSave: (APIDef) -> Void

    init(initial: APIDef, onSave: @escaping (APIDef) -> Void) {
        _draft = State(initialValue: initial)
        self.onSave = onSave
    }

    private var canSave: Bool {
        return !draft.url.trimmed.isEmpty
    }

    var body: some View {
        SheetPage(title: draft.name.isEmpty ? T("أداة جديدة", "New tool") : draft.name,
                  canSave: canSave,
                  onSave: { commit() }) {
            basicsCard
            requestCard
            fieldsCard
            if draft.method != "GET" { bodyCard }
            responseCard
            rulesCard
            scriptCard
            Button {
                hideKeyboard()
                testing = true
            } label: {
                Label(T("جرّب الآن", "Try it now"), systemImage: "play.circle.fill")
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!canSave)
        }
        .sheet(item: $editingField) { field in
            FieldEditor(initial: field) { saved in
                if let index = draft.fields.firstIndex(where: { $0.id == saved.id }) {
                    draft.fields[index] = saved
                } else {
                    draft.fields.append(saved)
                }
            }
        }
        .sheet(item: $editingRule) { rule in
            RuleEditor(initial: rule) { saved in
                if let index = draft.rules.firstIndex(where: { $0.id == saved.id }) {
                    draft.rules[index] = saved
                } else {
                    draft.rules.append(saved)
                }
            }
        }
        .sheet(isPresented: $testing) {
            SheetPage(title: T("تجربة", "Test")) {
                RunContent(api: draft)
            }
        }
    }

    private func commit() {
        var saved = draft
        if saved.name.trimmed.isEmpty {
            saved.name = URLComponents(string: saved.url)?.host ?? "API"
        }
        onSave(saved)
    }

    // MARK: sections

    private var basicsCard: some View {
        EditorCard(title: T("الأساسيات", "Basics"), icon: "square.and.pencil") {
            FieldBox(title: T("اسم الأداة", "Tool name"), icon: "textformat", text: $draft.name)
            FieldBox(title: T("وصف (اختياري)", "Description (optional)"), icon: "text.alignleft",
                     text: $draft.note)
            iconPicker
            colorPicker
        }
    }

    private var iconPicker: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 8)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(Meta.icons, id: \.self) { symbol in
                iconCell(symbol)
            }
        }
    }

    private func iconCell(_ symbol: String) -> some View {
        let selected = draft.icon == symbol
        let fill: Color = selected ? Palette.color(draft.colorIndex) : Color.primary.opacity(0.08)
        let ink: Color = selected ? Color.white : Color.primary
        return Button {
            draft.icon = symbol
            Haptics.select()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ink)
                .frame(maxWidth: .infinity)
                .frame(height: 38)
                .background(fill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle())
    }

    private var colorPicker: some View {
        HStack(spacing: 10) {
            ForEach(0..<Palette.items.count, id: \.self) { index in
                colorDot(index)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private func colorDot(_ index: Int) -> some View {
        let selected = draft.colorIndex == index
        return Button {
            draft.colorIndex = index
            Haptics.select()
        } label: {
            Circle()
                .fill(Palette.color(index))
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(Color.primary, lineWidth: selected ? 2.5 : 0).padding(-4))
        }
        .buttonStyle(PressStyle())
    }

    private var requestCard: some View {
        EditorCard(title: T("الطلب", "Request"), icon: "arrow.up.forward.app") {
            MenuPicker(title: T("الطريقة", "Method"), options: Meta.methods,
                       label: { $0 }, selection: $draft.method)
            FieldBox(title: T("رابط الـAPI", "API URL"), icon: "link", text: $draft.url,
                     placeholder: "https://...", link: true)
            Text(T("تقدر تكتب {{اسم_الحقل}} داخل الرابط والقيم وسيتم استبداله بقيمة الحقل",
                   "Write {{field_key}} inside the URL or values and it is replaced by the field value"))
                .font(.caption)
                .foregroundStyle(.secondary)
            KVEditor(title: T("ترويسات ثابتة (Headers)", "Fixed headers"), icon: "list.bullet.rectangle",
                     keyHint: "Authorization", valueHint: "Bearer ...", items: $draft.headers)
            KVEditor(title: T("معاملات ثابتة في الرابط", "Fixed URL parameters"), icon: "questionmark.circle",
                     keyHint: "key", valueHint: "value", items: $draft.staticQuery)
        }
    }

    private var fieldsCard: some View {
        EditorCard(title: T("الحقول (المدخلات)", "Fields (inputs)"), icon: "rectangle.and.pencil.and.ellipsis") {
            Text(T("هذه الحقول تظهر لك عند تشغيل الأداة", "These fields appear when you run the tool"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(draft.fields) { field in
                fieldRow(field)
            }
            Button {
                var item = APIField()
                item.label = ""
                editingField = item
            } label: {
                Label(T("إضافة حقل", "Add field"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(SoftButtonStyle())
        }
    }

    private func fieldRow(_ field: APIField) -> some View {
        HStack(spacing: 8) {
            Button { editingField = field } label: {
                HStack(spacing: 10) {
                    Image(systemName: Meta.kindIcon(field.kind))
                        .foregroundStyle(.tint)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.07), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(field.label.isEmpty ? field.key : field.label)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(field.key + "  " + Meta.placeTitle(field.place))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if field.isRequired {
                        Image(systemName: "asterisk").font(.caption2).foregroundStyle(.red)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(PressStyle())
            MiniButton(symbol: "chevron.up") { moveField(field, by: -1) }
            MiniButton(symbol: "chevron.down") { moveField(field, by: 1) }
            MiniButton(symbol: "trash", color: Color.red) {
                draft.fields.removeAll { $0.id == field.id }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func moveField(_ field: APIField, by offset: Int) {
        guard let index = draft.fields.firstIndex(where: { $0.id == field.id }) else { return }
        let target = index + offset
        if target < 0 || target >= draft.fields.count { return }
        draft.fields.swapAt(index, target)
    }

    private var bodyCard: some View {
        EditorCard(title: T("جسم الطلب (Body)", "Request body"), icon: "shippingbox.fill") {
            MenuPicker(title: T("الصيغة", "Format"), options: Meta.bodyModes,
                       label: { Meta.bodyTitle($0) }, selection: $draft.bodyMode)
            if draft.bodyMode == "json" || draft.bodyMode == "raw" {
                FieldBox(title: T("قالب الجسم (اختياري)", "Body template (optional)"),
                         icon: "curlybraces", text: $draft.bodyRaw, multiline: true, mono: true)
                Text(T("إذا تركته فارغاً يُبنى الجسم من الحقول التي مكانها (جسم الطلب)",
                       "If empty, the body is built from fields placed in Body"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var responseCard: some View {
        EditorCard(title: T("عرض النتيجة", "Showing the result"), icon: "rectangle.on.rectangle") {
            MenuPicker(title: T("نوع النتيجة", "Result type"), options: Meta.outputs,
                       label: { Meta.outputTitle($0) }, selection: $draft.outputType)
            FieldBox(title: T("مسار القيمة داخل JSON (اختياري)", "Value path inside JSON (optional)"),
                     icon: "arrow.turn.down.right", text: $draft.outputPath,
                     placeholder: "data.items.0.url", mono: true)
        }
    }

    private var rulesCard: some View {
        EditorCard(title: T("الشروط", "Conditions"), icon: "arrow.triangle.branch") {
            Text(T("تُفحص بالترتيب، وأول شرط يتحقق هو الذي يُعرض. شرط بدون قيود = في كل الحالات",
                   "Checked in order; the first match is shown. A rule with no conditions always matches"))
                .font(.caption)
                .foregroundStyle(.secondary)
            ForEach(draft.rules) { rule in
                ruleRow(rule)
            }
            Button {
                var item = Rule()
                item.template = "{{text}}"
                editingRule = item
            } label: {
                Label(T("إضافة شرط", "Add condition"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(SoftButtonStyle())
        }
    }

    private func summary(_ rule: Rule) -> String {
        if rule.conditions.isEmpty { return T("في كل الحالات", "Always") }
        var parts: [String] = []
        for condition in rule.conditions {
            var text = condition.srcType == "status" ? "status" : condition.srcKey
            text += " " + Meta.opTitle(condition.op)
            if condition.op != "exists" && condition.op != "empty" { text += " " + condition.value }
            parts.append(text)
        }
        let joiner = rule.matchAll ? " + " : " | "
        return parts.joined(separator: joiner)
    }

    private func ruleRow(_ rule: Rule) -> some View {
        let color = Meta.styleColor(rule.style)
        return HStack(spacing: 8) {
            Button { editingRule = rule } label: {
                HStack(spacing: 10) {
                    Circle().fill(color).frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.name.isEmpty ? Meta.actionTitle(rule.action) : rule.name)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(summary(rule))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
            }
            .buttonStyle(PressStyle())
            MiniButton(symbol: "chevron.up") { moveRule(rule, by: -1) }
            MiniButton(symbol: "chevron.down") { moveRule(rule, by: 1) }
            MiniButton(symbol: "trash", color: Color.red) {
                draft.rules.removeAll { $0.id == rule.id }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func moveRule(_ rule: Rule, by offset: Int) {
        guard let index = draft.rules.firstIndex(where: { $0.id == rule.id }) else { return }
        let target = index + offset
        if target < 0 || target >= draft.rules.count { return }
        draft.rules.swapAt(index, target)
    }

    private var scriptCard: some View {
        EditorCard(title: T("جافاسكربت (للمتقدم)", "JavaScript (advanced)"), icon: "chevron.left.forwardslash.chevron.right") {
            FieldBox(title: T("الكود", "Code"), icon: "curlybraces", text: $draft.script,
                     placeholder: "return response.name;", multiline: true, mono: true)
            Text(T("اكتب جسم دالة. المتغيرات: response (الرد كـ JSON) ، text ، status ، fields. أعد نصاً أو كائناً مثل {type:'image', value:'...', style:'success'}. إن كُتب كود فهو يتقدم على الشروط.",
                   "Write a function body. Variables: response (parsed JSON), text, status, fields. Return a string or an object like {type:'image', value:'...', style:'success'}. If code is present it runs before the conditions."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Field editor

struct FieldEditor: View {
    @State private var field: APIField
    let onSave: (APIField) -> Void

    init(initial: APIField, onSave: @escaping (APIField) -> Void) {
        _field = State(initialValue: initial)
        self.onSave = onSave
    }

    private var canSave: Bool {
        return !field.key.trimmed.isEmpty
    }

    var body: some View {
        SheetPage(title: T("حقل", "Field"), canSave: canSave, onSave: { commit() }) {
            EditorCard(title: T("الشكل", "Appearance"), icon: "textformat") {
                FieldBox(title: T("اسم الحقل الظاهر", "Visible label"), icon: "tag", text: $field.label)
                MenuPicker(title: T("النوع", "Type"), options: Meta.kinds,
                           label: { Meta.kindTitle($0) }, selection: $field.kind)
                if field.kind == "choice" {
                    FieldBox(title: T("الخيارات مفصولة بفاصلة", "Options separated by commas"),
                             icon: "list.bullet", text: $field.options, placeholder: "a, b, c")
                }
                FieldBox(title: T("القيمة الافتراضية", "Default value"), icon: "pencil", text: $field.defaultValue)
                FieldBox(title: T("نص إرشادي", "Placeholder"), icon: "text.cursor", text: $field.placeholder)
            }
            EditorCard(title: T("الإرسال", "Sending"), icon: "paperplane") {
                FieldBox(title: T("اسم المعامل (key) بالإنجليزي", "Parameter name (key)"), icon: "key",
                         text: $field.key, placeholder: "uid", mono: true)
                MenuPicker(title: T("أين يُرسل", "Where to send"), options: Meta.places,
                           label: { Meta.placeTitle($0) }, selection: $field.place)
                Toggle(T("حقل إجباري", "Required"), isOn: $field.isRequired)
                Toggle(T("أرسله حتى لو كان فارغاً", "Send even when empty"), isOn: $field.sendEmpty)
            }
            EditorCard(title: T("شرط الظهور", "Show only if"), icon: "eye") {
                Text(T("اتركه فارغاً ليظهر الحقل دائماً. أو اختر حقلاً آخر وقيمته.",
                       "Leave empty to always show. Or pick another field and its value."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                FieldBox(title: T("مفتاح الحقل الآخر", "Other field key"), icon: "key",
                         text: $field.dependsKey, mono: true)
                FieldBox(title: T("القيمة المطلوبة", "Required value"), icon: "equal",
                         text: $field.dependsValue)
            }
        }
    }

    private func commit() {
        var saved = field
        saved.key = saved.key.trimmed.replacingOccurrences(of: " ", with: "_")
        onSave(saved)
    }
}

// MARK: - Rule editor

struct RuleEditor: View {
    @State private var rule: Rule
    let onSave: (Rule) -> Void

    init(initial: Rule, onSave: @escaping (Rule) -> Void) {
        _rule = State(initialValue: initial)
        self.onSave = onSave
    }

    var body: some View {
        SheetPage(title: T("شرط", "Condition"), onSave: { onSave(rule) }) {
            EditorCard(title: T("الاسم", "Name"), icon: "tag") {
                FieldBox(title: T("اسم الشرط (اختياري)", "Rule name (optional)"), icon: "textformat",
                         text: $rule.name)
            }
            conditionsCard
            thenCard
        }
    }

    private var conditionsCard: some View {
        EditorCard(title: T("إذا تحقق", "When"), icon: "questionmark.diamond") {
            if rule.conditions.count > 1 {
                Picker("", selection: $rule.matchAll) {
                    Text(T("كل الشروط", "All")).tag(true)
                    Text(T("أي شرط", "Any")).tag(false)
                }
                .pickerStyle(.segmented)
            }
            ForEach($rule.conditions) { $condition in
                conditionRow($condition)
            }
            Button {
                rule.conditions.append(Condition())
            } label: {
                Label(T("إضافة قيد", "Add a check"), systemImage: "plus.circle.fill")
            }
            .buttonStyle(SoftButtonStyle())
        }
    }

    private func conditionRow(_ condition: Binding<Condition>) -> some View {
        let source = condition.wrappedValue.srcType
        let op = condition.wrappedValue.op
        let needsKey = source == "json" || source == "field"
        let needsValue = op != "exists" && op != "empty"
        let removeID = condition.wrappedValue.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                MenuPicker(title: T("إذا كان", "If"), options: Meta.sources,
                           label: { Meta.sourceTitle($0) }, selection: condition.srcType)
                MiniButton(symbol: "trash", color: Color.red) {
                    rule.conditions.removeAll { $0.id == removeID }
                }
            }
            if needsKey {
                FieldBox(title: source == "json" ? T("مسار الحقل", "Field path") : T("مفتاح المدخل", "Input key"),
                         icon: "key", text: condition.srcKey,
                         placeholder: source == "json" ? "data.status" : "uid", mono: true)
            }
            MenuPicker(title: T("الشرط", "Check"), options: Meta.ops,
                       label: { Meta.opTitle($0) }, selection: condition.op)
            if needsValue {
                FieldBox(title: T("القيمة", "Value"), icon: "equal", text: condition.value)
            }
        }
        .padding(12)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var thenCard: some View {
        EditorCard(title: T("ثم اعرض", "Then show"), icon: "arrow.right.circle") {
            MenuPicker(title: T("نوع العرض", "Display"), options: Meta.actions,
                       label: { Meta.actionTitle($0) }, selection: $rule.action)
            FieldBox(title: T("النص / الرابط", "Text / link"), icon: "text.quote",
                     text: $rule.template, placeholder: "{{name}}", multiline: true)
            Text(T("استخدم {{مسار}} لإدراج قيمة من الرد، مثل {{data.name}} أو {{status}} أو قيمة أي حقل مدخل.",
                   "Use {{path}} to insert a value from the response, like {{data.name}}, {{status}} or any input value."))
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 10) {
                ForEach(Meta.styles, id: \.self) { style in
                    styleChip(style)
                }
            }
        }
    }

    private func styleChip(_ style: String) -> some View {
        let color = Meta.styleColor(style)
        let selected = rule.style == style
        return Button {
            rule.style = style
            Haptics.select()
        } label: {
            Text(Meta.styleTitle(style))
                .font(.caption.weight(.bold))
                .foregroundStyle(selected ? Color.white : color)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .background(selected ? color : color.opacity(0.15), in: Capsule())
        }
        .buttonStyle(PressStyle())
    }
}
