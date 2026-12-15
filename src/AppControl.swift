import SwiftUI
import UIKit
import AVFoundation
import Photos
import Speech
import CoreLocation
import UserNotifications

// MARK: - Global navigation

/// Sheets the whole app can show from anywhere (used by the agent and by deep links).
enum AppSheet: Identifiable {
    case apiEditor(APIDef)
    case templates
    case importAPIs(String)
    case history
    case guide
    case about
    case aiSettings
    case agentSettings
    case agentSessions

    var id: String {
        switch self {
        case .apiEditor(let api): return "editor." + api.id.uuidString
        case .templates: return "templates"
        case .importAPIs: return "import"
        case .history: return "history"
        case .guide: return "guide"
        case .about: return "about"
        case .aiSettings: return "aiSettings"
        case .agentSettings: return "agentSettings"
        case .agentSessions: return "agentSessions"
        }
    }
}

@MainActor
final class AppNav: ObservableObject {
    static let shared = AppNav()

    @Published var tab: Int = Prefs.int("startTab", 0) {
        didSet {
            if tab == 1 { agentUnseen = false }
        }
    }
    @Published var toolsPath = NavigationPath()
    @Published var apisPath = NavigationPath()
    @Published var sheet: AppSheet? = nil
    @Published var settingsTarget: String? = nil
    @Published var highlight: String? = nil
    @Published var agentUnseen = false
    private var handoffs: [String: String] = [:]

    private func afterSheetCloses(_ work: @escaping @MainActor () -> Void) {
        if sheet == nil {
            work()
            return
        }
        sheet = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            work()
        }
    }

    func openTab(_ index: Int) {
        let target = max(0, min(4, index))
        afterSheetCloses {
            self.tab = target
        }
    }

    func openToolsList() {
        afterSheetCloses {
            self.tab = 3
            self.toolsPath = NavigationPath()
        }
    }

    func openAPIsList() {
        afterSheetCloses {
            self.tab = 2
            self.apisPath = NavigationPath()
        }
    }

    /// Opens a tool, and optionally a screen inside it (for example a snippet or a code file).
    private static func route(_ first: String, _ second: String?) -> NavigationPath {
        var path = NavigationPath()
        path.append(first)
        if let second = second { path.append(second) }
        return path
    }

    func openTool(_ id: String, then extra: String? = nil) {
        let wasOpen = !toolsPath.isEmpty
        afterSheetCloses {
            self.tab = 3
            if wasOpen {
                // start from the list so the tool is created fresh and reads its new input
                self.toolsPath = NavigationPath()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    self.toolsPath = AppNav.route(id, extra)
                }
            } else {
                self.toolsPath = AppNav.route(id, extra)
            }
        }
    }

    private static func route(_ id: UUID) -> NavigationPath {
        var path = NavigationPath()
        path.append(id)
        return path
    }

    func openAPI(_ id: UUID) {
        let wasOpen = !apisPath.isEmpty
        afterSheetCloses {
            self.tab = 2
            if wasOpen {
                self.apisPath = NavigationPath()
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    self.apisPath = AppNav.route(id)
                }
            } else {
                self.apisPath = AppNav.route(id)
            }
        }
    }

    func openSettings(_ section: String?) {
        afterSheetCloses {
            self.tab = 4
            self.settingsTarget = section
        }
    }

    func present(_ next: AppSheet, onTab target: Int? = nil) {
        afterSheetCloses {
            if let target = target { self.tab = target }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 250_000_000)
                self.sheet = next
            }
        }
    }

    // MARK: Text handed to a tool when it opens

    func setHandoff(_ tool: String, _ text: String) {
        handoffs[tool] = text
    }

    func hasHandoff(_ tool: String) -> Bool {
        return handoffs[tool] != nil
    }

    func takeHandoff(_ tool: String) -> String? {
        return handoffs.removeValue(forKey: tool)
    }
}

struct AppSheetView: View {
    let sheet: AppSheet

    var body: some View {
        content
            .environmentObject(APIStore.shared)
    }

    @ViewBuilder
    private var content: some View {
        switch sheet {
        case .apiEditor(let api):
            APIEditor(initial: api) { saved in
                APIStore.shared.upsert(saved)
            }
        case .templates:
            TemplatesSheet { picked in
                APIStore.shared.add(copyOf: picked)
                AppNav.shared.sheet = nil
            }
        case .importAPIs(let text):
            ImportSheet(prefill: text)
        case .history:
            HistorySheet()
        case .guide:
            GuideSheet()
        case .about:
            AboutSheet()
        case .aiSettings:
            AISettingsSheet()
        case .agentSettings:
            AgentSettingsSheet()
        case .agentSessions:
            AgentSessionsSheet()
        }
    }
}

/// A soft frame that flashes around the settings section the agent opened.
struct FlashFrame: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.tint, lineWidth: 2.5)
                .padding(-6)
                .opacity(on ? 1 : 0)
                .animation(.easeInOut(duration: 0.35), value: on)
                .allowsHitTesting(false)
        )
    }
}

/// Shows what the agent is doing while the user is on another tab, and its approval requests.
struct AgentFloatingBar: View {
    @ObservedObject private var agent = AgentModel.shared
    @ObservedObject private var nav = AppNav.shared

    var body: some View {
        VStack(spacing: 0) {
            if nav.tab != 1 {
                if let request = agent.approval {
                    AgentApprovalCard(request: request) { ok in agent.answer(ok) }
                        .padding(.horizontal, 12)
                } else if agent.busy {
                    pill(agent.activity.isEmpty ? T("الوكيل يشتغل…", "The agent is working…") : agent.activity, busy: true)
                } else if nav.agentUnseen {
                    pill(T("رد جديد من الوكيل · اضغط للعرض", "New reply from the agent · tap to view"), busy: false)
                }
            }
        }
        .padding(.bottom, 58)
        .animation(.easeInOut(duration: 0.25), value: agent.busy)
        .animation(.easeInOut(duration: 0.25), value: nav.agentUnseen)
    }

    private func pill(_ text: String, busy: Bool) -> some View {
        HStack(spacing: 10) {
            if busy {
                TypingDots()
            } else {
                Image(systemName: "sparkles")
                    .foregroundStyle(.tint)
            }
            Text(text)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
            if busy {
                Button {
                    agent.stop()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.red.opacity(0.85)))
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .contentShape(Capsule())
        .onTapGesture { nav.tab = 1 }
        .padding(.horizontal, 24)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

// MARK: - Permissions

enum AppPermission: String, CaseIterable, Identifiable {
    case notifications
    case camera
    case photos
    case microphone
    case speech
    case location

    var id: String { return rawValue }

    var title: String {
        switch self {
        case .notifications: return T("التنبيهات", "Notifications")
        case .camera: return T("الكاميرا", "Camera")
        case .photos: return T("حفظ الصور", "Save to Photos")
        case .microphone: return T("الميكروفون", "Microphone")
        case .speech: return T("التعرّف على الكلام", "Speech recognition")
        case .location: return T("الموقع", "Location")
        }
    }

    var icon: String {
        switch self {
        case .notifications: return "bell.badge.fill"
        case .camera: return "camera.fill"
        case .photos: return "photo.fill"
        case .microphone: return "mic.fill"
        case .speech: return "waveform"
        case .location: return "location.fill"
        }
    }

    var purpose: String {
        switch self {
        case .notifications: return T("تذكيرات الصلاة والوكيل", "Prayer and agent reminders")
        case .camera: return T("مسح QR والمستندات والتصوير", "QR, document scanning and photos")
        case .photos: return T("حفظ الصور الناتجة في الألبوم", "Saving result images to Photos")
        case .microphone: return T("التسجيل وتحويل الصوت لنص", "Recording and speech to text")
        case .speech: return T("تحويل الكلام إلى نص", "Turning speech into text")
        case .location: return T("اتجاه القبلة", "Qibla direction")
        }
    }

    static func named(_ raw: String) -> AppPermission? {
        let value = raw.lowercased().trimmed
        if let exact = AppPermission(rawValue: value) { return exact }
        switch value {
        case "notification", "alerts", "التنبيهات", "الإشعارات": return .notifications
        case "photo", "photo_library", "library", "الصور": return .photos
        case "mic", "audio", "الميكروفون", "المايك": return .microphone
        case "speech_recognition", "dictation", "الكلام": return .speech
        case "gps", "الموقع": return .location
        case "الكاميرا": return .camera
        default: return nil
        }
    }
}

enum PermissionState: String {
    case allowed
    case denied
    case notAsked = "not_asked"
    case limited
    case restricted

    var title: String {
        switch self {
        case .allowed: return T("مسموح", "Allowed")
        case .denied: return T("مرفوض", "Denied")
        case .notAsked: return T("لم يُطلب", "Not asked")
        case .limited: return T("محدود", "Limited")
        case .restricted: return T("مقيّد", "Restricted")
        }
    }

    var color: Color {
        switch self {
        case .allowed: return Color.green
        case .denied: return Color.red
        case .notAsked: return Color.orange
        case .limited: return Color.yellow
        case .restricted: return Color.gray
        }
    }
}

/// Asks for location permission and waits for the answer.
@MainActor
final class LocationAsker: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiter: CheckedContinuation<Void, Never>? = nil

    override init() {
        super.init()
        manager.delegate = self
    }

    var status: CLAuthorizationStatus {
        return manager.authorizationStatus
    }

    func ask() async {
        if manager.authorizationStatus != .notDetermined { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            waiter = cont
            manager.requestWhenInUseAuthorization()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                self.finish()
            }
        }
    }

    private func finish() {
        let current = waiter
        waiter = nil
        current?.resume()
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if self.manager.authorizationStatus != .notDetermined { self.finish() }
        }
    }
}

