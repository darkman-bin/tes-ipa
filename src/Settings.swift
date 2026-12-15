import SwiftUI
import UIKit

// MARK: - Building blocks

struct SettingGroup<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
            VStack(spacing: 4) {
                content
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glass(24)
        }
    }
}

struct SettingRow<Trailing: View>: View {
    let icon: String
    let color: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: icon, size: 30, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body)
                if let subtitle = subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.vertical, 6)
    }
}

struct SettingButton: View {
    let icon: String
    let color: Color
    let title: String
    var subtitle: String? = nil
    var destructive = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconBadge(symbol: icon, size: 30, color: color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.body)
                        .foregroundStyle(destructive ? Color.red : Color.primary)
                    if let subtitle = subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
    }
}

struct SettingDivider: View {
    var body: some View {
        Divider().opacity(0.35).padding(.leading, 42)
    }
}

// MARK: - Settings screen

struct SettingsScreen: View {
    @EnvironmentObject private var store: APIStore
    @AppStorage("lang") private var lang = "auto"
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("accent") private var accent = 0
    @AppStorage("bg") private var background = "aurora"
    @AppStorage("glassFull") private var glassFull = false
    @AppStorage("splash") private var splash = true
    @AppStorage("history") private var keepHistory = true
    @AppStorage("textSize") private var textSize = 1
    @AppStorage("haptics") private var haptics = true
    @AppStorage("timeout") private var timeout = 30
    @AppStorage("details") private var details = false
    @AppStorage("autosave") private var autosave = false
    @AppStorage("remember") private var remember = true
    @AppStorage("startTab") private var startTab = 0

    @State private var showImport = false
    @State private var showGuide = false
    @State private var showAbout = false
    @State private var confirm = ""
    @State private var showConfirm = false
    @State private var message: String? = nil
    @State private var path: [String] = []
    @ObservedObject private var nav = AppNav.shared

