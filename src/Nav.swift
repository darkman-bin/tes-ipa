import SwiftUI

// MARK: - Navigation hub
//
// One central place that knows every tab, tool and settings section of the app,
// so the agent can take the user anywhere by name.
//
// Design goals:
// - No new type names that clash with existing ones.
// - Very light: a small ObservableObject plus a String route in each tab.
// - The same table drives the agent tool, the "go" chips and the guide.

/// A destination the agent can open.
struct NavTarget: Identifiable {
    let id: String          // stable code, also used by the agent tool
    let tab: Int            // 0 today, 1 agent, 2 apis, 3 tools, 4 settings
    let route: String?      // pushed route inside the tab, nil = tab root
    let icon: String
    let color: Int
    let ar: String
    let en: String
    let keywords: String    // extra search words (Arabic + English)

    var title: String { Prefs.isArabic ? ar : en }
}

enum NavCatalog {
    // Tab indices, kept in one place.
    static let todayTab = 0
    static let agentTab = 1
    static let apisTab = 2
    static let toolsTab = 3
    static let settingsTab = 4

    static let targets: [NavTarget] = {
        var list: [NavTarget] = []

        // MARK: Tabs
        list.append(NavTarget(id: "today", tab: todayTab, route: nil, icon: "sun.max.fill", color: 4,
                              ar: "اليوم", en: "Today",
                              keywords: "today home الرئيسية البداية يوم رئيسية"))
        list.append(NavTarget(id: "agent", tab: agentTab, route: nil, icon: "sparkles", color: 5,
                              ar: "الوكيل", en: "Agent",
                              keywords: "agent chat assistant محادثة ذكاء مساعد شات"))
        list.append(NavTarget(id: "apis", tab: apisTab, route: nil, icon: "curlybraces", color: 1,
                              ar: "الـAPIs", en: "APIs",
                              keywords: "apis api requests طلبات"))
        list.append(NavTarget(id: "tools", tab: toolsTab, route: nil, icon: "square.grid.2x2.fill", color: 0,
                              ar: "الأدوات", en: "Tools",
                              keywords: "tools أدوات"))
        list.append(NavTarget(id: "settings", tab: settingsTab, route: nil, icon: "gearshape.fill", color: 2,
                              ar: "الإعدادات", en: "Settings",
                              keywords: "settings إعدادات ضبط"))

        // MARK: Tools (route = tool id understood by ToolRouter)
        let tools: [(String, String, Int, String, String, String)] = [
            ("deploy", "arrow.triangle.2.circlepath.circle.fill", 6, "البناء والتحديث", "Build & update", "build deploy github ipa تحديث بناء رفع"),
            ("studio", "chevron.left.forwardslash.chevron.right", 0, "استوديو الكود", "Code studio", "studio code editor كود محرر استوديو"),
            ("ai", "sparkles", 5, "مساعد الذكاء", "AI assistant", "ai claude chat ذكاء مساعد محادثة"),
            ("voice", "waveform.and.mic", 6, "الصوت والنص", "Voice & text", "voice audio speech نص صوت تحويل"),
            ("prayer", "moon.stars.fill", 3, "أوقات الصلاة", "Prayer times", "prayer salah صلاة أوقات"),
            ("json", "curlybraces", 1, "أدوات JSON", "JSON tools", "json تنسيق json"),
            ("codec", "lock.open.fill", 6, "ترميز وهاش", "Decode & hash", "jwt base64 url uuid hash ترميز تشفير"),
            ("jsplay", "terminal.fill", 4, "ملعب JavaScript", "JS playground", "javascript js playground ملعب"),
            ("snippets", "curlybraces.square.fill", 5, "مكتبة المقتطفات", "Snippets", "snippets كود مقتطفات مكتبة"),
            ("qr", "qrcode.viewfinder", 1, "رمز QR", "QR code", "qr barcode باركود رمز مسح"),
            ("scan", "doc.viewfinder", 3, "ماسح المستندات", "Document scanner", "scanner pdf scan مستندات ماسح"),
            ("text", "text.viewfinder", 5, "نص وترجمة", "Text & translate", "ocr text translate نص ترجمة"),
            ("clip", "doc.on.clipboard.fill", 4, "الحافظة والملاحظات", "Clipboard & notes", "clipboard notes حافظة ملاحظات"),
            ("images", "photo.stack", 3, "صور و PDF", "Images & PDF", "images pdf compress صور ضغط"),
            ("dates", "calendar", 4, "محوّل التاريخ", "Date converter", "dates hijri تاريخ هجري ميلادي"),
            ("qibla", "location.north.line.fill", 2, "اتجاه القبلة", "Qibla", "qibla قبلة بوصلة"),
            ("device", "iphone", 2, "معلومات الجهاز", "Device info", "device battery storage جهاز بطارية"),
            ("password", "key.fill", 6, "كلمات السر", "Passwords", "password كلمة سر مولّد"),
            ("textools", "textformat.abc", 0, "أدوات النصوص", "Text tools", "text tools نصوص"),
            ("convert", "arrow.left.arrow.right", 7, "محوّل الوحدات", "Unit converter", "units convert وحدات تحويل")
        ]
        for tool in tools {
            list.append(NavTarget(id: tool.0, tab: toolsTab, route: tool.0, icon: tool.1, color: tool.2,
                                  ar: tool.3, en: tool.4, keywords: tool.5))
        }

        // MARK: Settings sections (route = settings:<section>)
        let sections: [(String, String, Int, String, String, String)] = [
            ("language", "globe", 1, "اللغة", "Language", "language اللغة عربي english"),
            ("appearance", "paintpalette.fill", 5, "المظهر", "Appearance", "theme accent colors مظهر لون ألوان نمط خلفية"),
            ("colors", "circle.grid.2x2.fill", 0, "ألوان التطبيق", "Accent colors", "accent color ألوان لون"),
            ("icon", "app.badge.fill", 3, "أيقونة التطبيق", "App icon", "icon أيقونة"),
            ("behavior", "slider.horizontal.3", 2, "السلوك", "Behavior", "behavior haptics timeout سلوك اهتزاز"),
            ("permissions", "lock.shield.fill", 4, "أذونات التطبيق", "App permissions", "permissions camera photos أذونات صلاحيات كاميرا صور"),
            ("data", "externaldrive.fill", 6, "البيانات", "Data", "data export import backup بيانات تصدير استيراد"),
            ("help", "questionmark.circle.fill", 1, "مساعدة", "Help", "help guide about مساعدة دليل حول")
        ]
        for section in sections {
            list.append(NavTarget(id: "settings:" + section.0, tab: settingsTab, route: "settings:" + section.0,
                                  icon: section.1, color: section.2,
                                  ar: section.3, en: section.4, keywords: section.5))
        }
        return list
    }()