@MainActor
enum PermissionsKit {
    static let location = LocationAsker()

    private static func capture(_ status: AVAuthorizationStatus) -> PermissionState {
        switch status {
        case .authorized: return .allowed
        case .denied: return .denied
        case .restricted: return .restricted
        case .notDetermined: return .notAsked
        @unknown default: return .notAsked
        }
    }

    static func state(_ item: AppPermission) async -> PermissionState {
        switch item {
        case .notifications:
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: return .allowed
            case .denied: return .denied
            case .notDetermined: return .notAsked
            @unknown default: return .notAsked
            }
        case .camera:
            return capture(AVCaptureDevice.authorizationStatus(for: .video))
        case .microphone:
            return capture(AVCaptureDevice.authorizationStatus(for: .audio))
        case .photos:
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .authorized: return .allowed
            case .limited: return .limited
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notAsked
            @unknown default: return .notAsked
            }
        case .speech:
            switch SFSpeechRecognizer.authorizationStatus() {
            case .authorized: return .allowed
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notAsked
            @unknown default: return .notAsked
            }
        case .location:
            switch location.status {
            case .authorizedWhenInUse, .authorizedAlways: return .allowed
            case .denied: return .denied
            case .restricted: return .restricted
            case .notDetermined: return .notAsked
            @unknown default: return .notAsked
            }
        }
    }

    /// Shows the iOS permission dialog when it was never asked, then returns the new state.
    static func request(_ item: AppPermission) async -> PermissionState {
        switch item {
        case .notifications:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        case .camera:
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .video) { granted in cont.resume(returning: granted) }
            }
        case .microphone:
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                AVCaptureDevice.requestAccess(for: .audio) { granted in cont.resume(returning: granted) }
            }
        case .photos:
            _ = await withCheckedContinuation { (cont: CheckedContinuation<PHAuthorizationStatus, Never>) in
                PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in cont.resume(returning: status) }
            }
        case .speech:
            _ = await SpeechAccess.requestSpeech()
        case .location:
            await location.ask()
        }
        return await state(item)
    }

    static func openSystemSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    static func summary() async -> String {
        var out = ""
        for item in AppPermission.allCases {
            let current = await state(item)
            out += item.rawValue + " = " + current.rawValue + "\n"
        }
        return out
    }
}

struct PermissionsPanel: View {
    @State private var states: [String: PermissionState] = [:]
    @State private var working: String? = nil
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(spacing: 4) {
            ForEach(AppPermission.allCases) { item in
                row(item)
                if item != AppPermission.allCases.last {
                    SettingDivider()
                }
            }
            Button {
                PermissionsKit.openSystemSettings()
            } label: {
                Label(T("افتح إعدادات التطبيق في الآيفون", "Open the app's iPhone settings"), systemImage: "gear")
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(PressStyle())
            .padding(.vertical, 8)
        }
        .task { await refresh() }
        .onChange(of: phase) { value in
            if value == .active {
                Task { @MainActor in await refresh() }
            }
        }
    }