    private let timeouts: [Int] = [10, 20, 30, 60, 120]

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                BackgroundView()
                ScrollView {
                    VStack(spacing: 18) {
                        ScreenHeader(title: T("الإعدادات", "Settings"),
                                     subtitle: T("خصّص التطبيق على ذوقك", "Make the app yours"),
                                     icon: "gearshape.fill")
                        languageGroup
                        appearanceGroup
                        iconGroup
                        behaviorGroup
                        dataGroup
                        helpGroup
                        aboutFooter
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                SettingsSection(id: id)
            }
        }
        .onChange(of: nav.settingsTarget) { request in
            applyNav(request)
        }
        .onAppear {
            applyNav(nav.settingsTarget)
        }
        .sheet(isPresented: $showImport) {
            ImportSheet().environmentObject(store)
        }
        .sheet(isPresented: $showGuide) {
            GuideSheet()
        }
        .sheet(isPresented: $showAbout) {
            AboutSheet()
        }
        .alert(confirmTitle, isPresented: $showConfirm) {
            Button(T("نعم", "Yes"), role: .destructive) { performConfirmed() }
            Button(T("إلغاء", "Cancel"), role: .cancel) {}
        } message: {
            Text(T("لا يمكن التراجع عن هذا الإجراء", "This cannot be undone"))
        }
    }

    private func applyNav(_ request: String?) {
        guard let id = request else { return }
        let known = ["language", "appearance", "colors", "icon", "behavior", "permissions"]
        if known.contains(id) {
            path = [id]
        } else {
            path = []
        }
        nav.settingsTarget = nil
    }

    // MARK: Groups

    private var languageGroup: some View {
        SettingGroup(title: T("اللغة", "Language")) {
            Picker("", selection: $lang) {
                Text(T("تلقائي", "Auto")).tag("auto")
                Text("العربية").tag("ar")
                Text("English").tag("en")
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 6)
            Text(T("يتغير اتجاه الشاشة ونصوصها فوراً بين اليمين لليسار واليسار لليمين.",
                   "The screen direction and texts switch instantly between right-to-left and left-to-right."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
        }
    }

    private var iconGroup: some View {
        SettingGroup(title: T("أيقونة التطبيق", "App icon")) {
            AppIconPicker()
            Text(T("الأيقونة تتغير على الشاشة الرئيسية، وiOS يعرض تنبيه بسيط عند التغيير.",
                   "The icon changes on the Home Screen; iOS shows a short notice when it does."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.bottom, 4)
        }
    }

    private var appearanceGroup: some View {
        SettingGroup(title: T("المظهر", "Appearance")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(T("النمط", "Theme")).font(.subheadline).foregroundStyle(.secondary)
                Picker("", selection: $theme) {
                    Text(T("النظام", "System")).tag("system")
                    Text(T("فاتح", "Light")).tag("light")
                    Text(T("داكن", "Dark")).tag("dark")
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 6)
            SettingDivider()
            accentPicker
            SettingDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text(T("الخلفية", "Background")).font(.subheadline).foregroundStyle(.secondary)
                Picker("", selection: $background) {
                    Text(T("شفق", "Aurora")).tag("aurora")
                    Text(T("تدرّج", "Gradient")).tag("gradient")
                    Text(T("سادة", "Plain")).tag("plain")
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 6)
            SettingDivider()
            SettingRow(icon: "sparkles", color: Palette.color(5), title: T("زجاج كامل", "Full glass"),
                       subtitle: T("أجمل لكنه أثقل على الجهاز. الإيقاف أسرع وأنعم", "Prettier but heavier. Off is faster and smoother")) {
                Toggle("", isOn: $glassFull).labelsHidden()
            }
            SettingDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text(T("حجم الخط", "Text size")).font(.subheadline).foregroundStyle(.secondary)
                Picker("", selection: $textSize) {
                    Text(T("صغير", "Small")).tag(0)
                    Text(T("عادي", "Normal")).tag(1)
                    Text(T("كبير", "Large")).tag(2)
                }
                .pickerStyle(.segmented)
            }
            .padding(.vertical, 6)
        }
    }

    private var accentPicker: some View {
        let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        return VStack(alignment: .leading, spacing: 10) {
            Text(T("لون التطبيق", "Accent color")).font(.subheadline).foregroundStyle(.secondary)
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(0..<Palette.items.count, id: \.self) { index in
                    swatch(index)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func swatch(_ index: Int) -> some View {
        let item = Palette.items[index]
        let selected = accent == index
        return Button {
            accent = index
            Haptics.select()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(item.color)
                    Circle().fill(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
                                                 startPoint: .top, endPoint: .bottom))
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 40, height: 40)
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.8 : 0.0), lineWidth: 2).padding(-4))
                Text(Prefs.isArabic ? item.ar : item.en)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressStyle())
    }

    private var behaviorGroup: some View {
        SettingGroup(title: T("السلوك", "Behavior")) {
            SettingRow(icon: "iphone.radiowaves.left.and.right", color: Palette.color(1), title: T("الاهتزاز", "Haptics"),
                       subtitle: T("اهتزاز خفيف عند النجاح والأخطاء", "Light feedback on success and errors")) {
                Toggle("", isOn: $haptics).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "photo.badge.arrow.down.fill", color: Palette.color(3), title: T("حفظ الصور تلقائياً", "Auto-save images"),
                       subtitle: T("احفظ كل صورة تنتجها الـAPIs في الصور", "Save every image an API returns to Photos")) {
                Toggle("", isOn: $autosave).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "clock.arrow.circlepath", color: Palette.color(5), title: T("حفظ السجل", "Keep history"),
                       subtitle: T("احفظ آخر نتائج الـAPIs", "Save the latest API results")) {
                Toggle("", isOn: $keepHistory).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "play.rectangle.fill", color: Palette.color(0), title: T("شاشة البداية", "Splash screen"),
                       subtitle: T("شاشة قصيرة عند فتح التطبيق", "A short screen when the app opens")) {
                Toggle("", isOn: $splash).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "text.badge.checkmark", color: Palette.color(4), title: T("تذكّر المدخلات", "Remember inputs"),
                       subtitle: T("يحفظ ما كتبته في حقول كل API", "Keeps what you typed in each API's fields")) {
                Toggle("", isOn: $remember).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "chevron.left.forwardslash.chevron.right", color: Palette.color(0), title: T("تفاصيل الرد", "Response details"),
                       subtitle: T("افتح تفاصيل الرد دائماً", "Always expand the response details")) {
                Toggle("", isOn: $details).labelsHidden()
            }
            SettingDivider()
            SettingRow(icon: "timer", color: Palette.color(6), title: T("مهلة الاتصال", "Request timeout")) {
                Picker("", selection: $timeout) {
                    ForEach(timeouts, id: \.self) { value in
                        Text(String(value) + T(" ث", " s")).tag(value)
                    }
                }
                .pickerStyle(.menu)
            }
            SettingDivider()
            SettingRow(icon: "rectangle.stack.fill", color: Palette.color(2), title: T("التبويب الأول", "Start tab")) {
                Picker("", selection: $startTab) {
                    Text(T("اليوم", "Today")).tag(0)
                    Text(T("الوكيل", "Agent")).tag(1)
                    Text(T("الـAPIs", "APIs")).tag(2)
                    Text(T("الأدوات", "Tools")).tag(3)
                    Text(T("الإعدادات", "Settings")).tag(4)
                }
                .pickerStyle(.menu)
            }
        }
    }

    private var dataGroup: some View {
        SettingGroup(title: T("البيانات", "Data")) {
            ShareLink(item: store.exportText(store.items)) {
                SettingRow(icon: "square.and.arrow.up.fill", color: Palette.color(1), title: T("تصدير الـAPIs", "Export APIs"),
                           subtitle: String(store.items.count) + T(" API محفوظ", " saved APIs")) {
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            SettingDivider()
            SettingButton(icon: "square.and.arrow.down.fill", color: Palette.color(3), title: T("استيراد APIs", "Import APIs"),
                          subtitle: T("الصق نصاً صدّرته سابقاً", "Paste text you exported before")) {
                showImport = true
            }
            SettingDivider()
            SettingButton(icon: "clock.arrow.circlepath", color: Palette.color(5), title: T("مسح سجل النتائج", "Clear results history")) {
                ask("history", T("مسح سجل النتائج؟", "Clear the results history?"))
            }
            SettingDivider()
            SettingButton(icon: "doc.on.clipboard", color: Palette.color(2), title: T("مسح سجل الحافظة", "Clear clipboard history"),
                          subtitle: T("العناصر المثبتة تبقى", "Pinned items stay")) {
                ask("clips", T("مسح سجل الحافظة؟", "Clear the clipboard history?"))
            }
            SettingDivider()
            SettingButton(icon: "trash.fill", color: Color.red, title: T("حذف كل الـAPIs", "Delete all APIs"), destructive: true) {
                ask("apis", T("حذف كل الـAPIs؟", "Delete all APIs?"))
            }
            SettingDivider()
            SettingButton(icon: "arrow.counterclockwise", color: Color.red, title: T("إعادة ضبط الإعدادات", "Reset settings"), destructive: true) {
                ask("reset", T("إعادة ضبط الإعدادات؟", "Reset all settings?"))
            }
            if let message = message {
                NoticeView(text: message, style: "success").padding(.vertical, 8)
            }
        }
    }

    private var helpGroup: some View {
        SettingGroup(title: T("مساعدة", "Help")) {
            SettingButton(icon: "info.circle.fill", color: Palette.color(0), title: T("حول ", "About ") + Brand.name,
                          subtitle: Brand.creditLine) {
                showAbout = true
            }
            SettingDivider()
            SettingButton(icon: "book.fill", color: Palette.color(5), title: T("دليل سريع", "Quick guide"),
                          subtitle: T("كيف تستخدم كل قسم", "How to use each section")) {
                showGuide = true
            }
            SettingDivider()
            SettingButton(icon: "gear", color: Palette.color(1), title: T("أذونات التطبيق", "App permissions"),
                          subtitle: T("الكاميرا والصور من إعدادات الآيفون", "Camera and Photos in iPhone Settings")) {
                openSystemSettings()
            }
        }
    }

    private var aboutFooter: some View {
        return VStack(spacing: 6) {
            LogoMark(size: 44)
            Text(Brand.name)
                .font(.headline)
            Text(T("الإصدار ", "Version ") + Brand.version + " (" + Brand.build + ")")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(Brand.creditLine)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    // MARK: Actions

    private var confirmTitle: String {
        switch confirm {
        case "clips": return T("مسح سجل الحافظة؟", "Clear the clipboard history?")
        case "history": return T("مسح سجل النتائج؟", "Clear the results history?")
        case "apis": return T("حذف كل الـAPIs؟", "Delete all APIs?")
        case "reset": return T("إعادة ضبط الإعدادات؟", "Reset all settings?")
        default: return ""
        }
    }

    private func ask(_ kind: String, _ title: String) {
        confirm = kind
        showConfirm = true
    }

    private func performConfirmed() {
        let defaults = UserDefaults.standard
        switch confirm {
        case "clips":
            ClipStore.shared.clear(notes: false)
            done(T("تم مسح سجل الحافظة", "Clipboard history cleared"))
        case "history":
            HistoryStore.shared.clear()
            done(T("تم مسح سجل النتائج", "Results history cleared"))
        case "apis":
            let all = store.items
            for api in all { store.delete(api) }
            done(T("تم حذف الـAPIs", "APIs deleted"))
        case "reset":
            let keys = ["lang", "theme", "accent", "bg", "glassFull", "splash", "history", "textSize", "haptics",
                        "timeout", "details", "autosave", "remember", "startTab"]
            for key in keys { defaults.removeObject(forKey: key) }
            done(T("تمت إعادة الضبط", "Settings reset"))
        default:
            break
        }
        confirm = ""
    }

    private func done(_ text: String) {
        message = text
        Haptics.success()
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

// MARK: - Guide

struct GuideItem: Identifiable {
    let id: Int
    let icon: String
    let title: String
    let text: String
}

struct GuideSheet: View {
    private var items: [GuideItem] {
        return [
            GuideItem(id: 0, icon: "sparkles", title: T("الوكيل", "Agent"),
                      text: T("اكتب طلبك بالعربي أو أرسل صورة، والوكيل يستخدم أدوات التطبيق بنفسه. في وضع المطوّر يعدّل كود التطبيق ويبنيه ويصلح أخطاءه.",
                              "Type a request or send a photo and the agent uses the app's tools itself. In developer mode it edits the app's code, builds it and fixes its errors.")),
            GuideItem(id: 1, icon: "curlybraces", title: T("الـAPIs", "APIs"),
                      text: T("أضف أي API بنفسك: الرابط، الحقول، الشروط، وطريقة عرض النتيجة. استخدم القوالب للبدء، وجافاسكربت للحالات المتقدمة.",
                              "Add any API yourself: the link, fields, conditions and how the result looks. Start from a template; use JavaScript for advanced cases.")),
            GuideItem(id: 2, icon: "qrcode.viewfinder", title: T("رمز QR", "QR code"),
                      text: T("امسح الرموز بالكاميرا أو من صورة، وأنشئ رموز للروابط وWi-Fi والأرقام.",
                              "Scan codes with the camera or from a photo, and create codes for links, Wi-Fi and numbers.")),
            GuideItem(id: 3, icon: "text.viewfinder", title: T("نص وترجمة", "Text & translate"),
                      text: T("استخرج النص من أي صورة ثم ترجمه. الترجمة تحتاج إنترنت.",
                              "Pull text out of any image, then translate it. Translation needs internet.")),
            GuideItem(id: 4, icon: "doc.on.clipboard.fill", title: T("الحافظة والملاحظات", "Clipboard & notes"),
                      text: T("احفظ ما تنسخه بزر اللصق، ثبّت المهم، ودوّن ملاحظات سريعة.",
                              "Save what you copy with the Paste button, pin what matters, and jot quick notes.")),
            GuideItem(id: 5, icon: "photo.stack", title: T("صور و PDF", "Images & PDF"),
                      text: T("صغّر حجم الصور أو اجمعها في ملف PDF واحد.",
                              "Shrink photos or combine them into one PDF.")),
            GuideItem(id: 7, icon: "doc.viewfinder", title: T("ماسح المستندات", "Document scanner"),
                      text: T("صوّر الورق ليتحول إلى PDF مرتب ويمكن استخراج نصه.",
                              "Photograph paper to get a clean PDF and pull out its text.")),
            GuideItem(id: 8, icon: "location.north.line.fill", title: T("القبلة والتاريخ", "Qibla & dates"),
                      text: T("بوصلة للقبلة، ومحوّل بين التاريخ الهجري والميلادي مع حاسبة العمر.",
                              "A Qibla compass, plus a Hijri/Gregorian converter with an age calculator.")),
            GuideItem(id: 9, icon: "terminal.fill", title: T("استيراد cURL", "cURL import"),
                      text: T("في تبويب الـAPIs اضغط استيراد ثم الصق أمر curl وسيتحول إلى API جاهز.",
                              "In the APIs tab tap Import and paste a curl command to get a ready API.")),
            GuideItem(id: 6, icon: "square.and.arrow.up.fill", title: T("نسخة احتياطية", "Backup"),
                      text: T("من الإعدادات صدّر الـAPIs كنص واحفظه، ثم استورده متى شئت أو على جهاز آخر.",
                              "In Settings, export your APIs as text and keep it; import it any time or on another device."))
        ]
    }

    var body: some View {
        SheetPage(title: T("دليل سريع", "Quick guide")) {
            ForEach(items) { item in
                HStack(alignment: .top, spacing: 14) {
                    IconBadge(symbol: item.icon, size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).font(.headline)
                        Text(item.text)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glass(22)
            }
        }
    }
}

// MARK: - Settings section (agent navigation)

/// A pushed page that re-shows one settings group on its own.
/// Route codes come from NavCatalog: "settings:appearance" and so on.
struct SettingsSection: View {
    let id: String
    @AppStorage("lang") private var lang = "auto"
    @AppStorage("theme") private var theme = "dark"
    @AppStorage("accent") private var accent = 0
    @AppStorage("bg") private var background = "aurora"
    @AppStorage("glassFull") private var glassFull = false
    @AppStorage("splash") private var splash = true
    @AppStorage("history") private var keepHistory = true
    @AppStorage("textSize") private var textSize = 1
    @AppStorage("haptics") private var haptics = true
    @AppStorage("timeout") private var timeout = 30
    @AppStorage("details") private var details = false
    @AppStorage("autosave") private var autosave = false
    @AppStorage("remember") private var remember = true
    @AppStorage("startTab") private var startTab = 0

    private var sectionTitle: String {
        switch id {
        case "language": return T("اللغة", "Language")
        case "appearance": return T("المظهر", "Appearance")
        case "colors": return T("الألوان", "Colors")
        case "icon": return T("أيقونة التطبيق", "App icon")
        case "behavior": return T("السلوك", "Behavior")
        case "permissions": return T("الأذونات", "Permissions")
        default: return T("قسم", "Section")
        }
    }

    var body: some View {
        ToolPage(title: sectionTitle) {
            if !id.isEmpty {
                Text(T("من صفحة الإعدادات الكاملة", "From the full settings page"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                content
            } else {
                EmptyState(icon: "questionmark.circle", title: T("قسم غير معروف", "Unknown section"),
                           text: T("ما لقينا هذا القسم في الإعدادات", "We could not find this settings section"))
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch id {
        case "language":
            SettingGroup(title: T("اللغة", "Language")) {
                Picker("", selection: $lang) {
                    Text(T("تلقائي", "Auto")).tag("auto")
                    Text("العربية").tag("ar")
                    Text("English").tag("en")
                }
                .pickerStyle(.segmented)
                .padding(.vertical, 6)
            }
        case "appearance":
            SettingGroup(title: T("المظهر", "Appearance")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(T("النمط", "Theme")).font(.subheadline).foregroundStyle(.secondary)
                    Picker("", selection: $theme) {
                        Text(T("النظام", "System")).tag("system")
                        Text(T("فاتح", "Light")).tag("light")
                        Text(T("داكن", "Dark")).tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 6)
                SettingDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(T("الخلفية", "Background")).font(.subheadline).foregroundStyle(.secondary)
                    Picker("", selection: $background) {
                        Text(T("شفق", "Aurora")).tag("aurora")
                        Text(T("تدرّج", "Gradient")).tag("gradient")
                        Text(T("سادة", "Plain")).tag("plain")
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 6)
                SettingDivider()
                SettingRow(icon: "sparkles", color: Palette.color(5), title: T("زجاج كامل", "Full glass")) {
                    Toggle("", isOn: $glassFull).labelsHidden()
                }
                SettingDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Text(T("حجم الخط", "Text size")).font(.subheadline).foregroundStyle(.secondary)
                    Picker("", selection: $textSize) {
                        Text(T("صغير", "Small")).tag(0)
                        Text(T("عادي", "Normal")).tag(1)
                        Text(T("كبير", "Large")).tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 6)
            }
        case "colors":
            accentPicker
        case "icon":
            SettingGroup(title: T("أيقونة التطبيق", "App icon")) {
                AppIconPicker()
            }
        case "behavior":
            SettingGroup(title: T("السلوك", "Behavior")) {
                SettingRow(icon: "iphone.radiowaves.left.and.right", color: Palette.color(1),
                           title: T("الاهتزاز", "Haptics")) {
                    Toggle("", isOn: $haptics).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "photo.badge.arrow.down.fill", color: Palette.color(3),
                           title: T("حفظ الصور تلقائياً", "Auto-save images")) {
                    Toggle("", isOn: $autosave).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "clock.arrow.circlepath", color: Palette.color(5),
                           title: T("حفظ السجل", "Keep history")) {
                    Toggle("", isOn: $keepHistory).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "play.rectangle.fill", color: Palette.color(0),
                           title: T("شاشة البداية", "Splash screen")) {
                    Toggle("", isOn: $splash).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "text.badge.checkmark", color: Palette.color(4),
                           title: T("تذكّر المدخلات", "Remember inputs")) {
                    Toggle("", isOn: $remember).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "chevron.left.forwardslash.chevron.right", color: Palette.color(0),
                           title: T("تفاصيل الرد", "Response details")) {
                    Toggle("", isOn: $details).labelsHidden()
                }
                SettingDivider()
                SettingRow(icon: "timer", color: Palette.color(6), title: T("مهلة الاتصال", "Request timeout")) {
                    Picker("", selection: $timeout) {
                        ForEach([10, 20, 30, 60, 120], id: \.self) { value in
                            Text(String(value) + T(" ث", " s")).tag(value)
                        }
                    }
                    .pickerStyle(.menu)
                }
                SettingDivider()
                SettingRow(icon: "rectangle.stack.fill", color: Palette.color(2), title: T("التبويب الأول", "Start tab")) {
                    Picker("", selection: $startTab) {
                        Text(T("اليوم", "Today")).tag(0)
                        Text(T("الوكيل", "Agent")).tag(1)
                        Text(T("الـAPIs", "APIs")).tag(2)
                        Text(T("الأدوات", "Tools")).tag(3)
                        Text(T("الإعدادات", "Settings")).tag(4)
                    }
                    .pickerStyle(.menu)
                }
            }
        case "permissions":
            SettingGroup(title: T("أذونات التطبيق", "App permissions")) {
                SettingButton(icon: "gear", color: Palette.color(1),
                              title: T("فتح إعدادات الآيفون", "Open iPhone Settings"),
                              subtitle: T("الكاميرا والصور والموقع من هنا", "Camera, Photos and Location live here")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        case "data", "help":
            EmptyState(icon: "arrow.uturn.backward.square",
                       title: T("من الإعدادات", "From Settings"),
                       text: T("هذا القسم متاح من صفحة الإعدادات الكاملة",
                               "This section lives on the full settings page"))
        default:
            EmptyState(icon: "questionmark.circle", title: T("قسم غير معروف", "Unknown section"),
                       text: T("ما لقينا هذا القسم في الإعدادات", "We could not find this settings section"))
        }
    }

    private var accentPicker: some View {
        let columns = [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())]
        return SettingGroup(title: T("لون التطبيق", "Accent color")) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(0..<Palette.items.count, id: \.self) { index in
                    swatch(index)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func swatch(_ index: Int) -> some View {
        let item = Palette.items[index]
        let selected = accent == index
        return Button {
            accent = index
            Haptics.select()
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(item.color)
                    Circle().fill(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
                                                 startPoint: .top, endPoint: .bottom))
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .heavy))
                            .foregroundStyle(.white)
                    }
                }
                .frame(width: 40, height: 40)
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.8 : 0.0), lineWidth: 2).padding(-4))
                Text(Prefs.isArabic ? item.ar : item.en)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PressStyle())
    }
}