    static func target(_ id: String) -> NavTarget? {
        let key = id.trimmed.lowercased()
        if let exact = targets.first(where: { $0.id.lowercased() == key }) { return exact }
        return match(key)
    }

    /// Loose match used when the agent passes a free-form name.
    static func match(_ text: String) -> NavTarget? {
        let needle = text.trimmed.lowercased()
        if needle.isEmpty { return nil }
        // 1. exact name
        if let hit = targets.first(where: {
            ($0.ar.lowercased() == needle) || ($0.en.lowercased() == needle)
        }) { return hit }
        // 2. prefix / contains in name
        if let hit = targets.first(where: {
            ($0.ar.lowercased().contains(needle) || $0.en.lowercased().contains(needle))
        }) { return hit }
        // 3. keywords
        return targets.first(where: { $0.keywords.lowercased().contains(needle) })
    }

    /// Compact text list for the agent, in both languages.
    static func listing() -> String {
        var out = ""
        for item in targets {
            out += item.id + " = " + item.ar + " / " + item.en + "\n"
        }
        return out
    }
}

// MARK: - Live navigator

@MainActor
final class NavDriver: ObservableObject {
    static let shared = NavDriver()

    /// Called when the agent asks to open something while the app is in a dialog.
    @Published var request: String? = nil

    private init() {}

    /// Hands the request to the visible tabs.
    func submit(_ id: String) {
        request = id
        Haptics.tap()
    }

    /// Tabs call this once they handled the request.
    func consume(_ id: String) {
        if request == id { request = nil }
    }
}