    private func row(_ item: AppPermission) -> some View {
        let state = states[item.rawValue] ?? PermissionState.notAsked
        return HStack(spacing: 12) {
            IconBadge(symbol: item.icon, size: 30, color: state.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.body)
                Text(item.purpose)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if working == item.rawValue {
                ProgressView()
            } else if state == .notAsked {
                Button(T("اسمح", "Allow")) {
                    ask(item)
                }
                .font(.footnote.weight(.bold))
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            } else {
                Text(state.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(state.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(state.color.opacity(0.15), in: Capsule())
            }
        }
        .padding(.vertical, 6)
    }

    private func refresh() async {
        var next: [String: PermissionState] = [:]
        for item in AppPermission.allCases {
            next[item.rawValue] = await PermissionsKit.state(item)
        }
        states = next
    }

    private func ask(_ item: AppPermission) {
        working = item.rawValue
        Task { @MainActor in
            let result = await PermissionsKit.request(item)
            states[item.rawValue] = result
            working = nil
        }
    }
}

// MARK: - Every setting, readable and changeable by the agent

struct SettingSpec {
    let key: String
    let kind: String
    let values: [String]
    let fallback: String
    let about: String
    let place: String
}

@MainActor
enum SettingsKit {
    /// Settings that need the user's approval before the agent changes them.
    static let sensitive: Set<String> = ["ai.key", "ai.custom.key", "gh.token", "ai.custom.base",
                                         "gh.owner", "gh.repo", "agent.autoCommit"]

    private static func spec(_ key: String, _ kind: String, _ values: [String], _ fallback: String,
                             _ about: String, _ place: String) -> SettingSpec {
        return SettingSpec(key: key, kind: kind, values: values, fallback: fallback, about: about, place: place)
    }

    static var specs: [SettingSpec] {
        var list: [SettingSpec] = []
        list.append(spec("lang", "text", ["auto", "ar", "en"], "auto", "App language (auto follows the iPhone)", "settings:language"))
        list.append(spec("theme", "text", ["system", "light", "dark"], "dark", "Color theme", "settings:appearance"))
        list.append(spec("accent", "int", ["0", "1", "2", "3", "4", "5", "6", "7"], "0",
                         "Accent color: 0 violet, 1 blue, 2 cyan, 3 green, 4 orange, 5 pink, 6 red, 7 gold", "settings:appearance"))
        list.append(spec("bg", "text", ["aurora", "gradient", "plain"], "aurora", "Background style", "settings:appearance"))
        list.append(spec("glassFull", "bool", [], "false", "Full glass effect (prettier but heavier)", "settings:appearance"))
        list.append(spec("textSize", "int", ["0", "1", "2"], "1", "Text size: 0 small, 1 normal, 2 large", "settings:appearance"))
        list.append(spec("app_icon", "icon", AppIcons.all.map { $0.id }, "Violet", "Home Screen icon design", "settings:icon"))
        list.append(spec("haptics", "bool", [], "true", "Vibration feedback", "settings:behavior"))
        list.append(spec("autosave", "bool", [], "false", "Save every image an API returns to Photos", "settings:behavior"))
        list.append(spec("history", "bool", [], "true", "Keep the history of API results", "settings:behavior"))
        list.append(spec("splash", "bool", [], "true", "Show the splash screen at launch", "settings:behavior"))
        list.append(spec("remember", "bool", [], "true", "Remember what was typed in API fields", "settings:behavior"))
        list.append(spec("details", "bool", [], "false", "Always expand API response details", "settings:behavior"))
        list.append(spec("timeout", "int", ["10", "20", "30", "60", "120"], "30", "API request timeout in seconds", "settings:behavior"))
        list.append(spec("startTab", "int", ["0", "1", "2", "3", "4"], "0",
                         "Tab at launch: 0 Today, 1 Agent, 2 APIs, 3 Tools, 4 Settings", "settings:behavior"))
        list.append(spec("agent.mode", "text", ["general", "developer"], "general", "Agent mode (developer can edit the app's code)", "agent"))
        list.append(spec("agent.thinking", "bool", [], "true", "Deep thinking for the agent", "agent_settings"))
        list.append(spec("agent.autoCommit", "bool", [], "false", "Commit code without asking (developer mode)", "agent_settings"))
        list.append(spec("ai.provider", "text", ["claude", "device"], "claude", "AI assistant tool source: online model or on-device", "ai_settings"))
        list.append(spec("ai.endpoint", "text", ["official", "custom"], "official",
                         "Service for all AI requests: official Anthropic, or the custom provider (MiraiAPI)", "ai_settings"))
        list.append(spec("ai.model", "text", AISettings.models, AISettings.models[0], "Model when using official Anthropic", "ai_settings"))
        list.append(spec("ai.custom.model", "text", [], AIEndpoint.defaultModel, "Model on the custom provider (any id from its model list)", "ai_settings"))
        list.append(spec("ai.custom.base", "text", [], AIEndpoint.defaultBase, "Custom provider URL", "ai_settings"))
        list.append(spec("ai.custom.format", "text", ["auto", "anthropic", "openai"], "auto", "Custom provider request format", "ai_settings"))
        list.append(spec("ai.key", "secret", [], "", "Anthropic API key (write only)", "ai_settings"))
        list.append(spec("ai.custom.key", "secret", [], "", "Custom provider (MiraiAPI) key (write only)", "ai_settings"))
        list.append(spec("gh.token", "secret", [], "", "GitHub token used by Build & update (write only)", "tool:deploy"))
        list.append(spec("gh.owner", "text", [], "darkman-bin", "GitHub owner of the app repository", "tool:deploy"))
        list.append(spec("gh.repo", "text", [], "tes-ipa", "GitHub repository of the app", "tool:deploy"))
        list.append(spec("gh.autocheck", "bool", [], "true", "Check for app updates at launch", "tool:deploy"))
        list.append(spec("prayer.city", "text", [], "مسقط", "Prayer times city in Oman (Arabic name)", "tool:prayer"))
        list.append(spec("prayer.notify", "bool", [], "false", "Prayer time reminders", "tool:prayer"))
        list.append(spec("prayer.lead", "int", ["0", "5", "10", "15", "20", "30"], "0", "Minutes before the prayer for the reminder", "tool:prayer"))
        list.append(spec("prayer.h24", "bool", [], "false", "24-hour clock for prayer times", "tool:prayer"))
        for kind in PrayerKind.allCases {
            list.append(spec("prayer.n." + kind.rawValue, "bool", [], kind == .sunrise ? "false" : "true",
                             "Reminder for " + kind.rawValue, "tool:prayer"))
        }
        list.append(spec("voice.locale", "text", SpeechAccess.localeOptions(), "ar-SA", "Speech to text language", "tool:voice"))
        return list
    }

    static func current(_ item: SettingSpec) -> String {
        let defaults = UserDefaults.standard
        switch item.kind {
        case "secret":
            return KeychainStore.read(item.key).trimmed.isEmpty ? "(not set)" : "(set)"
        case "icon":
            return AppIcons.current.id
        case "bool":
            if let value = defaults.object(forKey: item.key) as? Bool { return value ? "true" : "false" }
            return item.fallback
        case "int":
            if let value = defaults.object(forKey: item.key) as? Int { return String(value) }
            return item.fallback
        default:
            return defaults.string(forKey: item.key) ?? item.fallback
        }
    }

    static func listing() -> String {
        var out = ""
        for item in specs {
            out += item.key + " = " + current(item)
            if !item.values.isEmpty && item.values.count <= 12 {
                out += "   [" + item.values.joined(separator: " | ") + "]"
            }
            out += "   — " + item.about + " (" + item.place + ")\n"
        }
        return out
    }

    private static func accentIndex(_ raw: String) -> Int? {
        let names = [["violet", "purple", "بنفسجي"], ["blue", "أزرق"], ["cyan", "سماوي"], ["green", "أخضر"],
                     ["orange", "برتقالي"], ["pink", "وردي"], ["red", "أحمر"], ["gold", "yellow", "ذهبي"]]
        let value = raw.lowercased()
        for (index, words) in names.enumerated() where words.contains(value) { return index }
        return nil
    }

    private static func tabIndex(_ raw: String) -> Int? {
        let names = [["today", "اليوم"], ["agent", "الوكيل"], ["apis", "api"], ["tools", "الأدوات"], ["settings", "الإعدادات"]]
        let value = raw.lowercased()
        for (index, words) in names.enumerated() where words.contains(value) { return index }
        return nil
    }

    private static func setIcon(_ name: String?) async -> String? {
        if !UIApplication.shared.supportsAlternateIcons { return "This device cannot change the app icon" }
        if UIApplication.shared.alternateIconName == name { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
            UIApplication.shared.setAlternateIconName(name) { error in
                cont.resume(returning: error?.localizedDescription)
            }
        }
    }

    /// Changes one setting and runs whatever must follow it. Returns a message for the agent.
    static func apply(_ key: String, _ raw: String) async -> (ok: Bool, message: String) {
        guard let item = specs.first(where: { $0.key == key }) else {
            return (false, "Unknown setting '" + key + "'. Call get_settings for the list of keys.")
        }
        let defaults = UserDefaults.standard
        var value = raw.trimmed
        switch item.kind {
        case "bool":
            let lower = value.lowercased()
            let on = ["true", "1", "yes", "on", "نعم", "تشغيل", "فعّل"].contains(lower)
            let off = ["false", "0", "no", "off", "لا", "إيقاف", "اطفي"].contains(lower)
            if !on && !off { return (false, key + " needs true or false") }
            defaults.set(on, forKey: key)
            value = on ? "true" : "false"
        case "int":
            var number = Int(value.asciiDigits)
            if number == nil && key == "accent" { number = accentIndex(value) }
            if number == nil && key == "startTab" { number = tabIndex(value) }
            guard let whole = number else { return (false, key + " needs a number") }
            if !item.values.isEmpty && !item.values.contains(String(whole)) {
                return (false, key + " must be one of: " + item.values.joined(separator: ", "))
            }
            defaults.set(whole, forKey: key)
            value = String(whole)
        case "secret":
            KeychainStore.write(key, value)
            return (true, key + (value.isEmpty ? " was cleared." : " was saved."))
        case "icon":
            guard let choice = AppIcons.all.first(where: { $0.id.lowercased() == value.lowercased() || $0.title == value }) else {
                return (false, "app_icon must be one of: " + item.values.joined(separator: ", "))
            }
            if let problem = await setIcon(choice.alternate) {
                return (false, "Could not change the icon: " + problem)
            }
            return (true, "The app icon is now " + choice.id + ". iOS shows a short notice.")
        default:
            if !item.values.isEmpty && !item.values.contains(value) {
                guard let match = item.values.first(where: { $0.lowercased() == value.lowercased() }) else {
                    return (false, key + " must be one of: " + item.values.joined(separator: ", "))
                }
                value = match
            }
            if key == "prayer.city" && !PrayerAPI.cities.contains(value) {
                let close = PrayerAPI.cities.filter { $0.contains(value) || value.contains($0) }
                guard close.count == 1 else {
                    return (false, "Unknown city. Use the Arabic name of an Oman city, for example مسقط or صلالة.")
                }
                value = close[0]
            }
            if key == "ai.custom.base" && !value.lowercased().hasPrefix("http") {
                return (false, "ai.custom.base must be a full https:// address")
            }
            defaults.set(value, forKey: key)
        }
        await afterChange(key)
        return (true, key + " = " + value)
    }

    private static func afterChange(_ key: String) async {
        if key == "prayer.city" {
            PrayerStore.shared.objectWillChange.send()
            await PrayerStore.shared.refresh()
        } else if key.hasPrefix("prayer.") {
            PrayerStore.shared.objectWillChange.send()
            await PrayerStore.shared.reschedule()
        } else if key == "ai.custom.format" || key == "ai.custom.base" {
            UserDefaults.standard.removeObject(forKey: "ai.custom.detected")
        } else if key == "gh.owner" || key == "gh.repo" {
            await StudioStore.shared.loadTree()
        }
    }

    static func resetAppearance() {
        let keys = ["lang", "theme", "accent", "bg", "glassFull", "splash", "history", "textSize", "haptics",
                    "timeout", "details", "autosave", "remember", "startTab"]
        for key in keys { UserDefaults.standard.removeObject(forKey: key) }
    }
}

// MARK: - Building APIs from a description

@MainActor
enum APISpec {
    static func text(_ spec: JDict, _ keys: [String]) -> String? {
        for key in keys {
            if let value = spec[key] as? String { return value }
            if let value = spec[key] as? NSNumber { return value.stringValue }
        }
        return nil
    }

    static func first(_ spec: JDict, _ keys: [String]) -> Any? {
        for key in keys {
            if let value = spec[key] { return value }
        }
        return nil
    }

    static func flag(_ spec: JDict, _ keys: [String]) -> Bool? {
        for key in keys {
            if let value = spec[key] as? Bool { return value }
            if let value = spec[key] as? String {
                let lower = value.lowercased()
                return lower == "true" || lower == "1" || lower == "yes"
            }
        }
        return nil
    }

    static func pairs(_ value: Any?) -> [KV]? {
        if let map = value as? JDict {
            var out: [KV] = []
            for key in map.keys.sorted() {
                let item = map[key]
                var text = ""
                if let string = item as? String {
                    text = string
                } else if let number = item as? NSNumber {
                    text = number.stringValue
                } else if let other = item {
                    text = AgentText.json(other)
                }
                out.append(KV(key: key, value: text))
            }
            return out
        }
        if let list = value as? [JDict] {
            var out: [KV] = []
            for item in list {
                let key = text(item, ["key", "name"]) ?? ""
                if key.isEmpty { continue }
                out.append(KV(key: key, value: text(item, ["value"]) ?? ""))
            }
            return out
        }
        return nil
    }

    static func field(_ item: JDict) -> APIField {
        var field = APIField()
        field.key = (text(item, ["key", "name"]) ?? "").trimmed
        field.label = text(item, ["label", "title"]) ?? field.key
        field.kind = Meta.normalizeKind(text(item, ["kind", "type"]) ?? "text")
        field.place = Meta.normalizePlace(text(item, ["place", "in", "location"]) ?? "")
        if text(item, ["place", "in", "location"]) == nil { field.place = "" }
        field.defaultValue = text(item, ["default", "defaultValue", "default_value", "value"]) ?? ""
        field.placeholder = text(item, ["placeholder", "hint"]) ?? ""
        field.isRequired = flag(item, ["required", "isRequired"]) ?? false
        if let list = item["options"] as? [Any] {
            field.options = list.map { String(describing: $0) }.joined(separator: ",")
        } else {
            field.options = text(item, ["options"]) ?? ""
        }
        field.dependsKey = text(item, ["depends_key", "dependsKey"]) ?? ""
        field.dependsValue = text(item, ["depends_value", "dependsValue"]) ?? ""
        field.sendEmpty = flag(item, ["send_empty", "sendEmpty"]) ?? false
        return field
    }

    private static func usesPlaceholder(_ api: APIDef, _ key: String) -> Bool {
        let mark = "{{" + key + "}}"
        if api.url.contains(mark) || api.bodyRaw.contains(mark) { return true }
        for pair in api.headers + api.staticQuery where pair.value.contains(mark) { return true }
        return false
    }

    /// Applies the keys present in `spec` to `base`. Keys that are missing keep their old value.
    static func apply(_ spec: JDict, to base: APIDef) -> APIDef {
        var api = base
        if let value = text(spec, ["new_name", "name", "title"]) { api.name = value.trimmed }
        if let value = text(spec, ["note", "description"]) { api.note = value }
        if let value = text(spec, ["method"]) {
            let upper = value.uppercased().trimmed
            api.method = Meta.methods.contains(upper) ? upper : "GET"
        }
        if let value = text(spec, ["url", "endpoint"]) { api.url = value.trimmed }
        if let value = pairs(spec["headers"]) { api.headers = value }
        if let value = pairs(first(spec, ["query", "static_query", "staticQuery", "params"])) { api.staticQuery = value }
        if let value = text(spec, ["icon"]) {
            let name = value.trimmed
            api.icon = UIImage(systemName: name) != nil ? name : "bolt.fill"
        }
        if let value = first(spec, ["color", "colorIndex"]) {
            if let number = value as? NSNumber {
                api.colorIndex = max(0, min(Palette.items.count - 1, number.intValue))
            } else if let name = value as? String, let index = Palette.items.firstIndex(where: { $0.en.lowercased() == name.lowercased() || $0.ar == name }) {
                api.colorIndex = index
            }
        }
        if let value = text(spec, ["script"]) { api.script = value }
        // body
        if let raw = spec["body"] {
            if let string = raw as? String {
                api.bodyRaw = string
            } else {
                api.bodyRaw = AgentText.json(raw)
                if text(spec, ["body_mode", "bodyMode"]) == nil { api.bodyMode = "json" }
            }
        }
        if let value = text(spec, ["body_mode", "bodyMode"]) {
            let mode = value.lowercased().trimmed
            api.bodyMode = Meta.bodyModes.contains(mode) ? mode : "raw"
        } else if spec["body"] is String && api.bodyMode == "none" && api.method != "GET" {
            let start = api.bodyRaw.trimmed.first
            api.bodyMode = (start == "{" || start == "[") ? "json" : "raw"
        }
        if let value = text(spec, ["output_type", "outputType", "output"]) {
            let kind = value.lowercased().trimmed
            api.outputType = Meta.outputs.contains(kind) ? kind : "auto"
        }
        if let value = text(spec, ["output_path", "outputPath", "path"]) { api.outputPath = value.trimmed }
        // fields
        if let list = spec["fields"] as? [JDict] {
            api.fields = list.map { field($0) }
        }
        if let list = spec["add_fields"] as? [JDict] {
            for item in list {
                let made = field(item)
                if let index = api.fields.firstIndex(where: { $0.key == made.key }) {
                    var merged = made
                    merged.id = api.fields[index].id
                    api.fields[index] = merged
                } else {
                    api.fields.append(made)
                }
            }
        }
        if let list = spec["remove_fields"] as? [Any] {
            let keys = Set(list.map { String(describing: $0) })
            api.fields.removeAll { keys.contains($0.key) }
        }
        api.fields = api.fields.filter { !$0.key.isEmpty }
        // decide where each new field goes
        for index in 0..<api.fields.count where api.fields[index].place.isEmpty {
            let key = api.fields[index].key
            if usesPlaceholder(api, key) {
                api.fields[index].place = "url"
            } else if api.method == "GET" || api.bodyMode == "none" {
                api.fields[index].place = "query"
            } else if !api.bodyRaw.trimmed.isEmpty && api.bodyMode != "form" {
                api.fields[index].place = "url"
            } else {
                api.fields[index].place = "body"
            }
        }
        if api.name.isEmpty {
            api.name = URLComponents(string: api.url)?.host ?? "API"
        }
        return api
    }

    /// Problems that would stop the API from running.
    static func problems(_ api: APIDef) -> [String] {
        var out: [String] = []
        if api.url.trimmed.isEmpty { out.append("The URL is empty.") }
        var values: [String: String] = [:]
        for field in api.fields { values[field.key] = field.defaultValue.isEmpty ? "x" : field.defaultValue }
        do {
            _ = try RequestBuilder.build(api, values)
        } catch {
            out.append(error.localizedDescription)
        }
        var seen = Set<String>()
        for field in api.fields {
            if seen.contains(field.key) { out.append("Two fields use the key " + field.key + ".") }
            seen.insert(field.key)
        }
        return out
    }

    static func describe(_ api: APIDef) -> String {
        var out = "\"" + api.name + "\" [id " + api.id.uuidString + "] "
        out += api.method + " " + api.url + "\n"
        for field in api.fields {
            out += "  field " + field.key
            out += " (" + field.kind + ", " + field.place + ")"
            if field.isRequired { out += " required" }
            if !field.defaultValue.isEmpty && field.kind != "secret" { out += " default=" + field.defaultValue }
            out += "\n"
        }
        if !api.outputPath.isEmpty { out += "  output path: " + api.outputPath + "\n" }
        return out
    }
}

// MARK: - Agent tools that operate the app

enum AppTools {
    private static func prop(_ type: String, _ text: String) -> JDict {
        return ["type": type, "description": text]
    }

    private static func choice(_ values: [String], _ text: String) -> JDict {
        return ["type": "string", "enum": values, "description": text]
    }

    private static func tool(_ name: String, _ text: String, _ props: JDict, _ required: [String] = []) -> JDict {
        let schema: JDict = ["type": "object", "properties": props, "required": required]
        return ["name": name, "description": text, "input_schema": schema]
    }

    static let settingsSections = ["language", "appearance", "icon", "permissions", "behavior", "data", "help"]

    static let toolIDs = ["deploy", "studio", "ai", "voice", "prayer", "json", "codec", "jsplay", "snippets", "qr",
                          "scan", "text", "clip", "images", "dates", "qibla", "device", "password", "textools", "convert"]

    static var targets: [String] {
        var list = ["today", "agent", "apis", "tools", "settings"]
        list += AppTools.settingsSections.map { "settings:" + $0 }
        list += toolIDs.map { "tool:" + $0 }
        list += ["api", "api_edit", "api_new", "api_templates", "api_import", "history", "guide", "about",
                 "ai_settings", "agent_settings", "agent_chats", "snippet", "studio_file", "ios_settings"]
        return list
    }

    static let screenHelp = """
    Tabs: today [اليوم], agent [الوكيل], apis [الـAPIs], tools [الأدوات], settings [الإعدادات]. \
    Settings sections: settings:language [اللغة], settings:appearance [المظهر: النمط واللون والخلفية والزجاج وحجم الخط], \
    settings:icon [أيقونة التطبيق], settings:permissions [الأذونات], settings:behavior [السلوك: الاهتزاز والسجل والمهلة والتبويب الأول], \
    settings:data [البيانات: تصدير واستيراد ومسح], settings:help [مساعدة]. \
    Tools: tool:deploy [البناء والتحديث], tool:studio [استوديو الكود], tool:ai [مساعد الذكاء], tool:voice [الصوت والنص], \
    tool:prayer [أوقات الصلاة], tool:json [أدوات JSON], tool:codec [ترميز وهاش], tool:jsplay [ملعب JavaScript], \
    tool:snippets [المقتطفات], tool:qr [رمز QR], tool:scan [ماسح المستندات], tool:text [نص وترجمة], tool:clip [الحافظة والملاحظات], \
    tool:images [صور وPDF], tool:dates [محوّل التاريخ], tool:qibla [القبلة], tool:device [معلومات الجهاز], tool:password [كلمات السر], \
    tool:textools [أدوات النصوص], tool:convert [محوّل الوحدات]. \
    Others: api (item = API name, opens it to run), api_edit (item = API name), api_new, api_templates, api_import (text = JSON or cURL to paste), \
    history [سجل النتائج], guide [الدليل], about [حول], ai_settings, agent_settings, agent_chats, snippet (item = title or id), \
    studio_file (item = path like src/Tools.swift, line optional), ios_settings (the iPhone Settings page of this app).
    """

    static let definitions: [JDict] = {
        var list: [JDict] = []
        list.append(tool("app_overview", "Snapshot of the whole app: current tab, every screen, counts of saved data, AI service and permission states. Call it when unsure what exists.", [:]))
        list.append(tool("open_screen", "Open any screen of the app for the user (switches tab, opens tools, scrolls to a settings section, opens sheets). " + screenHelp +
                         " For tool:jsplay, tool:json, tool:textools, tool:text and tool:qr you can pass text to fill the tool's input.",
                         ["target": choice(targets, "Where to go"),
                          "item": prop("string", "API name, snippet title or file path when the target needs one"),
                          "text": prop("string", "Text to put in the tool's input"),
                          "line": prop("integer", "Line number for studio_file")],
                         ["target"]))
        list.append(tool("get_settings", "Every app setting with its current value, allowed values and where it lives. Secrets show only (set) or (not set).", [:]))
        list.append(tool("set_setting", "Change one app setting (see get_settings for keys and values). Takes effect immediately. Keys, tokens, the provider URL, the GitHub repo and auto-commit need the user's approval.",
                         ["key": prop("string", "Setting key, for example theme, accent, lang, app_icon, prayer.city"),
                          "value": prop("string", "New value")],
                         ["key", "value"]))
        list.append(tool("permissions_status", "State of every iOS permission the app uses (notifications, camera, photos, microphone, speech, location).", [:]))
        list.append(tool("request_permission", "Show the iOS permission dialog for one permission if it was never asked. If it was denied, open ios_settings instead.",
                         ["name": choice(AppPermission.allCases.map { $0.rawValue }, "Permission")], ["name"]))
        // APIs
        list.append(tool("get_api", "Full definition (JSON) of one saved API.", ["name": prop("string", "API name or id")], ["name"]))
        list.append(tool("create_api", "Add a new API to the APIs tab. Give the definition fields, or json (an exported API, one or a list), or curl (a cURL command). " +
                         "Fields use {{key}} placeholders in url, headers, query or body; values in a JSON body are escaped automatically. " +
                         "Field kind: text, multiline, number, url, secret, choice (options), toggle. Field place: query, header, body, url (url = used only through {{key}}). " +
                         "output_type: auto, text, image, json. output_path picks the value to show, for example data.result or choices[0].message.content.",
                         ["name": prop("string", "Name shown in the app"),
                          "method": prop("string", "GET, POST, PUT, PATCH or DELETE"),
                          "url": prop("string", "Full URL, may contain {{key}}"),
                          "headers": prop("object", "Header name to value"),
                          "query": prop("object", "Fixed query parameters"),
                          "fields": ["type": "array", "items": ["type": "object"] as JDict,
                                     "description": "Inputs: {key, label, kind, place, default, placeholder, required, options}"] as JDict,
                          "body_mode": prop("string", "none, json, form or raw"),
                          "body": prop("string", "Body text (JSON template with {{key}}) or an object"),
                          "output_type": prop("string", "auto, text, image or json"),
                          "output_path": prop("string", "Path of the value to show"),
                          "note": prop("string", "Short description"),
                          "icon": prop("string", "SF Symbol name"),
                          "color": prop("integer", "Color 0-7"),
                          "json": prop("string", "Exported API JSON instead of the fields above"),
                          "curl": prop("string", "cURL command instead of the fields above"),
                          "favorite": prop("boolean", "Add to favorites"),
                          "open": prop("boolean", "Open the new API for the user")]))
        list.append(tool("update_api", "Change a saved API. changes may hold any create_api key (new_name to rename), plus add_fields (list) and remove_fields (keys).",
                         ["name": prop("string", "API name or id"), "changes": prop("object", "What to change")], ["name", "changes"]))
        list.append(tool("delete_api", "Delete a saved API (the user approves).", ["name": prop("string", "API name or id")], ["name"]))
        list.append(tool("favorite_api", "Add an API to favorites or remove it.",
                         ["name": prop("string", "API name or id"), "favorite": prop("boolean", "true to add, false to remove")], ["name", "favorite"]))
        list.append(tool("duplicate_api", "Make a copy of a saved API.", ["name": prop("string", "API name or id")], ["name"]))
        list.append(tool("export_apis", "Export saved APIs as JSON text (all, or the given names).",
                         ["names": ["type": "array", "items": ["type": "string"] as JDict, "description": "API names; empty for all"] as JDict]))
        // notes, snippets, voice notes, history
        list.append(tool("list_notes", "Quick notes and clipboard history saved in the Clipboard & notes tool.",
                         ["kind": choice(["notes", "clipboard", "all"], "Which list"), "query": prop("string", "Optional search")]))
        list.append(tool("save_note", "Create or update a quick note (or add text to the clipboard history with kind clipboard).",
                         ["text": prop("string", "Note text"), "title": prop("string", "Optional title"),
                          "pinned": prop("boolean", "Pin it"), "id": prop("string", "Id of a note to update"),
                          "kind": choice(["note", "clipboard"], "note (default) or clipboard")], ["text"]))
        list.append(tool("delete_note", "Delete a note or clipboard item (the user approves).", ["id": prop("string", "Item id")], ["id"]))
        list.append(tool("list_snippets", "Code snippets in the snippets library.", ["query": prop("string", "Optional search")]))
        list.append(tool("delete_snippet", "Delete a snippet (the user approves).", ["id": prop("string", "Snippet id or title")], ["id"]))
        list.append(tool("list_voice_notes", "Saved voice notes (transcripts).", ["query": prop("string", "Optional search")]))
        list.append(tool("delete_voice_note", "Delete a voice note (the user approves).", ["id": prop("string", "Voice note id")], ["id"]))
        list.append(tool("results_history", "Latest results of APIs the user ran.", ["limit": prop("integer", "How many, default 10")]))
        list.append(tool("clear_data", "Clear app data (the user approves): results_history, clipboard, notes (unpinned), all_apis, or reset_settings.",
                         ["what": choice(["results_history", "clipboard", "notes", "all_apis", "reset_settings"], "What to clear")], ["what"]))
        // reminders and device
        list.append(tool("list_reminders", "Scheduled notifications (agent reminders and prayer reminders) with their times.", [:]))
        list.append(tool("cancel_reminders", "Cancel scheduled notifications by id, or all reminders the agent made.",
                         ["ids": ["type": "array", "items": ["type": "string"] as JDict, "description": "Notification ids"] as JDict,
                          "all_agent": prop("boolean", "Cancel every reminder the agent scheduled")]))
        list.append(tool("device_info", "Phone facts: model, iOS, battery, storage, thermal state, low power mode, app version.", [:]))
        list.append(tool("make_qr", "Create a QR code image for text or a link and show it to the user (they can save or share it).",
                         ["text": prop("string", "Text or link")], ["text"]))
        list.append(tool("convert_date", "Convert a date between Gregorian and Hijri (Umm al-Qura) and give the weekday and the days from today.",
                         ["date": prop("string", "yyyy-MM-dd"), "from": choice(["gregorian", "hijri"], "Calendar of the given date")],
                         ["date", "from"]))
        list.append(tool("read_clipboard", "Read the text the user copied (iOS may ask the user to allow pasting).", [:]))
        list.append(tool("check_app_update", "Check whether a newer build of the app is ready to install.", [:]))
        list.append(tool("start_build", "Start a new build of the app on GitHub Actions without code changes (the user approves).", [:]))
        return list
    }()

    static func label(_ name: String) -> String? {
        switch name {
        case "app_overview": return T("نظرة على التطبيق", "App overview")
        case "open_screen": return T("فتح شاشة", "Open screen")
        case "get_settings": return T("قراءة الإعدادات", "Read settings")
        case "set_setting": return T("تغيير إعداد", "Change setting")
        case "permissions_status": return T("حالة الأذونات", "Permissions")
        case "request_permission": return T("طلب إذن", "Ask permission")
        case "get_api": return T("قراءة API", "Read API")
        case "create_api": return T("إضافة API", "Add API")
        case "update_api": return T("تعديل API", "Edit API")
        case "delete_api": return T("حذف API", "Delete API")
        case "favorite_api": return T("المفضلة", "Favorite")
        case "duplicate_api": return T("نسخ API", "Duplicate API")
        case "export_apis": return T("تصدير الـAPIs", "Export APIs")
        case "list_notes": return T("الملاحظات", "Notes")
        case "save_note": return T("حفظ ملاحظة", "Save note")
        case "delete_note": return T("حذف ملاحظة", "Delete note")
        case "list_snippets": return T("المقتطفات", "Snippets")
        case "delete_snippet": return T("حذف مقتطف", "Delete snippet")
        case "list_voice_notes": return T("الملاحظات الصوتية", "Voice notes")
        case "delete_voice_note": return T("حذف ملاحظة صوتية", "Delete voice note")
        case "results_history": return T("سجل النتائج", "Results history")
        case "clear_data": return T("مسح بيانات", "Clear data")
        case "list_reminders": return T("التذكيرات", "Reminders")
        case "cancel_reminders": return T("إلغاء تذكيرات", "Cancel reminders")
        case "device_info": return T("معلومات الجهاز", "Device info")
        case "make_qr": return T("إنشاء QR", "Make QR")
        case "convert_date": return T("تحويل تاريخ", "Convert date")
        case "read_clipboard": return T("قراءة الحافظة", "Read clipboard")
        case "check_app_update": return T("فحص التحديث", "Check update")
        case "start_build": return T("بدء بناء", "Start build")
        default: return nil
        }
    }

    static func icon(_ name: String) -> String? {
        switch name {
        case "app_overview": return "square.grid.3x3.fill"
        case "open_screen": return "arrow.up.forward.app.fill"
        case "get_settings", "set_setting": return "gearshape.fill"
        case "permissions_status", "request_permission": return "hand.raised.fill"
        case "get_api", "create_api", "update_api", "delete_api", "favorite_api", "duplicate_api", "export_apis": return "curlybraces"
        case "list_notes", "save_note", "delete_note": return "note.text"
        case "list_snippets", "delete_snippet": return "curlybraces.square.fill"
        case "list_voice_notes", "delete_voice_note": return "waveform"
        case "results_history", "clear_data": return "clock.arrow.circlepath"
        case "list_reminders", "cancel_reminders": return "bell.fill"
        case "device_info": return "iphone"
        case "make_qr": return "qrcode"
        case "convert_date": return "calendar"
        case "read_clipboard": return "doc.on.clipboard"
        case "check_app_update", "start_build": return "hammer.fill"
        default: return nil
        }
    }
}

// MARK: - Running those tools

extension AgentModel {
    private func findAPI(_ query: String) -> APIDef? {
        let store = APIStore.shared
        let needle = query.trimmed
        if needle.isEmpty { return nil }
        if let exact = store.items.first(where: { $0.id.uuidString.lowercased() == needle.lowercased() }) { return exact }
        if let named = store.items.first(where: { $0.name.lowercased() == needle.lowercased() }) { return named }
        let matches = store.items.filter { $0.name.lowercased().contains(needle.lowercased()) }
        return matches.count == 1 ? matches[0] : nil
    }

    private func apiNotFound(_ query: String) -> AgentOutcome {
        let names = APIStore.shared.items.map { $0.name }.joined(separator: ", ")
        return AgentOutcome(text: "No single saved API matches '" + query + "'. Saved APIs: " + (names.isEmpty ? "none" : names), isError: true)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    /// Runs the app-control tools. Returns nil when `name` is not one of them.
    func appTool(_ name: String, _ input: JDict) async -> AgentOutcome? {
        switch name {
        case "app_overview": return await overview()
        case "open_screen": return openScreen(input)
        case "get_settings": return AgentOutcome(text: SettingsKit.listing())
        case "set_setting": return await setSetting(input)
        case "permissions_status": return AgentOutcome(text: await PermissionsKit.summary())
        case "request_permission":
            guard let item = AppPermission.named(AgentText.str(input, "name")) else {
                return AgentOutcome(text: "Unknown permission. Use: notifications, camera, photos, microphone, speech, location", isError: true)
            }
            let before = await PermissionsKit.state(item)
            if before == .denied || before == .restricted {
                return AgentOutcome(text: item.rawValue + " is " + before.rawValue + ". iOS will not ask again; open ios_settings so the user can turn it on.")
            }
            let after = await PermissionsKit.request(item)
            return AgentOutcome(text: item.rawValue + " = " + after.rawValue)
        case "get_api":
            guard let api = findAPI(AgentText.str(input, "name")) else { return apiNotFound(AgentText.str(input, "name")) }
            return AgentOutcome(text: AgentText.clip(APIStore.shared.exportText([api]), 14_000))
        case "create_api": return createAPI(input)
        case "update_api": return updateAPI(input)
        case "delete_api":
            guard let api = findAPI(AgentText.str(input, "name")) else { return apiNotFound(AgentText.str(input, "name")) }
            let ok = await ask(AgentApproval(title: T("حذف هذا الـAPI؟", "Delete this API?"), detail: api.name, diff: ""))
            if !ok { return AgentOutcome(text: "The user kept the API.", isError: true) }
            APIStore.shared.delete(api)
            return AgentOutcome(text: "Deleted " + api.name + ".")
        case "favorite_api":
            guard let api = findAPI(AgentText.str(input, "name")) else { return apiNotFound(AgentText.str(input, "name")) }
            let want = (input["favorite"] as? Bool) ?? true
            if APIStore.shared.isFavorite(api) != want { APIStore.shared.toggleFavorite(api) }
            return AgentOutcome(text: api.name + (want ? " is in favorites (shown on the Today tab)." : " was removed from favorites."))
        case "duplicate_api":
            guard let api = findAPI(AgentText.str(input, "name")) else { return apiNotFound(AgentText.str(input, "name")) }
            APIStore.shared.duplicate(api)
            return AgentOutcome(text: "Made a copy named " + api.name + " 2.")
        case "export_apis":
            var list = APIStore.shared.items
            if let names = input["names"] as? [Any], !names.isEmpty {
                let wanted = names.map { String(describing: $0) }
                list = wanted.compactMap { findAPI($0) }
            }
            return AgentOutcome(text: AgentText.clip(APIStore.shared.exportText(list), 15_000))
        case "list_notes": return listNotes(input)
        case "save_note": return saveNote(input)
        case "delete_note": return await deleteNote(AgentText.str(input, "id"))
        case "list_snippets": return listSnippets(AgentText.str(input, "query"))
        case "delete_snippet": return await deleteSnippet(AgentText.str(input, "id"))
        case "list_voice_notes": return listVoiceNotes(AgentText.str(input, "query"))
        case "delete_voice_note": return await deleteVoiceNote(AgentText.str(input, "id"))
        case "results_history": return history(AgentText.int(input, "limit") ?? 10)
        case "clear_data": return await clearData(AgentText.str(input, "what"))
        case "list_reminders": return await listReminders()
        case "cancel_reminders": return await cancelReminders(input)
        case "device_info": return deviceInfo()
        case "make_qr":
            let text = AgentText.str(input, "text")
            guard let image = QRMaker.image(text) else { return AgentOutcome(text: "Could not make a QR code from this text.", isError: true) }
            return AgentOutcome(text: "QR code shown to the user; they can save, share or copy it under the image.", image: image)
        case "convert_date": return convertDate(input)
        case "read_clipboard":
            if let text = UIPasteboard.general.string, !text.isEmpty {
                return AgentOutcome(text: AgentText.clip(text, 12_000))
            }
            return AgentOutcome(text: UIPasteboard.general.hasImages ? "The clipboard holds an image, not text." : "The clipboard is empty.")
        case "check_app_update":
            let deploy = DeployStore.shared
            if !deploy.hasToken { return AgentOutcome(text: "No GitHub token. It can be set with set_setting gh.token, or in Build & update.", isError: true) }
            await deploy.checkForUpdate()
            if let run = deploy.updateRun {
                var note = "Update available: build #" + String(run.run_number)
                note += " (installed build " + Brand.build + "). Open tool:deploy or the banner on Today to install."
                return AgentOutcome(text: note)
            }
            return AgentOutcome(text: "The app is up to date (build " + Brand.build + ").")
        case "start_build":
            let deploy = DeployStore.shared
            if !deploy.hasToken { return AgentOutcome(text: "No GitHub token.", isError: true) }
            let ok = await ask(AgentApproval(title: T("بدء بناء جديد للتطبيق؟", "Start a new build of the app?"),
                                             detail: DeployConfig.owner + "/" + DeployConfig.repo, diff: ""))
            if !ok { return AgentOutcome(text: "The user declined.", isError: true) }
            await deploy.build()
            return AgentOutcome(text: deploy.message ?? "Build requested. Follow it with build_status or wait_for_build.",
                                isError: deploy.messageStyle == "error")
        default:
            return nil
        }
    }

    // MARK: Overview and screens

    private func overview() async -> AgentOutcome {
        let nav = AppNav.shared
        let tabs = ["today", "agent", "apis", "tools", "settings"]
        var out = Brand.name + " " + Brand.version + " (build " + Brand.build + ")\n"
        out += "Current tab: " + tabs[max(0, min(4, nav.tab))] + "\n"
        var toolNames: [String] = []
        for tool in ToolItem.all() { toolNames.append(tool.id + " [" + tool.title + "]") }
        out += "Tools: " + toolNames.joined(separator: ", ") + "\n"
        out += "Settings sections: " + AppTools.settingsSections.joined(separator: ", ") + "\n"
        let store = APIStore.shared
        let apiNames = store.items.prefix(30).map { $0.name }.joined(separator: ", ")
        out += "Saved APIs (" + String(store.items.count) + "): " + apiNames + "\n"
        out += "Favorites: " + String(store.favoriteItems.count) + "\n"
        let clips = ClipStore.shared.items
        let noteCount = clips.filter { $0.isNote }.count
        let clipCount = clips.count - noteCount
        out += "Notes: " + String(noteCount) + ", clipboard items: " + String(clipCount) + "\n"
        out += "Snippets: " + String(SnippetStore.shared.items.count)
        out += ", voice notes: " + String(VoiceNoteStore.shared.items.count) + "\n"
        out += "Results history: " + String(HistoryStore.shared.entries.count)
        out += ", agent chats: " + String(sessions.count) + "\n"
        out += "AI service: " + AIEndpoint.serviceName + " · " + AISettings.model
        out += ", agent mode: " + mode.rawValue + "\n"
        let prayerNote = PrayerStore.shared.notify ? "on" : "off"
        out += "Prayer city: " + PrayerStore.shared.city + ", prayer reminders: " + prayerNote + "\n"
        let tokenNote = DeployStore.shared.hasToken ? " (token set)" : " (no token)"
        out += "GitHub: " + DeployConfig.owner + "/" + DeployConfig.repo + tokenNote + "\n"
        let permissions = await PermissionsKit.summary()
        out += "Permissions:\n" + permissions
        return AgentOutcome(text: out)
    }

    private func openScreen(_ input: JDict) -> AgentOutcome {
        let nav = AppNav.shared
        let target = AgentText.str(input, "target").trimmed.lowercased()
        let item = AgentText.str(input, "item").trimmed
        let text = AgentText.str(input, "text")
        switch target {
        case "today":
            nav.openTab(0)
        case "agent":
            nav.openTab(1)
            return AgentOutcome(text: "The agent tab is already open.")
        case "apis":
            nav.openAPIsList()
        case "tools":
            nav.openToolsList()
        case "settings":
            nav.openSettings(nil)
        case "ios_settings":
            PermissionsKit.openSystemSettings()
            return AgentOutcome(text: "Opened this app's page in the iPhone Settings app.")
        case "api":
            guard let api = findAPI(item) else { return apiNotFound(item) }
            nav.openAPI(api.id)
            return AgentOutcome(text: "Opened the API " + api.name + " on the APIs tab.")
        case "api_edit":
            guard let api = findAPI(item) else { return apiNotFound(item) }
            nav.present(.apiEditor(api), onTab: 2)
            return AgentOutcome(text: "Opened the editor of " + api.name + ".")
        case "api_new":
            nav.present(.apiEditor(APIDef()), onTab: 2)
        case "api_templates":
            nav.present(.templates, onTab: 2)
        case "api_import":
            nav.present(.importAPIs(text), onTab: 2)
        case "history":
            nav.present(.history)
        case "guide":
            nav.present(.guide)
        case "about":
            nav.present(.about)
        case "ai_settings":
            nav.present(.aiSettings)
        case "agent_settings":
            nav.present(.agentSettings, onTab: 1)
        case "agent_chats":
            nav.present(.agentSessions, onTab: 1)
        case "snippet":
            let snippets = SnippetStore.shared.items
            let lower = item.lowercased()
            let found = snippets.first(where: { $0.id.uuidString.lowercased() == lower })
                ?? snippets.first(where: { $0.title.lowercased() == lower })
                ?? snippets.first(where: { $0.title.lowercased().contains(lower) && !lower.isEmpty })
            guard let snippet = found else { return AgentOutcome(text: "No snippet matches '" + item + "'.", isError: true) }
            nav.openTool("snippets", then: "snip:" + snippet.id.uuidString)
            return AgentOutcome(text: "Opened the snippet " + snippet.title + ".")
        case "studio_file":
            if item.isEmpty { return AgentOutcome(text: "Give the file path in item, for example src/Tools.swift.", isError: true) }
            var route = "studio:" + item
            if let line = AgentText.int(input, "line"), line > 0 { route += "#" + String(line) }
            nav.openTool("studio", then: route)
            return AgentOutcome(text: "Opened " + item + " in the code studio.")
        default:
            if target.hasPrefix("settings:") {
                let section = String(target.dropFirst(9))
                if !AppTools.settingsSections.contains(section) {
                    return AgentOutcome(text: "Unknown settings section. Use: " + AppTools.settingsSections.joined(separator: ", "), isError: true)
                }
                nav.openSettings(section)
                return AgentOutcome(text: "Opened Settings and highlighted the " + section + " section.")
            }
            if target.hasPrefix("tool:") {
                let id = String(target.dropFirst(5))
                if !AppTools.toolIDs.contains(id) {
                    return AgentOutcome(text: "Unknown tool. Use one of: " + AppTools.toolIDs.joined(separator: ", "), isError: true)
                }
                if !text.isEmpty {
                    if id == "jsplay" {
                        UserDefaults.standard.set(text, forKey: "js.draft")
                    } else {
                        nav.setHandoff(id, text)
                    }
                }
                nav.openTool(id)
                let title = ToolItem.all().first(where: { $0.id == id })?.title ?? id
                return AgentOutcome(text: "Opened the tool " + title + (text.isEmpty ? "." : " with the given text."))
            }
            return AgentOutcome(text: "Unknown target. Valid targets: " + AppTools.targets.joined(separator: ", "), isError: true)
        }
        return AgentOutcome(text: "Opened " + target + ".")
    }

    private func setSetting(_ input: JDict) async -> AgentOutcome {
        let key = AgentText.str(input, "key").trimmed
        let value = AgentText.str(input, "value")
        if SettingsKit.sensitive.contains(key) {
            let turningOff = key == "agent.autoCommit" && ["false", "0", "no", "off"].contains(value.lowercased().trimmed)
            if !turningOff {
                let secret = key == "ai.key" || key == "ai.custom.key" || key == "gh.token"
                let shown = secret ? String(repeating: "•", count: min(12, value.count)) + String(value.suffix(4)) : value
                let ok = await ask(AgentApproval(title: T("تغيير إعداد حساس؟", "Change a sensitive setting?"),
                                                 detail: key + " = " + shown, diff: ""))
                if !ok { return AgentOutcome(text: "The user declined this change.", isError: true) }
            }
        }
        let result = await SettingsKit.apply(key, value)
        if result.ok { Haptics.select() }
        return AgentOutcome(text: result.message, isError: !result.ok)
    }

    // MARK: APIs

    private func createAPI(_ input: JDict) -> AgentOutcome {
        let store = APIStore.shared
        var created: [APIDef] = []
        let curl = AgentText.str(input, "curl").trimmed
        let json = AgentText.str(input, "json").trimmed
        if !curl.isEmpty {
            guard let parsed = CurlParser.parse(curl) else {
                return AgentOutcome(text: "Could not read the cURL command.", isError: true)
            }
            var api = parsed
            api.id = UUID()
            var extra = input
            extra.removeValue(forKey: "curl")
            api = APISpec.apply(extra, to: api)
            created.append(api)
        } else if !json.isEmpty {
            let data = Data(json.utf8)
            if let list = try? JSONDecoder().decode([APIDef].self, from: data) {
                created = list
            } else if let single = try? JSONDecoder().decode(APIDef.self, from: data) {
                created = [single]
            } else {
                return AgentOutcome(text: "The json text is not a valid API definition.", isError: true)
            }
            for index in 0..<created.count { created[index].id = UUID() }
        } else {
            if AgentText.str(input, "url").trimmed.isEmpty {
                return AgentOutcome(text: "Give url (and the other fields), or json, or curl.", isError: true)
            }
            created.append(APISpec.apply(input, to: APIDef()))
        }
        var out = ""
        for api in created {
            store.upsert(api)
            if (input["favorite"] as? Bool) == true && !store.isFavorite(api) { store.toggleFavorite(api) }
            out += "Added " + APISpec.describe(api)
            let issues = APISpec.problems(api)
            if !issues.isEmpty { out += "  warnings: " + issues.joined(separator: " ") + "\n" }
        }
        if (input["open"] as? Bool) == true, let first = created.first {
            AppNav.shared.openAPI(first.id)
            out += "Opened it on the APIs tab.\n"
        }
        Haptics.success()
        return AgentOutcome(text: out)
    }

    private func updateAPI(_ input: JDict) -> AgentOutcome {
        let query = AgentText.str(input, "name")
        guard let api = findAPI(query) else { return apiNotFound(query) }
        guard let changes = input["changes"] as? JDict, !changes.isEmpty else {
            return AgentOutcome(text: "changes is empty.", isError: true)
        }
        var updated = APISpec.apply(changes, to: api)
        updated.id = api.id
        APIStore.shared.upsert(updated)
        var out = "Updated " + APISpec.describe(updated)
        let issues = APISpec.problems(updated)
        if !issues.isEmpty { out += "warnings: " + issues.joined(separator: " ") }
        return AgentOutcome(text: out)
    }

    // MARK: Notes, snippets, voice notes, history

    private func listNotes(_ input: JDict) -> AgentOutcome {
        let kind = AgentText.str(input, "kind").lowercased()
        let needle = AgentText.str(input, "query").lowercased().trimmed
        var out = ""
        var count = 0
        for clip in ClipStore.shared.items {
            if kind == "notes" && !clip.isNote { continue }
            if kind == "clipboard" && clip.isNote { continue }
            if !needle.isEmpty && !(clip.title + " " + clip.text).lowercased().contains(needle) { continue }
            count += 1
            if count > 60 { break }
            out += (clip.isNote ? "note " : "clip ") + clip.id.uuidString + (clip.pinned ? " (pinned)" : "")
            out += " · " + AgentModel.stamp(clip.date)
            if !clip.title.isEmpty { out += " · " + clip.title }
            out += "\n  " + String(clip.text.prefix(300)).replacingOccurrences(of: "\n", with: " ") + "\n"
        }
        return AgentOutcome(text: out.isEmpty ? "Nothing saved." : out)
    }

    private func saveNote(_ input: JDict) -> AgentOutcome {
        let store = ClipStore.shared
        let text = AgentText.str(input, "text")
        if text.trimmed.isEmpty { return AgentOutcome(text: "text is empty", isError: true) }
        if AgentText.str(input, "kind").lowercased() == "clipboard" {
            store.addClip(text)
            return AgentOutcome(text: "Added to the clipboard history.")
        }
        let id = AgentText.str(input, "id").trimmed
        if !id.isEmpty, var existing = store.items.first(where: { $0.id.uuidString.lowercased() == id.lowercased() }) {
            existing.text = text
            if let title = input["title"] as? String { existing.title = title }
            if let pinned = input["pinned"] as? Bool { existing.pinned = pinned }
            existing.date = Date()
            store.upsert(existing)
            return AgentOutcome(text: "Updated the note.")
        }
        let note = Clip(text: text, title: AgentText.str(input, "title"), date: Date(),
                        pinned: (input["pinned"] as? Bool) ?? false, isNote: true)
        store.upsert(note)
        return AgentOutcome(text: "Saved the note [id " + note.id.uuidString + "] in Clipboard & notes.")
    }

    private func deleteNote(_ id: String) async -> AgentOutcome {
        guard let clip = ClipStore.shared.items.first(where: { $0.id.uuidString.lowercased() == id.lowercased().trimmed }) else {
            return AgentOutcome(text: "No note with this id. Call list_notes.", isError: true)
        }
        let ok = await ask(AgentApproval(title: T("حذف هذا العنصر؟", "Delete this item?"), detail: String(clip.text.prefix(120)), diff: ""))
        if !ok { return AgentOutcome(text: "The user kept it.", isError: true) }
        ClipStore.shared.delete(clip)
        return AgentOutcome(text: "Deleted.")
    }

    private func listSnippets(_ query: String) -> AgentOutcome {
        let needle = query.lowercased().trimmed
        var out = ""
        for snippet in SnippetStore.shared.items {
            var hay = snippet.title + " " + snippet.tags
            hay += " " + snippet.language + " " + snippet.code
            hay = hay.lowercased()
            if !needle.isEmpty && !hay.contains(needle) { continue }
            out += snippet.id.uuidString + " · " + snippet.title + " (" + snippet.language + ")"
            if !snippet.tags.isEmpty { out += " #" + snippet.tags }
            out += "\n  " + String(snippet.code.prefix(160)).replacingOccurrences(of: "\n", with: " ⏎ ") + "\n"
        }
        return AgentOutcome(text: out.isEmpty ? "No snippets." : AgentText.clip(out, 12_000))
    }

    private func deleteSnippet(_ query: String) async -> AgentOutcome {
        let lower = query.lowercased().trimmed
        let items = SnippetStore.shared.items
        guard let snippet = items.first(where: { $0.id.uuidString.lowercased() == lower }) ?? items.first(where: { $0.title.lowercased() == lower }) else {
            return AgentOutcome(text: "No snippet matches. Call list_snippets.", isError: true)
        }
        let ok = await ask(AgentApproval(title: T("حذف هذا المقتطف؟", "Delete this snippet?"), detail: snippet.title, diff: ""))
        if !ok { return AgentOutcome(text: "The user kept it.", isError: true) }
        SnippetStore.shared.delete(snippet.id)
        return AgentOutcome(text: "Deleted the snippet " + snippet.title + ".")
    }

    private func listVoiceNotes(_ query: String) -> AgentOutcome {
        let needle = query.lowercased().trimmed
        var out = ""
        for note in VoiceNoteStore.shared.items {
            if !needle.isEmpty && !(note.title + " " + note.text).lowercased().contains(needle) { continue }
            out += note.id.uuidString + " · " + note.title + " · " + AgentModel.stamp(note.created) + "\n  "
            out += String(note.text.prefix(400)).replacingOccurrences(of: "\n", with: " ") + "\n"
        }
        return AgentOutcome(text: out.isEmpty ? "No voice notes." : AgentText.clip(out, 12_000))
    }

    private func deleteVoiceNote(_ id: String) async -> AgentOutcome {
        guard let note = VoiceNoteStore.shared.items.first(where: { $0.id.uuidString.lowercased() == id.lowercased().trimmed }) else {
            return AgentOutcome(text: "No voice note with this id. Call list_voice_notes.", isError: true)
        }
        let ok = await ask(AgentApproval(title: T("حذف الملاحظة الصوتية؟", "Delete the voice note?"), detail: note.title, diff: ""))
        if !ok { return AgentOutcome(text: "The user kept it.", isError: true) }
        VoiceNoteStore.shared.delete(note.id)
        return AgentOutcome(text: "Deleted.")
    }

    private func history(_ limit: Int) -> AgentOutcome {
        let entries = HistoryStore.shared.entries.prefix(max(1, min(40, limit)))
        if entries.isEmpty { return AgentOutcome(text: "No results history.") }
        var out = ""
        for entry in entries {
            out += AgentModel.stamp(entry.date) + " · " + entry.apiName + " · " + entry.kind + "\n  "
            out += (entry.thumb != nil ? "(image)" : String(entry.text.prefix(300)).replacingOccurrences(of: "\n", with: " ")) + "\n"
        }
        return AgentOutcome(text: out)
    }

    private func clearData(_ what: String) async -> AgentOutcome {
        var title = ""
        switch what {
        case "results_history": title = T("مسح سجل النتائج؟", "Clear the results history?")
        case "clipboard": title = T("مسح سجل الحافظة؟", "Clear the clipboard history?")
        case "notes": title = T("مسح الملاحظات غير المثبتة؟", "Delete unpinned notes?")
        case "all_apis": title = T("حذف كل الـAPIs؟", "Delete all APIs?")
        case "reset_settings": title = T("إعادة ضبط الإعدادات؟", "Reset all settings?")
        default:
            return AgentOutcome(text: "what must be results_history, clipboard, notes, all_apis or reset_settings", isError: true)
        }
        let ok = await ask(AgentApproval(title: title, detail: T("لا يمكن التراجع", "This cannot be undone"), diff: ""))
        if !ok { return AgentOutcome(text: "The user declined.", isError: true) }
        switch what {
        case "results_history": HistoryStore.shared.clear()
        case "clipboard": ClipStore.shared.clear(notes: false)
        case "notes": ClipStore.shared.clear(notes: true)
        case "all_apis":
            for api in APIStore.shared.items { APIStore.shared.delete(api) }
        default:
            SettingsKit.resetAppearance()
        }
        Haptics.success()
        return AgentOutcome(text: "Done: " + what + ".")
    }

    // MARK: Reminders, device, dates

    private func listReminders() async -> AgentOutcome {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        if pending.isEmpty { return AgentOutcome(text: "No scheduled notifications.") }
        var rows: [(Date, String)] = []
        for request in pending {
            var when: Date? = nil
            if let trigger = request.trigger as? UNTimeIntervalNotificationTrigger { when = trigger.nextTriggerDate() }
            if let trigger = request.trigger as? UNCalendarNotificationTrigger { when = trigger.nextTriggerDate() }
            let date = when ?? Date.distantFuture
            let whenText = when.map { AgentModel.stamp($0) } ?? "?"
            var line = request.identifier + " · " + whenText
            line += " · " + request.content.title
            if !request.content.body.isEmpty { line += " — " + request.content.body }
            rows.append((date, line))
        }
        rows.sort { $0.0 < $1.0 }
        return AgentOutcome(text: AgentText.clip(rows.map { $0.1 }.joined(separator: "\n"), 10_000))
    }

    private func cancelReminders(_ input: JDict) async -> AgentOutcome {
        let center = UNUserNotificationCenter.current()
        var ids: [String] = []
        if let list = input["ids"] as? [Any] { ids = list.map { String(describing: $0) } }
        if (input["all_agent"] as? Bool) == true {
            let pending = await center.pendingNotificationRequests()
            ids += pending.map { $0.identifier }.filter { $0.hasPrefix("agent.") }
        }
        if ids.isEmpty { return AgentOutcome(text: "Nothing to cancel. Give ids or all_agent.", isError: true) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
        var note = "Cancelled " + String(ids.count) + " notification(s)."
        if ids.contains(where: { $0.hasPrefix("prayer.") }) {
            note += " Prayer reminders come back when the app opens while prayer.notify is on; set prayer.notify to false to stop them."
        }
        return AgentOutcome(text: note)
    }

    private func deviceInfo() -> AgentOutcome {
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let level = device.batteryLevel
        var state = "unknown"
        switch device.batteryState {
        case .charging: state = "charging"
        case .full: state = "full"
        case .unplugged: state = "on battery"
        default: state = "unknown"
        }
        let space = DeviceFacts.storage()
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        var out = "Model: " + DeviceFacts.machine() + "\n"
        out += "iOS: " + device.systemVersion + "\n"
        let percent = level < 0 ? "-" : String(Int(level * 100)) + "%"
        out += "Battery: " + percent + " (" + state + ")\n"
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled ? "on" : "off"
        out += "Low power mode: " + lowPower + "\n"
        let freeText = formatter.string(fromByteCount: space.free)
        let totalText = formatter.string(fromByteCount: space.total)
        out += "Storage free: " + freeText + " of " + totalText + "\n"
        out += "Thermal: " + DeviceFacts.thermal() + "\n"
        out += "Uptime: " + DeviceFacts.uptime() + "\n"
        out += "App: " + Brand.name + " " + Brand.version
        out += " (build " + Brand.build + ")\n"
        let language = Prefs.isArabic ? "Arabic" : "English"
        out += "Language: " + language + ", time zone: " + TimeZone.current.identifier
        return AgentOutcome(text: out)
    }

    private func convertDate(_ input: JDict) -> AgentOutcome {
        let raw = AgentText.str(input, "date").asciiDigits.trimmed
        let parts = raw.split(whereSeparator: { $0 == "-" || $0 == "/" || $0 == "." }).compactMap { Int($0) }
        if parts.count != 3 { return AgentOutcome(text: "date must look like 2026-12-15", isError: true) }
        let fromHijri = AgentText.str(input, "from").lowercased() == "hijri"
        var date: Date? = nil
        if fromHijri {
            date = HijriKit.date(year: parts[0], month: parts[1], day: parts[2])
        } else {
            var components = DateComponents()
            components.year = parts[0]
            components.month = parts[1]
            components.day = parts[2]
            components.hour = 12
            date = Calendar(identifier: .gregorian).date(from: components)
        }
        guard let day = date else { return AgentOutcome(text: "That date does not exist.", isError: true) }
        let hijri = Calendar(identifier: .islamicUmmAlQura).dateComponents([.year, .month, .day], from: day)
        let greg = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
        let gYear = String(greg.year ?? 0)
        let gMonth = String(greg.month ?? 0)
        let gDay = String(greg.day ?? 0)
        let hYear = String(hijri.year ?? 0)
        let hMonth = String(hijri.month ?? 0)
        let hDay = String(hijri.day ?? 0)
        var out = "Gregorian: " + gYear + "-" + gMonth + "-" + gDay
        out += " (" + HijriKit.gregorianString(day) + ")\n"
        out += "Hijri: " + hYear + "-" + hMonth + "-" + hDay
        out += " (" + HijriKit.hijriString(day) + ")\n"
        out += "Weekday: " + HijriKit.weekday(day) + "\n"
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.startOfDay(for: Date())
        let target = calendar.startOfDay(for: day)
        let days = calendar.dateComponents([.day], from: today, to: target).day ?? 0
        out += "Days from today: " + String(days)
        return AgentOutcome(text: out)
    }
}
